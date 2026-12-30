import CoreGraphics
import Foundation
import Metal
import QuartzCore
import SwiftUI
import UIKit

enum SimEngineMode: Int, CaseIterable, Identifiable {
    case auto = 0
    case tci = 1
    case jit = 2

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动 (优先 JIT)"
        case .tci: return "零 JIT (TCI)"
        case .jit: return "强制 JIT"
        }
    }

    var shortLabel: String {
        switch self {
        case .auto: return "自动"
        case .tci: return "TCI"
        case .jit: return "JIT"
        }
    }
}

enum SimRidePreset: CaseIterable, Identifiable {
    case cruise
    case nitro
    case regen
    case charge

    var id: Self { self }

    var title: String {
        switch self {
        case .cruise: return "城市巡航"
        case .nitro: return "狂暴氮气"
        case .regen: return "能量回收"
        case .charge: return "驻车充电"
        }
    }

    var icon: String {
        switch self {
        case .cruise: return "scooter"
        case .nitro: return "flame.fill"
        case .regen: return "leaf.arrow.triangle.circlepath"
        case .charge: return "bolt.batteryblock.fill"
        }
    }
}

enum SimQualityMode: Int, CaseIterable, Identifiable {
    case native = 0
    case smooth = 1
    case turbo = 2
    case auto = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .native: return "原画"
        case .smooth: return "流畅"
        case .turbo: return "极速"
        case .auto: return "自动"
        }
    }

    var next: SimQualityMode {
        switch self {
        case .auto: return .smooth
        case .smooth: return .turbo
        case .turbo: return .native
        case .native: return .auto
        }
    }
}

enum SimGearPreset: Int, CaseIterable, Identifiable {
    case park = 0
    case eco = 1
    case drive = 2
    case sport = 3
    case custom1 = 4
    case reverse = 5
    case hold = 6

    var id: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .park: return "P"
        case .eco: return "E"
        case .drive: return "D"
        case .sport: return "S"
        case .custom1: return "X1"
        case .reverse: return "R"
        case .hold: return "H"
        }
    }

    var gearName: String {
        switch self {
        case .park: return "PARK"
        case .eco: return "ECO"
        case .drive: return "DRIVE"
        case .sport: return "SPORT"
        case .custom1: return "X1"
        case .reverse: return "REV"
        case .hold: return "HOLD"
        }
    }

    var gearMark: CChar {
        switch self {
        case .park: return CChar(UnicodeScalar("P").value)
        case .reverse: return CChar(UnicodeScalar("R").value)
        case .hold: return CChar(UnicodeScalar("H").value)
        default: return 0
        }
    }

    var gearSlot: Int8 {
        switch self {
        case .park, .reverse, .hold: return 8
        case .eco: return 0
        case .custom1: return 4
        case .drive: return 7
        case .sport: return 8
        }
    }

    var gearKind: UInt8 {
        switch self {
        case .park: return 1
        case .reverse: return 2
        case .hold: return 3
        case .eco: return 4
        case .drive: return 5
        case .sport: return 6
        case .custom1: return 8
        }
    }

    var isParked: Bool {
        self == .park || self == .hold
    }
}

enum SimWeatherPreset: UInt8, CaseIterable, Identifiable {
    case clear = 1
    case cloudy = 2
    case overcast = 3
    case rain = 4
    case snow = 5
    case fog = 6
    case thunder = 7

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .clear: return "晴"
        case .cloudy: return "多云"
        case .overcast: return "阴"
        case .rain: return "雨"
        case .snow: return "雪"
        case .fog: return "雾"
        case .thunder: return "雷暴"
        }
    }
}

enum SimNavTurnPreset: UInt8, CaseIterable, Identifiable {
    case straight = 1
    case left = 2
    case right = 3
    case slightLeft = 4
    case slightRight = 5
    case uturn = 8
    case roundabout = 9
    case arrive = 10

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .straight: return "直行"
        case .left: return "左转"
        case .right: return "右转"
        case .slightLeft: return "左前方"
        case .slightRight: return "右前方"
        case .uturn: return "掉头"
        case .roundabout: return "环岛"
        case .arrive: return "到达"
        }
    }
}

struct SimSettingDescriptor: Identifiable {
    let index: Int
    let id: String
    let label: String
    let group: String
    let note: String
    let unit: String
    let type: Int32
    let minVal: Int32
    let maxVal: Int32
    let defVal: Int32
    let step: Int32
    let options: [String]
}

struct SavedThemeEntry: Identifiable, Codable, Equatable {
    let id: String
    let fileName: String
    let displayName: String
    let apiVersion: UInt32
    let author: String
    let version: String
    let fileBytes: Int
    let savedAt: Date
}

struct SimTabDescriptor: Identifiable {
    let index: Int
    let pageId: UInt8
    let kind: UInt8
    let focus: Bool
    let hidden: Bool
    let title: String

    var id: Int { index }

    var displayTitle: String {
        if !title.isEmpty { return title }
        switch kind {
        case 0: return "仪表"
        case 1: return "音乐"
        case 2: return "导航"
        case 3: return "行程"
        case 4: return "车况"
        case 5: return "设置"
        case 7: return "快捷"
        case 8: return "骑行"
        case 9: return "消息"
        default: return "页\(pageId)"
        }
    }

    var systemImage: String {
        switch kind {
        case 0: return "gauge.with.dots.needle.67percent"
        case 1: return "music.note"
        case 2: return "location.north.fill"
        case 3: return "road.lanes"
        case 4: return "bolt.car.fill"
        case 5: return "gearshape.fill"
        case 7: return "square.grid.2x2.fill"
        case 8: return "bicycle"
        case 9: return "bubble.left.fill"
        default: return "rectangle.fill"
        }
    }
}

/// Thread-safe callback bridge box held alive for the lifetime of an active `NCTSimContext`.
private final class SimCallbackBridge {
    let textRenderer = NCTTextRenderer()
    let storageDir: URL
    let logLock = NSLock()
    var onLog: ((String) -> Void)?
    var onToast: ((Int32, String, String) -> Void)?
    var onAction: ((Int32, Int32) -> Void)?

    init(storageDir: URL) {
        self.storageDir = storageDir
        try? FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
    }

    func loadFile(name: String, buf: UnsafeMutablePointer<UInt8>, size: UInt32) -> Int32 {
        let safe = (name as NSString).lastPathComponent
        let url = storageDir.appendingPathComponent(safe)
        guard let data = try? Data(contentsOf: url) else { return -1 }
        let n = min(data.count, Int(size))
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress, n > 0 {
                memcpy(buf, base, n)
            }
        }
        return Int32(n)
    }

    func saveFile(name: String, buf: UnsafePointer<UInt8>, size: UInt32) -> Int32 {
        let safe = (name as NSString).lastPathComponent
        let url = storageDir.appendingPathComponent(safe)
        let data = Data(bytes: buf, count: Int(size))
        do {
            try data.write(to: url, options: .atomic)
            return Int32(size)
        } catch {
            return -1
        }
    }
}

private func cRenderLineBridge(
    _ userData: UnsafeMutableRawPointer?,
    _ utf8: UnsafePointer<CChar>?,
    _ px: Int32,
    _ maxW: Int32,
    _ outBuf: UnsafeMutablePointer<UInt8>?,
    _ outCap: UInt32,
    _ outW: UnsafeMutablePointer<Int16>?,
    _ outH: UnsafeMutablePointer<Int16>?,
    _ outBase: UnsafeMutablePointer<Int16>?,
    _ outMissing: UnsafeMutablePointer<Bool>?
) -> Bool {
    guard let userData, let utf8, let outBuf else { return false }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    let text = String(cString: utf8)
    guard let res = bridge.textRenderer.renderLine(text: text, px: px, maxW: maxW, dest: outBuf, capacity: outCap) else {
        outW?.pointee = 0
        outH?.pointee = 0
        outBase?.pointee = 0
        outMissing?.pointee = true
        return false
    }
    outW?.pointee = res.w
    outH?.pointee = res.h
    outBase?.pointee = res.base
    outMissing?.pointee = res.missing
    return true
}

private func cMeasureTextBridge(_ userData: UnsafeMutableRawPointer?, _ utf8: UnsafePointer<CChar>?, _ px: Int32) -> Int32 {
    guard let userData, let utf8 else { return -1 }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    return bridge.textRenderer.measure(text: String(cString: utf8), px: px)
}

private func cOnLogBridge(_ userData: UnsafeMutableRawPointer?, _ text: UnsafePointer<CChar>?) {
    guard let userData, let text else { return }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    let str = String(cString: text)
    bridge.logLock.lock()
    let handler = bridge.onLog
    bridge.logLock.unlock()
    handler?(str)
}

private func cOnToastBridge(
    _ userData: UnsafeMutableRawPointer?,
    _ level: Int32,
    _ title: UnsafePointer<CChar>?,
    _ detail: UnsafePointer<CChar>?
) {
    guard let userData else { return }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    let t = title.map { String(cString: $0) } ?? ""
    let d = detail.map { String(cString: $0) } ?? ""
    bridge.logLock.lock()
    let handler = bridge.onToast
    bridge.logLock.unlock()
    handler?(level, t, d)
}

