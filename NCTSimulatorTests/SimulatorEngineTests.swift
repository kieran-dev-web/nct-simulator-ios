import XCTest
@testable import NCTSimulator

final class SimulatorEngineTests: XCTestCase {

    // MARK: - Helpers to build a genuine ARMv7 Thumb-2 + VFPv4 + NEON NCT1 theme binary

    private static func appendU16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        d.append(Data(bytes: &le, count: 2))
    }

    private static func appendU32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        d.append(Data(bytes: &le, count: 4))
    }

    private static func patchU32(_ d: inout Data, at off: Int, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.replaceSubrange(off..<(off + 4), with: $0) }
    }

    /// Builds a valid NCT1 API 12 ARMv7 Thumb-2 + VFPv4 + NEON theme exercising:
    /// - relocations (word relocs + theme descriptor)
    /// - open(): api->alloc, api->setting_get, api->each(4, task, buf)
    /// - update(): real arm-none-eabi-gcc NEON ncg_dirty_all (vmov.i32 + vst1.32)
    /// - draw(): reads frame->m->car->speed_i, runs VFPv4 float math, fills strip->r/g/b
    private static func buildSyntheticARMv7Theme() -> Data {
        var img = Data()
        var relocs: [UInt32] = []

        // 0x0000: Entry pointer -> theme struct (patched later)
        appendU32(&img, 0)
        relocs.append(0)

        // 0x0004: task_fn(r0=arg, r1=i, r2=scratch) — writes (i+1) to arg[i]
        let taskOff = UInt32(img.count)
        appendU16(&img, 0x1C4B) // adds r3, r1, #1
        appendU16(&img, 0x0089) // lsls r1, r1, #2
        appendU16(&img, 0x5043) // str  r3, [r0, r1]
        appendU16(&img, 0x4770) // bx   lr

        // 0x000C: open(r0=api) -> calls api->alloc(64), api->setting_get(0), api->each(4, task_fn, buf), returns 1
        while img.count % 4 != 0 { appendU16(&img, 0xBF00) }
        let openOff = UInt32(img.count)
        appendU16(&img, 0xB570) // +00: push {r4, r5, r6, lr}
        appendU16(&img, 0x4604) // +02: mov  r4, r0 (api)
        appendU16(&img, 0x2040) // +04: movs r0, #64
        appendU16(&img, 0x6863) // +06: ldr  r3, [r4, #4] (alloc)
        appendU16(&img, 0x4798) // +08: blx  r3
        appendU16(&img, 0x4605) // +0A: mov  r5, r0 (buf)
        appendU16(&img, 0x2000) // +0C: movs r0, #0
        appendU16(&img, 0x6A23) // +0E: ldr  r3, [r4, #32] (setting_get)
        appendU16(&img, 0x4798) // +10: blx  r3
        appendU16(&img, 0x6128) // +12: str  r0, [r5, #16]
        appendU16(&img, 0x2004) // +14: movs r0, #4
        appendU16(&img, 0x4903) // +16: ldr  r1, [pc, #12] -> task_fn | 1
        appendU16(&img, 0x462A) // +18: mov  r2, r5
        appendU16(&img, 0x69E3) // +1A: ldr  r3, [r4, #28] (each)
        appendU16(&img, 0x4798) // +1C: blx  r3
        appendU16(&img, 0x2001) // +1E: movs r0, #1
        appendU16(&img, 0xBD70) // +20: pop  {r4, r5, r6, pc}
        appendU16(&img, 0xBF00) // +22: nop (align literal to +0x24)
        let taskLitOff = UInt32(img.count)
        appendU32(&img, taskOff | 1)
        relocs.append(taskLitOff)

        // update(r0=frame, r1=dirty): exact NEON ncg_dirty_all from SDK libncg.a (sets all 107 rows to 0x3FFFFFFF)
        while img.count % 4 != 0 { appendU16(&img, 0xBF00) }
        let updateOff = UInt32(img.count)
        appendU16(&img, 0x4608) // mov r0, r1
        let neonDirtyAll: [UInt8] = [
            0xc4, 0xff, 0x70, 0x26, 0x03, 0x46, 0x00, 0xf5, 0xd0, 0x72, 0x63, 0xf9, 0x8f, 0x0a,
            0x60, 0xef, 0xf2, 0x01, 0x43, 0xf9, 0x8d, 0x0a, 0x93, 0x42, 0xf7, 0xd1, 0x63, 0xf9,
            0x8f, 0x07, 0xc4, 0xff, 0x30, 0x16, 0x60, 0xef, 0xb1, 0x01, 0x43, 0xf9, 0x8f, 0x07,
            0xd0, 0xf8, 0xa8, 0x31, 0x63, 0xf0, 0x40, 0x43, 0xc0, 0xf8, 0xa8, 0x31, 0x70, 0x47
        ]
        img.append(contentsOf: neonDirtyAll)

        // draw(r0=frame, r1=strip): reads speed_i, executes VFPv4 float multiply-by-2, fills strip->r/g/b
        while img.count % 4 != 0 { appendU16(&img, 0xBF00) }
        let drawOff = UInt32(img.count)
        appendU16(&img, 0xB5F8) // +00: push {r3, r4, r5, r6, r7, lr}
        appendU16(&img, 0x6902) // +02: ldr  r2, [r0, #16] (m)
        appendU16(&img, 0x6912) // +04: ldr  r2, [r2, #16] (car)
        appendU16(&img, 0x8912) // +06: ldrh r2, [r2, #8]  (speed_i)
        appendU16(&img, 0xEE00); appendU16(&img, 0x2A10) // +08: vmov s0, r2
        appendU16(&img, 0xEEB8); appendU16(&img, 0x0AC0) // +0C: vcvt.f32.s32 s0, s0
        appendU16(&img, 0xEE30); appendU16(&img, 0x0A00) // +10: vadd.f32 s0, s0, s0  (r2 * 2.0f)
        appendU16(&img, 0xEEBD); appendU16(&img, 0x0AC0) // +14: vcvt.s32.f32 s0, s0
        appendU16(&img, 0xEE10); appendU16(&img, 0x2A10) // +18: vmov r2, s0  (r2 = speed_i * 2)
        appendU16(&img, 0xB2D2) // +1C: uxtb r2, r2 (R channel = speed_i * 2)
        appendU16(&img, 0x23C8) // +1E: movs r3, #200 (G channel = 200)
        appendU16(&img, 0x2464) // +20: movs r4, #100 (B channel = 100)
        appendU16(&img, 0x690D) // +22: ldr  r5, [r1, #16] (strip->r)
        appendU16(&img, 0x694E) // +24: ldr  r6, [r1, #20] (strip->g)
        appendU16(&img, 0x698F) // +26: ldr  r7, [r1, #24] (strip->b)
        appendU16(&img, 0x2000) // +28: movs r0, #0 (i = 0)
        appendU16(&img, 0x4905) // +2A: ldr  r1, [pc, #20]
        appendU16(&img, 0x4288) // +2C: cmp  r0, r1
        appendU16(&img, 0xDA05) // +2E: bge  done
        appendU16(&img, 0x542A) // +30: strb r2, [r5, r0]
        appendU16(&img, 0x5433) // +32: strb r3, [r6, r0]
        appendU16(&img, 0x543C) // +34: strb r4, [r7, r0]
        appendU16(&img, 0x3001) // +36: adds r0, #1
        appendU16(&img, 0xE7F8) // +38: b    loop
        appendU16(&img, 0xBF00) // +3A: nop
        appendU16(&img, 0xBDF8) // +3C: pop  {r3, r4, r5, r6, r7, pc}
        appendU16(&img, 0xBF00) // +3E: nop
        appendU32(&img, 3840)

        while img.count % 4 != 0 { img.append(0) }
        let nameOff = UInt32(img.count)
        img.append(contentsOf: "ci_synth\0".utf8)
        let dispOff = UInt32(img.count)
        img.append(contentsOf: "仿真测试主题\0".utf8)
        let setIdOff = UInt32(img.count)
        img.append(contentsOf: "glow\0".utf8)
        let setLblOff = UInt32(img.count)
        img.append(contentsOf: "极光辉光\0".utf8)
        while img.count % 4 != 0 { img.append(0) }

        let tabsOff = UInt32(img.count)
        img.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0])
        appendU32(&img, 0)
        img.append(contentsOf: [1, 1, 1, 0, 0, 0, 0, 0])
        appendU32(&img, 0)

        let layoutOff = UInt32(img.count)
        appendU32(&img, tabsOff); relocs.append(layoutOff)
        img.append(contentsOf: [2, 0, 0, 0])
        appendU32(&img, 0)
        appendU32(&img, 0)

        let setOff = UInt32(img.count)
        appendU32(&img, setIdOff); relocs.append(setOff)
        appendU32(&img, setLblOff); relocs.append(setOff + 4)
        appendU32(&img, 1)
        appendU32(&img, 0)
        appendU32(&img, 1)
        appendU32(&img, 1)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, 1)
        appendU32(&img, 0)

        let themeOff = UInt32(img.count)
        patchU32(&img, at: 0, themeOff)
        appendU32(&img, 12)
        appendU32(&img, 12)
        appendU32(&img, nameOff); relocs.append(themeOff + 8)
        appendU32(&img, dispOff); relocs.append(themeOff + 12)
        appendU32(&img, openOff | 1); relocs.append(themeOff + 16)
        appendU32(&img, updateOff | 1); relocs.append(themeOff + 20)
        appendU32(&img, drawOff | 1); relocs.append(themeOff + 24)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, layoutOff); relocs.append(themeOff + 44)
        appendU32(&img, 0x001F)
        appendU32(&img, setOff); relocs.append(themeOff + 52)
        appendU32(&img, 1)
        appendU32(&img, 0)
        appendU32(&img, 0)
        appendU32(&img, 0)

        while img.count % 64 != 0 { img.append(0) }

        var relocData = Data()
        for r in relocs { appendU32(&relocData, r) }

        var body = Data()
        body.append(img)
        body.append(relocData)

        var header = Data()
        header.append(Data("NCT1".utf8))
        appendU32(&header, 12)
        var nameField = Data(count: 32)
        let utf8Name = Data("仿真测试主题".utf8)
        nameField.replaceSubrange(0..<utf8Name.count, with: utf8Name)
        header.append(nameField)
        appendU32(&header, UInt32(img.count))
        appendU32(&header, 64)
        appendU32(&header, 0)
        appendU32(&header, UInt32(relocs.count))
        appendU32(&header, NCTInspector.crc32(body))
        appendU32(&header, 0)

        var file = Data()
        file.append(header)
        file.append(body)
        let author = Data("CIAuthor".utf8)
        let version = Data("1.0".utf8)
        file.append(Data("NCM1".utf8))
        file.append(UInt8(author.count))
        file.append(UInt8(version.count))
        appendU16(&file, 0)
        file.append(author)
        file.append(version)
        return file
    }

    func testUnicornTCIExecutesThumb2VFPv4NEONThemeEndToEnd() throws {
        let nct = Self.buildSyntheticARMv7Theme()

        let report = try NCTInspector.inspect(nct)
        XCTAssertEqual(report.magic, "NCT1")
        XCTAssertFalse(report.isRelease)
        XCTAssertTrue(report.crcValid)
        XCTAssertEqual(report.displayName, "仿真测试主题")
        XCTAssertEqual(report.author, "CIAuthor")
        XCTAssertEqual(report.version, "1.0")

        var errBuf = [CChar](repeating: 0, count: 256)
        var cbs = NCTSimCallbacks()
        let ctx: OpaquePointer? = nct.withUnsafeBytes { raw in
            let ptr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            return nct_sim_create(ptr, nct.count, 2, &cbs, &errBuf, errBuf.count)
        }
        XCTAssertNotNil(ctx, "nct_sim_create failed: \(String(cString: errBuf))")
        guard let ctx else { return }
        defer { nct_sim_destroy(ctx) }

        var info = NCTSimThemeInfo()
        XCTAssertTrue(nct_sim_get_info(ctx, &info))
        XCTAssertEqual(info.api_version, 12)
        XCTAssertEqual(info.tab_count, 2)
        XCTAssertEqual(info.setting_count, 1)
        XCTAssertGreaterThanOrEqual(info.alloc_bytes, 64, "open() should have allocated 64 bytes via api->alloc")
        XCTAssertEqual(nct_sim_get_setting(ctx, 0), 1)

        var input = NCTSimInput()
        input.speed_kmh = 42
        input.battery_pct = 85
        input.power_max = 4000
        input.power_min = -1500
        var rgba = [UInt8](repeating: 0, count: Int(NCT_SIM_W * NCT_SIM_H * 4))
        var stats = NCTSimFrameStats()

        let ok1 = rgba.withUnsafeMutableBytes { raw -> Bool in
            nct_sim_render_frame(ctx, &input, 0.033, true, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        }
        XCTAssertTrue(ok1, "render_frame 1 failed: \(String(cString: &stats.error_message.0))")
        XCTAssertEqual(stats.dirty_strips, 107)
        for (px, py) in [(0, 0), (427, 240), (853, 479)] {
            let off = (py * Int(NCT_SIM_W) + px) * 4
            XCTAssertEqual(rgba[off + 0], 84, "R channel mismatch at (\(px),\(py))")
            XCTAssertEqual(rgba[off + 1], 200, "G channel mismatch at (\(px),\(py))")
            XCTAssertEqual(rgba[off + 2], 100, "B channel mismatch at (\(px),\(py))")
            XCTAssertEqual(rgba[off + 3], 255, "A channel mismatch at (\(px),\(py))")
        }

        input.speed_kmh = 95
        nct_sim_send_key(ctx, 0, 3, 1)
        let ok2 = rgba.withUnsafeMutableBytes { raw -> Bool in
            nct_sim_render_frame(ctx, &input, 0.033, false, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        }
        XCTAssertTrue(ok2)
        XCTAssertEqual(stats.current_page, 1, "Roller scroll should advance to tab 1")
        let centerOff = (240 * Int(NCT_SIM_W) + 427) * 4
        XCTAssertEqual(rgba[centerOff + 0], 190, "Dynamic speed update should immediately reflect in VFPv4 render")
    }

    func testHLELibncgPatchAndQualityModeInterlacing() throws {
        let nct = Self.buildSyntheticARMv7Theme()
        var errBuf = [CChar](repeating: 0, count: 256)
        var cbs = NCTSimCallbacks()
        let ctx: OpaquePointer? = nct.withUnsafeBytes { raw in
            let ptr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            return nct_sim_create(ptr, nct.count, 4, &cbs, &errBuf, errBuf.count)
        }
        XCTAssertNotNil(ctx, "nct_sim_create failed: \(String(cString: errBuf))")
        guard let ctx else { return }
        defer { nct_sim_destroy(ctx) }

        var info = NCTSimThemeInfo()
        XCTAssertTrue(nct_sim_get_info(ctx, &info))
        XCTAssertGreaterThanOrEqual(info.hle_hook_count, 1, "Exact libncg.a ncg_dirty_all should be HLE-patched")

        var input = NCTSimInput()
        input.speed_kmh = 30
        input.battery_pct = 90
        input.power_max = 4000
        input.power_min = -1500
        var rgba = [UInt8](repeating: 0, count: Int(NCT_SIM_W * NCT_SIM_H * 4))
        var stats = NCTSimFrameStats()

        XCTAssertTrue(rgba.withUnsafeMutableBytes { raw in
            nct_sim_render_frame(ctx, &input, 0.016, true, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        })
        XCTAssertEqual(stats.dirty_strips, 107)

        nct_sim_set_quality_mode(ctx, Int32(NCT_SIM_QUALITY_SMOOTH.rawValue))
        XCTAssertTrue(rgba.withUnsafeMutableBytes { raw in
            nct_sim_render_frame(ctx, &input, 0.016, false, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        })
        XCTAssertTrue(stats.dirty_strips == 53 || stats.dirty_strips == 54, "Smooth mode should interlace ~54 strips, got \(stats.dirty_strips)")

        nct_sim_set_quality_mode(ctx, Int32(NCT_SIM_QUALITY_TURBO.rawValue))
        XCTAssertTrue(rgba.withUnsafeMutableBytes { raw in
            nct_sim_render_frame(ctx, &input, 0.016, false, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        })
        XCTAssertTrue(stats.dirty_strips == 26 || stats.dirty_strips == 27, "Turbo mode should interlace ~27 strips, got \(stats.dirty_strips)")

        XCTAssertTrue(rgba.withUnsafeMutableBytes { raw in
            nct_sim_render_frame(ctx, &input, 0.016, false, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        })
        XCTAssertEqual(stats.update_us, 0, "Turbo mode should decouple update() to 30Hz on odd unchanged frames")
        XCTAssertTrue(stats.dirty_strips == 26 || stats.dirty_strips == 27, "Turbo mode odd frame should still render ~27 strips")

        nct_sim_set_quality_mode(ctx, Int32(NCT_SIM_QUALITY_NATIVE.rawValue))
        input.speed_kmh = 77
        XCTAssertTrue(rgba.withUnsafeMutableBytes { raw in
            nct_sim_render_frame(ctx, &input, 0.016, true, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        })
        let checkOff = (120 * Int(NCT_SIM_W) + 500) * 4
        XCTAssertEqual(rgba[checkOff + 0], 154)
        XCTAssertEqual(rgba[checkOff + 1], 200)
        XCTAssertEqual(rgba[checkOff + 2], 100)
        XCTAssertEqual(rgba[checkOff + 3], 255)

        let bgraStride = Int(NCT_SIM_W) * 4 + 40
        var bgra = [UInt8](repeating: 0, count: bgraStride * Int(NCT_SIM_H))
        input.speed_kmh = 60
        XCTAssertTrue(bgra.withUnsafeMutableBytes { raw in
            nct_sim_render_frame_ex(
                ctx, &input, 0.016, false,
                raw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                Int32(bgraStride), true, &stats
            )
        })
        let bgraOff = 120 * bgraStride + 500 * 4
        XCTAssertEqual(bgra[bgraOff + 0], 100)
        XCTAssertEqual(bgra[bgraOff + 1], 200)
        XCTAssertEqual(bgra[bgraOff + 2], 120)
        XCTAssertEqual(bgra[bgraOff + 3], 255)

        nct_sim_set_quality_mode(ctx, Int32(NCT_SIM_QUALITY_AUTO.rawValue))
        input.speed_kmh = 40
        XCTAssertTrue(bgra.withUnsafeMutableBytes { raw in
            nct_sim_render_frame_ex(
                ctx, &input, 0.016, true,
                raw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                Int32(bgraStride), true, &stats
            )
        })
        let leftEdgeOff = 240 * bgraStride + 2 * 4
        XCTAssertEqual(bgra[leftEdgeOff + 0], 100)
        XCTAssertEqual(bgra[leftEdgeOff + 1], 200)
        XCTAssertEqual(bgra[leftEdgeOff + 2], 80)
        XCTAssertEqual(bgra[leftEdgeOff + 3], 255)

        nct_sim_set_quality_mode(ctx, Int32(NCT_SIM_QUALITY_NATIVE.rawValue))
        XCTAssertTrue(rgba.withUnsafeMutableBytes { raw in
            nct_sim_render_frame(ctx, &input, 0.016, false, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &stats)
        })
        XCTAssertEqual(stats.dirty_strips, 107)
    }

    func testCoreTextColumnMajorRendererProducesCrispCJKBitmap() {
        let renderer = NCTTextRenderer()
        let width = renderer.measure(text: "极光主题 88 km/h", px: 28)
        XCTAssertGreaterThan(width, 80)

        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        let result = buf.withUnsafeMutableBufferPointer { ptr in
            renderer.renderLine(text: "极光夜行", px: 28, maxW: 300, dest: ptr.baseAddress!, capacity: UInt32(ptr.count))
        }
        XCTAssertNotNil(result)
        if let res = result {
            XCTAssertGreaterThan(res.w, 40)
            XCTAssertGreaterThan(res.h, 16)
            let litPixels = buf.prefix(Int(res.w) * Int(res.h)).filter { $0 > 32 }.count
            XCTAssertGreaterThan(litPixels, 100)
        }
    }

    func testNCT4InspectorAndSimulatorGracefulRejection() throws {
        // Synthesize a standalone valid NCT4 package (64B header + payload + 332B trailer)
        let themeUUID = UUID()
        let rawUUID: Data = withUnsafeBytes(of: themeUUID.uuid) { Data($0) }
        let b64url = rawUUID.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var tid = Data(count: 24)
        let tidBytes = Data(("T" + b64url).utf8)
        tid.replaceSubrange(0..<min(23, tidBytes.count), with: tidBytes.prefix(23))

        var trailer = Data(count: 332)
        trailer.replaceSubrange(32..<56, with: tid)
        var freeLE = UInt32(1).littleEndian
        withUnsafeBytes(of: &freeLE) { trailer.replaceSubrange(56..<60, with: $0) }
        let authorBytes = Data("SimAuthor".utf8)
        trailer.replaceSubrange(160..<(160 + authorBytes.count), with: authorBytes)
        let verBytes = Data("1.0".utf8)
        trailer.replaceSubrange(192..<(192 + verBytes.count), with: verBytes)

        let payload = Data(repeating: 0xAA, count: 64)
        let body = payload + trailer
        var hdr = Data("NCT4".utf8)
        Self.appendU32(&hdr, 12)
        var nameField = Data(count: 32)
        let utf8Name = Data("加密正式主题".utf8)
        nameField.replaceSubrange(0..<utf8Name.count, with: utf8Name)
        hdr.append(nameField)
        Self.appendU32(&hdr, UInt32(body.count))
        Self.appendU32(&hdr, 64)
        Self.appendU32(&hdr, 0)
        Self.appendU32(&hdr, 0)
        Self.appendU32(&hdr, NCTInspector.crc32(body))
        Self.appendU32(&hdr, 0)

        let nct4 = hdr + body
        let report = try NCTInspector.inspect(nct4)
        XCTAssertEqual(report.magic, "NCT4")
        XCTAssertTrue(report.isRelease)
        XCTAssertTrue(report.crcValid)
        XCTAssertEqual(report.releaseThemeUUID, themeUUID.uuidString.lowercased())
        XCTAssertEqual(report.releaseIsFree, true)
        XCTAssertEqual(report.author, "SimAuthor")

        var errBuf = [CChar](repeating: 0, count: 256)
        var cbs = NCTSimCallbacks()
        let ctx: OpaquePointer? = nct4.withUnsafeBytes { raw in
            nct_sim_create(raw.baseAddress!.assumingMemoryBound(to: UInt8.self), nct4.count, 1, &cbs, &errBuf, errBuf.count)
        }
        XCTAssertNil(ctx, "Encrypted NCT4 should cleanly refuse execution with a descriptive message")
        XCTAssertTrue(String(cString: errBuf).contains("NCT4"))
    }
}
