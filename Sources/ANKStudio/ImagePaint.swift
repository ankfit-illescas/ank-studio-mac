import Foundation
import AppKit
import CoreGraphics
import CoreImage
import Vision

// MARK: - Image Studio · herramientas de pintura y retoque (lápiz, historia, desenfocar, dedo, sobreexponer…)

enum SpongeMode: String, CaseIterable, Identifiable {
    case desaturate, saturate
    var id: String { rawValue }
    var name: String { self == .desaturate ? "Reducir saturación" : "Aumentar saturación" }
}

extension ImageDoc {
    func strokeLabel(_ s: Stroke) -> String {
        switch s.kind {
        case .clone: return "Tampón de clonar"
        case .pencil: return s.onMask ? "Pintar máscara" : "Lápiz"
        case .history: return "Pincel de historia"
        case .blur: return "Desenfocar"
        case .sharpen: return "Enfocar"
        case .smudge: return "Dedo"
        case .dodge: return "Sobreexponer"
        case .burn: return "Subexponer"
        case .sponge: return "Esponja"
        case .erase: return "Borrador"
        default: return s.onMask ? "Pintar máscara" : "Pincel"
        }
    }

    /// Dedo: arrastra el color de la impresión anterior a la actual.
    func smudgeDab(_ s: Stroke, local: CGPoint, r: Double) {
        defer { s.prevDab = local }
        guard let prev = s.prevDab else { return }
        if s.dabMask == nil { s.dabMask = Img.dabMask(radius: r, hardness: s.settings.hardness) }
        let size = Int(ceil(2 * r)) + 1
        let src = IRect(x: Int((prev.x - r).rounded(.down)), y: Int((prev.y - r).rounded(.down)), w: size, h: size).clamped(width, height)
        guard !src.isEmpty else { return }
        let data = Img.read(s.buffer, src)
        guard let prov = CGDataProvider(data: data as CFData),
              let img = CGImage(width: src.w, height: src.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: src.w * 4, space: Img.srgb,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        let dx = local.x - prev.x, dy = local.y - prev.y
        let H = CGFloat(height)
        let dest = CGRect(x: CGFloat(src.x) + dx, y: H - (CGFloat(src.y) + dy) - CGFloat(src.h), width: CGFloat(src.w), height: CGFloat(src.h))
        let c = CGPoint(x: local.x, y: H - local.y)
        let dr = CGRect(x: c.x - CGFloat(r), y: c.y - CGFloat(r), width: CGFloat(2 * r), height: CGFloat(2 * r))
        s.buffer.saveGState()
        if let dm = s.dabMask { s.buffer.clip(to: dr, mask: dm) }
        s.buffer.setAlpha(CGFloat(max(0.01, min(1, s.settings.flow))))
        s.buffer.draw(img, in: dest)
        s.buffer.restoreGState()
        s.dirty = s.dirty.union(IRect(x: Int(local.x - r) - 2, y: Int(local.y - r) - 2, w: Int(2 * r) + 5, h: Int(2 * r) + 5))
    }

    /// Versión filtrada de la capa activa (coordenadas de capa) para los pinceles de retoque.
    func filteredLayer(_ l: ImgLayer, kind: StrokeKind, sponge: SpongeMode) -> CGImage? {
        guard let src = l.pixels.makeImage() else { return nil }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let ci = CIImage(cgImage: src)
        var out: CIImage
        switch kind {
        case .blur:
            out = ci.clampedToExtent().applyingGaussianBlur(sigma: 4).cropped(to: full)
        case .sharpen:
            out = ci.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 2.5, kCIInputIntensityKey: 1.2])
        case .dodge:
            out = ci.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.6])
        case .burn:
            out = ci.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6])
        case .sponge:
            out = ci.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: sponge == .desaturate ? 0.0 : 2.0])
        default:
            return src
        }
        // Mantiene la transparencia original
        out = out.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: full),
                                                                      kCIInputMaskImageKey: ci])
        return ANKCompositor.ciContext.createCGImage(out.cropped(to: full), from: full, format: .RGBA8, colorSpace: Img.srgb)
    }

    /// Empieza un trazo de retoque (historia, desenfocar, enfocar, dedo, sobreexponer, subexponer, esponja, lápiz).
    @discardableResult
    func beginToolStroke(at p: CGPoint, kind: StrokeKind, settings: BrushSettings, color: CGColor, sponge: SpongeMode = .desaturate) -> Bool {
        guard let l = active else { return false }
        switch kind {
        case .pencil, .smudge:
            return beginStroke(at: p, color: color, settings: settings, erase: false, kind: kind)
        case .history:
            guard l.isRaster, let snap = historySource[l.id] else { return false }
            return beginStroke(at: p, color: color, settings: settings, erase: false, kind: .history, sample: snap,
                               sampleOffset: CGPoint(x: -l.offset.x, y: -l.offset.y))
        case .blur, .sharpen, .dodge, .burn, .sponge:
            guard l.isRaster, !l.locked, let f = filteredLayer(l, kind: kind, sponge: sponge) else { return false }
            return beginStroke(at: p, color: color, settings: settings, erase: false, kind: kind, sample: f,
                               sampleOffset: CGPoint(x: -l.offset.x, y: -l.offset.y))
        default:
            return beginStroke(at: p, color: color, settings: settings, erase: kind == .erase, kind: kind)
        }
    }

    /// Fija el estado actual como origen del pincel de historia.
    func setHistorySource() {
        var d: [UUID: CGImage] = [:]
        for l in layers { if let i = l.pixels.makeImage() { d[l.id] = i } }
        historySource = d
    }

    // MARK: Borrador mágico

    func magicErase(at p: CGPoint, tolerance: Int, contiguous: Bool, allLayers: Bool) {
        guard let l = active, !l.locked, l.isRaster else { return }
        let c = Img.rgba(width, height)
        if allLayers { if let img = composite() { c.draw(img, in: fullRect) } }
        else if let img = l.pixels.makeImage() { c.draw(img, in: fullRect.offsetBy(dx: l.offset.x, dy: -l.offset.y)) }
        let m = Img.flood(c, seed: (Int(p.x), Int(p.y)), tolerance: tolerance, contiguous: contiguous)
        guard let mi = Img.maskContext(m, width, height).makeImage() else { return }
        let r = IRect(x: 0, y: 0, w: width, h: height)
        let before = Img.read(l.pixels, r)
        l.pixels.saveGState()
        let lr = fullRect.offsetBy(dx: -l.offset.x, dy: l.offset.y)
        l.pixels.clip(to: lr, mask: mi)
        if let sel = selection?.image { l.pixels.clip(to: lr, mask: sel) }
        l.pixels.clear(fullRect)
        l.pixels.restoreGState()
        push(.region(layer: l.id, mask: false, rect: r, before: before, after: Img.read(l.pixels, r), label: "Borrador mágico"))
    }

    // MARK: Marco de una fila / una columna

    func selectRow(_ y: Int, mode: SelMode) {
        makeSelection(path: CGPath(rect: CGRect(x: 0, y: CGFloat(max(0, min(height - 1, y))), width: CGFloat(width), height: 1), transform: nil), mode: mode)
    }

    func selectColumn(_ x: Int, mode: SelMode) {
        makeSelection(path: CGPath(rect: CGRect(x: CGFloat(max(0, min(width - 1, x))), y: 0, width: 1, height: CGFloat(height)), transform: nil), mode: mode)
    }

    // MARK: Máscara rápida (Q)

    func toggleQuickMask() {
        if let q = quickMask {
            quickMask = nil
            // Todo blanco = sin selección
            var allWhite = true
            if let b = q.data?.assumingMemoryBound(to: UInt8.self) {
                outer: for y in 0..<height { for x in 0..<width where b[y * q.bytesPerRow + x] < 128 { allWhite = false; break outer } }
            }
            if allWhite { if selection != nil { deselect() } else { revision += 1 } }
            else { setSelection(mask: q, mode: .replace, label: "Máscara rápida") }
        } else {
            let q = Img.grayCtx(width, height, fill: 1)
            if let sel = selection?.image { q.clear(fullRect); q.setFillColor(gray: 0, alpha: 1); q.fill(fullRect); q.draw(sel, in: fullRect) }
            quickMask = q
            revision += 1
        }
        objectWillChange.send()
    }

    /// Capa roja semitransparente sobre lo que queda fuera de la máscara rápida (solo en pantalla).
    func drawQuickMaskOverlay(_ ctx: CGContext) {
        guard let q = quickMask, var mi = q.makeImage() else { return }
        if let s = stroke, s.quickTarget != nil, let si = s.buffer.makeImage() {
            let tmp = Img.grayCtx(width, height, fill: 0)
            tmp.draw(mi, in: fullRect)
            tmp.setAlpha(CGFloat(s.settings.opacity))
            tmp.draw(si, in: fullRect)
            if let t = tmp.makeImage() { mi = t }
        }
        // Invertir: rojo donde la máscara es negra
        let inv = Img.grayCtx(width, height, fill: 1)
        inv.setBlendMode(.difference)
        inv.draw(mi, in: fullRect)
        guard let invImg = inv.makeImage() else { return }
        ctx.saveGState()
        ctx.clip(to: fullRect, mask: invImg)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
        ctx.fill(fullRect)
        ctx.restoreGState()
    }

    // MARK: Seleccionar sujeto / eliminar fondo (Vision, en el propio Mac)

    /// Máscara del sujeto principal de la imagen combinada (blanco = sujeto).
    func subjectMask() throws -> CGContext {
        guard let img = composite() else { throw LoadError(errorDescription: "imagen vacía") }
        let req = VNGenerateForegroundInstanceMaskRequest()
        let h = VNImageRequestHandler(cgImage: img)
        try h.perform([req])
        guard let obs = req.results?.first, !obs.allInstances.isEmpty else {
            throw LoadError(errorDescription: "no se ha encontrado ningún sujeto")
        }
        let pb = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: h)
        let ci = CIImage(cvPixelBuffer: pb)
        let full = fullRect
        let sx = full.width / ci.extent.width, sy = full.height / ci.extent.height
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        guard let out = ANKCompositor.ciContext.createCGImage(scaled, from: full, format: .L8, colorSpace: Img.gray) else {
            throw LoadError(errorDescription: "no se pudo crear la máscara")
        }
        let m = Img.grayCtx(width, height, fill: 0)
        m.draw(out, in: full)
        return m
    }

    func applySubjectSelection(_ m: CGContext, mode: SelMode) {
        setSelection(mask: m, mode: mode, label: "Seleccionar sujeto")
    }

    /// Eliminar fondo: máscara de capa con el sujeto (como Photoshop, no destructivo).
    func removeBackground(with m: CGContext) {
        guard let l = active, l.mask == nil else { return }
        let before = selection
        selection = ImgSelection(mask: m, outline: Img.traceOutline(m))
        addMask()
        selection = before
        editingMask = false
    }
}
