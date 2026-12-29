import CoreGraphics
import CoreText
import Foundation
import UIKit

/// Thread-safe CoreText text rasterizer for `ncg_api_t.line` and `ncg_visual_t.{measure,text}`.
/// Produces column-major A8 bitmaps (`px[col * h + row]`) matching NineCockpit's exact strip convention.
final class NCTTextRenderer {
    private struct CacheKey: Hashable {
        let text: String
        let px: Int32
        let maxW: Int32
    }

    private struct CachedLine {
        let w: Int16
        let h: Int16
        let base: Int16
        let colMajorA8: [UInt8]
    }

    private let lock = NSLock()
    private var cache: [CacheKey: CachedLine] = [:]
    private var lruOrder: [CacheKey] = []
    private let maxEntries = 128

    func measure(text: String, px: Int32) -> Int32 {
        guard !text.isEmpty, px > 0 else { return 0 }
        let font = makeFont(px: px)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        return Int32(ceil(width))
    }

    func renderLine(
        text: String,
        px: Int32,
        maxW: Int32,
        dest: UnsafeMutablePointer<UInt8>,
        capacity: UInt32
    ) -> (w: Int16, h: Int16, base: Int16, missing: Bool)? {
        guard !text.isEmpty, px > 0, capacity > 0 else { return nil }
        let clampedPx = max(8, min(140, px))
        let clampedMaxW = maxW > 0 ? min(maxW, 1200) : 1024
        let key = CacheKey(text: text, px: clampedPx, maxW: clampedMaxW)

        lock.lock()
        if let hit = cache[key] {
            lock.unlock()
            let needed = Int(hit.w) * Int(hit.h)
            guard needed > 0, needed <= Int(capacity) else { return nil }
            hit.colMajorA8.withUnsafeBytes { raw in
                if let basePtr = raw.baseAddress {
                    memcpy(dest, basePtr, needed)
                }
            }
            return (hit.w, hit.h, hit.base, false)
        }
        lock.unlock()

        let font = makeFont(px: clampedPx)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let fullLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let finalLine: CTLine
        let fullW = CTLineGetTypographicBounds(fullLine, nil, nil, nil)
        if maxW > 0 && fullW > Double(clampedMaxW) {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            finalLine = CTLineCreateTruncatedLine(fullLine, Double(clampedMaxW), .end, ellipsis) ?? fullLine
        } else {
            finalLine = fullLine
        }

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawW = CTLineGetTypographicBounds(finalLine, &ascent, &descent, &leading)
        let w = max(1, min(Int(ceil(rawW)) + 2, Int(clampedMaxW)))
        let ascPx = max(1, Int(ceil(ascent)))
        let descPx = max(0, Int(ceil(descent)))
        let h = max(1, min(ascPx + descPx + 2, 480))
        let needed = w * h
        guard needed <= Int(capacity) else { return nil }

        // Render row-major grayscale via CoreGraphics, then transpose to column-major A8
        var rowBuf = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let ok = rowBuf.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let cgCtx = CGContext(
                      data: ptr,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            cgCtx.setAllowsAntialiasing(true)
            cgCtx.setShouldAntialias(true)
            cgCtx.setAllowsFontSmoothing(false)
            // CoreGraphics origin is bottom-left; baseline sits at y = descPx + 1 from bottom.
            cgCtx.textMatrix = .identity
            cgCtx.textPosition = CGPoint(x: 1, y: CGFloat(descPx + 1))
            CTLineDraw(finalLine, cgCtx)
            return true
        }
        guard ok else { return nil }

        var colBuf = [UInt8](repeating: 0, count: needed)
        for col in 0..<w {
            let colBase = col * h
            for row in 0..<h {
                colBuf[colBase + row] = rowBuf[row * w + col]
            }
        }

        let item = CachedLine(
            w: Int16(w),
            h: Int16(h),
            base: Int16(ascPx + 1),
            colMajorA8: colBuf
        )

        lock.lock()
        if cache[key] == nil {
            lruOrder.append(key)
            if lruOrder.count > maxEntries, let evict = lruOrder.first {
                lruOrder.removeFirst()
                cache.removeValue(forKey: evict)
            }
        }
        cache[key] = item
        lock.unlock()

        colBuf.withUnsafeBytes { raw in
            if let basePtr = raw.baseAddress {
                memcpy(dest, basePtr, needed)
            }
        }
        return (item.w, item.h, item.base, false)
    }

    private func makeFont(px: Int32) -> UIFont {
        // System PingFang SC / SF Pro handles both Chinese and crisp tabular Latin digits offline
        let size = CGFloat(px) * 0.86
        if let pingFang = UIFont(name: "PingFangSC-Medium", size: size) {
            return pingFang
        }
        return UIFont.systemFont(ofSize: size, weight: .medium)
    }
}
