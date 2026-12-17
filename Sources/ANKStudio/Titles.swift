import Foundation
import AppKit
import CoreText
import CoreImage
import AVFoundation

// MARK: - Títulos FX · modelo

struct RGBA: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

enum TitleAlign: String, Codable, CaseIterable, Identifiable {
    case left, center, right
    var id: String { rawValue }
    var name: String { self == .left ? "Izquierda" : self == .center ? "Centro" : "Derecha" }
}

enum TitleAnim: String, Codable, CaseIterable, Identifiable {
    case none, fade, slideLeft, slideRight, slideUp, slideDown, zoom, pop, typewriter, wipe, blur
    var id: String { rawValue }
    var name: String {
        switch self {
        case .none: return "Ninguna"
        case .fade: return "Fundido"
        case .slideLeft: return "Desde la izquierda"
        case .slideRight: return "Desde la derecha"
        case .slideUp: return "Desde abajo"
        case .slideDown: return "Desde arriba"
        case .zoom: return "Zoom"
        case .pop: return "Golpe (rebote)"
        case .typewriter: return "Máquina de escribir"
        case .wipe: return "Barrido"
        case .blur: return "Desenfoque"
        }
    }
}

struct TitleSpec: Codable, Hashable {
    var version = 1
    var presetName = "Personalizado"
    var text = "TU TEXTO AQUÍ"
    var subtitle = ""
    var font = "HelveticaNeue-CondensedBlack"
    var subFont = "HelveticaNeue-Medium"
    var size = 130.0
    var subSize = 46.0
    var tracking = 0.0
    var slant = 0.0
    var lineSpacing = 1.0
    var uppercase = true
    var align: TitleAlign = .left
    var posX = 0.08
    var posY = 0.72
    // Relleno
    var fillOn = true
    var color = RGBA(1, 1, 1)
    var gradientOn = false
    var color2 = RGBA(0.62, 0.66, 0.74)
    var subColor = RGBA(1, 1, 1, 0.92)
    // Contorno
    var strokeOn = false
    var strokeWidth = 4.0
    var strokeColor = RGBA(0, 0, 0)
    // Sombra
    var shadowOn = true
    var shadowX = 4.0
    var shadowY = 6.0
    var shadowBlur = 10.0
    var shadowColor = RGBA(0, 0, 0, 0.6)
    // Resplandor
    var glowOn = false
    var glowRadius = 18.0
    var glowColor = RGBA(0.2, 0.6, 1, 1)
    // Relieve (bisel)
    var bevelOn = false
    var bevelSize = 4.0
    // Extrusión 3D
    var extrudeOn = false
    var extrudeDepth = 10.0
    var extrudeAngle = 45.0
    var extrudeColor = RGBA(0.12, 0.13, 0.2)
    // Franja
    var bandOn = false
    var bandColor = RGBA(0.02, 0.04, 0.12, 0.88)
    var bandPadX = 40.0
    var bandPadY = 22.0
    var bandSkew = 0.0
    var bandFullWidth = false
    var accentOn = false
    var accentColor = RGBA(1, 0.2, 0.05)
    var accentWidth = 14.0
    // Animación
    var animIn: TitleAnim = .slideLeft
    var inDur = 0.6
    var animOut: TitleAnim = .fade
    var outDur = 0.4

    static let presetNames = ["Franja lateral", "Rótulo inferior", "Impacto", "Metal en relieve", "Neón",
                              "Contorno urbano", "Máquina de escribir", "Titular deportivo"]

