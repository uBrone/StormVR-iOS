import CoreMedia
import CoreVideo
import StormStreaming
import VideoToolbox
import XCTest

final class AnnexBTests: XCTestCase {
    func testSplitsThreeAndFourByteStartCodes() {
        let bytes: [UInt8] = [0, 0, 0, 1, 0x67, 0xAA, 0, 0, 1, 0x68, 0xBB, 0xCC, 0, 0, 0, 1, 0x65, 1, 2, 3]
        let r = bytes.withUnsafeBytes { AnnexB.units($0) }
        XCTAssertEqual(r, [4..<6, 9..<12, 16..<20])
    }

    func testKindsH264AndHevc() {
        XCTAssertEqual(AnnexB.kind(0x67, codec: .h264), .sps)
        XCTAssertEqual(AnnexB.kind(0x68, codec: .h264), .pps)
        XCTAssertEqual(AnnexB.kind(0x65, codec: .h264), .picture)
        XCTAssertEqual(AnnexB.kind(0x40, codec: .hevc), .vps)      // tipo 32 << 1
        XCTAssertEqual(AnnexB.kind(0x42, codec: .hevc), .sps)      // 33
        XCTAssertEqual(AnnexB.kind(0x44, codec: .hevc), .pps)      // 34
        XCTAssertEqual(AnnexB.kind(0x26, codec: .hevc), .picture)  // 19 (IDR_W_RADL)
    }

    func testLengthPrefixedIsBigEndian() {
        let bytes: [UInt8] = [0, 0, 1, 0x65, 9, 9, 0, 0, 1, 0x41, 7]
        let d = bytes.withUnsafeBytes { p in AnnexB.lengthPrefixed(p, AnnexB.units(p)) }
        XCTAssertEqual([UInt8](d), [0, 0, 0, 3, 0x65, 9, 9, 0, 0, 0, 2, 0x41, 7])
    }

    func testCodecFromVideoFormat() {
        XCTAssertEqual(StreamCodec(videoFormat: 0x0001), .h264)
        XCTAssertEqual(StreamCodec(videoFormat: 0x0100), .hevc)
        XCTAssertEqual(StreamCodec(videoFormat: 0x1000), .av1)
        XCTAssertNil(StreamCodec(videoFormat: 0))
    }
}