private func cOnActionBridge(_ userData: UnsafeMutableRawPointer?, _ what: Int32, _ arg: Int32) {
    guard let userData else { return }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    bridge.logLock.lock()
    let handler = bridge.onAction
    bridge.logLock.unlock()
    handler?(what, arg)
}

private func cLoadFileBridge(
    _ userData: UnsafeMutableRawPointer?,
    _ name: UnsafePointer<CChar>?,
    _ buf: UnsafeMutablePointer<UInt8>?,
    _ size: UInt32
) -> Int32 {
    guard let userData, let name, let buf else { return -1 }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    return bridge.loadFile(name: String(cString: name), buf: buf, size: size)
}

private func cSaveFileBridge(
    _ userData: UnsafeMutableRawPointer?,
    _ name: UnsafePointer<CChar>?,
    _ buf: UnsafePointer<UInt8>?,
    _ size: UInt32
) -> Int32 {
    guard let userData, let name, let buf else { return -1 }
    let bridge = Unmanaged<SimCallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    return bridge.saveFile(name: String(cString: name), buf: buf, size: size)
}

/// Isolated leaf observable for HUD telemetry so 2 Hz stats updates never re-diff the entire Simulator view tree.
@MainActor
final class CockpitHUDStats: ObservableObject {
    @Published var fps: Double = 0
    @Published var frameMs: Double = 0
    @Published var updateMs: Double = 0
    @Published var drawMs: Double = 0
    @Published var dirtyStrips: UInt32 = 0
    @Published var liveSpeedKmh: Int = 0
    @Published var usingJIT: Bool = false
}

/// Thread-safe Metal / CALayer frame presenter (NOT ObservableObject, NOT @MainActor)
/// so 60 FPS GPU uploads & blits execute completely off the Main Thread with non-blocking backpressure.
final class CockpitFramePresenter: @unchecked Sendable {
    private final class WeakLayerBox<T: AnyObject> {
        weak var value: T?
        init(_ value: T) { self.value = value }
    }

    private let metalQueue = DispatchQueue(label: "com.ninecockpit.nctsimulator.metal", qos: .userInitiated)
    private let inflightSem = DispatchSemaphore(value: 2)
    private let layerLock = NSLock()
    private let gpuLock = NSLock()

    private var metalLayers: [WeakLayerBox<CAMetalLayer>] = []
    private var caLayers: [WeakLayerBox<CALayer>] = []

    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let stagingTextures: [MTLTexture]
    let isMetalReady: Bool

    private var nextUploadSlot: Int = 0
    private var lastUploadedSlot: Int = 0
    private var hasUploadedTexture: Bool = false
    private var latestCGImage: CGImage? = nil

    init() {
        let dev = MTLCreateSystemDefaultDevice()
        let queue = dev?.makeCommandQueue()
        var textures: [MTLTexture] = []
        if let dev {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: Int(NCT_SIM_W),
                height: Int(NCT_SIM_H),
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            for _ in 0..<2 {
                if let tex = dev.makeTexture(descriptor: desc) {
                    textures.append(tex)
                }
            }
        }
        self.device = dev
        self.commandQueue = queue
        self.stagingTextures = textures
        self.isMetalReady = (dev != nil && queue != nil && textures.count == 2)
    }

    func registerMetalLayer(_ layer: CAMetalLayer) {
        if let device {
            layer.device = device
        }
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.presentsWithTransaction = false
        layer.allowsNextDrawableTimeout = true
        layer.maximumDrawableCount = 3
        layer.isOpaque = true
        layer.contentsGravity = .resizeAspect
        layer.drawableSize = CGSize(width: Int(NCT_SIM_W), height: Int(NCT_SIM_H))

        layerLock.lock()
        metalLayers.removeAll { $0.value == nil }
        if !metalLayers.contains(where: { $0.value === layer }) {
            metalLayers.append(WeakLayerBox(layer))
        }
        layerLock.unlock()

        presentCachedTextureAsync(to: layer)
    }

    func unregisterMetalLayer(_ layer: CAMetalLayer) {
        layerLock.lock()
        metalLayers.removeAll { $0.value == nil || $0.value === layer }
        layerLock.unlock()
    }

    func presentCachedTextureAsync(to layer: CAMetalLayer) {
        guard isMetalReady, stagingTextures.count == 2 else { return }
        metalQueue.async { [weak self, weak layer] in
            guard let self, let layer else { return }
            self.gpuLock.lock()
            let ready = self.hasUploadedTexture
            let slot = self.lastUploadedSlot
            self.gpuLock.unlock()
            guard ready, slot < self.stagingTextures.count else { return }
            guard self.inflightSem.wait(timeout: .now() + .milliseconds(16)) == .success else { return }
            self.blitTexture(self.stagingTextures[slot], to: layer, ownsSemaphorePermit: true)
        }
    }

    func attach(_ layer: CALayer) {
        layer.contentsGravity = .resizeAspect
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
        layer.isOpaque = true
        layer.drawsAsynchronously = false
        layer.shouldRasterize = false

        layerLock.lock()
        caLayers.removeAll { $0.value == nil }
        if !caLayers.contains(where: { $0.value === layer }) {
            caLayers.append(WeakLayerBox(layer))
        }
        let img = latestCGImage
        layerLock.unlock()

        if let img {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = img
            CATransaction.commit()
        }
    }

    func presentFromBackground(bufferPtr: UnsafeRawPointer, bytesPerRow: Int, cgImageFallback: CGImage?) {
        if isMetalReady, stagingTextures.count == 2 {
            // Non-blocking backpressure: if 2 GPU frames are already in flight, drop this upload instead of stalling!
            guard inflightSem.wait(timeout: .now()) == .success else { return }
            let slot = nextUploadSlot
            nextUploadSlot = 1 - nextUploadSlot
            let tex = stagingTextures[slot]
            let region = MTLRegionMake2D(0, 0, Int(NCT_SIM_W), Int(NCT_SIM_H))
            tex.replace(region: region, mipmapLevel: 0, withBytes: bufferPtr, bytesPerRow: bytesPerRow)

            gpuLock.lock()
            lastUploadedSlot = slot
            hasUploadedTexture = true
            gpuLock.unlock()

            metalQueue.async { [weak self] in
                guard let self else { return }
                self.layerLock.lock()
                self.metalLayers.removeAll { $0.value == nil }
                let target = self.metalLayers.last?.value
                self.layerLock.unlock()

                if let target {
                    self.blitTexture(tex, to: target, ownsSemaphorePermit: true)
                } else {
                    self.inflightSem.signal()
                }
            }
        }

        if let cgImageFallback {
            layerLock.lock()
            latestCGImage = cgImageFallback
            caLayers.removeAll { $0.value == nil }
            let fallbackTargets = caLayers.compactMap { $0.value }
            layerLock.unlock()

            if !fallbackTargets.isEmpty {
                DispatchQueue.main.async {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    for layer in fallbackTargets {
                        layer.contents = cgImageFallback
                    }
                    CATransaction.commit()
                }
            }
        }
    }

    private func blitTexture(_ tex: MTLTexture, to layer: CAMetalLayer, ownsSemaphorePermit: Bool) {
        guard let queue = commandQueue,
              layer.superlayer != nil,
              layer.bounds.width >= 2,
              layer.bounds.height >= 2,
              let drawable = layer.nextDrawable(),
              let cmd = queue.makeCommandBuffer(),
              let blit = cmd.makeBlitCommandEncoder() else {
            if ownsSemaphorePermit {
                inflightSem.signal()
            }
            return
        }
        let w = min(tex.width, drawable.texture.width)
        let h = min(tex.height, drawable.texture.height)
        blit.copy(
            from: tex,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: drawable.texture,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.endEncoding()
        if ownsSemaphorePermit {
            cmd.addCompletedHandler { [weak self] _ in
                self?.inflightSem.signal()
            }
        }
        cmd.present(drawable)
        cmd.commit()
    }

    func exportBGRAImage() -> UIImage? {
        let w = Int(NCT_SIM_W)
        let h = Int(NCT_SIM_H)
        let rowBytes = w * 4
        let total = rowBytes * h

        if isMetalReady, stagingTextures.count == 2 {
            gpuLock.lock()
            let ready = hasUploadedTexture
            let slot = lastUploadedSlot
            var data = Data(count: total)
            if ready && slot < stagingTextures.count {
                let tex = stagingTextures[slot]
                data.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        tex.getBytes(base, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                    }
                }
            }
            gpuLock.unlock()

            if ready {
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
                if let provider = CGDataProvider(data: data as CFData),
                   let cgImg = CGImage(
                       width: w,
                       height: h,
                       bitsPerComponent: 8,
                       bitsPerPixel: 32,
                       bytesPerRow: rowBytes,
                       space: colorSpace,
                       bitmapInfo: bitmapInfo,
                       provider: provider,
                       decode: nil,
                       shouldInterpolate: true,
                       intent: .defaultIntent
                   ) {
                    return UIImage(cgImage: cgImg)
                }
            }
        }

        layerLock.lock()
        let fallback = latestCGImage
        layerLock.unlock()
        return fallback.map { UIImage(cgImage: $0) }
    }