    static func preset(_ name: String) -> TitleSpec {
        var s = TitleSpec()
        s.presetName = name
        switch name {
        case "Franja lateral":
            s.text = "ENTRENA DURO"; s.subtitle = "ANKFIT · ILLESCAS"
            s.font = "HelveticaNeue-CondensedBlack"; s.size = 120; s.subSize = 40
            s.bandOn = true; s.accentOn = true; s.bandSkew = -12
            s.posX = 0.07; s.posY = 0.74
            s.animIn = .slideLeft; s.animOut = .slideLeft
        case "Rótulo inferior":
            s.text = "MARIANO HURTADO"; s.subtitle = "Entrenador · ANKFIT"
            s.font = "AvenirNext-Bold"; s.subFont = "AvenirNext-Medium"; s.size = 64; s.subSize = 36
            s.uppercase = true; s.bandOn = true; s.bandColor = RGBA(0.03, 0.06, 0.18, 0.9)
            s.accentOn = true; s.accentColor = RGBA(0.15, 0.35, 1); s.accentWidth = 10
            s.posX = 0.07; s.posY = 0.82; s.shadowOn = false
            s.animIn = .wipe; s.inDur = 0.7; s.animOut = .wipe
        case "Impacto":
            s.text = "SIN EXCUSAS"; s.font = "Impact"; s.size = 210; s.align = .center; s.posX = 0.5; s.posY = 0.5
            s.extrudeOn = true; s.extrudeDepth = 14; s.extrudeColor = RGBA(0.75, 0.08, 0.02)
            s.strokeOn = true; s.strokeWidth = 5
            s.animIn = .pop; s.inDur = 0.45; s.animOut = .zoom; s.outDur = 0.3
        case "Metal en relieve":
            s.text = "FUERZA"; s.font = "Futura-CondensedExtraBold"; s.size = 220; s.align = .center; s.posX = 0.5; s.posY = 0.5
            s.gradientOn = true; s.color = RGBA(0.96, 0.97, 1); s.color2 = RGBA(0.42, 0.46, 0.54)
            s.bevelOn = true; s.bevelSize = 6; s.strokeOn = true; s.strokeWidth = 3; s.strokeColor = RGBA(0.1, 0.1, 0.12)
            s.shadowBlur = 18; s.shadowY = 10
            s.animIn = .zoom; s.inDur = 0.8; s.animOut = .fade
        case "Neón":
            s.text = "NIGHT WOD"; s.font = "AvenirNext-HeavyItalic"; s.size = 150; s.align = .center; s.posX = 0.5; s.posY = 0.5
            s.uppercase = true; s.color = RGBA(0.85, 0.97, 1); s.glowOn = true; s.glowRadius = 26; s.glowColor = RGBA(0.1, 0.65, 1)
            s.strokeOn = true; s.strokeWidth = 3; s.strokeColor = RGBA(0.1, 0.55, 1); s.shadowOn = false
            s.animIn = .blur; s.inDur = 0.7; s.animOut = .fade
        case "Contorno urbano":
            s.text = "STREET\nTRAINING"; s.font = "HelveticaNeue-CondensedBlack"; s.size = 170; s.lineSpacing = 0.9
            s.fillOn = false; s.strokeOn = true; s.strokeWidth = 5; s.strokeColor = RGBA(1, 1, 1); s.shadowOn = false
            s.posX = 0.07; s.posY = 0.5; s.animIn = .slideUp; s.animOut = .slideDown
        case "Máquina de escribir":
            s.text = "DÍA 1 DE 30"; s.subtitle = "Reto de movilidad"; s.font = "Menlo-Bold"; s.subFont = "Menlo-Regular"
            s.size = 90; s.subSize = 38; s.align = .left; s.posX = 0.08; s.posY = 0.3
            s.animIn = .typewriter; s.inDur = 1.4; s.animOut = .fade
        case "Titular deportivo":
            s.text = "PR NUEVO"; s.subtitle = "120 KG · SENTADILLA"; s.font = "AvenirNext-HeavyItalic"; s.subFont = "AvenirNext-DemiBoldItalic"
            s.size = 150; s.subSize = 46; s.slant = 0; s.align = .right; s.posX = 0.93; s.posY = 0.72
            s.bandOn = true; s.bandColor = RGBA(0.85, 0.1, 0.03, 0.95); s.bandSkew = 14; s.accentOn = true; s.accentColor = RGBA(1, 1, 1)
            s.accentWidth = 8; s.animIn = .slideRight; s.animOut = .slideRight
        default:
            break
        }
        return s
    }
}