/// Decodificação real: um quadro H.264 gerado pelo codificador do VideoToolbox, convertido para Annex B (como o
/// moonlight-common-c entrega), passa pelo `StreamVideoDecoder` e sai uma imagem do mesmo tamanho.
final class VideoDecoderIntegrationTests: XCTestCase {
    func testDecodesAnnexBFrameFromVideoToolboxEncoder() throws {
        let annexB = try encodeOneH264Frame(width: 320, height: 240)
        let dec = StreamVideoDecoder()
        XCTAssertEqual(dec.setup(videoFormat: 0x0001, width: 320, height: 240), 0)
        let got = expectation(description: "quadro decodificado")
        var size = (0, 0)
        dec.onFrame = { pb, n in
            size = (CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb))
            XCTAssertEqual(n, 7)
            got.fulfill()
        }
        let rc = annexB.withUnsafeBytes { dec.submit($0, frameNumber: 7) }
        XCTAssertEqual(rc, 0, dec.stats.lastError ?? "")
        wait(for: [got], timeout: 5)
        XCTAssertEqual(size.0, 320); XCTAssertEqual(size.1, 240)
        XCTAssertEqual(dec.stats.decoded, 1); XCTAssertEqual(dec.stats.codec, "H.264")
        dec.teardown()
    }

    func testPictureWithoutParametersAsksForIdr() {
        let dec = StreamVideoDecoder()
        XCTAssertEqual(dec.setup(videoFormat: 0x0001, width: 64, height: 64), 0)
        let p: [UInt8] = [0, 0, 0, 1, 0x41, 0x9A, 0x00]
        XCTAssertEqual(p.withUnsafeBytes { dec.submit($0, frameNumber: 1) }, -1)
        XCTAssertEqual(dec.stats.idrRequests, 1)
    }

    func testAv1IsRefusedAtSetup() {
        XCTAssertEqual(StreamVideoDecoder().setup(videoFormat: 0x1000, width: 64, height: 64), -1)
    }

    private func encodeOneH264Frame(width: Int, height: Int) throws -> Data {
        var session: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                         encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil, compressionSessionOut: &session) == noErr, let s = session
        else { throw XCTSkip("codificador H.264 indisponível neste simulador") }
        defer { VTCompressionSessionInvalidate(s) }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &pb)
        let img = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(img, [])
        for plane in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(img, plane)!, plane == 0 ? 90 : 128,
                   CVPixelBufferGetBytesPerRowOfPlane(img, plane) * CVPixelBufferGetHeightOfPlane(img, plane))
        }
        CVPixelBufferUnlockBaseAddress(img, [])
        var out: CMSampleBuffer?
        let done = expectation(description: "codificado")
        let props = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        let st = VTCompressionSessionEncodeFrame(s, imageBuffer: img, presentationTimeStamp: .zero, duration: .invalid,
                                                 frameProperties: props, infoFlagsOut: nil) { status, _, sb in
            if status == noErr { out = sb }
            done.fulfill()
        }
        guard st == noErr else { throw XCTSkip("codificador H.264 recusou o quadro (\(st))") }
        VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
        wait(for: [done], timeout: 5)
        let sb = try XCTUnwrap(out)
        let fmt = try XCTUnwrap(CMSampleBufferGetFormatDescription(sb))

        var d = Data()
        let start: [UInt8] = [0, 0, 0, 1]
        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                           parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        for i in 0..<count {
            var ptr: UnsafePointer<UInt8>?; var len = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &ptr,
                                                               parameterSetSizeOut: &len, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            d.append(contentsOf: start); d.append(ptr!, count: len)
        }
        let bb = try XCTUnwrap(CMSampleBufferGetDataBuffer(sb))
        var total = 0; var base: UnsafeMutablePointer<Int8>?
        CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &total, dataPointerOut: &base)
        let raw = UnsafeRawPointer(try XCTUnwrap(base))
        var off = 0
        while off + 4 <= total {                      // AVCC (4 bytes de tamanho) → Annex B
            let n = Int(raw.loadUnaligned(fromByteOffset: off, as: UInt32.self).bigEndian)
            d.append(contentsOf: start); d.append(raw.advanced(by: off + 4).assumingMemoryBound(to: UInt8.self), count: n)
            off += 4 + n
        }
        XCTAssertGreaterThanOrEqual(count, 2)          // SPS + PPS, como no quadro IDR do moonlight-common-c
        return d
    }
}

final class PCMRingTests: XCTestCase {
    func testWriteReadDeinterleavesAndScales() {
        let r = PCMRing(channels: 2, capacity: 16, maxFrames: 16, targetFrames: 8)
        let pcm: [Int16] = [16384, -16384, 32767, 0]
        pcm.withUnsafeBufferPointer { r.write($0.baseAddress!, frames: 2) }
        var l = [Float](repeating: 9, count: 3), rr = [Float](repeating: 9, count: 3)
        let n = l.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in r.read(into: [lp.baseAddress!, rp.baseAddress!], frames: 3) } }
        XCTAssertEqual(n, 2)
        XCTAssertEqual(l, [0.5, Float(32767) / 32768, 0])        // 3º quadro: silêncio (faltou)
        XCTAssertEqual(rr, [-0.5, 0, 0])
        XCTAssertEqual(r.underruns, 1)
    }

    func testPrimingWaitsForReserveAndRefillsAfterEmptying() {
        let r = PCMRing(channels: 1, capacity: 64, maxFrames: 64, targetFrames: 32, primeFrames: 4)
        var out = [Float](repeating: 9, count: 2)
        let one: [Int16] = [16384, 16384, 16384]
        one.withUnsafeBufferPointer { r.write($0.baseAddress!, frames: 3) }
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { r.read(into: [$0.baseAddress!], frames: 2) }, 0)   // 3 < 4: silêncio
        XCTAssertEqual(out, [0, 0])
        one.withUnsafeBufferPointer { r.write($0.baseAddress!, frames: 1) }                                       // 4: toca
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { r.read(into: [$0.baseAddress!], frames: 2) }, 2)
        XCTAssertEqual(out, [0.5, 0.5])
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { r.read(into: [$0.baseAddress!], frames: 2) }, 2)  // esvaziou
        one.withUnsafeBufferPointer { r.write($0.baseAddress!, frames: 2) }                                       // 2 < 4: espera
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { r.read(into: [$0.baseAddress!], frames: 2) }, 0)
    }

    func testExcessIsDroppedDownToTarget() {
        let r = PCMRing(channels: 1, capacity: 100, maxFrames: 10, targetFrames: 4)
        let pcm = (0..<12).map { Int16($0 * 1000) }
        pcm.withUnsafeBufferPointer { r.write($0.baseAddress!, frames: 12) }
        XCTAssertEqual(r.available, 4)                            // ficam os 4 mais recentes
        XCTAssertEqual(r.dropped, 8)
        var out = [Float](repeating: 0, count: 4)
        out.withUnsafeMutableBufferPointer { _ = r.read(into: [$0.baseAddress!], frames: 4) }
        XCTAssertEqual(out, [8000, 9000, 10000, 11000].map { Float($0) / 32768 })
    }
}

