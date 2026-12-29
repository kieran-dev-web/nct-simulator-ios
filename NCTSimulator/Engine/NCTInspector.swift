import Foundation

enum NCTInspectorError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let msg):
            return msg
        }
    }
}

/// Pure-Swift NCT1 / NCT4 structural & metadata inspector (100% parity with SDK inspect_nct.py).
struct NCTPackageReport: Sendable {
    let magic: String               // "NCT1" or "NCT4"
    let isRelease: Bool
    let kind: UInt32                // 0 = theme, 1 = system
    let kindName: String
    let apiVersion: UInt32
    let displayName: String
    let fileBytes: Int
    let imageBytes: Int
    let bssBytes: Int
    let entryOffset: UInt32
    let relocCount: UInt32
    let loadBytes: Int
    let loadLimitBytes: Int
    let secondSegmentBytes: Int
    let crcValid: Bool
    let author: String
    let version: String
    let releaseSigner: String?
    let releaseThemeUUID: String?
    let releaseIsFree: Bool?
    let summaryLines: [String]
}

enum NCTInspector {
    private static let nct4Overhead = 332
    private static let themeLimitV14 = 640 * 1024
    private static let themeMoreLimit = 256 * 1024
    private static let sysLimit = 1024 * 1024

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data {
            crc = crc32Table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return ~crc
    }

    static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.startIndex + offset])
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 8
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 16
        let b3 = UInt32(data[data.startIndex + offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    static func isAllZero(_ data: Data) -> Bool {
        data.allSatisfy { $0 == 0 }
    }

    static func hexUpper(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    static func inspect(_ data: Data) throws -> NCTPackageReport {
        guard data.count >= 64 else {
            throw NCTInspectorError.message("文件小于 64 字节，包头截断。")
        }
        let magicData = data.prefix(4)
        guard let magic = String(data: magicData, encoding: .ascii), magic == "NCT1" || magic == "NCT4" else {
            throw NCTInspectorError.message("魔数须为 NCT1 开发包或 NCT4 正式包。")
        }
        let signed = (magic == "NCT4")
        let api = readUInt32LE(data, at: 4)
        let rawName = Data(data[8..<40])
        let displayName: String
        if let nul = rawName.firstIndex(of: 0) {
            displayName = String(data: rawName.prefix(nul), encoding: .utf8) ?? "(未知)"
        } else {
            displayName = String(data: rawName, encoding: .utf8) ?? "(未知)"
        }

        let wireImage = Int(readUInt32LE(data, at: 40))
        let bss = Int(readUInt32LE(data, at: 44))
        let entry = readUInt32LE(data, at: 48)
        let relocCount = readUInt32LE(data, at: 52)
        let expectedCRC = readUInt32LE(data, at: 56)
        let kind = readUInt32LE(data, at: 60)

        let kindName = kind == 0 ? "主题" : (kind == 1 ? "系统包" : "未知(\(kind))")
        let limit = kind == 0 ? themeLimitV14 : sysLimit
        let imageBytes = max(0, wireImage - (signed ? nct4Overhead : 0))
        let relocBytes = Int(relocCount) * 4
        let bodySize = wireImage + relocBytes

        guard 64 + bodySize <= data.count else {
            throw NCTInspectorError.message("包体截断，声明 \(bodySize) 字节，实际仅剩 \(max(0, data.count - 64)) 字节。")
        }
        let body = Data(data[64..<(64 + bodySize)])
        let crcValid = crc32(body) == expectedCRC

        let twoSeg = (kind == 0 && api == 14 && entry > 0)
        let second = twoSeg ? max(0, imageBytes - Int(entry)) : 0
        let loadBytes = wireImage - second + max(bss, relocBytes) + 64

        var author = ""
        var version = ""
        var signer: String? = nil
        var themeUUID: String? = nil
        var isFree: Bool? = nil

        if signed && body.count >= nct4Overhead {
            let trailer = Data(body.suffix(nct4Overhead))
            let owner = Data(trailer[0..<32])
            let tid = Data(trailer[32..<56])
            let freeFlag = readUInt32LE(trailer, at: 56)
            signer = isAllZero(owner) ? "官方签发" : "作者 \(hexUpper(owner).prefix(12))…"
            if kind == 0 {
                isFree = (freeFlag == 1)
                if let nul = tid.firstIndex(of: 0), nul == 23,
                   let b64 = String(data: tid[1..<23], encoding: .ascii) {
                    let std = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "=="
                    if let rawUUID = Data(base64Encoded: std), rawUUID.count == 16 {
                        let u = rawUUID.withUnsafeBytes { ptr -> uuid_t in
                            let b = ptr.bindMemory(to: UInt8.self)
                            return (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])
                        }
                        themeUUID = UUID(uuid: u).uuidString.lowercased()
                    }
                }
            }
            if let aNul = trailer[160..<192].firstIndex(of: 0) {
                author = String(data: trailer[160..<aNul], encoding: .utf8) ?? ""
            }
            if let vNul = trailer[192..<208].firstIndex(of: 0) {
                version = String(data: trailer[192..<vNul], encoding: .utf8) ?? ""
            }
        } else {
            let tailStart = 64 + bodySize
            if tailStart + 8 <= data.count && data[tailStart..<(tailStart + 4)] == Data("NCM1".utf8) {
                let alen = Int(data[tailStart + 4])
                let vlen = Int(data[tailStart + 5])
                if alen <= 31 && vlen <= 15 && tailStart + 8 + alen + vlen <= data.count {
                    author = String(data: data[(tailStart + 8)..<(tailStart + 8 + alen)], encoding: .utf8) ?? ""
                    version = String(data: data[(tailStart + 8 + alen)..<(tailStart + 8 + alen + vlen)], encoding: .utf8) ?? ""
                }
            }
        }

        var lines: [String] = []
        lines.append("\(magic) \(kindName)「\(displayName)」 · API \(api)")
        lines.append("文件 \(data.count) B · 镜像 \(imageBytes) B · BSS \(bss) B · 重定位 \(relocCount) 项")
        lines.append("装载空间 \(loadBytes) / \(limit) B\(second > 0 ? "（第二段 \(second + 64) / \(themeMoreLimit) B）" : "")")
        lines.append("CRC32 校验：\(crcValid ? "通过" : "不通过")")
        if !author.isEmpty || !version.isEmpty {
            lines.append("元信息：作者 \(author.isEmpty ? "—" : author) · 版本 \(version.isEmpty ? "—" : version)")
        }
        if let signer {
            let modeStr = (isFree == true) ? "免费版" : (isFree == false ? "需激活版" : "")
            lines.append("签发信息：\(signer)\(modeStr.isEmpty ? "" : " · \(modeStr)")")
        }
        if let themeUUID {
            lines.append("主题 UUID：\(themeUUID)")
        }

        return NCTPackageReport(
            magic: magic,
            isRelease: signed,
            kind: kind,
            kindName: kindName,
            apiVersion: api,
            displayName: displayName,
            fileBytes: data.count,
            imageBytes: imageBytes,
            bssBytes: bss,
            entryOffset: entry,
            relocCount: relocCount,
            loadBytes: loadBytes,
            loadLimitBytes: limit,
            secondSegmentBytes: second,
            crcValid: crcValid,
            author: author,
            version: version,
            releaseSigner: signer,
            releaseThemeUUID: themeUUID,
            releaseIsFree: isFree,
            summaryLines: lines
        )
    }
}