extension TitleSpec {
    /// Lee proyectos de versiones anteriores aunque falten campos nuevos.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys, _ v: inout T) {
            if let x = try? c.decodeIfPresent(T.self, forKey: k) { v = x }
        }
        g(.version, &version); g(.presetName, &presetName); g(.text, &text); g(.subtitle, &subtitle)
        g(.font, &font); g(.subFont, &subFont); g(.size, &size); g(.subSize, &subSize); g(.tracking, &tracking)
        g(.slant, &slant); g(.lineSpacing, &lineSpacing); g(.uppercase, &uppercase); g(.align, &align)
        g(.posX, &posX); g(.posY, &posY); g(.fillOn, &fillOn); g(.color, &color); g(.gradientOn, &gradientOn)
        g(.color2, &color2); g(.subColor, &subColor); g(.strokeOn, &strokeOn); g(.strokeWidth, &strokeWidth)
        g(.strokeColor, &strokeColor); g(.shadowOn, &shadowOn); g(.shadowX, &shadowX); g(.shadowY, &shadowY)
        g(.shadowBlur, &shadowBlur); g(.shadowColor, &shadowColor); g(.glowOn, &glowOn); g(.glowRadius, &glowRadius)
        g(.glowColor, &glowColor); g(.bevelOn, &bevelOn); g(.bevelSize, &bevelSize); g(.extrudeOn, &extrudeOn)
        g(.extrudeDepth, &extrudeDepth); g(.extrudeAngle, &extrudeAngle); g(.extrudeColor, &extrudeColor)
        g(.bandOn, &bandOn); g(.bandColor, &bandColor); g(.bandPadX, &bandPadX); g(.bandPadY, &bandPadY)
        g(.bandSkew, &bandSkew); g(.bandFullWidth, &bandFullWidth); g(.accentOn, &accentOn)
        g(.accentColor, &accentColor); g(.accentWidth, &accentWidth); g(.animIn, &animIn); g(.inDur, &inDur)
        g(.animOut, &animOut); g(.outDur, &outDur)
    }
}

// MARK: - Carpeta de tipografías

enum FontLibrary {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CreAnk-Te/Tipografías", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static let fontExts = ["ttf", "otf", "ttc", "otc"]

    /// Registra en la app todas las tipografías de la carpeta y devuelve sus nombres (PostScript).
    @discardableResult
    static func registerAll(in dir: URL? = nil) -> [String] {
        let d = dir ?? folder
        guard let items = FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil) else { return [] }
        var names: [String] = []
        for case let url as URL in items where fontExts.contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            if let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] {
                for desc in descs {
                    if let n = CTFontDescriptorCopyAttribute(desc, kCTFontNameAttribute) as? String { names.append(n) }
                }
            }
        }
        return Array(Set(names)).sorted()
    }

    /// Copia tipografías (o el .zip de dafont) a la carpeta y las registra.
    static func importFonts(_ urls: [URL]) -> Int {
        let fm = FileManager.default
        var count = 0
        for u in urls {
            let ext = u.pathExtension.lowercased()
            if ext == "zip" {
                let tmp = fm.temporaryDirectory.appendingPathComponent("fuentes-\(UUID().uuidString)")
                try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                p.arguments = ["-x", "-k", u.path, tmp.path]
                try? p.run()
                p.waitUntilExit()
                if let e = fm.enumerator(at: tmp, includingPropertiesForKeys: nil) {
                    for case let f as URL in e where fontExts.contains(f.pathExtension.lowercased()) && !f.path.contains("__MACOSX") {
                        let dest = folder.appendingPathComponent(f.lastPathComponent)
                        try? fm.removeItem(at: dest)
                        if (try? fm.copyItem(at: f, to: dest)) != nil { count += 1 }
                    }
                }
                try? fm.removeItem(at: tmp)
            } else if fontExts.contains(ext) {
                let dest = folder.appendingPathComponent(u.lastPathComponent)
                try? fm.removeItem(at: dest)
                if (try? fm.copyItem(at: u, to: dest)) != nil { count += 1 }
            }
        }
        registerAll()
        return count
    }

    static func allFontNames() -> [String] {
        NSFontManager.shared.availableFonts.filter { !$0.hasPrefix(".") }.sorted()
    }
}

// MARK: - Relleno para que la composición dure lo que duran los títulos

final class BlankStore: @unchecked Sendable {
    static let shared = BlankStore()
    private let lock = NSLock()
    private var value: (AVAssetTrack, CMTimeRange)?
    private var asset: AVURLAsset?   // hay que conservar el archivo abierto o la pista deja de servir

