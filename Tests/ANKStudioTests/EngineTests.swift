import XCTest
import AVFoundation
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
@testable import ANKStudio

/// Pruebas automáticas que se ejecutan en el Mac de GitHub en cada compilación.
final class EngineTests: XCTestCase {

    /// Crea un vídeo de prueba (con fotogramas de colores) sin necesidad de archivos externos.
    static func makeVideo(_ url: URL, w: Int = 640, h: Int = 360, seconds: Int = 3, fps: Int = 30,
                          top: (UInt8, UInt8, UInt8)? = nil, bottom: (UInt8, UInt8, UInt8)? = nil) async throws {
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
            if let top {
                let bot = bottom ?? top
                let bpr = CVPixelBufferGetBytesPerRow(buf)
                let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
                for y in 0..<h {
                    let c = y < h / 2 ? top : bot
                    for x in 0..<w {
                        let o = y * bpr + x * 4
                        base[o] = c.2; base[o + 1] = c.1; base[o + 2] = c.0; base[o + 3] = 255
                    }
                }
            } else {
                memset(CVPixelBufferGetBaseAddress(buf), Int32((i * 7) % 255), CVPixelBufferGetBytesPerRow(buf) * h)
            }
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
        for ins in vc.instructions {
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
        let pk = await Waveform.peaks(url: src)
        XCTAssertEqual(pk.count, 0)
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

    // MARK: Motor de efectos

    /// Color (R,G,B) en un punto de la imagen (fx, fy desde arriba-izquierda, 0…1).
    static func sample(_ img: CGImage, _ fx: Double, _ fy: Double) -> (Int, Int, Int) {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let W = Double(img.width), H = Double(img.height)
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0.5 - W * fx, y: 0.5 - H * (1 - fy), width: W, height: H))
        let d = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return (Int(d[0]), Int(d[1]), Int(d[2]))
    }

    static func frame(_ b: BuiltComp, at t: Double) async throws -> CGImage {
        let gen = AVAssetImageGenerator(asset: b.composition)
        gen.videoComposition = b.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }

    func loadColor(_ name: String, top: (UInt8, UInt8, UInt8), bottom: (UInt8, UInt8, UInt8)? = nil) async throws -> (MediaItem, LoadedMedia) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ankfx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name + ".mov")
        try await Self.makeVideo(url, top: top, bottom: bottom)
        return try await MediaLoader.load(url)
    }

    func testOrientationAndOpacity() async throws {
        let (m, lm) = try await loadColor("rojoazul", top: (230, 20, 20), bottom: (20, 20, 230))
        var c = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        var b = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st)
        var img = try await Self.frame(b, at: 1)
        let top = Self.sample(img, 0.5, 0.2), bot = Self.sample(img, 0.5, 0.8)
        print("arriba \(top) abajo \(bot)")
        XCTAssertGreaterThan(top.0, 180); XCTAssertLessThan(top.2, 80)
        XCTAssertGreaterThan(bot.2, 180); XCTAssertLessThan(bot.0, 80)

        c.motion.opacity = 0.5
        b = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st)
        img = try await Self.frame(b, at: 1)
        let half = Self.sample(img, 0.5, 0.2)
        print("50 % opacidad: \(half)")
        XCTAssertGreaterThan(half.0, 90); XCTAssertLessThan(half.0, 165)

        // Escala al 50 %: la esquina queda negra y el centro mantiene el color
        c.motion = Motion(scale: 0.5)
        b = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st)
        img = try await Self.frame(b, at: 1)
        let corner = Self.sample(img, 0.05, 0.05), mid = Self.sample(img, 0.5, 0.4)
        XCTAssertLessThan(corner.0 + corner.1 + corner.2, 30)
        XCTAssertGreaterThan(mid.0, 180)
    }

    func testTemperatureAndBW() async throws {
        let (m, lm) = try await loadColor("gris", top: (128, 128, 128))
        var c = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        var e = Effect(kind: .color)
        e.values["temperatura"] = 1
        c.effects = [e]
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        let img = try await Self.frame(CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st), at: 1)
        let px = Self.sample(img, 0.5, 0.5)
        print("cálido: \(px)")
        XCTAssertGreaterThan(px.0, px.2 + 10, "temperatura +1 debe ser más cálida (más rojo que azul)")

        let (m2, lm2) = try await loadColor("rojo", top: (230, 30, 30))
        var c2 = Clip(mediaId: m2.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        c2.effects = [Effect(kind: .bw)]
        let img2 = try await Self.frame(CompositionBuilder.build(clips: [c2], loaded: [m2.id: lm2], settings: st), at: 1)
        let g = Self.sample(img2, 0.5, 0.5)
        XCTAssertLessThan(abs(g.0 - g.2), 12, "blanco y negro: \(g)")
    }

    func testAllEffectsRenderAndExport() async throws {
        let (m, lm) = try await loadColor("mix", top: (200, 120, 40), bottom: (30, 90, 200))
        var c = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        c.effects = EffectKind.allCases.map { Effect(kind: $0) }
        c.motion = Motion(scale: 1.1, x: 0.05, y: -0.05, rotation: 5, opacity: 0.9)
        let st = SeqSettings(width: 1280, height: 720, fps: 30)
        let b = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st)
        for t in [0.1, 0.9, 1.7, 2.5] {
            let img = try await Self.frame(b, at: t)
            XCTAssertEqual(img.width, 1280)
        }
        // Cada efecto por separado
        for k in EffectKind.allCases {
            var ck = c
            ck.effects = [Effect(kind: k)]
            ck.motion = Motion()
            _ = try await Self.frame(CompositionBuilder.build(clips: [ck], loaded: [m.id: lm], settings: st), at: 1.2)
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("fx-\(UUID().uuidString).mp4")
        let s = try XCTUnwrap(AVAssetExportSession(asset: b.composition, presetName: AVAssetExportPresetHighestQuality))
        s.outputURL = out
        s.outputFileType = .mp4
        s.videoComposition = b.videoComposition
        let t0 = Date()
        await s.export()
        print("Exportación con todos los efectos (3 s, 720p): \(Date().timeIntervalSince(t0)) s")
        XCTAssertEqual(s.status, .completed, "\(String(describing: s.error))")
    }

    func testTransitions() async throws {
        let (r, lr) = try await loadColor("rojo", top: (230, 20, 20))
        let (bl, lb) = try await loadColor("azul", top: (20, 20, 230))
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        let a = Clip(mediaId: r.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 2, linkedAudio: false)
        var b = Clip(mediaId: bl.id, track: 0, isAudioOnly: false, start: 2, inPoint: 0.5, outPoint: 2.5, linkedAudio: false)
        b.transIn = Transition(kind: .dissolve, duration: 1)
        let loaded = [r.id: lr, bl.id: lb]
        let built = CompositionBuilder.build(clips: [a, b], loaded: loaded, settings: st)
        XCTAssertEqual(built.composition.duration.seconds, 4, accuracy: 0.05)
        let before = Self.sample(try await Self.frame(built, at: 1.2), 0.5, 0.5)
        let mid = Self.sample(try await Self.frame(built, at: 2.0), 0.5, 0.5)
        let after = Self.sample(try await Self.frame(built, at: 2.8), 0.5, 0.5)
        print("antes \(before) mitad \(mid) después \(after)")
        XCTAssertGreaterThan(before.0, 180)
        XCTAssertGreaterThan(after.2, 180)
        XCTAssertGreaterThan(mid.0, 60); XCTAssertGreaterThan(mid.2, 60)

        for k in TransitionKind.allCases {
            var bk = b
            bk.transIn = Transition(kind: k, duration: 1)
            let bb = CompositionBuilder.build(clips: [a, bk], loaded: loaded, settings: st)
            for t in [1.6, 2.0, 2.4] { _ = try await Self.frame(bb, at: t) }
        }

        // Desde negro (sin clip anterior) y salida a negro
        var solo = Clip(mediaId: r.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        solo.transIn = Transition(kind: .dip, duration: 1)
        solo.transOut = Transition(kind: .dissolve, duration: 1)
        let bs = CompositionBuilder.build(clips: [solo], loaded: loaded, settings: st)
        let start = Self.sample(try await Self.frame(bs, at: 0.05), 0.5, 0.5)
        let center = Self.sample(try await Self.frame(bs, at: 1.5), 0.5, 0.5)
        let ending = Self.sample(try await Self.frame(bs, at: 2.95), 0.5, 0.5)
        print("desde negro \(start) centro \(center) final \(ending)")
        XCTAssertLessThan(start.0, 60)
        XCTAssertGreaterThan(center.0, 180)
        XCTAssertLessThan(ending.0, 60)

        // Sin margen de material: sigue funcionando (fundido a negro en el corte)
        let a2 = Clip(mediaId: r.id, track: 0, isAudioOnly: false, start: 0, inPoint: 1, outPoint: 3, linkedAudio: false)
        var b2 = Clip(mediaId: bl.id, track: 0, isAudioOnly: false, start: 2, inPoint: 0, outPoint: 2, linkedAudio: false)
        b2.transIn = Transition(kind: .dissolve, duration: 1)
        let bn = CompositionBuilder.build(clips: [a2, b2], loaded: loaded, settings: st)
        XCTAssertEqual(bn.composition.duration.seconds, 4, accuracy: 0.05)
        for t in [1.6, 1.99, 2.01, 2.4] { _ = try await Self.frame(bn, at: t) }
    }

    func testNesting() async throws {
        let (r, lr) = try await loadColor("rojo", top: (230, 20, 20))
        let (bl, lb) = try await loadColor("azul", top: (20, 20, 230), bottom: (20, 230, 20))
        let loaded = [r.id: lr, bl.id: lb]
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        // Dentro del anidado: rojo en V1 (0–3) y azul/verde en V2 (1–3) a media escala
        let k1 = Clip(mediaId: r.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        var k2 = Clip(mediaId: bl.id, track: 1, isAudioOnly: false, start: 1, inPoint: 0, outPoint: 2, linkedAudio: false)
        k2.motion.scale = 0.5
        var n = Clip(mediaId: Clip.nestMediaID, track: 0, isAudioOnly: false, start: 5, inPoint: 0.5, outPoint: 3, linkedAudio: false)
        n.children = [k1, k2]
        XCTAssertEqual(n.nestDuration, 3, accuracy: 1e-9)
        XCTAssertEqual(n.length, 2.5, accuracy: 1e-9)

        let abs = n.absoluteChildren()
        XCTAssertEqual(abs.count, 2)
        let a1 = abs.first { $0.mediaId == r.id }!
        XCTAssertEqual(a1.start, 5, accuracy: 1e-9)
        XCTAssertEqual(a1.inPoint, 0.5, accuracy: 1e-9)
        XCTAssertEqual(a1.end, 7.5, accuracy: 1e-9)
        let a2 = abs.first { $0.mediaId == bl.id }!
        XCTAssertEqual(a2.start, 5.5, accuracy: 1e-9)

        let b = CompositionBuilder.build(clips: [n], loaded: loaded, settings: st)
        XCTAssertEqual(b.composition.duration.seconds, 7.5, accuracy: 0.05)
        let early = try await Self.frame(b, at: 5.2)
        XCTAssertGreaterThan(Self.sample(early, 0.5, 0.5).0, 180)      // solo rojo
        let later = try await Self.frame(b, at: 6.5)
        XCTAssertGreaterThan(Self.sample(later, 0.5, 0.4).2, 180)      // azul encima, en el centro
        XCTAssertGreaterThan(Self.sample(later, 0.05, 0.05).0, 180)    // rojo alrededor (escala 50 %)

        // Efecto en el anidado: blanco y negro afecta a todo su contenido
        var nb = n
        nb.effects = [Effect(kind: .bw)]
        let bw = Self.sample(try await Self.frame(CompositionBuilder.build(clips: [nb], loaded: loaded, settings: st), at: 6.5), 0.05, 0.05)
        XCTAssertLessThan(Swift.abs(bw.0 - bw.2), 12, "anidado en blanco y negro: \(bw)")

        // Anidado dentro de anidado
        var outer = Clip(mediaId: Clip.nestMediaID, track: 1, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 7.5, linkedAudio: false)
        outer.children = [n]
        let bo = CompositionBuilder.build(clips: [outer], loaded: loaded, settings: st)
        let fo = try await Self.frame(bo, at: 5.2)
        XCTAssertGreaterThan(Self.sample(fo, 0.5, 0.5).0, 180)

        // Guardar y abrir conserva el anidado
        let data = try JSONEncoder().encode(outer)
        let back = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertEqual(back, outer)
        XCTAssertEqual(back.uses(r.id), 1)
    }

    func testKeyframes() async throws {
        let (r, lr) = try await loadColor("rojo", top: (230, 20, 20))
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        var c = Clip(mediaId: r.id, track: 0, isAudioOnly: false, start: 10, inPoint: 1, outPoint: 3, linkedAudio: false)
        // Opacidad animada: 0 al principio del clip, 1 al final
        c.keyframes["m.opacity"] = [Keyframe(t: c.kfTime(10), v: 0), Keyframe(t: c.kfTime(12), v: 1)]
        XCTAssertEqual(c.value("m.opacity", at: c.kfTime(11)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(c.animated(at: 11.5).motion.opacity, 0.75, accuracy: 1e-9)
        // Recortar el principio no mueve las claves (ancladas al material)
        var trimmed = c
        trimmed.start += 0.5
        trimmed.inPoint += 0.5
        XCTAssertEqual(trimmed.value("m.opacity", at: trimmed.kfTime(11)), 0.5, accuracy: 1e-9)
        // Cortar tampoco
        let parts = ClipOps.split(c, at: 11)
        XCTAssertEqual(parts[1].animated(at: 11.5).motion.opacity, 0.75, accuracy: 1e-9)

        let b = CompositionBuilder.build(clips: [c], loaded: [r.id: lr], settings: st)
        let f0 = Self.sample(try await Self.frame(b, at: 10.05), 0.5, 0.5)
        let f1 = Self.sample(try await Self.frame(b, at: 11.95), 0.5, 0.5)
        print("clave inicio \(f0) final \(f1)")
        XCTAssertLessThan(f0.0, 40)
        XCTAssertGreaterThan(f1.0, 180)

        // Clave de un parámetro de efecto
        var e = Effect(kind: .blur)
        e.values["radio"] = 0
        c.effects = [e]
        let key = Clip.fxKey(e.id, "radio")
        c.keyframes = [key: [Keyframe(t: c.kfTime(10), v: 0), Keyframe(t: c.kfTime(12), v: 40)]]
        XCTAssertEqual(c.animated(at: 11).effects[0].v("radio"), 20, accuracy: 1e-9)
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(Clip.self, from: data), c)
    }

    // MARK: Pulse FX

    func testPulseEngineDeterminism() {
        var c = PulseConfig.preset("Golpe deportivo")
        c.events = [PulseEvent(t: 1.0), PulseEvent(t: 2.5, strength: 0.6)]
        c.slideDir = .random
        // Fuera de los golpes: neutro
        XCTAssertTrue(PulseEngine.evaluate(c, master: 1, kt: 0.3).isNeutral)
        XCTAssertTrue(PulseEngine.evaluate(c, master: 1, kt: 1.8).isNeutral)
        // En el pico: activo
        let peak = PulseEngine.evaluate(c, master: 1, kt: 1.0)
        XCTAssertFalse(peak.isNeutral)
        XCTAssertGreaterThan(peak.scale, 1.1)
        // Orden secuencial y aleatorio dan lo mismo
        let times = stride(from: 0.0, through: 3.0, by: 1.0 / 30).map { $0 }
        let seq = times.map { PulseEngine.evaluate(c, master: 1, kt: $0) }
        let shuffled = times.shuffled()
        var rnd: [Double: PulseFrame] = [:]
        for t in shuffled { rnd[t] = PulseEngine.evaluate(c, master: 1, kt: t) }
        for (i, t) in times.enumerated() { XCTAssertEqual(seq[i], rnd[t]) }
        // Activar Blur o Color no cambia la dirección del desplazamiento
        var c2 = c
        c2.blur.on = true
        c2.color.on = true
        for t in times {
            let a = PulseEngine.evaluate(c, master: 1, kt: t), b = PulseEngine.evaluate(c2, master: 1, kt: t)
            XCTAssertEqual(a.slideDX, b.slideDX, accuracy: 1e-12)
            XCTAssertEqual(a.slideDY, b.slideDY, accuracy: 1e-12)
        }
        // Bypass e intensidad cero
        var c3 = c
        c3.bypass = true
        XCTAssertTrue(PulseEngine.evaluate(c3, master: 1, kt: 1.0).isNeutral)
        XCTAssertTrue(PulseEngine.evaluate(c, master: 0, kt: 1.0).isNeutral)
    }

    func testPulseRhythmAndAuto() {
        var c = PulseConfig.preset("Bajo musical")
        c.bpm = 120
        c.division = 1
        let evs = PulseEngine.events(c, from: 0, to: 4)
        XCTAssertGreaterThanOrEqual(evs.count, 8)
        for i in 1..<evs.count { XCTAssertEqual(evs[i].t - evs[i - 1].t, 0.5, accuracy: 1e-9) }   // 500 ms = 15 fotogramas a 30 fps
        XCTAssertEqual((evs[1].t - evs[0].t) * 30, 15, accuracy: 1e-9)

        var a = PulseConfig.preset("Cinta desplazada")
        a.seed = 42
        let e1 = PulseEngine.events(a, from: 0, to: 20)
        let e2 = PulseEngine.events(a, from: 0, to: 20)
        XCTAssertEqual(e1, e2)
        // Ventanas parciales devuelven los mismos golpes (permite saltar en la línea de tiempo)
        let part = PulseEngine.events(a, from: 7, to: 12)
        XCTAssertEqual(part, e1.filter { $0.t >= 7 && $0.t <= 12 })
        XCTAssertGreaterThan(e1.count, 10)
        a.seed = 43
        XCTAssertNotEqual(PulseEngine.events(a, from: 0, to: 20), e1)
        // Frecuencia cero: sin golpes automáticos
        a.frequency = 0
        XCTAssertTrue(PulseEngine.events(a, from: 0, to: 20).isEmpty)
        // Envolvente instantánea ocupa un fotograma
        var z = PulseConfig()
        z.attackMs = 0; z.holdMs = 0; z.releaseMs = 0
        XCTAssertEqual(PulseEngine.envelope(z, 0.01), 1)
        XCTAssertEqual(PulseEngine.envelope(z, 0.05), 0)
    }

    func testPulseRender() async throws {
        let (m, lm) = try await loadColor("rojoazul", top: (230, 20, 20), bottom: (20, 20, 230))
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        var c = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        let plain = try await Self.frame(CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st), at: 0.5)

        var e = Effect(kind: .pulse)
        e.pulse?.events = [PulseEvent(t: 1.5)]
        e.pulse?.light.on = true
        e.pulse?.ev = 1.5
        c.effects = [e]
        let b = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st)
        // Entre golpes: idéntico al original
        let between = try await Self.frame(b, at: 0.5)
        for (fx, fy) in [(0.5, 0.2), (0.5, 0.8), (0.1, 0.1), (0.9, 0.9)] {
            let a = Self.sample(plain, fx, fy), q = Self.sample(between, fx, fy)
            XCTAssertEqual(a.0, q.0); XCTAssertEqual(a.1, q.1); XCTAssertEqual(a.2, q.2)
        }
        // En el golpe: más luz
        let hit = try await Self.frame(b, at: 1.5)
        let hp = Self.sample(hit, 0.5, 0.2), pp = Self.sample(plain, 0.5, 0.2)
        print("golpe \(hp) original \(pp)")
        XCTAssertGreaterThan(hp.0, 200, "el rojo debe seguir siendo rojo y más claro")
        XCTAssertGreaterThan(hp.1 + hp.2, pp.1 + pp.2 + 20)

        // Mezcla cero: idéntico
        var cm0 = c
        cm0.effects[0].values["mezcla"] = 0
        let mix0 = try await Self.frame(CompositionBuilder.build(clips: [cm0], loaded: [m.id: lm], settings: st), at: 1.5)
        XCTAssertEqual(Self.sample(mix0, 0.5, 0.2).0, pp.0)

        // Solo impulsos: transparente (negro sobre el fondo) entre golpes
        var co = c
        co.effects[0].pulse?.output = .onlyPulses
        let only = try await Self.frame(CompositionBuilder.build(clips: [co], loaded: [m.id: lm], settings: st), at: 0.5)
        let o = Self.sample(only, 0.5, 0.2)
        XCTAssertLessThan(o.0 + o.1 + o.2, 10)

        // Todos los presets se renderizan y exportan sin errores
        for name in PulseConfig.presetNames {
            var cp = c
            cp.effects[0].pulse = PulseConfig.preset(name, keeping: e.pulse)
            let bp = CompositionBuilder.build(clips: [cp], loaded: [m.id: lm], settings: st)
            for t in [1.4, 1.5, 1.6, 2.2] { _ = try await Self.frame(bp, at: t) }
        }
        var cp = c
        cp.effects[0].pulse = PulseConfig.preset("Corte lateral", keeping: e.pulse)
        let bp = CompositionBuilder.build(clips: [cp], loaded: [m.id: lm], settings: SeqSettings(width: 1920, height: 1080, fps: 30))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-\(UUID().uuidString).mp4")
        let s = try XCTUnwrap(AVAssetExportSession(asset: bp.composition, presetName: AVAssetExportPresetHighestQuality))
        s.outputURL = out
        s.outputFileType = .mp4
        s.videoComposition = bp.videoComposition
        let t0 = Date()
        await s.export()
        print("Exportación Pulse FX 1080p (3 s): \(Date().timeIntervalSince(t0)) s")
        XCTAssertEqual(s.status, .completed, "\(String(describing: s.error))")

        // Guardar y abrir conserva la configuración
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(cp))
        XCTAssertEqual(back, cp)
    }

    func testRGBSplitKeepsColors() async throws {
        let (m, lm) = try await loadColor("rojo", top: (230, 20, 20))
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        for k in [EffectKind.rgbSplit, .glitch, .vhs] {
            var c = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
            c.effects = [Effect(kind: k)]
            let img = try await Self.frame(CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st), at: 1)
            let px = Self.sample(img, 0.5, 0.5)
            print("\(k.name): \(px)")
            XCTAssertGreaterThan(px.0, 150, "\(k.name) no debe perder el rojo: \(px)")
            XCTAssertLessThan(px.1, 110)
        }
    }

    // MARK: Títulos FX

    static func brightness(_ img: CGImage) -> Double {
        let w = 64, h = 36
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var sum = 0
        for i in 0..<(w * h) { sum += Int(d[i * 4]) + Int(d[i * 4 + 1]) + Int(d[i * 4 + 2]) }
        return Double(sum) / Double(w * h * 3)
    }

    func testTitles() async throws {
        await BlankStore.shared.prepare()
        XCTAssertNotNil(BlankStore.shared.track)
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        var t = Clip(mediaId: Clip.titleMediaID, track: 1, isAudioOnly: false, start: 1, inPoint: 0, outPoint: 4, linkedAudio: false)
        var spec = TitleSpec.preset("Franja lateral")
        spec.bandColor = RGBA(0.9, 0.1, 0.05, 1)
        t.title = spec
        // Solo un título, sin vídeo debajo
        let b = CompositionBuilder.build(clips: [t], loaded: [:], settings: st)
        if let bt = BlankStore.shared.track {
            print("relleno: \(bt.1.start.seconds) + \(bt.1.duration.seconds) s")
            let probe = AVMutableComposition()
            let pt = probe.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
            do { try pt.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 5, preferredTimescale: 600)), of: bt.0, at: .zero) } catch { print("error insertando relleno: \(error)") }
            print("pistas: \(b.composition.tracks.count) duración prueba \(probe.duration.seconds)")
        }
        XCTAssertEqual(b.composition.duration.seconds, 5, accuracy: 0.05)
        let before = Self.brightness(try await Self.frame(b, at: 0.5))
        let start = Self.brightness(try await Self.frame(b, at: 1.02))
        let mid = Self.brightness(try await Self.frame(b, at: 3))
        print("título: antes \(before) inicio \(start) mitad \(mid)")
        XCTAssertLessThan(before, 1)
        XCTAssertGreaterThan(mid, 4)
        XCTAssertLessThan(start, mid)

        // Todas las plantillas y todas las animaciones se dibujan
        for name in TitleSpec.presetNames {
            var c = t
            c.title = TitleSpec.preset(name)
            let bb = CompositionBuilder.build(clips: [c], loaded: [:], settings: st)
            let img = try await Self.frame(bb, at: 3)
            XCTAssertGreaterThan(Self.brightness(img), 0.3, name)
        }
        for anim in TitleAnim.allCases {
            var c = t
            c.title?.animIn = anim
            c.title?.animOut = anim == .typewriter ? .fade : anim
            let bb = CompositionBuilder.build(clips: [c], loaded: [:], settings: st)
            for tt in [1.1, 1.3, 3.0, 4.8] { _ = try await Self.frame(bb, at: tt) }
        }

        // Título sobre vídeo: el vídeo sigue viéndose
        let (m, lm) = try await loadColor("azul", top: (20, 20, 230))
        let v = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        let bv = CompositionBuilder.build(clips: [v, t], loaded: [m.id: lm], settings: st)
        XCTAssertEqual(bv.composition.duration.seconds, 5, accuracy: 0.05)
        let corner = Self.sample(try await Self.frame(bv, at: 2), 0.95, 0.05)
        XCTAssertGreaterThan(corner.2, 180)

        // Exportación 1080p con título y efecto encima
        var tfx = t
        tfx.effects = [Effect(kind: .glitch)]
        let be = CompositionBuilder.build(clips: [v, tfx], loaded: [m.id: lm], settings: SeqSettings(width: 1920, height: 1080, fps: 30))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("titulo-\(UUID().uuidString).mp4")
        let s = try XCTUnwrap(AVAssetExportSession(asset: be.composition, presetName: AVAssetExportPresetHighestQuality))
        s.outputURL = out
        s.outputFileType = .mp4
        s.videoComposition = be.videoComposition
        await s.export()
        XCTAssertEqual(s.status, .completed, "\(String(describing: s.error))")

        // Proyectos con títulos de versiones anteriores (campos que faltan) se abren
        let partial = #"{"text":"HOLA","size":90}"#
        let dec = try JSONDecoder().decode(TitleSpec.self, from: Data(partial.utf8))
        XCTAssertEqual(dec.text, "HOLA")
        XCTAssertEqual(dec.size, 90)
        XCTAssertEqual(dec.font, TitleSpec().font)
        let round = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(round, t)
    }

    func testFontFolder() throws {
        let candidates = ["/System/Library/Fonts/Supplemental/Impact.ttf", "/System/Library/Fonts/Supplemental/Arial Black.ttf",
                          "/System/Library/Fonts/Supplemental/Courier New.ttf"]
        guard let src = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            throw XCTSkip("No hay tipografías de ejemplo en este Mac")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fonts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: src, toPath: dir.appendingPathComponent("prueba.ttf").path)
        let names = FontLibrary.registerAll(in: dir)
        print("tipografías registradas: \(names)")
        XCTAssertFalse(names.isEmpty)
        var spec = TitleSpec()
        spec.font = names[0]
        let L = TitleRenderer.layers(spec, CGSize(width: 1920, height: 1080))
        XCTAssertNotNil(L.text)
    }

    // MARK: Color Studio

    func testColorMath() {
        let neutral = ColorStudioConfig.neutral()
        // Neutro = identidad
        for c in [(0.0, 0.0, 0.0), (1.0, 1.0, 1.0), (0.2, 0.5, 0.8), (0.9, 0.3, 0.1), (0.5, 0.5, 0.5)] {
            var x = c
            for n in neutral.nodes { x = ColorMath.apply(n, x) }
            XCTAssertEqual(x.0, c.0, accuracy: 1e-6); XCTAssertEqual(x.1, c.1, accuracy: 1e-6); XCTAssertEqual(x.2, c.2, accuracy: 1e-6)
        }
        // El orden importa (exposición y compresión de blancos no conmutan)
        let ev = CSNode(.balance, ["exposicion": 1])
        let wh = CSNode(.basics, ["contraste": 1, "pivote": 0.45])
        let a = ColorMath.apply(wh, ColorMath.apply(ev, (0.5, 0.5, 0.5)))
        let b = ColorMath.apply(ev, ColorMath.apply(wh, (0.5, 0.5, 0.5)))
        XCTAssertGreaterThan(abs(a.0 - b.0), 0.01)
        // Carácter: sombras frías, luces cálidas
        let ch = CSNode(.character, ["caracter": 100, "proteccion": 0])
        let dark = ColorMath.apply(ch, (0.2, 0.2, 0.2)), light = ColorMath.apply(ch, (0.8, 0.8, 0.8))
        XCTAssertGreaterThan(dark.2, dark.0)
        XCTAssertGreaterThan(light.0, light.2)
        // Protección de piel: la piel cambia mucho menos
        let skin = (0.86, 0.62, 0.50)
        let unprot = ColorMath.apply(CSNode(.character, ["caracter": 100, "proteccion": 0]), skin)
        let prot = ColorMath.apply(CSNode(.character, ["caracter": 100, "proteccion": 100]), skin)
        func tintShift(_ x: (Double, Double, Double)) -> Double { abs((x.0 - x.2) - (skin.0 - skin.2)) }
        print("piel sin proteger \(unprot) protegida \(prot)")
        XCTAssertLessThan(tintShift(prot), tintShift(unprot) * 0.6)
        // Unificar tonos alrededor de 0° sin saltos
        let sq = CSNode(.blueSqueeze, ["cantidad": 100, "tono": 0])
        let h1 = ColorMath.toHSV(ColorMath.apply(sq, ColorMath.fromHSV(350, 0.7, 0.8)).0,
                                 ColorMath.apply(sq, ColorMath.fromHSV(350, 0.7, 0.8)).1,
                                 ColorMath.apply(sq, ColorMath.fromHSV(350, 0.7, 0.8)).2).0
        let h2 = ColorMath.toHSV(ColorMath.apply(sq, ColorMath.fromHSV(10, 0.7, 0.8)).0,
                                 ColorMath.apply(sq, ColorMath.fromHSV(10, 0.7, 0.8)).1,
                                 ColorMath.apply(sq, ColorMath.fromHSV(10, 0.7, 0.8)).2).0
        print("tonos tras unificar: \(h1) \(h2)")
        XCTAssertLessThan(abs(ColorMath.angDist(h1, 0)), 10)
        XCTAssertLessThan(abs(ColorMath.angDist(h2, 0)), 10)
        // Todas las recetas conservan la corrección del plano
        var base = ColorStudioConfig.neutral()
        if let i = base.nodes.firstIndex(where: { $0.kind == .balance }) { base.nodes[i].params["exposicion"] = 0.7 }
        for name in ColorStudioConfig.recipeNames {
            let (r, _) = ColorStudioConfig.recipe(name, keeping: base)
            XCTAssertEqual(r.node(.balance)?.v("exposicion"), 0.7, name)
        }
        // LUT identidad
        var txt = "LUT_3D_SIZE 2\n"
        for b in 0...1 { for g in 0...1 { for r in 0...1 { txt += "\(r) \(g) \(b)\n" } } }
        let lut = try! LUTStore.parse(txt)
        let o = lut.sample(0.3, 0.6, 0.9)
        XCTAssertEqual(o.0, 0.3, accuracy: 1e-6); XCTAssertEqual(o.1, 0.6, accuracy: 1e-6); XCTAssertEqual(o.2, 0.9, accuracy: 1e-6)
        XCTAssertThrowsError(try LUTStore.parse("LUT_3D_SIZE 3\n0 0 0\n"))
    }

    func testColorStudioRender() async throws {
        let (m, lm) = try await loadColor("gris", top: (60, 60, 60), bottom: (200, 200, 200))
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        var c = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        let plain = try await Self.frame(CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st), at: 1)
        var e = Effect(kind: .colorStudio)
        c.effects = [e]
        // Neutro: igual que sin efecto (tolerancia de la tabla 3D)
        let neu = try await Self.frame(CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: st), at: 1)
        for (fx, fy) in [(0.5, 0.2), (0.5, 0.8)] {
            let a = Self.sample(plain, fx, fy), b = Self.sample(neu, fx, fy)
            XCTAssertLessThan(abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2), 6, "neutro \(a) vs \(b)")
        }
        // ANKFIT Acero: sombras más frías, luces más cálidas
        let (cfg, strength) = ColorStudioConfig.recipe("ANKFIT Acero", keeping: e.studio)
        e.studio = cfg
        e.values["fuerza"] = strength
        var cr = c
        cr.effects = [e]
        let graded = try await Self.frame(CompositionBuilder.build(clips: [cr], loaded: [m.id: lm], settings: st), at: 1)
        let sh = Self.sample(graded, 0.5, 0.2), hl = Self.sample(graded, 0.5, 0.8)
        print("Acero sombras \(sh) luces \(hl)")
        XCTAssertGreaterThan(sh.2, sh.0)
        XCTAssertGreaterThan(hl.0, hl.2)
        // Fuerza cero = original
        var c0 = cr
        c0.effects[0].values["fuerza"] = 0
        let zero = try await Self.frame(CompositionBuilder.build(clips: [c0], loaded: [m.id: lm], settings: st), at: 1)
        XCTAssertEqual(Self.sample(zero, 0.5, 0.2).2, Self.sample(plain, 0.5, 0.2).2)
        // Todas las recetas se dibujan y exportan; la previsualización coincide con el render
        for name in ColorStudioConfig.recipeNames {
            var cx = cr
            let (rc, rs) = ColorStudioConfig.recipe(name)
            cx.effects[0].studio = rc
            cx.effects[0].values["fuerza"] = rs
            _ = try await Self.frame(CompositionBuilder.build(clips: [cx], loaded: [m.id: lm], settings: st), at: 1.5)
        }
        let src = try await AVAssetImageGenerator(asset: lm.asset).image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        let pv = try XCTUnwrap(ColorStudio.preview(src, config: cfg, strength: strength, creative: 1))
        let pvs = Self.sample(pv, 0.5, 0.2)
        XCTAssertLessThan(abs(pvs.0 - sh.0) + abs(pvs.2 - sh.2), 12, "Estudio \(pvs) vs render \(sh)")

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("color-\(UUID().uuidString).mp4")
        let bx = CompositionBuilder.build(clips: [cr], loaded: [m.id: lm], settings: SeqSettings(width: 1080, height: 1920, fps: 30))
        let s = try XCTUnwrap(AVAssetExportSession(asset: bx.composition, presetName: AVAssetExportPresetHighestQuality))
        s.outputURL = out
        s.outputFileType = .mp4
        s.videoComposition = bx.videoComposition
        await s.export()
        XCTAssertEqual(s.status, .completed, "\(String(describing: s.error))")
        let (re, _) = try await MediaLoader.load(out)
        XCTAssertEqual(re.width, 1080); XCTAssertEqual(re.height, 1920)
    }

    func testAdjustmentLayer() async throws {
        let (m, lm) = try await loadColor("rojo", top: (230, 20, 20))
        let st = SeqSettings(width: 640, height: 360, fps: 30)
        let v = Clip(mediaId: m.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        var adj = Clip(mediaId: Clip.adjustMediaID, track: 1, isAudioOnly: false, start: 1, inPoint: 0, outPoint: 1, linkedAudio: false)
        adj.isAdjustment = true
        var e = Effect(kind: .colorStudio)
        e.studio?.nodes.insert(CSNode(.bw), at: 0)
        adj.effects = [e]
        var title = Clip(mediaId: Clip.titleMediaID, track: 2, isAudioOnly: false, start: 0, inPoint: 0, outPoint: 3, linkedAudio: false)
        var spec = TitleSpec.preset("Rótulo inferior")
        spec.animIn = .none; spec.animOut = .none
        spec.bandColor = RGBA(0.1, 0.3, 1, 1)
        title.title = spec
        let b = CompositionBuilder.build(clips: [v, adj, title], loaded: [m.id: lm], settings: st)
        let inside = try await Self.frame(b, at: 1.5)
        let outside = try await Self.frame(b, at: 2.5)
        let g = Self.sample(inside, 0.5, 0.2), r = Self.sample(outside, 0.5, 0.2)
        print("capa de ajuste dentro \(g) fuera \(r)")
        XCTAssertLessThan(abs(g.0 - g.2), 12)      // gris dentro del rango
        XCTAssertGreaterThan(r.0, 180)            // rojo fuera
        // El título (por encima) conserva su color azul dentro del rango de la capa de ajuste
        let noAdj = try await Self.frame(CompositionBuilder.build(clips: [v, title], loaded: [m.id: lm], settings: st), at: 1.5)
        var found = false
        for yi in stride(from: 0.6, through: 0.98, by: 0.01) {
            for xi in stride(from: 0.0, through: 0.6, by: 0.01) {
                let px = Self.sample(noAdj, xi, yi)
                if px.2 > px.0 + 80 {
                    let q = Self.sample(inside, xi, yi)
                    print("franja azul en (\(xi), \(yi)): sin capa \(px) con capa \(q)")
                    XCTAssertGreaterThan(q.2, q.0 + 60)
                    found = true
                    break
                }
            }
            if found { break }
        }
        XCTAssertTrue(found, "no se encontró la franja del título")
    }

    // MARK: Stable Cam

    /// Vídeo sintético: textura que se desplaza según `offset(frame)` (la cámara se mueve), un cuadrado blanco que
    /// cruza por su cuenta (sujeto) y, opcionalmente, un corte a otro fondo.
    static func makeShaky(_ url: URL, frames: Int, offset: (Int) -> (Int, Int), object: Bool = false,
                          cutAt: Int? = nil, flat: Bool = false) async throws {
        let w = 640, h = 360
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000]
        ])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        func tex(_ x: Int, _ y: Int, _ seed: Int) -> UInt8 {
            let bx = (x &+ 10_000) / 7, by = (y &+ 10_000) / 7
            var hsh = UInt32(truncatingIfNeeded: bx &* 73856093 ^ by &* 19349663 ^ seed &* 83492791)
            hsh = (hsh ^ (hsh >> 13)) &* 1274126177
            let n = Int(hsh & 0xFF)
            let wave = Int(40 * sin(Double(x) * 0.05) + 40 * cos(Double(y) * 0.07))
            return UInt8(max(0, min(255, n / 2 + 64 + wave)))
        }
        for f in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
            let buf = pb!
            CVPixelBufferLockBaseAddress(buf, [])
            let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(buf)
            let (ox, oy) = offset(f)
            let seed = (cutAt != nil && f >= cutAt!) ? 99 : 7
            let objX = 40 + f * 5, objY = 150
            for y in 0..<h {
                for x in 0..<w {
                    var v = flat ? 128 : tex(x + ox, y + oy, seed)
                    if object && x >= objX && x < objX + 70 && y >= objY && y < objY + 70 { v = 250 }
                    let o = y * bpr + x * 4
                    base[o] = v; base[o + 1] = v; base[o + 2] = v; base[o + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buf, [])
            ad.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    func testSimConventions() {
        // El contenido se desplaza 10 px a la derecha y el objetivo está quieto: la corrección lo mueve 10 a la izquierda
        let P = Sim(tx: 10, ty: 0)
        let C = Sim.identity.compose(P.inverse)
        XCTAssertEqual(C.apply(100, 50).0, 90, accuracy: 1e-9)
        // Composición y descomposición alrededor del centro
        let s = Sim.from(dx: 3, dy: -2, ang: 0.1, ls: log(1.05), cx: 240, cy: 135)
        let pr = s.params(cx: 240, cy: 135)
        XCTAssertEqual(pr.dx, 3, accuracy: 1e-9); XCTAssertEqual(pr.ang, 0.1, accuracy: 1e-9); XCTAssertEqual(exp(pr.ls), 1.05, accuracy: 1e-9)
        let id = s.compose(s.inverse)
        XCTAssertEqual(id.a, 1, accuracy: 1e-9); XCTAssertEqual(id.tx, 0, accuracy: 1e-9)
    }

    func testStabilizer() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let n = 90
        // Paneo continuo de 2 px/fotograma con vibración conocida
        func jitter(_ f: Int) -> (Int, Int) {
            let jx = Int((6 * sin(Double(f) * 1.7) + 3 * sin(Double(f) * 4.3)).rounded())
            let jy = Int((5 * cos(Double(f) * 2.1)).rounded())
            return (jx, jy)
        }
        let panURL = dir.appendingPathComponent("paneo.mov")
        try await Self.makeShaky(panURL, frames: n, offset: { f in let j = jitter(f); return (2 * f + j.0, j.1) }, object: true)
        let (pm, plm) = try await MediaLoader.load(panURL)
        let cfg = StabConfig()
        let t0 = Date()
        let tr = try await StabAnalyzer.analyze(plm, range: 0...pm.duration, cfg: cfg, key: "prueba-paneo") { _ in }
        let secs = Date().timeIntervalSince(t0)
        print(String(format: "Análisis: %d fotogramas %dx%d en %.2f s (%.1f ms/fotograma)", tr.frames.count, tr.width, tr.height, secs, secs / Double(tr.frames.count) * 1000))
        XCTAssertEqual(tr.frames.count, n)
        let k = Double(tr.width) / 640
        // Error de la estimación frente al movimiento real del contenido (la cámara va a +x, el contenido a −x)
        var se = 0.0, cnt = 0
        for f in 1..<n {
            let truthX = -Double((2 * f + jitter(f).0) - (2 * (f - 1) + jitter(f - 1).0)) * k
            let truthY = -Double(jitter(f).1 - jitter(f - 1).1) * k
            let m = tr.frames[f].m
            if f < 14 { print(String(format: "  f%d verdad tx %.2f ty %.2f", f, truthX, truthY)) }
            se += pow(m.tx - truthX, 2) + pow(m.ty - truthY, 2)
            cnt += 1
        }
        let rmsEst = sqrt(se / Double(cnt))
        let dbg = (1..<8).map { f in String(format: "f%d est(%.1f,%.1f) zonas %d", f, tr.frames[f].m.tx, tr.frames[f].m.ty, tr.frames[f].points) }.joined(separator: "; ")
        print(String(format: "Error RMS de la estimación por fotograma: %.3f px de análisis", rmsEst))
        XCTAssertLessThan(rmsEst, 0.6, dbg)

        // Trayectoria: vibración frente al paneo ideal, antes y después
        var c2 = cfg
        c2.smoothness = 40
        c2.framing = .stabilizeOnly
        let r = StabSolver.resolve(tr, c2)
        var before = 0.0, after = 0.0
        var Pacc = Sim.identity
        var ideal = [Double](), measured = [Double](), corrected = [Double]()
        for f in 0..<n {
            if f > 0 { Pacc = tr.frames[f].m.compose(Pacc) }
            let idealX = -Double(2 * f) * k                       // contenido con el paneo perfecto
            let measX = Pacc.apply(Double(tr.width) / 2, Double(tr.height) / 2).0 - Double(tr.width) / 2
            let corrX = r.transforms[f].compose(Pacc).apply(Double(tr.width) / 2, Double(tr.height) / 2).0 - Double(tr.width) / 2
            ideal.append(idealX); measured.append(measX); corrected.append(corrX)
        }
        // Temblor = aceleración fotograma a fotograma (el paneo ideal tiene aceleración cero)
        for f in 16..<(n - 16) {
            before += pow(measured[f + 1] - 2 * measured[f] + measured[f - 1], 2)
            after += pow(corrected[f + 1] - 2 * corrected[f] + corrected[f - 1], 2)
        }
        let rb = sqrt(before / Double(n - 32)), ra = sqrt(after / Double(n - 32))
        let kept = (corrected[n - 16] - corrected[15]) / (ideal[n - 16] - ideal[15])
        let estKept = (measured[n - 16] - measured[15]) / (ideal[n - 16] - ideal[15])
        print(String(format: "Temblor RMS (aceleración): antes %.2f px, después %.2f px; paneo conservado %.0f %% (medido %.0f %%)", rb, ra, kept * 100, estKept * 100))
        XCTAssertLessThan(ra, rb * 0.25)
        XCTAssertGreaterThan(kept, 0.85)
        XCTAssertLessThan(kept, 1.15)

        // Suavidad 0: devuelve exactamente la fuente
        var c0 = cfg
        c0.smoothness = 0
        let r0 = StabSolver.resolve(tr, c0)
        XCTAssertTrue(r0.transforms.allSatisfy { abs($0.a - 1) < 1e-9 && abs($0.tx) < 1e-9 && abs($0.ty) < 1e-9 })
        XCTAssertEqual(r0.zoom, 1, accuracy: 1e-9)

        // Límite de ampliación: nunca se pasa y avisa de los fotogramas reducidos
        var cz = cfg
        cz.smoothness = 100
        cz.maxZoom = 1.03
        let rz = StabSolver.resolve(tr, cz)
        print("Ampliación con límite 103 %: \(rz.zoom), fotogramas reducidos \(rz.reducedFrames)")
        XCTAssertLessThanOrEqual(rz.zoom, 1.03 + 1e-6)

        // En la composición: se dibuja, y la previsualización usa la misma trayectoria
        var sc = c2
        sc.framing = .cropZoom
        sc.maxZoom = 1.1
        let key = "prueba-paneo-\(UUID().uuidString)"
        var tr2 = tr
        tr2.key = key
        StabStore.shared.put(tr2)
        sc.analysisKey = key
        var clip = Clip(mediaId: pm.id, track: 0, isAudioOnly: false, start: 0, inPoint: 0, outPoint: pm.duration, linkedAudio: false)
        var e = Effect(kind: .stabilize)
        e.stab = sc
        clip.effects = [e]
        let b = CompositionBuilder.build(clips: [clip], loaded: [pm.id: plm], settings: SeqSettings(width: 640, height: 360, fps: 30))
        for t in [0.5, 1.5, 2.5] {
            let img = try await Self.frame(b, at: t)
            let corner = Self.sample(img, 0.01, 0.01)
            XCTAssertGreaterThan(corner.0 + corner.1 + corner.2, 15, "con «recortar y ampliar» no deben verse bordes negros")
        }
    }

    func testStabilizerStillCameraAndCuts() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stab2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 1. Cámara quieta y sujeto en movimiento: el fondo no debe perseguir al sujeto
        let still = dir.appendingPathComponent("quieta.mov")
        try await Self.makeShaky(still, frames: 60, offset: { _ in (0, 0) }, object: true)
        let (sm, slm) = try await MediaLoader.load(still)
        let tr = try await StabAnalyzer.analyze(slm, range: 0...sm.duration, cfg: StabConfig(), key: "quieta") { _ in }
        let maxMove = tr.frames.dropFirst().map { hypot($0.m.tx, $0.m.ty) }.max() ?? 0
        let meanMove = tr.frames.dropFirst().map { hypot($0.m.tx, $0.m.ty) }.reduce(0, +) / Double(tr.frames.count - 1)
        print(String(format: "Cámara quieta con sujeto moviéndose: movimiento estimado medio %.3f px, máximo %.3f px (el sujeto se mueve 3,75 px/fotograma)", meanMove, maxMove))
        XCTAssertLessThan(meanMove, 0.25)
        XCTAssertLessThan(maxMove, 1.0)

        // 2. Corte brusco a otro fondo: se detecta y no se usan puntos del plano anterior
        let cut = dir.appendingPathComponent("corte.mov")
        try await Self.makeShaky(cut, frames: 60, offset: { f in (f % 3, 0) }, cutAt: 30)
        let (cm2, clm) = try await MediaLoader.load(cut)
        let tc = try await StabAnalyzer.analyze(clm, range: 0...cm2.duration, cfg: StabConfig(), key: "corte") { _ in }
        let cuts = tc.frames.enumerated().filter { $0.element.cut && $0.offset > 0 }.map(\.offset)
        print("Cortes detectados en los fotogramas: \(cuts)")
        XCTAssertTrue(cuts.contains(where: { abs($0 - 30) <= 1 }))
        XCTAssertLessThanOrEqual(cuts.count, 2)
        let rc = StabSolver.resolve(tc, StabConfig())
        XCTAssertEqual(rc.cuts, 1)

        // 3. Sin textura: sin saltos de zoom ni matrices inválidas
        let flat = dir.appendingPathComponent("liso.mov")
        try await Self.makeShaky(flat, frames: 30, offset: { _ in (0, 0) }, flat: true)
        let (fm, flm) = try await MediaLoader.load(flat)
        let tf = try await StabAnalyzer.analyze(flm, range: 0...fm.duration, cfg: StabConfig(), key: "liso") { _ in }
        let rf = StabSolver.resolve(tf, StabConfig())
        XCTAssertEqual(rf.zoom, 1, accuracy: 1e-6)
        XCTAssertTrue(rf.transforms.allSatisfy { $0.a.isFinite && $0.tx.isFinite && abs($0.a - 1) < 1e-6 })

        // 4. Cancelar: no deja nada guardado
        let task = Task { try await StabAnalyzer.analyze(clm, range: 0...cm2.duration, cfg: StabConfig(), key: "cancelada") { _ in } }
        task.cancel()
        do {
            _ = try await task.value
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(StabStore.shared.hasTracking("cancelada"))

        // 5. Cámara fija en vídeo vertical
        let vert = dir.appendingPathComponent("vertical.mov")
        try await Self.makeShaky(vert, frames: 40, offset: { f in (Int(4 * sin(Double(f))), Int(3 * cos(Double(f) * 1.3))) })
        let (vm, vlm) = try await MediaLoader.load(vert)
        var fx = StabConfig()
        fx.result = .fixed
        let tv = try await StabAnalyzer.analyze(vlm, range: 0...vm.duration, cfg: fx, key: "fija") { _ in }
        let rv = StabSolver.resolve(tv, fx)
        var Pacc = Sim.identity
        var resid = 0.0
        for f in 0..<tv.frames.count {
            if f > 0 { Pacc = tv.frames[f].m.compose(Pacc) }
            let p = rv.transforms[f].compose(Pacc).apply(Double(tv.width) / 2, Double(tv.height) / 2)
            if f == 0 { continue }
            let p0 = rv.transforms[0].apply(Double(tv.width) / 2, Double(tv.height) / 2)
            resid = max(resid, hypot(p.0 - p0.0, p.1 - p0.1))
        }
        print(String(format: "Cámara fija: desviación máxima del fondo %.2f px de análisis", resid))
        XCTAssertLessThan(resid, 1.5)
    }

    // MARK: Image Studio · Fase 1

    @MainActor
    func px(_ d: ImageDoc, _ x: Int, _ y: Int) -> (Int, Int, Int, Int) { d.sample(CGPoint(x: x, y: y)) ?? (-1, -1, -1, -1) }

    @MainActor
    func testImageMilestone() throws {
        // Pintar en una capa, ocultar parte con máscara, guardar, reabrir y recuperarla
        let d = ImageDoc(name: "Hito", width: 200, height: 100, background: CGColor(gray: 1, alpha: 1))
        let layer = d.addLayer(name: "Pintura")
        var b = BrushSettings()
        b.size = 30; b.hardness = 0.99
        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertTrue(d.beginStroke(at: CGPoint(x: 10, y: 50), color: red, settings: b, erase: false))
        d.strokeTo(CGPoint(x: 190, y: 50))
        d.endStroke()
        XCTAssertGreaterThan(px(d, 50, 50).0, 240); XCTAssertLessThan(px(d, 50, 50).1, 15)
        XCTAssertGreaterThan(px(d, 150, 50).0, 240)
        XCTAssertEqual(px(d, 50, 10).1, 255)                  // fuera del trazo sigue blanco

        // Máscara: negro sobre la mitad izquierda la oculta
        d.addMask()
        XCTAssertTrue(d.editingMask)
        d.makeSelection(path: CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 100), transform: nil), mode: .replace)
        d.fillSelection(nil)                                   // en máscara: negro = ocultar
        d.deselect()
        XCTAssertEqual(px(d, 50, 50).1, 255, "la mitad izquierda debe quedar oculta (blanco del fondo)")
        XCTAssertGreaterThan(px(d, 150, 50).0, 240); XCTAssertLessThan(px(d, 150, 50).1, 15)
        XCTAssertGreaterThan(Img.read(layer.pixels, IRect(x: 50, y: 50, w: 1, h: 1))[3], 200, "los píxeles siguen en la capa")

        // Guardar y reabrir
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hito-\(UUID().uuidString).creankimg")
        try d.save(to: url)
        XCTAssertFalse(d.dirty)
        let r = try ImageDoc.open(url)
        XCTAssertEqual(r.layers.count, 2)
        XCTAssertNotNil(r.layers[1].mask)
        XCTAssertEqual(px(r, 50, 50).1, 255)
        XCTAssertGreaterThan(px(r, 150, 50).0, 240)
        // Recuperar: pintar blanco en la máscara devuelve el rojo
        r.activeID = r.layers[1].id
        r.editingMask = true
        var b2 = BrushSettings()
        b2.size = 60; b2.hardness = 0.99
        r.beginStroke(at: CGPoint(x: 20, y: 50), color: CGColor(gray: 1, alpha: 1), settings: b2, erase: false)
        r.strokeTo(CGPoint(x: 80, y: 50))
        r.endStroke()
        XCTAssertGreaterThan(px(r, 50, 50).0, 240); XCTAssertLessThan(px(r, 50, 50).1, 15)

        // Exportar PNG y JPEG
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("hito-\(UUID().uuidString).png")
        try r.export(.png, to: png)
        let back = try XCTUnwrap(Img.loadImage(png))
        XCTAssertEqual(back.width, 200); XCTAssertEqual(back.height, 100)
        let jpg = FileManager.default.temporaryDirectory.appendingPathComponent("hito-\(UUID().uuidString).jpg")
        try r.export(.jpeg, to: jpg)
        XCTAssertTrue(r.dirty, "exportar no debe quitar el aviso de cambios sin guardar")
    }

    @MainActor
    func testBrushOpacityVsFlowAndUndo() {
        // Opacidad 30 %: ir y volver sin soltar no pasa del 30 %. Flujo 30 %: se acumula.
        func paint(_ opacity: Double, _ flow: Double, lift: Bool) -> Int {
            let d = ImageDoc(name: "P", width: 120, height: 40, background: nil)
            var b = BrushSettings()
            b.size = 20; b.hardness = 0.99; b.opacity = opacity; b.flow = flow; b.spacing = 0.1
            let c = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            d.beginStroke(at: CGPoint(x: 10, y: 20), color: c, settings: b, erase: false)
            d.strokeTo(CGPoint(x: 110, y: 20))
            if lift { d.endStroke(); d.beginStroke(at: CGPoint(x: 110, y: 20), color: c, settings: b, erase: false) }
            d.strokeTo(CGPoint(x: 10, y: 20))
            d.endStroke()
            return px(d, 60, 20).3
        }
        let op = paint(0.3, 1, lift: false), opLift = paint(0.3, 1, lift: true), fl = paint(1, 0.3, lift: false)
        print("alfa: opacidad 30 % ida y vuelta \(op), levantando \(opLift), flujo 30 % \(fl)")
        XCTAssertLessThan(abs(op - 77), 6)            // 0,3 × 255
        XCTAssertGreaterThan(opLift, op + 30)         // dos trazos se suman
        XCTAssertGreaterThan(fl, 150)                 // el flujo se acumula con las impresiones

        // Historial: diez operaciones, deshacer diez = estado inicial exacto; rehacer = estado final
        let d = ImageDoc(name: "H", width: 80, height: 60, background: CGColor(gray: 0.5, alpha: 1))
        let initial = d.composite().flatMap(Img.pngData)
        var b = BrushSettings()
        b.size = 10
        for i in 0..<4 {
            d.beginStroke(at: CGPoint(x: 5 + i * 15, y: 10), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), settings: b, erase: false)
            d.strokeTo(CGPoint(x: 5 + i * 15, y: 50)); d.endStroke()
        }
        d.addLayer()
        d.makeSelection(path: CGPath(rect: CGRect(x: 10, y: 10, width: 30, height: 20), transform: nil), mode: .replace)
        d.fillSelection(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        d.deselect()
        d.beginMove(); d.moveTo(CGSize(width: 7, height: 3)); d.endMove()
        d.duplicateLayer()
        d.addMask()
        let final = d.composite().flatMap(Img.pngData)
        XCTAssertEqual(d.undoStack.count, 11)
        for _ in 0..<11 { d.undo() }
        XCTAssertEqual(d.composite().flatMap(Img.pngData), initial)
        XCTAssertEqual(d.layers.count, 1)
        for _ in 0..<11 { d.redo() }
        XCTAssertEqual(d.composite().flatMap(Img.pngData), final)
    }

    @MainActor
    func testSelectionsAndEraser() {
        let d = ImageDoc(name: "S", width: 200, height: 100, background: CGColor(gray: 1, alpha: 1))
        let l = d.addLayer()
        // Elipse: las esquinas de su caja quedan fuera
        d.makeSelection(path: CGPath(ellipseIn: CGRect(x: 50, y: 10, width: 100, height: 80), transform: nil), mode: .replace)
        d.fillSelection(CGColor(srgbRed: 0, green: 0.5, blue: 0, alpha: 1))
        XCTAssertLessThan(px(d, 100, 50).0, 20)        // centro relleno (verde)
        XCTAssertEqual(px(d, 52, 12).0, 255)            // esquina de la caja sin tocar
        // Restar un rectángulo
        d.makeSelection(path: CGPath(rect: CGRect(x: 0, y: 0, width: 200, height: 100), transform: nil), mode: .replace)
        d.makeSelection(path: CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 100), transform: nil), mode: .subtract)
        d.fillSelection(nil)                            // borra solo la mitad derecha de la capa
        XCTAssertLessThan(px(d, 90, 50).0, 20)          // izquierda conserva el verde
        XCTAssertEqual(px(d, 110, 50).0, 255)           // derecha borrada: se ve el fondo
        // Pintar fuera de la selección no cambia nada
        d.makeSelection(path: CGPath(rect: CGRect(x: 0, y: 0, width: 40, height: 40), transform: nil), mode: .replace)
        var b = BrushSettings()
        b.size = 20
        d.beginStroke(at: CGPoint(x: 100, y: 80), color: CGColor(gray: 0, alpha: 1), settings: b, erase: false)
        d.endStroke()
        XCTAssertEqual(px(d, 100, 80).0, 255)
        d.deselect()
        // Borrador al 50 %
        let d2 = ImageDoc(name: "E", width: 60, height: 60, background: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        var e = BrushSettings()
        e.size = 30; e.hardness = 0.99; e.opacity = 0.5
        d2.beginStroke(at: CGPoint(x: 30, y: 30), color: CGColor(gray: 0, alpha: 1), settings: e, erase: true)
        d2.endStroke()
        XCTAssertLessThan(abs(px(d2, 30, 30).3 - 128), 6)
        _ = l
        // Mover la capa: el contenido se desplaza
        let d3 = ImageDoc(name: "M", width: 100, height: 100, background: nil)
        d3.makeSelection(path: CGPath(rect: CGRect(x: 10, y: 10, width: 10, height: 10), transform: nil), mode: .replace)
        d3.fillSelection(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        d3.deselect()
        d3.beginMove(); d3.moveTo(CGSize(width: 50, height: 30)); d3.endMove()
        XCTAssertEqual(px(d3, 15, 15).3, 0)
        XCTAssertGreaterThan(px(d3, 65, 45).2, 240)
    }

    @MainActor
    func testOpenPhotoWithOrientation() throws {
        // Foto apaisada 300×100 guardada con orientación EXIF 6 (girada): debe abrirse en vertical 100×300
        let ctx = Img.rgba(300, 100)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("exif-\(UUID().uuidString).jpg")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let d = try XCTUnwrap(ImageDoc.fromImage(url))
        XCTAssertEqual(d.width, 100)
        XCTAssertEqual(d.height, 300)
        // Truncado: no debe abrirse ni colgarse
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("mal-\(UUID().uuidString).creankimg")
        try Data("{\"format\":\"x\"".utf8).write(to: bad)
        XCTAssertThrowsError(try ImageDoc.open(bad))
    }

    // MARK: Image Studio · Fase 2

    @MainActor
    func testLayerViaCopyCutAndSelectionMove() {
        let d = ImageDoc(name: "J", width: 100, height: 100, background: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        d.makeSelection(path: CGPath(rect: CGRect(x: 10, y: 20, width: 30, height: 40), transform: nil), mode: .replace)
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 10, y: 20, width: 30, height: 40), "contorno trazado de la máscara")
        XCTAssertTrue(d.selectionContains(CGPoint(x: 15, y: 25)))
        XCTAssertFalse(d.selectionContains(CGPoint(x: 5, y: 25)))
        // Copiar: recorte en su sitio
        let (img, pos) = d.selectedImage(merged: false)!
        XCTAssertEqual(img.width, 30); XCTAssertEqual(img.height, 40); XCTAssertEqual(pos, CGPoint(x: 10, y: 20))
        // ⌘J: capa nueva con solo lo seleccionado
        d.layerVia(cut: false)
        XCTAssertEqual(d.layers.count, 2)
        let top = d.layers[1]
        XCTAssertGreaterThan(Img.read(top.pixels, IRect(x: 20, y: 30, w: 1, h: 1))[3], 250)
        XCTAssertEqual(Img.read(top.pixels, IRect(x: 60, y: 30, w: 1, h: 1))[3], 0)
        // ⇧⌘J: corta del fondo
        d.activeID = d.layers[0].id
        d.layerVia(cut: true)
        XCTAssertEqual(d.layers.count, 3)
        XCTAssertEqual(Img.read(d.layers[0].pixels, IRect(x: 20, y: 30, w: 1, h: 1))[3], 0, "hueco en el fondo")
        d.undo(); d.undo()
        XCTAssertGreaterThan(Img.read(d.layers[0].pixels, IRect(x: 20, y: 30, w: 1, h: 1))[3], 250, "deshacer recupera el fondo")
        // Mover solo el contorno
        let before = d.selection
        d.selection = d.translateSelection(d.selection!, by: CGSize(width: 50, height: 5))
        d.commitSelectionMove(from: before)
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 60, y: 25, width: 30, height: 40))
        XCTAssertTrue(d.selectionContains(CGPoint(x: 65, y: 30)))
        d.undo()
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 10, y: 20, width: 30, height: 40))
    }

    @MainActor
    func testFreeTransform() {
        let d = ImageDoc(name: "T", width: 200, height: 200, background: nil)
        let l = d.addLayer(name: "Cuadro")
        l.pixels.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        l.pixels.fill(CGRect(x: 40, y: 200 - 40 - 20, width: 20, height: 20))       // documento: x 40…60, y 40…60
        d.makeSelection(path: CGPath(rect: CGRect(x: 30, y: 30, width: 40, height: 40), transform: nil), mode: .replace)
        XCTAssertTrue(d.beginTransform())
        XCTAssertEqual(d.transformSession?.box, CGRect(x: 40, y: 40, width: 20, height: 20))
        // Escala ×2 desde la esquina superior izquierda y desplaza +50 en x
        let t = CGAffineTransform(translationX: -40, y: -40).concatenating(CGAffineTransform(scaleX: 2, y: 2))
            .concatenating(CGAffineTransform(translationX: 90, y: 40))
        d.updateTransform(t)
        XCTAssertGreaterThan(px(d, 120, 70).2, 240, "vista previa en directo")
        d.applyTransform()
        XCTAssertNil(d.transformSession)
        XCTAssertGreaterThan(px(d, 95, 45).2, 240); XCTAssertGreaterThan(px(d, 125, 75).2, 240)
        XCTAssertEqual(px(d, 50, 50).3, 0, "el original se ha movido")
        XCTAssertEqual(d.selection?.bounds.minX ?? 0, 70, accuracy: 1.5, "la selección acompaña")
        d.undo()
        XCTAssertGreaterThan(px(d, 50, 50).2, 240)
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 30, y: 30, width: 40, height: 40), "deshacer devuelve también la selección")
        // Cancelar no cambia nada
        XCTAssertTrue(d.beginTransform())
        d.updateTransform(CGAffineTransform(rotationAngle: 0.7))
        d.cancelTransform()
        XCTAssertGreaterThan(px(d, 50, 50).2, 240)
    }

    @MainActor
    func testWandBucketGradientCrop() {
        let d = ImageDoc(name: "W", width: 100, height: 60, background: CGColor(gray: 1, alpha: 1))
        let l = d.layers[0]
        l.pixels.setFillColor(CGColor(srgbRed: 0, green: 0.8, blue: 0, alpha: 1))
        l.pixels.fill(CGRect(x: 10, y: 60 - 10 - 20, width: 20, height: 20))       // verde 10…30
        l.pixels.fill(CGRect(x: 60, y: 60 - 10 - 20, width: 20, height: 20))       // verde 60…80
        d.magicWand(at: CGPoint(x: 15, y: 15), tolerance: 20, contiguous: true, allLayers: false, mode: .replace)
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 10, y: 10, width: 20, height: 20))
        d.magicWand(at: CGPoint(x: 15, y: 15), tolerance: 20, contiguous: false, allLayers: false, mode: .replace)
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 10, y: 10, width: 70, height: 20), "no contiguo: los dos cuadros")
        d.deselect()
        // Bote: rellena solo el cuadro tocado
        d.paintBucket(at: CGPoint(x: 65, y: 15), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), tolerance: 20,
                      contiguous: true, allLayers: false, opacity: 1)
        XCTAssertGreaterThan(px(d, 70, 20).0, 240); XCTAssertLessThan(px(d, 70, 20).1, 20)
        XCTAssertGreaterThan(px(d, 20, 20).1, 190, "el otro cuadro sigue verde")
        XCTAssertEqual(px(d, 50, 50).0, 255, "el fondo no cambia")
        // Degradado negro → blanco en una capa nueva
        d.addLayer(name: "Grad")
        d.gradient(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), kind: .linear,
                   c1: CGColor(gray: 0, alpha: 1), c2: CGColor(gray: 1, alpha: 1), opacity: 1)
        XCTAssertLessThan(px(d, 2, 30).0, 15); XCTAssertGreaterThan(px(d, 97, 30).0, 240)
        XCTAssertEqual(Double(px(d, 50, 30).0), 128, accuracy: 25)
        // Recortar y deshacer
        d.crop(to: CGRect(x: 10, y: 5, width: 40, height: 30))
        XCTAssertEqual(d.width, 40); XCTAssertEqual(d.height, 30)
        XCTAssertLessThan(abs(px(d, 0, 10).0 - Int(Double(10) / 100 * 255)), 20, "el contenido se desplaza con el recorte")
        d.undo()
        XCTAssertEqual(d.width, 100); XCTAssertEqual(d.height, 60)
        XCTAssertLessThan(px(d, 2, 30).0, 15)
        d.redo()
        XCTAssertEqual(d.width, 40)
    }

    @MainActor
    func testLassoPolygonSelection() {
        let d = ImageDoc(name: "L", width: 100, height: 100, background: CGColor(gray: 1, alpha: 1))
        let p = CGMutablePath()
        p.addLines(between: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 10), CGPoint(x: 10, y: 90)])
        p.closeSubpath()
        d.makeSelection(path: p, mode: .replace)
        XCTAssertTrue(d.selectionContains(CGPoint(x: 20, y: 20)))
        XCTAssertFalse(d.selectionContains(CGPoint(x: 80, y: 80)))
        // Restar un cuadro
        d.makeSelection(path: CGPath(rect: CGRect(x: 10, y: 10, width: 20, height: 20), transform: nil), mode: .subtract)
        XCTAssertFalse(d.selectionContains(CGPoint(x: 20, y: 20)))
        XCTAssertTrue(d.selectionContains(CGPoint(x: 40, y: 20)))
        d.invertSelection()
        XCTAssertTrue(d.selectionContains(CGPoint(x: 80, y: 80)))
    }

    @MainActor
    func testCloneAndHeal() {
        // Fondo con rayas verticales de 4 px y una mancha negra en el centro
        let W = 120, H = 80
        let d = ImageDoc(name: "C", width: W, height: H, background: CGColor(gray: 0.8, alpha: 1))
        let l = d.layers[0]
        l.pixels.setFillColor(CGColor(gray: 0.6, alpha: 1))
        for x in stride(from: 0, to: W, by: 8) { l.pixels.fill(CGRect(x: x, y: 0, width: 4, height: H)) }
        l.pixels.setFillColor(CGColor(gray: 0, alpha: 1))
        l.pixels.fillEllipse(in: CGRect(x: 55, y: H - 35 - 10, width: 10, height: 10))   // centro (60, 40)
        XCTAssertLessThan(px(d, 60, 40).0, 20)
        // Corrector puntual sobre la mancha
        var b = BrushSettings(); b.size = 18
        XCTAssertTrue(d.beginHeal(at: CGPoint(x: 60, y: 40), settings: b))
        d.strokeTo(CGPoint(x: 60.5, y: 40))
        d.endStroke()
        let v = px(d, 60, 40).0
        XCTAssertGreaterThan(v, 120, "la mancha desaparece (valor \(v))")
        XCTAssertEqual(d.undoLabel, "Corrector puntual")
        d.undo()
        XCTAssertLessThan(px(d, 60, 40).0, 20)
        // Tampón: copia el negro de la mancha 40 px a la derecha
        d.cloneSource = CGPoint(x: 60, y: 40)
        var cb = BrushSettings(); cb.size = 8; cb.hardness = 0.99
        XCTAssertTrue(d.beginClone(at: CGPoint(x: 100, y: 40), settings: cb, aligned: true, allLayers: false))
        d.endStroke()
        XCTAssertLessThan(px(d, 100, 40).0, 40, "la mancha se ha clonado")
        XCTAssertEqual(d.undoLabel, "Tampón de clonar")
    }

    // MARK: Image Studio · herramientas tipo Photoshop

    @MainActor
    func testPencilHistoryAndMagicEraser() {
        let d = ImageDoc(name: "P", width: 100, height: 60, background: CGColor(gray: 1, alpha: 1))
        var b = BrushSettings(); b.size = 6
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 10, y: 30), kind: .pencil, settings: b, color: CGColor(gray: 0, alpha: 1)))
        d.strokeTo(CGPoint(x: 90, y: 30)); d.endStroke()
        XCTAssertEqual(px(d, 50, 30).0, 0, "lápiz: negro puro")
        let edge = px(d, 50, 33).0
        XCTAssertTrue(edge == 0 || edge == 255, "lápiz sin suavizado (borde \(edge))")
        XCTAssertEqual(d.undoLabel, "Lápiz")
        // Pincel de historia: devuelve el blanco original
        var hb = BrushSettings(); hb.size = 30; hb.hardness = 0.99
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 50, y: 30), kind: .history, settings: hb, color: CGColor(gray: 0, alpha: 1)))
        d.endStroke()
        XCTAssertEqual(px(d, 50, 30).0, 255)
        XCTAssertEqual(px(d, 20, 30).0, 0, "fuera del pincel sigue el trazo")
        // Borrador mágico: borra el blanco contiguo
        d.magicErase(at: CGPoint(x: 50, y: 5), tolerance: 10, contiguous: true, allLayers: false)
        XCTAssertEqual(px(d, 50, 5).3, 0)
        XCTAssertEqual(px(d, 20, 30).3, 255, "el trazo negro se queda")
    }

    @MainActor
    func testRetouchBrushes() {
        let d = ImageDoc(name: "R", width: 80, height: 80, background: CGColor(srgbRed: 0.8, green: 0.2, blue: 0.2, alpha: 1))
        let l = d.layers[0]
        l.pixels.setFillColor(CGColor(gray: 1, alpha: 1))
        for x in stride(from: 0, to: 80, by: 4) { l.pixels.fill(CGRect(x: x, y: 0, width: 2, height: 80)) }
        func variance() -> Double {
            let v = (30..<50).map { Double(px(d, $0, 40).1) }
            let m = v.reduce(0, +) / Double(v.count)
            return v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)
        }
        var b = BrushSettings(); b.size = 40; b.hardness = 0.99; b.flow = 1
        let v0 = variance()
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 40, y: 40), kind: .blur, settings: b, color: CGColor(gray: 0, alpha: 1)))
        d.endStroke()
        XCTAssertLessThan(variance(), v0 * 0.3, "desenfocar suaviza las rayas")
        d.undo()
        // Sobreexponer aclara, subexponer oscurece, esponja quita color
        let r0 = px(d, 43, 70)
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 41, y: 70), kind: .dodge, settings: b, color: CGColor(gray: 0, alpha: 1)))
        d.endStroke()
        XCTAssertGreaterThan(px(d, 43, 70).1, r0.1)
        d.undo()
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 41, y: 70), kind: .burn, settings: b, color: CGColor(gray: 0, alpha: 1)))
        d.endStroke()
        XCTAssertLessThan(px(d, 43, 70).0, r0.0)
        d.undo()
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 41, y: 70), kind: .sponge, settings: b, color: CGColor(gray: 0, alpha: 1), sponge: .desaturate))
        d.endStroke()
        let g = px(d, 43, 70)
        XCTAssertLessThan(abs(g.0 - g.1), abs(r0.0 - r0.1) / 3, "esponja: casi gris")
        d.undo()
        // Dedo: arrastra el blanco de la columna 40 hacia la derecha
        XCTAssertEqual(px(d, 41, 20).1, 255)
        XCTAssertTrue(d.beginToolStroke(at: CGPoint(x: 40.5, y: 20), kind: .smudge, settings: { var x = b; x.size = 6; x.spacing = 0.1; return x }(),
                                        color: CGColor(gray: 0, alpha: 1)))
        d.strokeTo(CGPoint(x: 43, y: 20))
        d.endStroke()
        XCTAssertGreaterThan(px(d, 42, 20).1, 80, "el dedo arrastra el blanco sobre el rojo")
        XCTAssertEqual(d.undoLabel, "Dedo")
    }

    @MainActor
    func testQuickMaskAndRowSelection() {
        let d = ImageDoc(name: "Q", width: 60, height: 40, background: CGColor(gray: 1, alpha: 1))
        d.selectRow(10, mode: .replace)
        XCTAssertEqual(d.selection?.bounds, CGRect(x: 0, y: 10, width: 60, height: 1))
        d.selectColumn(5, mode: .add)
        XCTAssertTrue(d.selectionContains(CGPoint(x: 5.5, y: 30)))
        d.deselect()
        d.toggleQuickMask()
        XCTAssertNotNil(d.quickMask)
        // En máscara rápida pintar de blanco sobre negro… primero todo negro con un trazo negro grande
        var b = BrushSettings(); b.size = 200; b.hardness = 0.99
        XCTAssertTrue(d.beginStroke(at: CGPoint(x: 30, y: 20), color: CGColor(gray: 0, alpha: 1), settings: b, erase: false))
        d.endStroke()
        var w = BrushSettings(); w.size = 10; w.hardness = 0.99
        XCTAssertTrue(d.beginStroke(at: CGPoint(x: 30, y: 20), color: CGColor(gray: 1, alpha: 1), settings: w, erase: false))
        d.endStroke()
        XCTAssertEqual(d.undoLabel, "Máscara rápida")
        XCTAssertEqual(px(d, 5, 5).0, 255, "la imagen no se pinta en máscara rápida")
        d.toggleQuickMask()
        XCTAssertNil(d.quickMask)
        XCTAssertTrue(d.selectionContains(CGPoint(x: 30, y: 20)))
        XCTAssertFalse(d.selectionContains(CGPoint(x: 5, y: 5)))
    }

    @MainActor
    func testTextAndShapeLayers() throws {
        let d = ImageDoc(name: "V", width: 300, height: 120, background: CGColor(gray: 1, alpha: 1))
        let spec = TextSpec(text: "HOLA", font: "Helvetica-Bold", size: 60, color: ImgRGBA(r: 1, g: 0, b: 0, a: 1), x: 20, y: 20)
        let t = d.addVectorLayer(.text(spec), name: "HOLA")
        let b = LayerRender.textBounds(spec)
        XCTAssertGreaterThan(b.width, 100); XCTAssertGreaterThan(b.height, 50)
        var red = 0
        for y in Int(b.minY)..<Int(b.maxY) { for x in Int(b.minX)..<Int(b.maxX) where px(d, x, y).0 > 200 && px(d, x, y).1 < 60 { red += 1 } }
        XCTAssertGreaterThan(red, 300, "el texto se dibuja en rojo")
        XCTAssertTrue(d.textLayer(at: CGPoint(x: b.midX, y: b.midY)) === t)
        // No se pinta encima sin rasterizar
        XCTAssertFalse(d.beginStroke(at: CGPoint(x: 50, y: 50), color: CGColor(gray: 0, alpha: 1), settings: BrushSettings(), erase: false))
        // Editar el texto y deshacer
        var s2 = spec; s2.text = "ADIÓS"; s2.size = 30
        d.updateKind(t.id, .text(s2), label: "Editar texto")
        XCTAssertEqual(t.kind.text?.text, "ADIÓS")
        d.undo()
        XCTAssertEqual(t.kind.text?.text, "HOLA")
        // Forma: rectángulo azul con esquinas
        let sh = ShapeSpec(kind: .rect, x: 200, y: 20, w: 80, h: 80, fill: ImgRGBA(r: 0, g: 0, b: 1, a: 1), stroke: nil, radius: 20)
        let sl = d.addVectorLayer(.shape(sh), name: "Rectángulo")
        XCTAssertGreaterThan(px(d, 240, 60).2, 240)
        XCTAssertEqual(px(d, 201, 21).2, 255, "esquina redondeada vacía (fondo blanco)")
        XCTAssertLessThan(px(d, 201, 21).0, 255 + 1)
        // Guardar y abrir mantiene texto y forma editables
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v-\(UUID().uuidString).creankimg")
        try d.save(to: url)
        let r = try ImageDoc.open(url)
        XCTAssertEqual(r.layers[1].kind.text?.text, "HOLA")
        XCTAssertEqual(r.layers[2].kind.shape?.radius, 20)
        // Rasterizar
        d.rasterize(sl.id)
        XCTAssertTrue(sl.isRaster)
        XCTAssertTrue(d.beginStroke(at: CGPoint(x: 240, y: 60), color: CGColor(gray: 0, alpha: 1), settings: BrushSettings(), erase: false))
        d.endStroke()
        d.undo(); d.undo()
        XCTAssertFalse(sl.isRaster, "deshacer devuelve la forma editable")
        // Recortar desplaza el texto
        d.crop(to: CGRect(x: 10, y: 10, width: 200, height: 100))
        XCTAssertEqual(t.kind.text?.x, 10)
    }

    @MainActor
    func testPSDRoundTrip() throws {
        let d = ImageDoc(name: "Capas", width: 120, height: 80, background: CGColor(gray: 1, alpha: 1))
        d.dpi = 300
        let a = d.addLayer(name: "Círculo ñ")
        a.pixels.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
        a.pixels.fillEllipse(in: CGRect(x: 20, y: 20, width: 40, height: 40))
        a.opacity = 0.8
        a.blend = .multiply
        a.offset = CGPoint(x: 10, y: -5)
        let b2 = d.addLayer(name: "Oculta")
        b2.pixels.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); b2.pixels.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        b2.visible = false
        d.activeID = a.id
        d.makeSelection(path: CGPath(rect: CGRect(x: 0, y: 0, width: 60, height: 80), transform: nil), mode: .replace)
        d.addMask()
        d.deselect()
        let before = d.composite()!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("capas-\(UUID().uuidString).psd")
        try d.savePSD(to: url)
        // ImageIO (Vista previa, Finder) entiende el archivo
        let flat = try XCTUnwrap(Img.loadImage(url))
        XCTAssertEqual(flat.width, 120); XCTAssertEqual(flat.height, 80)
        let r = try ImageDoc.openPSD(url)
        XCTAssertEqual(r.layers.count, 3)
        XCTAssertEqual(r.dpi, 300, accuracy: 0.01)
        XCTAssertEqual(r.layers[1].name, "Círculo ñ")
        XCTAssertEqual(r.layers[1].blend, .multiply)
        XCTAssertEqual(r.layers[1].opacity, 0.8, accuracy: 0.01)
        XCTAssertNotNil(r.layers[1].mask)
        XCTAssertFalse(r.layers[2].visible)
        let after = r.composite()!
        // Comparar el resultado combinado
        let c1 = Img.rgba(120, 80), c2 = Img.rgba(120, 80)
        c1.draw(before, in: CGRect(x: 0, y: 0, width: 120, height: 80)); c2.draw(after, in: CGRect(x: 0, y: 0, width: 120, height: 80))
        let d1 = Img.read(c1, IRect(x: 0, y: 0, w: 120, h: 80)), d2 = Img.read(c2, IRect(x: 0, y: 0, w: 120, h: 80))
        var maxDiff = 0
        for i in 0..<d1.count { maxDiff = max(maxDiff, abs(Int(d1[i]) - Int(d2[i]))) }
        XCTAssertLessThanOrEqual(maxDiff, 3, "PSD ida y vuelta idéntico (diferencia \(maxDiff))")
    }

    @MainActor
    func testExportFormats() throws {
        let d = ImageDoc(name: "E", width: 200, height: 100, background: nil)
        let l = d.layers[0]
        l.pixels.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1)); l.pixels.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        var o = ImgExportOptions()
        for f in ImgExportFormat.available where f != .psd {
            o.format = f
            let data = try d.exportData(o)
            XCTAssertGreaterThan(data.count, 50, f.name)
            if f != .pdf {
                let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), f.name)
                let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil), f.name)
                XCTAssertEqual(img.width, 200, f.name)
            }
        }
        o.format = .jpeg
        o.quality = 95; let hi = try d.exportData(o).count
        o.quality = 10; let lo = try d.exportData(o).count
        XCTAssertLessThan(lo, hi, "más calidad, más peso")
        o.format = .png; o.scale = 0.5
        let half = try d.exportData(o)
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(half as CFData, nil)!, 0, nil)?.width, 100)
        XCTAssertTrue(ImgExportFormat.available.contains(.png) && ImgExportFormat.available.contains(.jpeg) && ImgExportFormat.available.contains(.tiff))
    }

    @MainActor
    func testSubjectSelectionRunsOrSkips() throws {
        let d = ImageDoc(name: "S", width: 256, height: 256, background: CGColor(gray: 0.95, alpha: 1))
        d.layers[0].pixels.setFillColor(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1))
        d.layers[0].pixels.fillEllipse(in: CGRect(x: 78, y: 78, width: 100, height: 100))
        do {
            let m = try d.subjectMask()
            XCTAssertEqual(m.width, 256)
        } catch {
            throw XCTSkip("Vision no disponible en esta máquina: \(error.localizedDescription)")
        }
    }

    // MARK: Teleprompter

    func testPrompterFollowsVoice() {
        let sc = PrompterScript("Hola, soy Mariano y hoy os enseño la sentadilla búlgara. Es un ejercicio de pierna muy completo. ¡Vamos allá!")
        XCTAssertEqual(sc.words.count, 19)
        XCTAssertEqual(PrompterScript.normalize("búlgara."), "bulgara")
        // Voz normal: avanza
        XCTAssertEqual(sc.align(recognized: ["hola", "soy", "Mariano"], cursor: 0), 3)
        XCTAssertEqual(sc.align(recognized: ["hola", "soy", "Mariano", "y", "hoy", "os", "enseño"], cursor: 3), 7)
        // Sin tildes ni mayúsculas del reconocedor
        XCTAssertEqual(sc.align(recognized: ["la", "sentadilla", "bulgara"], cursor: 7), 10)
        // Se salta una frase: la encuentra
        XCTAssertEqual(sc.align(recognized: ["vamos", "alla"], cursor: 10), 19)
        // Ruido o palabras sueltas cortas: no se mueve
        XCTAssertNil(sc.align(recognized: ["eh"], cursor: 5))
        XCTAssertNil(sc.align(recognized: ["perro", "gato", "casa"], cursor: 5))
        // Repetir la última palabra no lo hace saltar lejos
        XCTAssertEqual(sc.align(recognized: ["pierna", "muy", "completo"], cursor: 17), 17)
        // Tramos cortos del modo mirada: no cruzan el final de frase
        let r = sc.chunk(at: 8, size: 4)
        XCTAssertEqual(r, 8..<10, "«sentadilla búlgara.» termina la frase")
        XCTAssertEqual(sc.chunk(at: 0, size: 4), 0..<4)
        XCTAssertTrue(Prompter.takeName(Date(timeIntervalSince1970: 0)).hasPrefix("Toma 1970-01-01"))
    }

    func testPrompterExportWithFilter() async throws {
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("toma-\(UUID().uuidString).mov")
        try await EngineTests.makeVideo(src, w: 640, h: 360, seconds: 1, fps: 30, top: (180, 120, 90))
        for (fmt, filter) in [(ExportFormat.h264, "ANKFIT Acero"), (ExportFormat.prores, "Neutro")] {
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("exp-\(UUID().uuidString).\(fmt.ext)")
            let err: String? = await withCheckedContinuation { c in
                DispatchQueue.main.async {
                    PrompterExporter.export(take: src, to: out, format: fmt, filter: filter, strength: 1, progress: { _ in }) { c.resume(returning: $0) }
                }
            }
            XCTAssertNil(err, "\(fmt.rawValue): \(err ?? "")")
            let a = AVURLAsset(url: out)
            let d = try await a.load(.duration)
            XCTAssertEqual(d.seconds, 1, accuracy: 0.1)
            let tr = try await a.loadTracks(withMediaType: .video)
            let size = try await tr.first!.load(.naturalSize)
            XCTAssertEqual(size.width, 640)
        }
    }

    func testPrompterVerticalAndRotation() async throws {
        let full = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        XCTAssertEqual(PrompterFrame.crop(full, aspect: .vertical, framing: 0), CGRect(x: 1313, y: 0, width: 1214, height: 2160))
        XCTAssertEqual(PrompterFrame.crop(full, aspect: .square, framing: -1).minX, 0)
        XCTAssertEqual(PrompterFrame.crop(full, aspect: .wide, framing: 0).size, CGSize(width: 3840, height: 2160))
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("toma-v-\(UUID().uuidString).mov")
        try await EngineTests.makeVideo(src, w: 640, h: 360, seconds: 1, fps: 30, top: (200, 60, 60), bottom: (60, 60, 200))
        for (aspect, rot, expect) in [(PrompterAspect.vertical, 0, CGSize(width: 202, height: 360)),
                                      (PrompterAspect.original, 90, CGSize(width: 360, height: 640)),
                                      (PrompterAspect.portrait, 0, CGSize(width: 288, height: 360))] {
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("v-\(UUID().uuidString).mp4")
            let err: String? = await withCheckedContinuation { c in
                DispatchQueue.main.async {
                    PrompterExporter.export(take: src, to: out, format: .h264, filter: "Neutro", strength: 1, aspect: aspect, rotation: rot,
                                            framing: 0, progress: { _ in }) { c.resume(returning: $0) }
                }
            }
            XCTAssertNil(err)
            let tr = try await AVURLAsset(url: out).loadTracks(withMediaType: .video)
            let size = try await tr.first!.load(.naturalSize)
            XCTAssertEqual(size, expect, "\(aspect.rawValue) \(rot)")
        }
    }

    // MARK: Audio en la línea de tiempo

    static func makeTone(_ url: URL, seconds: Double, aac: Bool) throws {
        try? FileManager.default.removeItem(at: url)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let settings: [String: Any] = aac
            ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000]
            : fmt.settings
        let f = try AVAudioFile(forWriting: url, settings: settings)
        let n = AVAudioFrameCount(44100 * seconds)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
        buf.frameLength = n
        for c in 0..<2 { for i in 0..<Int(n) { buf.floatChannelData![c][i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 44100) } }
        try f.write(from: buf)
    }

    static func rms(_ b: BuiltComp, from t0: Double, to t1: Double) throws -> Double {
        let r = try AVAssetReader(asset: b.composition)
        r.timeRange = CMTimeRange(start: CMTime(seconds: t0, preferredTimescale: 600), end: CMTime(seconds: t1, preferredTimescale: 600))
        let o = AVAssetReaderAudioMixOutput(audioTracks: b.composition.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false
        ])
        o.audioMix = b.audioMix
        r.add(o)
        r.startReading()
        var sum = 0.0, n = 0
        while let sb = o.copyNextSampleBuffer(), let bb = CMSampleBufferGetDataBuffer(sb) {
            var len = 0; var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
            guard let ptr else { continue }
            let f = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            for i in 0..<(len / 4) { sum += Double(f[i] * f[i]); n += 1 }
        }
        return n > 0 ? (sum / Double(n)).squareRoot() : 0
    }

    @MainActor
    func testAudioClipsAreHeard() async throws {
        let dir = FileManager.default.temporaryDirectory
        let wav = dir.appendingPathComponent("tono-\(UUID().uuidString).wav")
        let m4a = dir.appendingPathComponent("tono-\(UUID().uuidString).m4a")
        let mov = dir.appendingPathComponent("muda-\(UUID().uuidString).mov")
        try EngineTests.makeTone(wav, seconds: 2, aac: false)
        try EngineTests.makeTone(m4a, seconds: 2, aac: true)
        try await EngineTests.makeVideo(mov, seconds: 4)
        let (mw, lw) = try await MediaLoader.load(wav)
        let (ma, la) = try await MediaLoader.load(m4a)
        let (mv, lv) = try await MediaLoader.load(mov)
        XCTAssertTrue(mw.hasAudio && !mw.hasVideo); XCTAssertTrue(ma.hasAudio)
        let loaded = [mw.id: lw, ma.id: la, mv.id: lv]
        let set = SeqSettings(width: 640, height: 360, fps: 30)
        func clip(_ m: MediaItem, at t: Double, track: Int) -> Clip {
            Clip(mediaId: m.id, track: track, isAudioOnly: !m.hasVideo, start: t, inPoint: 0, outPoint: m.duration,
                 linkedAudio: m.hasVideo && m.hasAudio)
        }
        // Solo audio
        let a1 = CompositionBuilder.build(clips: [clip(mw, at: 0, track: 0)], loaded: loaded, settings: set)
        let r1 = try EngineTests.rms(a1, from: 0.2, to: 1.8)
        XCTAssertGreaterThan(r1, 0.2, "WAV solo en A1 (rms \(r1))")
        // Vídeo mudo + música en A1 y A2 (empieza en 1 s)
        let b = CompositionBuilder.build(clips: [clip(mv, at: 0, track: 0), clip(ma, at: 1, track: 0), clip(mw, at: 1.5, track: 1)],
                                         loaded: loaded, settings: set)
        let r0 = try EngineTests.rms(b, from: 0.1, to: 0.9)
        let r2 = try EngineTests.rms(b, from: 1.7, to: 2.8)
        XCTAssertLessThan(r0, 0.01, "antes de la música, silencio")
        XCTAssertGreaterThan(r2, 0.2, "música audible con vídeo (rms \(r2))")
        // El reproductor queda listo para sonar
        for built in [a1, b] {
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.videoComposition
            item.audioMix = built.audioMix
            let pl = AVPlayer(playerItem: item)
            var ok = false
            for _ in 0..<100 {
                if item.status == .readyToPlay { ok = true; break }
                if item.status == .failed { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertTrue(ok, "el reproductor no se prepara: \(item.error?.localizedDescription ?? "sin error")")
            _ = pl
        }
    }

    // MARK: Audio Studio

    /// «Voz» sintética: armónicos a 150 Hz que suenan 0,6 s y callan 0,4 s, con ruido de fondo constante y un clic en 1,0 s.
    static func makeNoisyVoice(_ url: URL, seconds: Double = 4, click: Bool = false) throws {
        try? FileManager.default.removeItem(at: url)
        let sr = 48000.0
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let f = try AVAudioFile(forWriting: url, settings: fmt.settings)
        let n = AVAudioFrameCount(sr * seconds)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
        b.frameLength = n
        var seed: UInt64 = 42
        for i in 0..<Int(n) {
            let t = Double(i) / sr
            let on = t.truncatingRemainder(dividingBy: 1) < 0.6
            var v = 0.0
            if on && !click { for h in 1...8 { v += 0.12 / Double(h) * sin(2 * .pi * 150 * Double(h) * t) } }
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = (Double(seed >> 33) / Double(1 << 31) - 1) * 0.02
            var x = Float(v + (click ? 0 : noise))
            if click && i == Int(sr) { x = 0.9 }
            b.floatChannelData![0][i] = x; b.floatChannelData![1][i] = x
        }
        try f.write(from: b)
    }

    func testAudioStudioCleansVoice() throws {
        let dir = FileManager.default.temporaryDirectory
        let src = dir.appendingPathComponent("voz-\(UUID().uuidString).wav")
        try EngineTests.makeNoisyVoice(src)
        var fx = AudioFX.preset("Voz de estudio")
        fx.engine = .spectral
        fx.denoise = 1
        let out = try AudioStudio.process(source: src, fx: fx)
        let a = try AudioStudio.decode(src), b = try AudioStudio.decode(out)
        XCTAssertEqual(a[0].count, b[0].count, "misma duración")
        func snr(_ x: [Float]) -> Double {
            var on = 0.0, off = 0.0, no = 0, nf = 0
            for i in 48000..<(x.count - 4800) {
                let t = Double(i) / 48000
                let ph = t.truncatingRemainder(dividingBy: 1)
                if ph > 0.1 && ph < 0.5 { on += Double(x[i] * x[i]); no += 1 } else if ph > 0.7 && ph < 0.9 { off += Double(x[i] * x[i]); nf += 1 }
            }
            return 10 * log10((on / Double(no)) / max(1e-12, off / Double(nf)))
        }
        let before = snr(a[0]), after = snr(b[0])
        XCTAssertGreaterThan(after - before, 12, "el ruido baja (antes \(before) dB, después \(after) dB)")
        let lufs = AudioStudio.integratedLoudness(b)
        XCTAssertEqual(lufs, -16, accuracy: 1.2, "volumen de podcast (\(lufs) LUFS)")
        let peak = b[0].map { abs($0) }.max() ?? 0
        XCTAssertLessThanOrEqual(peak, 0.9 + 0.01, "techo de −1 dB")
        // La caché devuelve el mismo archivo
        XCTAssertEqual(try AudioStudio.process(source: src, fx: fx), out)
    }

    func testAudioStudioKeepsSync() throws {
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("clic-\(UUID().uuidString).wav")
        try EngineTests.makeNoisyVoice(src, seconds: 2, click: true)
        var fx = AudioFX.preset("Solo volumen y claridad")
        fx.compress = 0.5
        let out = try AudioStudio.process(source: src, fx: fx)
        let b = try AudioStudio.decode(out)[0]
        let idx = b.indices.max { abs(b[$0]) < abs(b[$1]) }!
        XCTAssertEqual(Double(idx) / 48000, 1.0, accuracy: 0.002, "sin desfase con la imagen")
        // IA de voz de Apple: si está en este Mac, procesa sin romper la duración
        if AudioStudio.voiceIsolationAvailable {
            var v = AudioFX.preset("Voz de estudio"); v.engine = .voice
            let vo = try AudioStudio.process(source: src, fx: v)
            XCTAssertEqual(try AudioStudio.decode(vo)[0].count, b.count)
        }
    }

    @MainActor
    func testAudioStudioInTimeline() async throws {
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("tl-\(UUID().uuidString).wav")
        try EngineTests.makeNoisyVoice(src)
        let (m, lm) = try await MediaLoader.load(src)
        var fx = AudioFX.preset("Voz de estudio"); fx.engine = .spectral
        _ = try AudioFXStore.shared.prepare(source: src, fx: fx)
        var c = Clip(mediaId: m.id, track: 0, isAudioOnly: true, start: 0, inPoint: 0, outPoint: m.duration, linkedAudio: false)
        let set = SeqSettings(width: 640, height: 360, fps: 30)
        let plain = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: set)
        c.audioFX = fx
        let clean = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: set)
        // En un silencio de la voz (solo ruido) la versión limpia suena mucho menos
        let n0 = try EngineTests.rms(plain, from: 1.72, to: 1.88), n1 = try EngineTests.rms(clean, from: 1.72, to: 1.88)
        XCTAssertLessThan(n1, n0 * 0.5, "ruido original \(n0), limpio \(n1)")
        // A/B: con «escuchar original» vuelve el sonido de siempre
        c.audioFX?.bypass = true
        let ab = CompositionBuilder.build(clips: [c], loaded: [m.id: lm], settings: set)
        XCTAssertEqual(try EngineTests.rms(ab, from: 1.72, to: 1.88), n0, accuracy: n0 * 0.05)
        // Se guarda con el proyecto
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(Clip.self, from: data).audioFX?.preset, "Voz de estudio")
    }
}