    func clear() {
        gpuLock.lock()
        hasUploadedTexture = false
        gpuLock.unlock()

        layerLock.lock()
        latestCGImage = nil
        caLayers.removeAll { $0.value == nil }
        let targets = caLayers.compactMap { $0.value }
        layerLock.unlock()

        if !targets.isEmpty {
            DispatchQueue.main.async {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for layer in targets {
                    layer.contents = nil
                }
                CATransaction.commit()
            }
        }
    }
}

private struct SimInputSnapshot {
    var input = NCTSimInput()
    var demoRideEnabled: Bool = false
    var forceFull: Bool = false
    var isRunning: Bool = false
    var ownParts: UInt32 = 0
}

/// Non-isolated owner for the native C `NCTSimContext` so `deinit` is strictly Swift-concurrency safe.
private final class SimRuntimeHolder {
    let queue = DispatchQueue(label: "com.ninecockpit.nctsimulator", qos: .default)
    var ctx: OpaquePointer? = nil
    var bridge: SimCallbackBridge? = nil
    let frameByteCount = Int(NCT_SIM_W * NCT_SIM_H * 4)
    let frameBuffer: UnsafeMutableRawPointer
    var useMetal: Bool = false

    let stateLock = NSLock()
    var snapshot = SimInputSnapshot()
    var loopGeneration: UInt64 = 0
    var loopActive: Bool = false
    var isRendering: Bool = false
    var bgTimer: DispatchSourceTimer? = nil
    var demoPhase: Double = 0
    var lastDemoTick: CFTimeInterval = CACurrentMediaTime()

    // Background HUD / page-sync tracking so main thread is woken only at ~2 Hz or on discrete page/focus change
    var bgHasEmittedFrame: Bool = false
    var bgLastHudSyncTick: CFTimeInterval = 0
    var bgFramesSinceHudSync: Int = 0
    var bgSmoothedFps: Double = 0
    var bgLastPageId: UInt8 = 255
    var bgLastInFocus: Bool = false
    var bgLastActiveTab: Int = -1

    init() {
        let ptr = UnsafeMutableRawPointer.allocate(byteCount: Int(NCT_SIM_W * NCT_SIM_H * 4), alignment: 64)
        memset(ptr, 0, Int(NCT_SIM_W * NCT_SIM_H * 4))
        self.frameBuffer = ptr
    }

    deinit {
        bgTimer?.cancel()
        bgTimer = nil
        let old = ctx
        ctx = nil
        bridge = nil
        let buf = frameBuffer
        queue.async {
            if let old {
                nct_sim_destroy(old)
            }
            buf.deallocate()
        }
    }
}

/// Isolated high-frequency vehicle/light/scene controls so dragging sliders never re-renders the pinned stage or handlebar.
@MainActor
final class CockpitControls: ObservableObject {
    @Published var activePreset: SimRidePreset? = nil
    @Published var speedKmh: Double = 28
    @Published var powerW: Double = 1850
    @Published var batteryPct: Double = 85
    @Published var gear: SimGearPreset = .sport
    @Published var charging: Bool = false
    @Published var batteryFull: Bool = false
    @Published var nitroOn: Bool = false
    @Published var nitroLevel: Double = 0.72
    @Published var fullPowerLevel: Int = 0
    @Published var mphUnit: Bool = false
    @Published var warnKmh: Double = 55

    @Published var turnLeft: Bool = false
    @Published var turnRight: Bool = false
    @Published var hazardLights: Bool = false
    @Published var lowBeam: Bool = true
    @Published var highBeam: Bool = false
    @Published var brakeOn: Bool = false
    @Published var cruiseOn: Bool = false
    @Published var sideStand: Bool = false
    @Published var absFault: Bool = false
    @Published var tcsOff: Bool = false
    @Published var btConnected: Bool = true

    @Published var weather: SimWeatherPreset = .clear
    @Published var isNight: Bool = true
    @Published var tempC: Double = 24
    @Published var mediaPlaying: Bool = true
    @Published var mediaCard: Bool = false
    @Published var mediaTitle: String = "极光夜行 · Aurora Drive"
    @Published var mediaArtist: String = "NineCockpit Studio"
    @Published var mediaLyric: String = "穿越霓虹与星海，极速向前"
    @Published var navOn: Bool = true
    @Published var navTurn: SimNavTurnPreset = .right
    @Published var navStepM: Double = 350
    @Published var navRoad: String = "深南大道辅路"
    @Published var incomingCall: Bool = false
    @Published var alertActive: Bool = false
    @Published var alertText: String = "电池温度偏高，请降低输出"
    @Published var minimalMode: Bool = false

    func resetDefaults() {
        activePreset = nil
        speedKmh = 28
        powerW = 1850
        batteryPct = 85
        gear = .sport
        charging = false
        batteryFull = false
        nitroOn = false
        nitroLevel = 0.72
        fullPowerLevel = 0
        mphUnit = false
        warnKmh = 55
        turnLeft = false
        turnRight = false
        hazardLights = false
        lowBeam = true
        highBeam = false
        brakeOn = false
        cruiseOn = false
        sideStand = false
        absFault = false
        tcsOff = false
        btConnected = true
        weather = .clear
        isNight = true
        tempC = 24
        mediaPlaying = true
        mediaCard = false
        navOn = true
        navTurn = .right
        navStepM = 350
        incomingCall = false
        alertActive = false
        minimalMode = false
    }
}

@MainActor
final class NCTSimulatorViewModel: ObservableObject {
    // Direct CALayer presenter, isolated leaf HUD stats, and isolated controls
    let framePresenter = CockpitFramePresenter()
    let hudStats = CockpitHUDStats()
    let controls = CockpitControls()
    @Published var hasFrame: Bool = false
    @Published var isLoaded: Bool = false
    @Published var isLoading: Bool = false
    @Published var isRunning: Bool = true
    @Published var demoRideEnabled: Bool = false {
        didSet { syncInputToRuntime() }
    }
    @Published var keepScreenAwake: Bool = (UserDefaults.standard.object(forKey: "nc_sim_keep_awake") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(keepScreenAwake, forKey: "nc_sim_keep_awake")
            updateIdleTimer()
        }
    }
    @Published var loadedFileName: String = ""
    @Published var themeDisplayName: String = ""
    @Published var themeShortName: String = ""
    @Published var themeAuthor: String = ""
    @Published var themeVersion: String = ""
    @Published var themeAPIVersion: UInt32 = 0
    @Published var themeOwnParts: UInt32 = 0
    @Published var themeAllocBytes: UInt32 = 0
    @Published var themeFastAllocBytes: UInt32 = 0
    @Published var hleHookCount: UInt32 = 0
    @Published var qualityMode: SimQualityMode = .auto
    @Published var engineMode: SimEngineMode = SimEngineMode(rawValue: UserDefaults.standard.integer(forKey: "nc_sim_engine_mode")) ?? .auto
    @Published var isUsingJIT: Bool = false
    @Published var jitCSDebugged: Bool = false
    @Published var jitAvailable: Bool = false
    @Published var loadError: String? = nil
    @Published var packageReport: NCTPackageReport? = nil
    @Published var savedThemes: [SavedThemeEntry] = []

    private var userPickedQuality: Bool = false
    private var currentThemeData: Data? = nil
    private var currentThemeFileName: String? = nil

    // Page state (updated only on actual page/focus change)
    @Published var activeTabIndex: Int = 0
    @Published var currentPageId: UInt8 = 0
    @Published var inFocus: Bool = false
    @Published var tabs: [SimTabDescriptor] = []
    @Published var settings: [SimSettingDescriptor] = []
    @Published var settingValues: [Int: Int32] = [:]

    // Floating toast & theme logs
    @Published var toastText: String? = nil
    @Published var logs: [String] = []

    // Cached calendar minute for buildCInput()
    private var cachedCalMinuteEpoch: Int64 = -1
    private var cachedYear: Int16 = 2026
    private var cachedMonth: UInt8 = 12
    private var cachedDay: UInt8 = 29
    private var cachedClockMin: Int16 = 660

    // Internal native simulator state (accessed strictly on runtime.queue)
    private let runtime = SimRuntimeHolder()
    private var isLoopActive: Bool = false
    private var hasAttemptedRestore: Bool = false
    private var pendingPersistData: Data? = nil
    private var pendingPersistFileName: String? = nil

    private let cachedThemeURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("NCTSimulator/Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last-theme.nct")
    }()

    private let crashGuardURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("NCTSimulator/Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("loading.guard")
    }()

    private let storageRootURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("NCTSimulator/Storage", isDirectory: true)
    }()

    private let libraryDirURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("NCTSimulator/Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var libraryIndexURL: URL {
        libraryDirURL.appendingPathComponent("index.json")
    }

    init() {
        runtime.useMetal = framePresenter.isMetalReady
        // Do not auto-load a cached theme during cold app launch; wait until user opens the Simulator tab
        // so a faulty or unsupported .nct can never block opening the app.
        loadLibraryIndex()
        refreshJITStatus()
    }

    func refreshJITStatus() {
        var st = NCTSimJITStatus()
        nct_sim_probe_jit_status(&st)
        jitCSDebugged = st.cs_debugged
        jitAvailable = st.jit_available
    }

    func handleAppDidBecomeActive() {
        refreshJITStatus()
        if engineMode == .auto && jitAvailable && !isUsingJIT && isLoaded {
            showToast("⚡ 已检测到 JIT，自动切换至原画 JIT")
            hotReloadCurrentTheme()
        }
    }

    func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && isLoaded && isRunning
    }

    func setEngineMode(_ mode: SimEngineMode) {
        engineMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "nc_sim_engine_mode")
        hotReloadCurrentTheme()
    }

    func hotReloadCurrentTheme() {
        refreshJITStatus()
        if let data = currentThemeData, let name = currentThemeFileName {
            loadThemeData(data, fileName: name, persist: false)
        }
    }

    func exitDemoModeForManualControl() {
        if demoRideEnabled {
            demoRideEnabled = false
            showToast("已切换为手动控制")
        }
    }

    func resetControlsToDefault() {
        exitDemoModeForManualControl()
        controls.resetDefaults()
        requestImmediateRender()
        showToast("已重置车况参数")
    }

    func clearLogs() {
        logs.removeAll()
    }

    func resetSettingsToDefault() {
        for s in settings {
            updateSetting(index: s.index, value: s.defVal)
        }
        showToast("已恢复主题默认设置")
    }

    func applyRidePreset(_ preset: SimRidePreset) {
        exitDemoModeForManualControl()
        controls.activePreset = preset
        switch preset {
        case .cruise:
            controls.gear = .drive
            controls.charging = false
            controls.batteryFull = false
            controls.nitroOn = false
            controls.brakeOn = false
            controls.cruiseOn = true
            controls.lowBeam = true
            controls.highBeam = false
            controls.speedKmh = 36
            controls.powerW = 1450
        case .nitro:
            controls.gear = .sport
            controls.charging = false
            controls.batteryFull = false
            controls.nitroOn = true
            controls.nitroLevel = 0.92
            controls.brakeOn = false
            controls.cruiseOn = false
            controls.lowBeam = true
            controls.highBeam = true
            controls.speedKmh = 88
            controls.powerW = 3950
            controls.fullPowerLevel = 2
        case .regen:
            controls.gear = .sport
            controls.charging = false
            controls.batteryFull = false
            controls.nitroOn = false
            controls.brakeOn = true
            controls.cruiseOn = false
            controls.speedKmh = 44
            controls.powerW = -1150
            controls.fullPowerLevel = 0
        case .charge:
            controls.gear = .park
            controls.charging = true
            controls.batteryFull = false
            controls.nitroOn = false
            controls.brakeOn = false
            controls.cruiseOn = false
            controls.speedKmh = 0
            controls.powerW = -650
            controls.fullPowerLevel = 0
        }
        requestImmediateRender()
        if !isRunning {
            setRunning(true)
        }
        showToast("已切换：\(preset.title)")
    }

