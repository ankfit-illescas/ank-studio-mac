import XCTest
import AVFoundation
import CoreVideo
import ImageIO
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
}