    var track: (AVAssetTrack, CMTimeRange)? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func prepare() async {
        if track != nil { return }
        do {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let dir = base.appendingPathComponent("CreAnk-Te", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("relleno-v1.mov")
            if !FileManager.default.fileExists(atPath: url.path) {
                let tmp = dir.appendingPathComponent("relleno-tmp.mov")
                try? FileManager.default.removeItem(at: tmp)
                let w = try AVAssetWriter(outputURL: tmp, fileType: .mov)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
                    AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 60]
                ])
                let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
                ])
                w.add(input)
                guard w.startWriting() else { return }
                w.startSession(atSourceTime: .zero)
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
                guard let buf = pb else { return }
                CVPixelBufferLockBaseAddress(buf, [])
                memset(CVPixelBufferGetBaseAddress(buf), 0, CVPixelBufferGetBytesPerRow(buf) * 64)
                CVPixelBufferUnlockBaseAddress(buf, [])
                for i in 0..<600 {
                    while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
                    ad.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 1))
                }
                input.markAsFinished()
                w.endSession(atSourceTime: CMTime(value: 600, timescale: 1))
                await w.finishWriting()
                guard w.status == .completed else { return }
                try FileManager.default.moveItem(at: tmp, to: url)
            }
            let asset = AVURLAsset(url: url)
            guard let t = try await asset.loadTracks(withMediaType: .video).first else { return }
            let r = try await t.load(.timeRange)
            lock.lock()
            self.asset = asset
            value = (t, r)
            lock.unlock()
        } catch {
            return
        }
    }
}

// MARK: - Títulos FX · render

struct TitleLayers {
    let band: CGImage?
    let bandOrigin: CGPoint
    let text: CGImage?
    let textOrigin: CGPoint
    let block: CGRect
    let glyphCount: Int
}

final class TitleCache: @unchecked Sendable {
    static let shared = TitleCache()
    private let lock = NSLock()
    private var store: [String: TitleLayers] = [:]
    private var order: [String] = []

    func get(_ k: String) -> TitleLayers? {
        lock.lock()
        defer { lock.unlock() }
        return store[k]
    }

    func put(_ k: String, _ v: TitleLayers) {
        lock.lock()
        defer { lock.unlock() }
        if store[k] == nil { order.append(k) }
        store[k] = v
        while order.count > 48 { store[order.removeFirst()] = nil }
    }
}

enum TitleRenderer {
    private static func font(_ name: String, _ px: CGFloat) -> CTFont {
        CTFontCreateWithName(name as CFString, max(1, px), nil)
    }