#if DEBUG
    func applyDebugDemoThemeArgIfPresent() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--demo-theme"), idx + 1 < args.count {
            let path = args[idx + 1]
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path),
               let data = try? Data(contentsOf: url) {
                loadThemeData(data, fileName: url.lastPathComponent, persist: false)
                return
            }
        }
        if let idx = args.firstIndex(of: "--demo-screen"), idx + 1 < args.count, args[idx + 1] == "simulator" {
            let demo = Self.buildDebugDemoNCT1()
            loadThemeData(demo, fileName: "demo_cockpit_dev.nct", persist: false)
        }
    }

    private static func buildDebugDemoNCT1() -> Data {
        func u16(_ d: inout Data, _ v: UInt16) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 2)) }
        func u32(_ d: inout Data, _ v: UInt32) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 4)) }
        var img = Data()
        var relocs: [UInt32] = []
        u32(&img, 0); relocs.append(0)
        // open: return 1
        let openOff = UInt32(img.count)
        u16(&img, 0x2001); u16(&img, 0x4770)
        // update: exact NEON ncg_dirty_all from SDK libncg.a
        let updOff = UInt32(img.count)
        u16(&img, 0x4608)
        img.append(contentsOf: [
            0xc4, 0xff, 0x70, 0x26, 0x03, 0x46, 0x00, 0xf5, 0xd0, 0x72, 0x63, 0xf9, 0x8f, 0x0a,
            0x60, 0xef, 0xf2, 0x01, 0x43, 0xf9, 0x8d, 0x0a, 0x93, 0x42, 0xf7, 0xd1, 0x63, 0xf9,
            0x8f, 0x07, 0xc4, 0xff, 0x30, 0x16, 0x60, 0xef, 0xb1, 0x01, 0x43, 0xf9, 0x8f, 0x07,
            0xd0, 0xf8, 0xa8, 0x31, 0x63, 0xf0, 0x40, 0x43, 0xc0, 0xf8, 0xa8, 0x31, 0x70, 0x47
        ])
        while img.count % 4 != 0 { u16(&img, 0xBF00) }
        // draw: fill deep cockpit slate gradient by x0 (r=16, g=24 + (x0>>4), b=36 + (x0>>3))
        let drawOff = UInt32(img.count)
        u16(&img, 0xB5F8) // +00: push {r3..r7, lr}
        u16(&img, 0x680A) // +02: ldr r2, [r1, #0] (x0)
        u16(&img, 0x0913) // +04: lsrs r3, r2, #4
        u16(&img, 0x3318) // +06: adds r3, #24 (G)
        u16(&img, 0x08D4) // +08: lsrs r4, r2, #3
        u16(&img, 0x3424) // +0A: adds r4, #36 (B)
        u16(&img, 0x2210) // +0C: movs r2, #16 (R)
        u16(&img, 0x690D) // +0E: ldr r5, [r1, #16]
        u16(&img, 0x694E) // +10: ldr r6, [r1, #20]
        u16(&img, 0x698F) // +12: ldr r7, [r1, #24]
        u16(&img, 0x2000) // +14: movs r0, #0
        u16(&img, 0x4905) // +16: ldr r1, [pc, #20] -> Align4(0x16+4=0x1A)=0x18+20 = 0x2C
        u16(&img, 0x4288) // +18: cmp r0, r1
        u16(&img, 0xDA05) // +1A: bge +28 (PC=0x1E + 10 = 0x28)
        u16(&img, 0x542A) // +1C: strb r2, [r5, r0]
        u16(&img, 0x5433) // +1E: strb r3, [r6, r0]
        u16(&img, 0x543C) // +20: strb r4, [r7, r0]
        u16(&img, 0x3001) // +22: adds r0, #1
        u16(&img, 0xE7F8) // +24: b +18 (PC=0x28 - 16 = 0x18)
        u16(&img, 0xBF00) // +26: nop
        u16(&img, 0xBDF8) // +28: pop {r3..r7, pc}
        u16(&img, 0xBF00) // +2A: nop
        u32(&img, 3840)   // +2C: literal
        let nameOff = UInt32(img.count); img.append(contentsOf: "demo_a7\0".utf8)
        let dispOff = UInt32(img.count); img.append(contentsOf: "ARMv7 离线示例\0".utf8)
        while img.count % 4 != 0 { img.append(0) }
        let themeOff = UInt32(img.count)
        var leTheme = themeOff.littleEndian
        withUnsafeBytes(of: &leTheme) { img.replaceSubrange(0..<4, with: $0) }
        u32(&img, 12); u32(&img, 12)
        u32(&img, nameOff); relocs.append(themeOff + 8)
        u32(&img, dispOff); relocs.append(themeOff + 12)
        u32(&img, openOff | 1); relocs.append(themeOff + 16)
        u32(&img, updOff | 1); relocs.append(themeOff + 20)
        u32(&img, drawOff | 1); relocs.append(themeOff + 24)
        for _ in 0..<11 { u32(&img, 0) }
        while img.count % 64 != 0 { img.append(0) }
        var body = img
        for r in relocs { u32(&body, r) }
        var hdr = Data("NCT1".utf8)
        u32(&hdr, 12)
        var nf = Data(count: 32); let nb = Data("ARMv7 离线示例".utf8); nf.replaceSubrange(0..<nb.count, with: nb)
        hdr.append(nf)
        u32(&hdr, UInt32(img.count)); u32(&hdr, 64); u32(&hdr, 0); u32(&hdr, UInt32(relocs.count))
        u32(&hdr, NCTInspector.crc32(body)); u32(&hdr, 0)
        return hdr + body
    }
