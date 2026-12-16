import XCTest
import AVFoundation
import CoreVideo
import ImageIO
@testable import ANKStudio

/// Pruebas automáticas que se ejecutan en el Mac de GitHub en cada compilación.
final class EngineTests: XCTestCase {

    /// Crea un vídeo de prueba (con fotogramas de colores) sin necesidad de archivos externos.
    static func makeVideo(_ url: URL, w: Int = 640, h: Int = 360, seconds: Int = 3, fps: Int = 30) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h
        ])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<(seconds * fps) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
            let buf = pb!
            CVPixelBufferLockBaseAddress(buf, [])
            memset(CVPixelBufferGetBaseAddress(buf), Int32((i * 7) % 255), CVPixelBufferGetBytesPerRow(buf) * h)
            CVPixelBufferUnlockBaseAddress(buf, [])
            ad.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    func testClipOps() {
        let m = UUID()
        let a = Clip(mediaId: m, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 10, linkedAudio: true)
        let parts = ClipOps.split(a, at: 4)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0].end, 4, accuracy: 1e-9)
        XCTAssertEqual(parts[1].start, 4, accuracy: 1e-9)
        XCTAssertEqual(parts[1].inPoint, 4, accuracy: 1e-9)

        // Sobrescribir en medio: parte el clip de abajo en dos
        var clips = [a, Clip(mediaId: m, track: 0, isAudioOnly: false, start: 3, inPoint: 0, outPoint: 2, linkedAudio: false)]
        let top = clips[1].id
        ClipOps.resolveOverlaps(&clips, priority: [top])
        XCTAssertEqual(clips.count, 3)
        let others = clips.filter { $0.id != top }.sorted { $0.start < $1.start }
        XCTAssertEqual(others[0].end, 3, accuracy: 1e-9)
        XCTAssertEqual(others[1].start, 5, accuracy: 1e-9)
        XCTAssertEqual(others[1].inPoint, 5, accuracy: 1e-9)

        // Insertar empuja lo que hay detrás
        var c2 = [a]
        let ins = Clip(mediaId: m, track: 0, isAudioOnly: false, start: 2, inPoint: 0, outPoint: 3, linkedAudio: false)
        ClipOps.rippleInsert(&c2, at: 2, length: 3, like: ins)
        XCTAssertEqual(c2.count, 2)
        XCTAssertEqual(c2.sorted { $0.start < $1.start }[1].start, 5, accuracy: 1e-9)

        // Eliminar cerrando hueco
        var c3 = [Clip(mediaId: m, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 2, linkedAudio: false),
                  Clip(mediaId: m, track: 0, isAudioOnly: false, start: 2, inPoint: 0, outPoint: 2, linkedAudio: false)]
        ClipOps.rippleDelete(&c3, removing: [c3[0].id])
        XCTAssertEqual(c3.count, 1)
        XCTAssertEqual(c3[0].start, 0, accuracy: 1e-9)

        // Pistas distintas no se pisan
        var c4 = [a, Clip(mediaId: m, track: 1, isAudioOnly: false, start: 3, inPoint: 0, outPoint: 2, linkedAudio: false)]
        ClipOps.resolveOverlaps(&c4, priority: [c4[1].id])
        XCTAssertEqual(c4.count, 2)
    }

    func testTimecode() {
        XCTAssertEqual(tc(0, fps: 30), "00:00:00:00")
        XCTAssertEqual(tc(61.5, fps: 30), "00:01:01:15")
        XCTAssertEqual(tc(3725, fps: 25, short: true), "1:02:05")
    }

    func testBuildAndExport() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ankstudio-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let src = dir.appendingPathComponent("prueba.mov")
        try await Self.makeVideo(src)

        let (item, lm) = try await MediaLoader.load(src)
        XCTAssertTrue(item.hasVideo)
        XCTAssertEqual(item.duration, 3, accuracy: 0.05)
        XCTAssertEqual(item.width, 640)

        // Dos clips: V1 0–2 s y V2 1–3.5 s (con hueco al final de V1)
        let c1 = Clip(mediaId: item.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 2, linkedAudio: false)
        let c2 = Clip(mediaId: item.id, track: 1, isAudioOnly: false, start: 1, inPoint: 0.5, outPoint: 3, linkedAudio: false)
        let settings = SeqSettings(width: 1280, height: 720, fps: 30)
        let built = CompositionBuilder.build(clips: [c1, c2], loaded: [item.id: lm], settings: settings)
        XCTAssertEqual(built.composition.duration.seconds, 3.5, accuracy: 0.05)
        let vc = try XCTUnwrap(built.videoComposition)
        XCTAssertEqual(vc.renderSize, CGSize(width: 1280, height: 720))

        // Las instrucciones deben cubrir todo sin huecos
        var cursor = CMTime.zero
        for case let ins as AVVideoCompositionInstruction in vc.instructions {
            XCTAssertEqual(ins.timeRange.start.seconds, cursor.seconds, accuracy: 1e-4)
            cursor = ins.timeRange.end
        }
        XCTAssertEqual(cursor.seconds, built.composition.duration.seconds, accuracy: 1e-4)

        let valid = try await vc.isValid(for: built.composition,
                                         timeRange: CMTimeRange(start: .zero, duration: built.composition.duration),
                                         validationDelegate: nil)
        XCTAssertTrue(valid, "La composición de vídeo no es válida")

        // Exportar de verdad a H.264 y ProRes
        for fmt in [ExportFormat.h264, ExportFormat.prores] {
            let out = dir.appendingPathComponent("salida.\(fmt.ext)")
            let s = try XCTUnwrap(AVAssetExportSession(asset: built.composition, presetName: fmt.preset))
            s.outputURL = out
            s.outputFileType = fmt.fileType
            s.videoComposition = built.videoComposition
            await s.export()
            XCTAssertEqual(s.status, .completed, "\(fmt): \(String(describing: s.error))")
            let (exported, _) = try await MediaLoader.load(out)
            XCTAssertEqual(exported.duration, 3.5, accuracy: 0.1)
            XCTAssertEqual(exported.width, 1280)
            XCTAssertEqual(exported.height, 720)
        }

        // Miniaturas y forma de onda no deben fallar con un vídeo sin audio
        XCTAssertEqual(Waveform.peaks(url: src).count, 0)
    }

    func testRotatedFit() {
        var lm = LoadedMedia(asset: AVURLAsset(url: URL(fileURLWithPath: "/dev/null")))
        lm.naturalSize = CGSize(width: 1920, height: 1080)
        lm.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0) // vídeo de móvil en vertical
        let t = CompositionBuilder.fit(lm, 1080, 1920)
        let r = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(t)
        XCTAssertEqual(r.minX, 0, accuracy: 0.5)
        XCTAssertEqual(r.minY, 0, accuracy: 0.5)
        XCTAssertEqual(r.width, 1080, accuracy: 0.5)
        XCTAssertEqual(r.height, 1920, accuracy: 0.5)
    }

    func testSpeedSplitAndCodable() throws {
        let m = UUID()
        var a = Clip(mediaId: m, track: 0, isAudioOnly: false, start: 10, inPoint: 2, outPoint: 8, linkedAudio: true)
        a.speed = 2
        XCTAssertEqual(a.length, 3, accuracy: 1e-9)
        let parts = ClipOps.split(a, at: 11)
        XCTAssertEqual(parts[0].outPoint, 4, accuracy: 1e-9)
        XCTAssertEqual(parts[1].inPoint, 4, accuracy: 1e-9)
        XCTAssertEqual(parts[1].length, 2, accuracy: 1e-9)

        // Proyectos antiguos (sin velocidad ni volumen) se siguen abriendo
        let old = #"{"id":"\#(UUID().uuidString)","mediaId":"\#(m.uuidString)","track":0,"isAudioOnly":false,"start":0,"inPoint":0,"outPoint":3,"linkedAudio":true}"#
        let dec = try JSONDecoder().decode(Clip.self, from: Data(old.utf8))
        XCTAssertEqual(dec.speed, 1)
        XCTAssertEqual(dec.volume, 1)
        let round = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(round, a)
    }

    func testSpeedAndAudioMixComposition() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ankstudio-sp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let src = dir.appendingPathComponent("v.mov")
        try await Self.makeVideo(src)
        let (item, lm) = try await MediaLoader.load(src)
        var c = Clip(mediaId: item.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        c.speed = 2
        var c2 = Clip(mediaId: item.id, track: 0, isAudioOnly: false, start: 1.5, inPoint: 0, outPoint: 1, linkedAudio: false)
        c2.speed = 0.5
        let built = CompositionBuilder.build(clips: [c, c2], loaded: [item.id: lm], settings: SeqSettings(width: 640, height: 360, fps: 30))
        XCTAssertEqual(built.composition.duration.seconds, 3.5, accuracy: 0.05)
        let out = dir.appendingPathComponent("o.mp4")
        let s = try XCTUnwrap(AVAssetExportSession(asset: built.composition, presetName: AVAssetExportPresetHighestQuality))
        s.outputURL = out
        s.outputFileType = .mp4
        s.videoComposition = built.videoComposition
        await s.export()
        XCTAssertEqual(s.status, .completed, "\(String(describing: s.error))")
    }

    func testStillPhoto() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ankstudio-ph-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let png = dir.appendingPathComponent("foto.png")
        let w = 1200, h = 1600
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let img = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let t0 = Date()
        let (item, lm) = try await MediaLoader.load(png)
        print("Foto convertida en \(Date().timeIntervalSince(t0)) s")
        XCTAssertTrue(item.isStill)
        XCTAssertEqual(item.path, png.path)
        XCTAssertEqual(item.width, 1200)
        XCTAssertEqual(item.height, 1600)
        XCTAssertEqual(item.duration, Double(StillMaker.seconds), accuracy: 0.5)
        let size = (try? FileManager.default.attributesOfItem(atPath: lm.asset.url.path)[.size] as? Int) ?? 0
        print("Tamaño del vídeo fijo: \(size / 1024) KB")
        XCTAssertLessThan(size, 60_000_000)

        // Foto de 5 s entre dos tramos, y exportación
        let c = Clip(mediaId: item.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 5, linkedAudio: false)
        let c2 = Clip(mediaId: item.id, track: 0, isAudioOnly: false, start: 5, inPoint: 137, outPoint: 139, linkedAudio: false)
        let built = CompositionBuilder.build(clips: [c, c2], loaded: [item.id: lm], settings: SeqSettings(width: 1080, height: 1920, fps: 30))
        XCTAssertEqual(built.composition.duration.seconds, 7, accuracy: 0.05)
        let out = dir.appendingPathComponent("foto.mp4")
        let s = try XCTUnwrap(AVAssetExportSession(asset: built.composition, presetName: AVAssetExportPresetHighestQuality))
        s.outputURL = out
        s.outputFileType = .mp4
        s.videoComposition = built.videoComposition
        await s.export()
        XCTAssertEqual(s.status, .completed, "\(String(describing: s.error))")

        // Fotograma del medio: debe ser rojo
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        let frame = try await gen.image(at: CMTime(seconds: 6, preferredTimescale: 600)).image
        let px = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        px.draw(frame, in: CGRect(x: -CGFloat(frame.width) / 2, y: -CGFloat(frame.height) / 2,
                                  width: CGFloat(frame.width), height: CGFloat(frame.height)))
        let d = px.data!.assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(d[0], 180)
        XCTAssertLessThan(d[2], 80)
    }
}