    private static func line(_ s: String, _ f: CTFont, kern: CGFloat) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTKernAttributeName as String): kern
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs) as CFAttributedString)
    }

    /// Prepara las capas (franja y texto) a tamaño de salida. `chars` limita las letras (máquina de escribir).
    static func layers(_ s: TitleSpec, _ size: CGSize, chars: Int = Int.max) -> TitleLayers {
        let key = "\(s.hashValue)|\(Int(size.width))x\(Int(size.height))|\(chars)"
        if let c = TitleCache.shared.get(key) { return c }
        let k = min(size.width, size.height) / 1080
        let W = size.width, H = size.height
        let mainText = s.uppercase ? s.text.uppercased() : s.text
        let f1 = font(s.font, CGFloat(s.size) * k)
        let f2 = font(s.subFont, CGFloat(s.subSize) * k)
        let kern = CGFloat(s.tracking) * k

        struct L { let line: CTLine; let asc: CGFloat; let desc: CGFloat; let width: CGFloat; let sub: Bool }
        var ls: [L] = []
        func addLines(_ text: String, _ f: CTFont, sub: Bool) {
            for t in text.components(separatedBy: "\n") {
                let ln = line(t, f, kern: kern)
                var a: CGFloat = 0, d: CGFloat = 0, lead: CGFloat = 0
                let w = CGFloat(CTLineGetTypographicBounds(ln, &a, &d, &lead))
                ls.append(L(line: ln, asc: a, desc: d, width: w, sub: sub))
            }
        }
        addLines(mainText, f1, sub: false)
        if !s.subtitle.isEmpty { addLines(s.subtitle, f2, sub: true) }

        let gapSub = CGFloat(s.subSize) * k * 0.35
        var blockH: CGFloat = 0
        for (i, l) in ls.enumerated() {
            blockH += (l.asc + l.desc) * (l.sub ? 1 : CGFloat(s.lineSpacing))
            if l.sub && i > 0 && !ls[i - 1].sub { blockH += gapSub }
        }
        let blockW = ls.map(\.width).max() ?? 0
        let ax = CGFloat(s.posX) * W
        let cy = H - CGFloat(s.posY) * H
        let minX: CGFloat = s.align == .left ? ax : s.align == .center ? ax - blockW / 2 : ax - blockW
        let block = CGRect(x: minX, y: cy - blockH / 2, width: blockW, height: blockH)

        // Contornos de las letras como trazados
        let mainPath = CGMutablePath(), subPath = CGMutablePath()
        let shear = CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(s.slant * .pi / 180)), d: 1, tx: 0, ty: 0)
        var y = block.maxY
        var added = 0
        for (i, l) in ls.enumerated() {
            if l.sub && i > 0 && !ls[i - 1].sub { y -= gapSub }
            y -= l.asc
            let lx: CGFloat = s.align == .left ? block.minX : s.align == .center ? block.midX - l.width / 2 : block.maxX - l.width
            let runs = (CTLineGetGlyphRuns(l.line) as? [CTRun]) ?? []
            for run in runs {
                let n = CTRunGetGlyphCount(run)
                guard n > 0 else { continue }
                var glyphs = [CGGlyph](repeating: 0, count: n)
                var pos = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &pos)
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let rf = attrs[kCTFontAttributeName as String].map { $0 as! CTFont } ?? (l.sub ? f2 : f1)
                for j in 0..<n {
                    guard added < chars else { break }
                    added += 1
                    guard let gp = CTFontCreatePathForGlyph(rf, glyphs[j], nil) else { continue }
                    let t = shear.concatenating(CGAffineTransform(translationX: lx + pos[j].x, y: y + pos[j].y))
                    (l.sub ? subPath : mainPath).addPath(gp, transform: t)
                }
            }
            y -= l.desc
            if !l.sub { y -= (l.asc + l.desc) * (CGFloat(s.lineSpacing) - 1) }
        }
        let totalGlyphs = ls.reduce(0) { $0 + CTLineGetGlyphCount($1.line) }

        // ---- Capa de texto
        var textImg: CGImage?
        var textOrigin = CGPoint.zero
        let all = CGMutablePath()
        all.addPath(mainPath)
        all.addPath(subPath)
        if !all.isEmpty {
            let margin = (max(CGFloat(s.strokeOn ? s.strokeWidth : 0), CGFloat(s.glowOn ? s.glowRadius * 2.5 : 0),
                              CGFloat(s.shadowOn ? s.shadowBlur * 2 + max(abs(s.shadowX), abs(s.shadowY)) : 0),
                              CGFloat(s.extrudeOn ? s.extrudeDepth : 0), CGFloat(s.bevelOn ? s.bevelSize : 0)) + 6) * max(k, 0.2)
            let r = all.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin).integral
            textOrigin = r.origin
            if r.width > 0, r.height > 0, r.width < 20000, r.height < 20000,
               let ctx = CGContext(data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.translateBy(x: -r.minX, y: -r.minY)
                ctx.setLineJoin(.round)
                // Extrusión 3D
                if s.extrudeOn && s.extrudeDepth > 0 {
                    let a = s.extrudeAngle * .pi / 180
                    let steps = Int(max(1, s.extrudeDepth * Double(k)))
                    ctx.setFillColor(s.extrudeColor.cg)
                    for i in stride(from: steps, through: 1, by: -1) {
                        let t = CGAffineTransform(translationX: CGFloat(cos(a)) * CGFloat(i), y: -CGFloat(sin(a)) * CGFloat(i))
                        ctx.addPath(mainPath.copy(using: [t]) ?? mainPath)
                        ctx.fillPath()
                    }
                }
                // Resplandor
                if s.glowOn {
                    ctx.saveGState()
                    ctx.setShadow(offset: .zero, blur: CGFloat(s.glowRadius) * k, color: s.glowColor.cg)
                    ctx.setFillColor(s.glowColor.cg)
                    for _ in 0..<2 { ctx.addPath(all); ctx.fillPath() }
                    ctx.restoreGState()
                }
                // Contorno
                if s.strokeOn && s.strokeWidth > 0 {
                    ctx.saveGState()
                    if s.shadowOn && !s.fillOn {
                        ctx.setShadow(offset: CGSize(width: s.shadowX * Double(k), height: -s.shadowY * Double(k)),
                                      blur: CGFloat(s.shadowBlur) * k, color: s.shadowColor.cg)
                    }
                    ctx.setStrokeColor(s.strokeColor.cg)
                    ctx.setLineWidth(CGFloat(s.strokeWidth) * k * (s.fillOn ? 2 : 1))
                    ctx.addPath(all)
                    ctx.strokePath()
                    ctx.restoreGState()
                }
                if s.fillOn {
                    // Sombra + relleno
                    ctx.saveGState()
                    if s.shadowOn {
                        ctx.setShadow(offset: CGSize(width: s.shadowX * Double(k), height: -s.shadowY * Double(k)),
                                      blur: CGFloat(s.shadowBlur) * k, color: s.shadowColor.cg)
                    }
                    ctx.setFillColor(s.color.cg)
                    ctx.addPath(mainPath)
                    ctx.fillPath()
                    ctx.setFillColor(s.subColor.cg)
                    ctx.addPath(subPath)
                    ctx.fillPath()
                    ctx.restoreGState()
                    if s.gradientOn, !mainPath.isEmpty,
                       let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                             colors: [s.color.cg, s.color2.cg] as CFArray, locations: [0, 1]) {
                        let b = mainPath.boundingBoxOfPath
                        ctx.saveGState()
                        ctx.addPath(mainPath)
                        ctx.clip()
                        ctx.drawLinearGradient(grad, start: CGPoint(x: b.midX, y: b.maxY), end: CGPoint(x: b.midX, y: b.minY), options: [])
                        ctx.restoreGState()
                    }
                }
                // Relieve: luz arriba-izquierda, sombra abajo-derecha, dentro de las letras
                if s.bevelOn && s.bevelSize > 0 && !mainPath.isEmpty {
                    let b = CGFloat(s.bevelSize) * k
                    ctx.saveGState()
                    ctx.addPath(mainPath)
                    ctx.clip()
                    ctx.setLineWidth(b * 2)
                    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.6))
                    ctx.addPath(mainPath.copy(using: [CGAffineTransform(translationX: b * 0.6, y: -b * 0.6)]) ?? mainPath)
                    ctx.strokePath()
                    ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.5))
                    ctx.addPath(mainPath.copy(using: [CGAffineTransform(translationX: -b * 0.6, y: b * 0.6)]) ?? mainPath)
                    ctx.strokePath()
                    ctx.restoreGState()
                }
                textImg = ctx.makeImage()
            }
        }

        // ---- Capa de franja
        var bandImg: CGImage?
        var bandOrigin = CGPoint.zero
        if s.bandOn && blockW > 0 {
            var br = block.insetBy(dx: -CGFloat(s.bandPadX) * k, dy: -CGFloat(s.bandPadY) * k)
            if s.bandFullWidth { br.origin.x = 0; br.size.width = W }
            let skew = CGFloat(tan(s.bandSkew * .pi / 180)) * br.height
            let acc = s.accentOn ? CGFloat(s.accentWidth) * k : 0
            let full = CGRect(x: br.minX - acc - abs(skew) - 2, y: br.minY - 2, width: br.width + acc + abs(skew) * 2 + 4, height: br.height + 4).integral
            bandOrigin = full.origin
            if full.width > 0, full.height > 0, full.width < 20000,
               let ctx = CGContext(data: nil, width: Int(full.width), height: Int(full.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.translateBy(x: -full.minX, y: -full.minY)
                func para(_ r: CGRect) -> CGPath {
                    let p = CGMutablePath()
                    p.move(to: CGPoint(x: r.minX - skew / 2, y: r.minY))
                    p.addLine(to: CGPoint(x: r.maxX - skew / 2, y: r.minY))
                    p.addLine(to: CGPoint(x: r.maxX + skew / 2, y: r.maxY))
                    p.addLine(to: CGPoint(x: r.minX + skew / 2, y: r.maxY))
                    p.closeSubpath()
                    return p
                }
                ctx.setFillColor(s.bandColor.cg)
                ctx.addPath(para(br))
                ctx.fillPath()
                if s.accentOn {
                    let ar = s.align == .right
                        ? CGRect(x: br.maxX, y: br.minY, width: acc, height: br.height)
                        : CGRect(x: br.minX - acc, y: br.minY, width: acc, height: br.height)
                    ctx.setFillColor(s.accentColor.cg)
                    ctx.addPath(para(ar))
                    ctx.fillPath()
                }
                bandImg = ctx.makeImage()
            }
        }

        let out = TitleLayers(band: bandImg, bandOrigin: bandOrigin, text: textImg, textOrigin: textOrigin,
                              block: block, glyphCount: totalGlyphs)
        TitleCache.shared.put(key, out)
        return out
    }

    private struct AnimState {
        var dx = 0.0, dy = 0.0, scale = 1.0, alpha = 1.0, wipe = 1.0, blur = 0.0, chars = 1.0
    }

    private static func easeOut(_ p: Double) -> Double { 1 - pow(1 - max(0, min(1, p)), 3) }

    private static func backOut(_ p: Double) -> Double {
        let x = max(0, min(1, p)), c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }

    private static func state(_ kind: TitleAnim, _ p: Double, block: CGRect, size: CGSize) -> AnimState {
        var s = AnimState()
        guard kind != .none, p < 1 else { return s }
        let e = easeOut(p)
        let W = Double(size.width), H = Double(size.height)
        switch kind {
        case .none: break
        case .fade: s.alpha = e
        case .slideLeft: s.dx = -(1 - e) * (Double(block.maxX) + 80)
        case .slideRight: s.dx = (1 - e) * (W - Double(block.minX) + 80)
        case .slideUp: s.dy = -(1 - e) * (Double(block.maxY) + 80)
        case .slideDown: s.dy = (1 - e) * (H - Double(block.minY) + 80)
        case .zoom: s.scale = 0.55 + 0.45 * e; s.alpha = e
        case .pop: s.scale = max(0.01, backOut(p)); s.alpha = min(1, p * 3)
        case .typewriter: s.chars = p
        case .wipe: s.wipe = e
        case .blur: s.blur = (1 - e) * 40 * min(W, H) / 1080; s.alpha = e
        }
        return s
    }

    /// Imagen del título en el instante `t` (segundos desde el inicio del clip).
    static func image(_ s: TitleSpec, size: CGSize, t: Double, length: Double) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let pIn = s.animIn == .none ? 1 : max(0, min(1, t / max(0.01, s.inDur)))
        let pOut = s.animOut == .none ? 1 : max(0, min(1, (length - t) / max(0.01, s.outDur)))
        let base = layers(s, size)
        // Banda primero; el texto llega un poco después
        func delayed(_ p: Double) -> Double { max(0, min(1, (p - 0.18) / 0.82)) }
        let hasBand = base.band != nil
        let inB = state(s.animIn, pIn, block: base.block, size: size)
        let outB = state(s.animOut, pOut, block: base.block, size: size)
        let inT = state(s.animIn, hasBand ? delayed(pIn) : pIn, block: base.block, size: size)
        let outT = state(s.animOut, hasBand ? delayed(pOut) : pOut, block: base.block, size: size)

        var chars = Int.max
        let frac = min(inT.chars, outT.chars)
        if frac < 1 { chars = Int((Double(base.glyphCount) * frac).rounded(.down)) }
        let L = chars == Int.max ? base : layers(s, size, chars: chars)

        func place(_ img: CGImage?, _ origin: CGPoint, _ a: AnimState, _ b: AnimState) -> CIImage? {
            guard let img else { return nil }
            var ci = CIImage(cgImage: img).transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
            let sc = a.scale * b.scale
            let c = CGPoint(x: L.block.midX, y: L.block.midY)
            ci = ci.transformed(by: CGAffineTransform(translationX: -c.x, y: -c.y)
                .concatenating(CGAffineTransform(scaleX: sc, y: sc))
                .concatenating(CGAffineTransform(translationX: c.x + a.dx + b.dx, y: c.y + a.dy + b.dy)))
            let wipe = min(a.wipe, b.wipe)
            if wipe < 1 {
                let e = ci.extent
                ci = ci.cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width * wipe, height: e.height))
            }
            let bl = a.blur + b.blur
            if bl > 0.3 { ci = ci.applyingGaussianBlur(sigma: bl) }
            return FX.opacity(ci, a.alpha * b.alpha)
        }

        var out = CIImage(color: .clear).cropped(to: rect)
        if let band = place(L.band, L.bandOrigin, inB, outB) { out = band.composited(over: out) }
        if let text = place(L.text, L.textOrigin, inT, outT) { out = text.composited(over: out) }
        return out.cropped(to: rect)
    }

    /// Miniatura para la galería.
    static func preview(_ s: TitleSpec, width: CGFloat = 320) -> NSImage? {
        let size = CGSize(width: width, height: width * 9 / 16)
        let img = image(s, size: size, t: 1000, length: 2000)
        let bg = CIImage(color: CIColor(red: 0.13, green: 0.15, blue: 0.2)).cropped(to: CGRect(origin: .zero, size: size))
        guard let cg = ANKCompositor.ciContext.createCGImage(img.composited(over: bg), from: CGRect(origin: .zero, size: size)) else { return nil }
        return NSImage(cgImage: cg, size: size)
    }
}