#endif

    func restoreLastThemeIfPresent() {
        guard !hasAttemptedRestore, !isLoaded, !isLoading else { return }
        hasAttemptedRestore = true
        let fm = FileManager.default
        if fm.fileExists(atPath: crashGuardURL.path) {
            try? fm.removeItem(at: crashGuardURL)
            try? fm.removeItem(at: cachedThemeURL)
            loadError = "检测到上次主题加载异常中断，已自动清理缓存主题，请重新选择 .nct 文件。"
            return
        }
        let nameKey = "nc_sim_last_filename"
        guard fm.fileExists(atPath: cachedThemeURL.path),
              let data = try? Data(contentsOf: cachedThemeURL),
              !data.isEmpty else {
            return
        }
        let savedName = UserDefaults.standard.string(forKey: nameKey) ?? "已保存主题.nct"
        loadThemeData(data, fileName: savedName, persist: false)
    }

    func loadSavedTheme(_ entry: SavedThemeEntry) {
        let safeName = sanitizedLibraryFileName(entry.fileName)
        let url = libraryDirURL.appendingPathComponent(safeName)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            loadError = "未找到缓存主题文件：\(entry.fileName)"
            deleteSavedTheme(entry)
            return
        }
        loadThemeData(data, fileName: entry.fileName, persist: true)
    }

    func deleteSavedTheme(_ entry: SavedThemeEntry) {
        let safeName = sanitizedLibraryFileName(entry.fileName)
        let url = libraryDirURL.appendingPathComponent(safeName)
        try? FileManager.default.removeItem(at: url)
        savedThemes.removeAll { $0.id == entry.id }
        saveLibraryIndex()
    }

    private func sanitizedLibraryFileName(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
        let cleaned = base.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return cleaned.isEmpty ? "theme.nct" : cleaned
    }

    private func loadLibraryIndex() {
        guard let data = try? Data(contentsOf: libraryIndexURL),
              let decoded = try? JSONDecoder().decode([SavedThemeEntry].self, from: data) else {
            savedThemes = []
            return
        }
        let fm = FileManager.default
        let filtered = decoded
            .filter { fm.fileExists(atPath: libraryDirURL.appendingPathComponent(sanitizedLibraryFileName($0.fileName)).path) }
            .sorted { $0.savedAt > $1.savedAt }
        savedThemes = filtered
    }

    private func saveLibraryIndex() {
        if let data = try? JSONEncoder().encode(savedThemes) {
            try? data.write(to: libraryIndexURL, options: .atomic)
        }
    }

    private func saveToLibraryAfterFirstFrame(data: Data, fileName: String) {
        let safeName = sanitizedLibraryFileName(fileName)
        let fileURL = libraryDirURL.appendingPathComponent(safeName)
        try? data.write(to: fileURL, options: .atomic)

        let entry = SavedThemeEntry(
            id: safeName.lowercased(),
            fileName: fileName,
            displayName: themeDisplayName.isEmpty ? fileName : themeDisplayName,
            apiVersion: themeAPIVersion,
            author: themeAuthor,
            version: themeVersion,
            fileBytes: data.count,
            savedAt: Date()
        )
        var list = savedThemes.filter { $0.id != entry.id }
        list.insert(entry, at: 0)
        if list.count > 30 {
            let overflow = list.dropFirst(30)
            for old in overflow {
                let oldURL = libraryDirURL.appendingPathComponent(sanitizedLibraryFileName(old.fileName))
                try? FileManager.default.removeItem(at: oldURL)
            }
            list = Array(list.prefix(30))
        }
        savedThemes = list
        saveLibraryIndex()
    }

    func loadTheme(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            loadThemeData(data, fileName: url.lastPathComponent, persist: true)
        } catch {
            loadError = "读取文件失败：\(error.localizedDescription)"
        }
    }

    func loadThemeData(_ data: Data, fileName: String, persist: Bool) {
        hasAttemptedRestore = true
        stopLoop()
        isLoading = true
        loadError = nil
        loadedFileName = fileName
        currentThemeData = data
        currentThemeFileName = fileName
        logs.removeAll()
        pendingPersistData = persist ? data : nil
        pendingPersistFileName = persist ? fileName : nil

        // Always run pure-Swift structural inspection (works for both NCT1 and NCT4)
        do {
            let report = try NCTInspector.inspect(data)
            packageReport = report
            if report.isRelease {
                unloadContext()
                isLoading = false
                isLoaded = false
                pendingPersistData = nil
                pendingPersistFileName = nil
                loadError = "该文件是已加密的正式包 (NCT4)，已生成结构体检报告。如需在模拟器里实时渲染运行，请载入对应的 SDK 开发原包 (NCT1 .nct)。"
                return
            }
        } catch {
            packageReport = nil
            unloadContext()
            isLoading = false
            isLoaded = false
            pendingPersistData = nil
            pendingPersistFileName = nil
            loadError = error.localizedDescription
            return
        }

        // Write crash-guard sentinel BEFORE invoking native engine; cleared only after first frame renders.
        try? Data("loading".utf8).write(to: crashGuardURL, options: .atomic)

        let themeStorage = storageRootURL.appendingPathComponent(
            fileName.replacingOccurrences(of: "/", with: "_"),
            isDirectory: true
        )
        let bridge = SimCallbackBridge(storageDir: themeStorage)
        bridge.onLog = { [weak self] line in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.logs.append(line)
                if self.logs.count > 80 { self.logs.removeFirst(self.logs.count - 80) }
            }
        }
        bridge.onToast = { [weak self] _, title, detail in
            let msg = detail.isEmpty ? title : "\(title) · \(detail)"
            Task { @MainActor [weak self] in
                self?.showToast(msg)
            }
        }
        bridge.onAction = { [weak self] what, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch what {
                case 3: self.controls.mediaPlaying.toggle(); self.showToast(self.controls.mediaPlaying ? "继续播放" : "已暂停")
                case 4: self.showToast("切到下一首")
                case 5: self.showToast("切到上一首")
                case 7: self.controls.incomingCall = false; self.showToast("已接听来电")
                case 8: self.controls.incomingCall = false; self.showToast("已挂断来电")
                default: break
                }
            }
        }

        // Use 3 workers on 6-core iPhones (2 P-cores + 1 E-core) while leaving 3 cores + higher UIKit priority.
        let workers = Int32(min(3, max(2, ProcessInfo.processInfo.activeProcessorCount - 2)))
        let initialQuality = Int32(qualityMode.rawValue)
        let requestedEngine = Int32(engineMode.rawValue)
        let autoPickedQuality = !userPickedQuality

        let holder = runtime
        holder.queue.async { [weak self] in
            if let old = holder.ctx {
                nct_sim_destroy(old)
                holder.ctx = nil
            }

            var errBuf = [CChar](repeating: 0, count: 256)
            var cbs = NCTSimCallbacks(
                user_data: Unmanaged.passUnretained(bridge).toOpaque(),
                render_line: cRenderLineBridge,
                measure_text: cMeasureTextBridge,
                on_log: cOnLogBridge,
                on_toast: cOnToastBridge,
                on_action: cOnActionBridge,
                on_load_file: cLoadFileBridge,
                on_save_file: cSaveFileBridge
            )

            let created: OpaquePointer? = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
                return nct_sim_create_ex(base, data.count, workers, requestedEngine, &cbs, &errBuf, errBuf.count)
            }

            guard let ctx = created else {
                let errMsg = String(cString: errBuf)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    try? FileManager.default.removeItem(at: self.crashGuardURL)
                    self.pendingPersistData = nil
                    self.pendingPersistFileName = nil
                    self.isLoading = false
                    self.isLoaded = false
                    self.isUsingJIT = false
                    self.hudStats.usingJIT = false
                    self.loadError = errMsg.isEmpty ? "加载主题失败。" : errMsg
                }
                return
            }

            var info = NCTSimThemeInfo()
            nct_sim_get_info(ctx, &info)
            let usingJIT = info.using_jit
            let effQuality = (usingJIT && autoPickedQuality) ? Int32(SimQualityMode.native.rawValue) : initialQuality
            nct_sim_set_quality_mode(ctx, effQuality)

            let extractedTabs = Self.extractTabs(from: info)
            let extractedSettings = Self.extractSettings(from: info)
            var initialValues: [Int: Int32] = [:]
            for s in extractedSettings {
                initialValues[s.index] = nct_sim_get_setting(ctx, Int32(s.index))
            }

            holder.ctx = ctx
            holder.bridge = bridge

            let displayName = Self.cString(info.display_name)
            let shortName = Self.cString(info.name)
            let author = Self.cString(info.author)
            let version = Self.cString(info.version)
            let apiVer = info.api_version
            let ownParts = info.own_parts
            let allocB = info.alloc_bytes
            let fastAllocB = info.fast_alloc_bytes
            let hleHooks = info.hle_hook_count

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.themeDisplayName = displayName.isEmpty ? fileName : displayName
                self.themeShortName = shortName
                self.themeAuthor = author
                self.themeVersion = version
                self.themeAPIVersion = apiVer
                self.themeOwnParts = ownParts
                self.themeAllocBytes = allocB
                self.themeFastAllocBytes = fastAllocB
                self.hleHookCount = hleHooks
                self.isUsingJIT = usingJIT
                self.hudStats.usingJIT = usingJIT
                if usingJIT && autoPickedQuality {
                    self.qualityMode = .native
                }
                self.tabs = extractedTabs
                self.settings = extractedSettings
                self.settingValues = initialValues
                self.activeTabIndex = 0
                self.currentPageId = info.home_tab_id
                self.isLoading = false
                self.isLoaded = true
                self.hasFrame = false
                self.loadError = nil
                self.runtime.stateLock.lock()
                self.runtime.bgHasEmittedFrame = false
                self.runtime.bgLastHudSyncTick = 0
                self.runtime.bgFramesSinceHudSync = 0
                self.runtime.bgSmoothedFps = 0
                self.runtime.bgLastPageId = info.home_tab_id
                self.runtime.bgLastInFocus = false
                self.runtime.bgLastActiveTab = 0
                self.runtime.stateLock.unlock()
                self.syncInputToRuntime(forceFull: true)
                self.renderSingleFrame(forceFull: true)
                if self.isRunning {
                    self.startLoop()
                }
                self.updateIdleTimer()
            }
        }
    }

    func unloadContext() {
        stopLoop()
        framePresenter.clear()
        hasFrame = false
        let holder = runtime
        holder.queue.async {
            if let old = holder.ctx {
                nct_sim_destroy(old)
                holder.ctx = nil
            }
            holder.bridge = nil
        }
        isLoaded = false
        tabs = []
        settings = []
        settingValues = [:]
        updateIdleTimer()
    }

    func setRunning(_ running: Bool) {
        isRunning = running
        syncInputToRuntime()
        if running && isLoaded {
            startLoop()
        } else {
            stopLoop()
        }
        updateIdleTimer()
    }

    func setQualityMode(_ mode: SimQualityMode) {
        userPickedQuality = true
        qualityMode = mode
        syncInputToRuntime(forceFull: true)
        let rawMode = Int32(mode.rawValue)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_set_quality_mode(ctx, rawMode)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func updateSetting(index: Int, value: Int32) {
        settingValues[index] = value
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_set_setting(ctx, Int32(index), value)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func selectTab(index: Int) {
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_select_tab_index(ctx, Int32(index))
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func sendRollerScroll(_ delta: Int8) {
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_send_key(ctx, 0 /* ROLLER */, 3 /* SCROLL */, delta)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func sendRollerClick() {
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_send_key(ctx, 0 /* ROLLER */, 0 /* CLICK */, 0)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func sendRollerLongPress() {
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_send_key(ctx, 0 /* ROLLER */, 1 /* LONG */, 0)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func sendBackClick() {
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_send_key(ctx, 1 /* BACK */, 0 /* CLICK */, 0)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func sendBackLongPress() {
        syncInputToRuntime(forceFull: true)
        let holder = runtime
        holder.queue.async {
            guard let ctx = holder.ctx else { return }
            nct_sim_send_key(ctx, 1 /* BACK */, 1 /* LONG */, 0)
        }
        if !isRunning {
            renderSingleFrame(forceFull: true)
        }
    }

    func requestImmediateRender() {
        syncInputToRuntime()
        if !isRunning && isLoaded {
            renderSingleFrame(forceFull: false)
        }
    }

    func syncInputToRuntime(forceFull: Bool = false) {
        let inp = buildCInput()
        let demo = demoRideEnabled
        let running = isRunning
        let own = themeOwnParts
        let holder = runtime
        holder.stateLock.lock()
        holder.snapshot.input = inp
        holder.snapshot.demoRideEnabled = demo
        if forceFull {
            holder.snapshot.forceFull = true
        }
        holder.snapshot.isRunning = running
        holder.snapshot.ownParts = own
        holder.stateLock.unlock()
    }

    func exportScreenshotURL() -> URL? {
        guard let image = framePresenter.exportBGRAImage(),
              let png = image.pngData() else {
            return nil
        }
        let safeName = (themeShortName.isEmpty ? "theme" : themeShortName)
            .replacingOccurrences(of: "/", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName)_854x480.png")
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    func setViewportActive(_ active: Bool) {
        if active {
            if isLoaded && isRunning {
                startLoop()
            }
        } else {
            stopLoop()
        }
        updateIdleTimer()
    }

    // MARK: - Background DispatchSourceTimer Pipelined Loop (ProMotion-safe, zero MainThread contention)

    func startLoop() {
        guard isLoaded, !isLoopActive else { return }
        isLoopActive = true
        syncInputToRuntime()
        let holder = runtime
        holder.stateLock.lock()
        holder.bgTimer?.cancel()
        holder.bgTimer = nil
        holder.loopActive = true
        holder.loopGeneration &+= 1
        let gen = holder.loopGeneration
        holder.isRendering = false
        holder.lastDemoTick = CACurrentMediaTime()

        let timer = DispatchSource.makeTimerSource(queue: holder.queue)
        timer.schedule(deadline: .now(), repeating: .microseconds(16667), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.runPipelinedFrame(generation: gen)
        }
        holder.bgTimer = timer
        holder.stateLock.unlock()
        timer.resume()
    }

    func stopLoop() {
        isLoopActive = false
        let holder = runtime
        holder.stateLock.lock()
        holder.loopActive = false
        holder.loopGeneration &+= 1
        holder.bgTimer?.cancel()
        holder.bgTimer = nil
        holder.isRendering = false
        holder.stateLock.unlock()
    }

    private nonisolated func runPipelinedFrame(generation: UInt64) {
        let holder = runtime
        holder.stateLock.lock()
        guard holder.loopActive, holder.loopGeneration == generation, holder.snapshot.isRunning, !holder.isRendering else {
            holder.stateLock.unlock()
            return
        }
        holder.isRendering = true
        var snap = holder.snapshot
        holder.snapshot.forceFull = false
        let now = CACurrentMediaTime()
        let dt = Float(min(0.1, max(0.016, now - holder.lastDemoTick)))
        holder.lastDemoTick = now
        if snap.demoRideEnabled {
            holder.demoPhase += Double(dt)
            let phase = holder.demoPhase
            let wave = 0.5 - 0.5 * cos(phase * 0.65)
            let spd = Float(round(12 + wave * 64))
            let accelWave = sin(phase * 0.65)
            let pwr = Float(accelWave >= -0.15 ? round(400 + max(0, accelWave) * 3400) : round(accelWave * 950))
            snap.input.speed_kmh = spd
            snap.input.power_w = pwr
            snap.input.parked = false
            snap.input.ride_state = 2
            if snap.input.gear_mark == CChar(UnicodeScalar("P").value) || snap.input.gear_mark == CChar(UnicodeScalar("H").value) {
                snap.input.gear_slot = 8
                snap.input.gear_mark = 0
                snap.input.gear_kind = 6
                Self.writeCString("SPORT", into: &snap.input.gear_name)
                snap.input.lights &= ~(UInt32(1) << 6)
                snap.input.lights |= (UInt32(1) << 5)
            }
            snap.input.nitro_on = (spd > 66)
            snap.input.full_level = pwr > 3200 ? 2 : (pwr > 2600 ? 1 : 0)
            snap.input.nav_step_m = Int32(max(20, 480 - (phase * 32).truncatingRemainder(dividingBy: 460)))
        }
        holder.stateLock.unlock()

        guard let ctx = holder.ctx else {
            holder.stateLock.lock()
            holder.isRendering = false
            holder.stateLock.unlock()
            return
        }

        let frameStart = CACurrentMediaTime()
        var stats = NCTSimFrameStats()
        var cInput = snap.input
        let useMetal = holder.useMetal
        let rendered = Self.renderSlot(
            ctx: ctx,
            holder: holder,
            input: &cInput,
            dt: dt,
            forceFull: snap.forceFull,
            ownParts: snap.ownParts,
            needCGImageFallback: !useMetal,
            stats: &stats
        )

        if let rendered {
            let totalElapsed = CACurrentMediaTime() - frameStart
            // Upload & blit Metal off the Main Thread completely (skip static frames with 0 dirty strips)
            if stats.dirty_strips > 0 || !holder.bgHasEmittedFrame || snap.forceFull {
                framePresenter.presentFromBackground(
                    bufferPtr: rendered.bufferPtr,
                    bytesPerRow: Int(NCT_SIM_W) * 4,
                    cgImageFallback: rendered.cgImageFallback
                )
            }

            // Throttle Main Thread HUD/page updates to ~2 Hz (or discrete page/focus change)
            let doneTick = CACurrentMediaTime()
            holder.bgFramesSinceHudSync += 1
            if holder.bgLastHudSyncTick == 0 {
                holder.bgLastHudSyncTick = doneTick
            }
            let elapsedSinceHud = doneTick - holder.bgLastHudSyncTick
            let isFirstFrame = !holder.bgHasEmittedFrame
            let hudDue = elapsedSinceHud >= 0.5 || stats.frame_index == 0
            let pageChanged = (holder.bgLastPageId != stats.current_page) ||
                              (holder.bgLastInFocus != stats.in_focus) ||
                              (holder.bgLastActiveTab != Int(stats.active_tab_index))

            var fpsVal: Double? = nil
            if hudDue {
                let instFps = elapsedSinceHud > 0.05
                    ? min(60.0, Double(holder.bgFramesSinceHudSync) / elapsedSinceHud)
                    : min(60.0, 1.0 / max(totalElapsed, 1.0 / 60.0))
                holder.bgSmoothedFps = holder.bgSmoothedFps == 0 ? instFps : (holder.bgSmoothedFps * 0.6 + instFps * 0.4)
                holder.bgFramesSinceHudSync = 0
                holder.bgLastHudSyncTick = doneTick
                fpsVal = holder.bgSmoothedFps
            }
            if isFirstFrame || pageChanged || hudDue {
                holder.bgHasEmittedFrame = true
                holder.bgLastPageId = stats.current_page
                holder.bgLastInFocus = stats.in_focus
                holder.bgLastActiveTab = Int(stats.active_tab_index)

                let capturedStats = stats
                let capturedFps = fpsVal
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if isFirstFrame {
                        self.markFirstFrameReady()
                    }
                    if let capturedFps {
                        self.hudStats.fps = capturedFps
                        self.hudStats.frameMs = Double(capturedStats.total_us) / 1000.0
                        self.hudStats.updateMs = Double(capturedStats.update_us) / 1000.0
                        self.hudStats.drawMs = Double(capturedStats.draw_us) / 1000.0
                        self.hudStats.dirtyStrips = capturedStats.dirty_strips
                        self.hudStats.liveSpeedKmh = Int(capturedStats.live_speed_kmh.rounded())
                    }
                    if pageChanged {
                        if self.currentPageId != capturedStats.current_page { self.currentPageId = capturedStats.current_page }
                        if self.inFocus != capturedStats.in_focus { self.inFocus = capturedStats.in_focus }
                        if self.activeTabIndex != Int(capturedStats.active_tab_index) { self.activeTabIndex = Int(capturedStats.active_tab_index) }
                    }
                }
            }
        } else if stats.had_error {
            let errText = Self.cString(stats.error_message)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                try? FileManager.default.removeItem(at: self.crashGuardURL)
                if !errText.isEmpty {
                    self.loadError = errText
                }
                self.stopLoop()
            }
        }

        holder.stateLock.lock()
        holder.isRendering = false
        holder.stateLock.unlock()
    }

    private func markFirstFrameReady() {
        if !hasFrame {
            hasFrame = true
            try? FileManager.default.removeItem(at: crashGuardURL)
            if let pendingData = pendingPersistData, let pendingName = pendingPersistFileName {
                try? pendingData.write(to: cachedThemeURL, options: .atomic)
                UserDefaults.standard.set(pendingName, forKey: "nc_sim_last_filename")
                saveToLibraryAfterFirstFrame(data: pendingData, fileName: pendingName)
                pendingPersistData = nil
                pendingPersistFileName = nil
            }
        }
    }

    func renderSingleFrame(dt: Float = 0.033, forceFull: Bool = false) {
        syncInputToRuntime(forceFull: forceFull)
        let holder = runtime
        holder.stateLock.lock()
        let snap = holder.snapshot
        holder.stateLock.unlock()

        let useMetal = holder.useMetal
        holder.queue.async { [weak self] in
            guard let ctx = holder.ctx else { return }
            let start = CACurrentMediaTime()
            var stats = NCTSimFrameStats()
            var cInput = snap.input
            let rendered = Self.renderSlot(
                ctx: ctx,
                holder: holder,
                input: &cInput,
                dt: dt,
                forceFull: forceFull,
                ownParts: snap.ownParts,
                needCGImageFallback: !useMetal,
                stats: &stats
            )
            let errText = stats.had_error ? Self.cString(stats.error_message) : nil
            let elapsed = CACurrentMediaTime() - start

            if let rendered {
                self?.framePresenter.presentFromBackground(
                    bufferPtr: rendered.bufferPtr,
                    bytesPerRow: Int(NCT_SIM_W) * 4,
                    cgImageFallback: rendered.cgImageFallback
                )
                let instFps = min(60.0, 1.0 / max(elapsed, 1.0 / 60.0))
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.markFirstFrameReady()
                    self.hudStats.fps = instFps
                    self.hudStats.frameMs = Double(stats.total_us) / 1000.0
                    self.hudStats.updateMs = Double(stats.update_us) / 1000.0
                    self.hudStats.drawMs = Double(stats.draw_us) / 1000.0
                    self.hudStats.dirtyStrips = stats.dirty_strips
                    self.hudStats.liveSpeedKmh = Int(stats.live_speed_kmh.rounded())
                    if self.currentPageId != stats.current_page { self.currentPageId = stats.current_page }
                    if self.inFocus != stats.in_focus { self.inFocus = stats.in_focus }
                    if self.activeTabIndex != Int(stats.active_tab_index) { self.activeTabIndex = Int(stats.active_tab_index) }
                }
            } else if let errText, !errText.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    try? FileManager.default.removeItem(at: self.crashGuardURL)
                    self.loadError = errText
                    self.stopLoop()
                }
            }
        }
    }

    private struct RenderedSlot {
        let bufferPtr: UnsafeRawPointer
        let cgImageFallback: CGImage?
    }

    private nonisolated static func renderSlot(
        ctx: OpaquePointer,
        holder: SimRuntimeHolder,
        input: inout NCTSimInput,
        dt: Float,
        forceFull: Bool,
        ownParts: UInt32,
        needCGImageFallback: Bool,
        stats: inout NCTSimFrameStats
    ) -> RenderedSlot? {
        let slotPtr = holder.frameBuffer
        let stride = Int32(NCT_SIM_W * 4)
        let ok = nct_sim_render_frame_ex(ctx, &input, dt, forceFull, slotPtr.assumingMemoryBound(to: UInt8.self), stride, true, &stats)
        guard ok else { return nil }

        let missingStatus = (ownParts & (1 << 1)) == 0
        let missingEnergy = (ownParts & (1 << 2)) == 0
        let missingAlert = (ownParts & (1 << 8)) == 0 && input.alert_active
        if missingStatus || missingEnergy || missingAlert {
            drawFallbackOverlays(ptr: slotPtr, stride: Int(stride), bgra: true, ownParts: ownParts, input: input)
        }

        if needCGImageFallback {
            let cgImg = makeBGRAImageZeroCopy(ptr: slotPtr, byteCount: holder.frameByteCount, ownParts: ownParts, input: input)
            return RenderedSlot(bufferPtr: UnsafeRawPointer(slotPtr), cgImageFallback: cgImg)
        }
        return RenderedSlot(bufferPtr: UnsafeRawPointer(slotPtr), cgImageFallback: nil)
    }

    func showToast(_ text: String) {
        toastText = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self?.toastText == text {
                self?.toastText = nil
            }
        }
    }

    // MARK: - Build C Input Struct

    private func buildCInput() -> NCTSimInput {
        var inp = NCTSimInput()
        let c = controls
        inp.speed_kmh = Float(c.gear.isParked ? 0 : c.speedKmh)
        inp.warn_kmh = c.warnKmh > 0 ? Int16(c.warnKmh) : Int16(-9999)
        inp.mph = c.mphUnit
        inp.gear_slot = c.gear.gearSlot
        inp.gear_mark = c.gear.gearMark
        Self.writeCString(c.gear.gearName, into: &inp.gear_name)
        inp.gear_kind = c.gear.gearKind
        if c.charging {
            inp.ride_state = 3
        } else if c.gear.isParked {
            inp.ride_state = 1
        } else {
            inp.ride_state = 2
        }
        inp.parked = c.gear.isParked && inp.speed_kmh <= 5

        inp.power_w = c.charging ? -650 : (c.gear.isParked ? 0 : Float(c.powerW))
        inp.power_max = 4000
        inp.power_min = -1500
        inp.regen_set = 2
        inp.full_level = UInt8(max(0, min(3, c.fullPowerLevel)))
        inp.nitro_on = c.nitroOn && !c.gear.isParked
        inp.nitro_ready = c.nitroLevel > 0.1
        inp.nitro_level = Float(c.nitroLevel)

        inp.battery_pct = Int16(max(0, min(100, Int(c.batteryPct))))
        inp.range_km = Float(c.batteryPct * 0.87)
        inp.battery_temp = 0
        inp.charging = c.charging
        inp.battery_full = c.batteryFull
        inp.charge_min = c.charging ? Int32(max(5, (100 - Int(c.batteryPct)) * 2)) : -9999

        inp.odo_km = 1286.4
        inp.trip_km = 12.8
        inp.trip_seconds = 1920
        inp.trip_avg = 24.0
        inp.trip_top = max(Float(c.speedKmh), 48.0)
        inp.trip_wh = 412.0
        inp.tire_bar_front = 2.4
        inp.tire_bar_rear = 2.6
        inp.tire_c_front = 31
        inp.tire_c_rear = 33

        var lights: UInt32 = 0
        if c.turnLeft || c.hazardLights { lights |= (1 << 0) }
        if c.turnRight || c.hazardLights { lights |= (1 << 1) }
        if c.lowBeam { lights |= (1 << 2) }
        if c.highBeam { lights |= (1 << 3) }
        if c.brakeOn { lights |= (1 << 4) }
        if !c.gear.isParked { lights |= (1 << 5) } else { lights |= (1 << 6) }
        if c.charging { lights |= (1 << 7) }
        if c.btConnected { lights |= (1 << 8) }
        if c.tcsOff { lights |= (1 << 9) }
        if c.hazardLights { lights |= (1 << 10) }
        if c.cruiseOn { lights |= (1 << 13) }
        if c.lowBeam { lights |= (1 << 14) }
        if c.sideStand { lights |= (1 << 15) }
        if c.gear == .reverse { lights |= (1 << 17) }
        if c.gear == .hold { lights |= (1 << 18) }
        inp.lights = lights
        inp.abs_state = c.absFault ? 4 : 1
        inp.abs_work = false
        inp.fault_code = c.absFault ? 21 : 0

        let epochSec = Date().timeIntervalSince1970
        let minEpoch = Int64(epochSec / 60.0)
        if minEpoch != cachedCalMinuteEpoch {
            cachedCalMinuteEpoch = minEpoch
            let comp = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: epochSec))
            cachedClockMin = Int16((comp.hour ?? 10) * 60 + (comp.minute ?? 58))
            cachedYear = Int16(comp.year ?? 2026)
            cachedMonth = UInt8(comp.month ?? 12)
            cachedDay = UInt8(comp.day ?? 29)
        }
        inp.clock_min = cachedClockMin
        inp.year = cachedYear
        inp.month = cachedMonth
        inp.day = cachedDay
        inp.temp_c = Float(c.tempC)
        inp.weather = c.weather.rawValue
        inp.weather_lv = (c.weather == .rain || c.weather == .snow) ? 2 : 0
        inp.night = c.isNight
        inp.uvi = c.isNight ? 0 : 4
        inp.gsm = 4
        inp.gps = 2

        inp.media_link = c.btConnected
        inp.media_playing = c.mediaPlaying
        Self.writeCString(c.mediaTitle, into: &inp.media_title)
        Self.writeCString(c.mediaArtist, into: &inp.media_artist)
        Self.writeCString(c.mediaLyric, into: &inp.media_lyric)
        Self.writeCString("星光照亮前行的夜色", into: &inp.media_lyric_prev)
        inp.media_pos_s = Int32(epochSec.truncatingRemainder(dividingBy: 210))
        inp.media_len_s = 236
        inp.media_cover_id = 1
        inp.media_volume = 70
        inp.media_card = c.mediaCard

        inp.nav_on = c.navOn
        inp.nav_turn = c.navTurn.rawValue
        inp.nav_card = c.navOn ? 3 /* RIGHT */ : 0
        inp.nav_lights = 3
        inp.nav_step_m = Int32(c.navStepM)
        inp.nav_left_m = 2850
        inp.nav_left_s = 420
        inp.nav_total_m = 6400
        Self.writeCString(c.navRoad, into: &inp.nav_road)

        inp.call_state = c.incomingCall ? 1 : 0
        inp.call_seconds = 0
        Self.writeCString("车友 · 林川", into: &inp.call_name)
        Self.writeCString("138-0013-8000", into: &inp.call_number)

        inp.alert_active = c.alertActive
        inp.alert_kind = 7 /* BATTTEMP */
        inp.alert_level = 2
        inp.alert_param = 1
        Self.writeCString(c.alertText, into: &inp.alert_text)

        inp.minimal_mode = c.minimalMode
        inp.high_contrast = false
        inp.text_size = 0
        return inp
    }

    // MARK: - Zero-Copy BGRA -> CGImage + Optional System Fallback Overlays for Unclaimed Parts

    private nonisolated static func makeBGRAImageZeroCopy(
        ptr: UnsafeMutableRawPointer,
        byteCount: Int,
        ownParts: UInt32,
        input: NCTSimInput
    ) -> CGImage? {
        let width = Int(NCT_SIM_W)
        let height = Int(NCT_SIM_H)
        let bytesPerRow = width * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)

        guard let provider = CGDataProvider(dataInfo: nil, data: ptr, size: byteCount, releaseData: { _, _, _ in }) else {
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private nonisolated static func drawFallbackOverlays(
        ptr: UnsafeMutableRawPointer,
        stride: Int,
        bgra: Bool,
        ownParts: UInt32,
        input: NCTSimInput
    ) {
        let width = Int(NCT_SIM_W)
        let height = Int(NCT_SIM_H)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: CGBitmapInfo = bgra
            ? CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            : CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        let missingStatus = (ownParts & (1 << 1)) == 0
        let missingEnergy = (ownParts & (1 << 2)) == 0
        let missingAlert = (ownParts & (1 << 8)) == 0 && input.alert_active
        guard let ctx = CGContext(
            data: ptr,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: stride,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return
        }

        UIGraphicsPushContext(ctx)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        if missingStatus {
            let h = Int(input.clock_min) / 60
            let m = Int(input.clock_min) % 60
            let clock = String(format: "%02d:%02d", h, m)
            let gearStr = input.gear_mark != 0
                ? String(UnicodeScalar(UInt8(bitPattern: input.gear_mark)))
                : Self.cString(input.gear_name)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold),
                .foregroundColor: UIColor(white: 0.94, alpha: 0.92)
            ]
            NSAttributedString(string: "\(clock)   \(gearStr)", attributes: attrs)
                .draw(at: CGPoint(x: 28, y: 16))
        }
        if missingEnergy {
            let batt = "\(input.battery_pct)%"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold),
                .foregroundColor: UIColor(red: 0.4, green: 0.9, blue: 0.79, alpha: 0.95)
            ]
            let s = NSAttributedString(string: batt, attributes: attrs)
            s.draw(at: CGPoint(x: CGFloat(width) - s.size().width - 28, y: 16))
        }
        if missingAlert {
            let rect = CGRect(x: 207, y: 64, width: 440, height: 48)
            UIColor(red: 0.88, green: 0.22, blue: 0.20, alpha: 0.90).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 12).fill()
            let text = Self.cString(input.alert_text)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let s = NSAttributedString(string: text, attributes: attrs)
            s.draw(at: CGPoint(x: rect.midX - s.size().width / 2, y: rect.midY - s.size().height / 2))
        }
        UIGraphicsPopContext()
    }

    // MARK: - C Tuple Helpers

    private nonisolated static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.firstIndex(of: 0) ?? bytes.count
            return String(decoding: bytes.prefix(count), as: UTF8.self)
        }
    }

    private nonisolated static func writeCString<T>(_ string: String, into tuple: inout T) {
        withUnsafeMutableBytes(of: &tuple) { raw in
            guard raw.count > 0 else { return }
            raw.initializeMemory(as: UInt8.self, repeating: 0)
            let utf8 = Array(string.utf8.prefix(raw.count - 1))
            for i in 0..<utf8.count {
                raw[i] = utf8[i]
            }
        }
    }

    private nonisolated static func extractTabs(from info: NCTSimThemeInfo) -> [SimTabDescriptor] {
        let count = max(0, min(Int(info.tab_count), Int(NCT_SIM_MAX_TABS)))
        return withUnsafeBytes(of: info.tabs) { raw in
            let ptr = raw.bindMemory(to: NCTSimTabMeta.self)
            return (0..<count).map { i in
                let t = ptr[i]
                return SimTabDescriptor(
                    index: i,
                    pageId: t.id,
                    kind: t.kind,
                    focus: t.focus,
                    hidden: t.hidden,
                    title: Self.cString(t.title)
                )
            }
        }
    }

    private nonisolated static func extractSettings(from info: NCTSimThemeInfo) -> [SimSettingDescriptor] {
        let count = max(0, min(Int(info.setting_count), Int(NCT_SIM_MAX_SETTINGS)))
        return withUnsafeBytes(of: info.settings) { raw in
            let ptr = raw.bindMemory(to: NCTSimSettingMeta.self)
            return (0..<count).map { i in
                let s = ptr[i]
                let optCount = max(0, min(Int(s.option_count), Int(NCT_SIM_MAX_OPTIONS)))
                let options: [String] = withUnsafeBytes(of: s.options) { optRaw in
                    let base = optRaw.baseAddress!.assumingMemoryBound(to: UInt8.self)
                    return (0..<optCount).map { j in
                        let slice = UnsafeBufferPointer(start: base.advanced(by: j * 32), count: 32)
                        let n = slice.firstIndex(of: 0) ?? 32
                        return String(decoding: slice.prefix(n), as: UTF8.self)
                    }
                }
                return SimSettingDescriptor(
                    index: i,
                    id: Self.cString(s.id),
                    label: Self.cString(s.label),
                    group: Self.cString(s.group),
                    note: Self.cString(s.note),
                    unit: Self.cString(s.unit),
                    type: s.type,
                    minVal: s.min_val,
                    maxVal: s.max_val,
                    defVal: s.def_val,
                    step: s.step,
                    options: options
                )
            }
        }
    }
}