private final class RecordingSink: StreamInputSink {
    var calls: [String] = []
    var touchResult: Int32 = 0
    func mouseMove(dx: Int16, dy: Int16) { calls.append("move \(dx) \(dy)") }
    func mousePosition(x: Int16, y: Int16, width: Int16, height: Int16) { calls.append("pos \(x) \(y) \(width) \(height)") }
    func mouseButton(down: Bool, button: Int32) { calls.append("\(down ? "down" : "up") \(button)") }
    func scroll(_ amount: Int16) { calls.append("scroll \(amount)") }
    func touch(type: UInt8, id: UInt32, x: Float, y: Float, pressure: Float) -> Int32 { calls.append("touch \(type) \(id) \(x) \(y)"); return touchResult }
}

final class StreamMouseTests: XCTestCase {
    private func ev(_ a: StreamTouchEvent.Action, _ pts: [(Float, Float)], t: Int64, idx: Int = 0) -> StreamTouchEvent {
        StreamTouchEvent(action: a, index: idx, pointers: pts.enumerated().map { .init(id: UInt32($0.offset), x: $0.element.0, y: $0.element.1, pressure: 1) },
                         viewWidth: 1000, viewHeight: 500, timeMs: t)
    }

    func testAbsoluteMapsToStreamPixelsAndClicks() {
        let s = RecordingSink()
        let m = StreamMouse(sink: s, mode: 0, streamWidth: 1920, streamHeight: 1080)
        m.handle(ev(.down, [(500, 250)], t: 0))
        m.handle(ev(.up, [(1000, 500)], t: 50))
        XCTAssertEqual(s.calls, ["pos 960 540 1920 1080", "down 1", "pos 1919 1079 1920 1080", "up 1"])
    }

    func testTouchpadTapIsLeftClickAndMoveUsesSensitivity() {
        let s = RecordingSink()
        let m = StreamMouse(sink: s, mode: 1, streamWidth: 1920, streamHeight: 1080)
        m.handle(ev(.down, [(100, 100)], t: 0))
        m.handle(ev(.up, [(100, 100)], t: 100))
        XCTAssertEqual(s.calls, ["down 1", "up 1"])
        s.calls = []
        m.handle(ev(.down, [(100, 100)], t: 1000))
        m.handle(ev(.move, [(110, 95)], t: 1010))                   // 10·1,8 = 18; −5·1,8 = −9
        m.handle(ev(.move, [(110.5, 95)], t: 1020))                 // 0,9: acumula, não envia
        m.handle(ev(.move, [(111, 95)], t: 1030))                   // 0,9 + 0,9 = 1,8 → 1 (resto 0,8)
        m.handle(ev(.up, [(111, 95)], t: 1040))                     // moveu: sem clique
        XCTAssertEqual(s.calls, ["move 18 -9", "move 1 0"])
    }

    func testTouchpadTwoFingerTapIsRightClickAndHoldDrags() {
        let s = RecordingSink()
        let m = StreamMouse(sink: s, mode: 1, streamWidth: 1920, streamHeight: 1080)
        m.handle(ev(.down, [(100, 100)], t: 0))
        m.handle(ev(.pointerDown, [(100, 100), (200, 100)], t: 20, idx: 1))
        m.handle(ev(.pointerUp, [(100, 100), (200, 100)], t: 80, idx: 1))
        m.handle(ev(.up, [(100, 100)], t: 100))
        XCTAssertEqual(s.calls, ["down 3", "up 3"])
        s.calls = []
        m.handle(ev(.down, [(100, 100)], t: 1000))
        m.handle(ev(.move, [(100, 100)], t: 1500))                  // parado mais de 450 ms: começa a arrastar
        m.handle(ev(.up, [(100, 100)], t: 1600))
        XCTAssertEqual(s.calls, ["down 1", "up 1"])
    }

    func testNativeTouchFallsBackToAbsoluteWhenUnsupported() {
        let s = RecordingSink(); s.touchResult = -5501
        let m = StreamMouse(sink: s, mode: 2, streamWidth: 1920, streamHeight: 1080)
        var msg: String?
        m.onMessage = { msg = $0 }
        m.handle(ev(.down, [(250, 125)], t: 0))
        XCTAssertEqual(s.calls, ["touch 1 0 0.25 0.25"])
        XCTAssertTrue(m.touchUnsupported); XCTAssertEqual(m.mode, 0); XCTAssertNotNil(msg)
        m.handle(ev(.move, [(500, 250)], t: 10))
        XCTAssertEqual(s.calls.last, "pos 960 540 1920 1080")
    }
}

final class StreamPlanTests: XCTestCase {
    func testLaunchResumeQuitAndUnpaired() throws {
        let busy = try ServerInfo(xml: SampleXML.serverInfoApollo)             // currentgame 881448767
        var same = NvApp(); same.appId = 881448767; same.appName = "Desktop"
        var other = NvApp(); other.appId = 5; other.appName = "Outro"
        XCTAssertEqual(StreamLaunchPlan.decide(info: busy, app: same), .resume)
        XCTAssertEqual(StreamLaunchPlan.decide(info: busy, app: other), .quitAndLaunch)
        let free = try ServerInfo(xml: SampleXML.serverInfoApollo.replacingOccurrences(of: "SUNSHINE_SERVER_BUSY", with: "SUNSHINE_SERVER_FREE"))
        if (free.currentGameUUID ?? "").isEmpty { XCTAssertEqual(StreamLaunchPlan.decide(info: free, app: other), .launch) }
        var unpaired = busy; unpaired.pairStatus = false
        if case .fail = StreamLaunchPlan.decide(info: unpaired, app: same) {} else { XCTFail("sem pareamento deveria falhar") }
        XCTAssertNotNil(StreamLaunchPlan.message(forHostCode: 470))
        XCTAssertNil(StreamLaunchPlan.message(forHostCode: 500))
    }

    func testSubnetComparison() {
        let pc = StreamNetwork.ipv4("192.168.25.26")!, phone = StreamNetwork.ipv4("192.168.25.40")!
        let mask = StreamNetwork.ipv4("255.255.255.0")!
        XCTAssertEqual(pc, 0xC0A8_191A)
        XCTAssertTrue(StreamNetwork.sameSubnet(pc, phone, mask: mask))
        XCTAssertFalse(StreamNetwork.sameSubnet(pc, StreamNetwork.ipv4("192.168.26.26")!, mask: mask))
        XCTAssertFalse(StreamNetwork.sameSubnet(pc, phone, mask: 0))
        XCTAssertNil(StreamNetwork.ipv4("pc.local"))
    }

    func testStoreDefaultsMatchAndroid() {
        let suite = "stormvr.stream.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = MoonlightStore(defaults: d, secrets: InMemorySecretStore())
        XCTAssertEqual([s.width, s.height, s.fps, s.bitrateKbps], [1920, 1080, 60, 20000])
        XCTAssertFalse(s.fill); XCTAssertTrue(s.localAudio); XCTAssertEqual(s.mouseMode, 0)
        s.setResolution(1280, 720); s.mouseMode = 7
        XCTAssertEqual(d.integer(forKey: "w"), 1280); XCTAssertEqual(d.integer(forKey: "h"), 720)
        XCTAssertEqual(s.mouseMode, 2)                                         // fora da faixa: limitado
    }
}
