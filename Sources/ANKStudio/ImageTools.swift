import Foundation
import AppKit
import CoreGraphics
import CoreImage

// MARK: - Image Studio · Fase 2 (herramientas)

extension Img {
    /// Contorno de una máscara (umbral 50 %) como segmentos en el borde de los píxeles, en coordenadas de documento.
    static func traceOutline(_ m: CGContext) -> CGPath {
        let w = m.width, h = m.height, bpr = m.bytesPerRow
        let path = CGMutablePath()
        guard let base = m.data?.assumingMemoryBound(to: UInt8.self) else { return path }
        @inline(__always) func on(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < w && y < h && base[y * bpr + x] >= 128
        }
        // Bordes horizontales (entre la fila y−1 y la y)
        for y in 0...h {
            var x = 0
            while x < w {
                if on(x, y - 1) != on(x, y) {
                    let x0 = x
                    while x < w && on(x, y - 1) != on(x, y) { x += 1 }
                    path.move(to: CGPoint(x: x0, y: y))
                    path.addLine(to: CGPoint(x: x, y: y))
                } else { x += 1 }
            }
        }
        // Bordes verticales (entre la columna x−1 y la x)
        for x in 0...w {
            var y = 0
            while y < h {
                if on(x - 1, y) != on(x, y) {
                    let y0 = y
                    while y < h && on(x - 1, y) != on(x, y) { y += 1 }
                    path.move(to: CGPoint(x: x, y: y0))
                    path.addLine(to: CGPoint(x: x, y: y))
                } else { y += 1 }
            }
        }
        return path
    }

    /// Huella del pincel en gris (blanco = cubre) para el tampón.
    static func dabMask(radius r: Double, hardness: Double) -> CGImage? {
        let s = max(2, Int(ceil(r * 2)))
        let c = grayCtx(s, s, fill: 0)
        let h = max(0, min(0.99, hardness))
        let cs = CGColorSpaceCreateDeviceGray()
        guard let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray,
                                 locations: [0, CGFloat(h), 1]) else { return nil }
        let center = CGPoint(x: Double(s) / 2, y: Double(s) / 2)
        c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(r), options: [])
        return c.makeImage()
    }

    /// Relleno por similitud desde un punto (varita mágica, bote de pintura). Devuelve una máscara 0/255.
    static func flood(_ ctx: CGContext, seed: (Int, Int), tolerance: Int, contiguous: Bool) -> [UInt8] {
        let w = ctx.width, h = ctx.height, bpr = ctx.bytesPerRow
        var mask = [UInt8](repeating: 0, count: w * h)
        guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self), seed.0 >= 0, seed.1 >= 0, seed.0 < w, seed.1 < h else { return mask }
        let so = seed.1 * bpr + seed.0 * 4
        let r0 = Int(px[so]), g0 = Int(px[so + 1]), b0 = Int(px[so + 2]), a0 = Int(px[so + 3])
        @inline(__always) func match(_ x: Int, _ y: Int) -> Bool {
            let o = y * bpr + x * 4
            return abs(Int(px[o]) - r0) <= tolerance && abs(Int(px[o + 1]) - g0) <= tolerance
                && abs(Int(px[o + 2]) - b0) <= tolerance && abs(Int(px[o + 3]) - a0) <= tolerance
        }
        if !contiguous {
            for y in 0..<h { for x in 0..<w where match(x, y) { mask[y * w + x] = 255 } }
            return mask
        }
        var stack = [(seed.0, seed.1)]
        while let (sx, sy) = stack.popLast() {
            guard mask[sy * w + sx] == 0, match(sx, sy) else { continue }
            var x0 = sx, x1 = sx
            while x0 > 0 && mask[sy * w + x0 - 1] == 0 && match(x0 - 1, sy) { x0 -= 1 }
            while x1 < w - 1 && mask[sy * w + x1 + 1] == 0 && match(x1 + 1, sy) { x1 += 1 }
            for x in x0...x1 { mask[sy * w + x] = 255 }
            for ny in [sy - 1, sy + 1] where ny >= 0 && ny < h {
                var x = x0
                while x <= x1 {
                    if mask[ny * w + x] == 0 && match(x, ny) {
                        stack.append((x, ny))
                        while x <= x1 && match(x, ny) { x += 1 }
                    }
                    x += 1
                }
            }
        }
        return mask
    }

    static func maskContext(_ bytes: [UInt8], _ w: Int, _ h: Int) -> CGContext {
        let c = grayCtx(w, h, fill: 0)
        if let base = c.data?.assumingMemoryBound(to: UInt8.self) {
            for y in 0..<h { bytes.withUnsafeBufferPointer { b in memcpy(base + y * c.bytesPerRow, b.baseAddress! + y * w, w) } }
        }
        return c
    }
}

struct TransformSession {
    let layerID: UUID
    let floating: CGImage           // píxeles que se transforman (tamaño documento, coordenadas de la capa)
    let base: CGImage               // el resto de la capa
    let box: CGRect                 // caja del contenido (coordenadas de la capa, y hacia abajo)
    var t: CGAffineTransform        // transformación (coordenadas de la capa, y hacia abajo)
    let selectionBefore: ImgSelection?
}

enum GradientKind: String, CaseIterable, Identifiable {
    case linear, radial
    var id: String { rawValue }
    var name: String { self == .linear ? "Lineal" : "Radial" }
}

extension ImageDoc {
    var fullRect: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    /// De transformación en coordenadas de documento (y hacia abajo) a Core Graphics (y hacia arriba).
    func cgTransform(_ t: CGAffineTransform) -> CGAffineTransform {
        let f = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
        return f.concatenating(t).concatenating(f)
    }

    /// Selección llevada a coordenadas de una capa (para recortar o pintar dentro de ella).
    private func selectionRect(for l: ImgLayer) -> CGRect { fullRect.offsetBy(dx: -l.offset.x, dy: l.offset.y) }

    // MARK: Copiar, cortar, pegar, capa vía copiar

    /// Píxeles seleccionados (de la capa activa o combinados) y su posición en el documento.
    func selectedImage(merged: Bool) -> (CGImage, CGPoint)? {
        let src: CGImage?
        var off = CGPoint.zero
        if merged { src = composite() } else {
            guard let l = active else { return nil }
            src = l.pixels.makeImage()
            off = l.offset
        }
        guard let img = src else { return nil }
        let tmp = Img.rgba(width, height)
        if let sel = selection?.image {
            // La selección está en el documento; la capa puede estar desplazada
            tmp.clip(to: fullRect.offsetBy(dx: -off.x, dy: off.y), mask: sel)
        }
        tmp.draw(img, in: fullRect)
        guard let full = tmp.makeImage() else { return nil }
        // Caja del contenido (coordenadas de la capa, y hacia abajo)
        var box = selection.map { $0.bounds.offsetBy(dx: -off.x, dy: -off.y) } ?? alphaBounds(tmp)
        box = box.integral.intersection(fullRect)
        guard !box.isEmpty, let cropped = full.cropping(to: box) else { return nil }
        return (cropped, CGPoint(x: box.minX + off.x, y: box.minY + off.y))
    }

    func alphaBounds(_ ctx: CGContext) -> CGRect {
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return .zero }
        let w = ctx.width, h = ctx.height, bpr = ctx.bytesPerRow
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h {
            for x in 0..<w where base[y * bpr + x * 4 + 3] > 0 {
                if x < x0 { x0 = x }; if x > x1 { x1 = x }; if y < y0 { y0 = y }; if y > y1 { y1 = y }
            }
        }
        return x1 < 0 ? .zero : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// ⌘J (capa vía copiar) y ⇧⌘J (capa vía cortar). Sin selección duplica la capa.
    func layerVia(cut: Bool) {
        guard selection != nil, let l = active else { duplicateLayer(); return }
        guard let (img, pos) = selectedImage(merged: false) else { return }
        if cut { fillSelection(nil) }
        let n = addLayer(name: cut ? "Capa (cortada)" : "Capa (copiada)", image: img, at: pos)
        n.blend = l.blend
    }

    // MARK: Mover la selección (solo el contorno)

    func translateSelection(_ sel: ImgSelection, by d: CGSize) -> ImgSelection? {
        guard let img = sel.mask.makeImage() else { return nil }
        let m = Img.grayCtx(width, height, fill: 0)
        m.draw(img, in: fullRect.offsetBy(dx: d.width, dy: -d.height))
        var t = CGAffineTransform(translationX: d.width, y: d.height)
        return ImgSelection(mask: m, outline: sel.outline.copy(using: &t) ?? sel.outline)
    }

    func commitSelectionMove(from before: ImgSelection?) {
        push(.selection(before: before, after: selection, label: "Mover selección"))
    }

    // MARK: Varita mágica y bote de pintura

    /// Imagen en la que se mide la similitud (capa activa colocada en el documento, o todas las capas).
    private func samplingContext(allLayers: Bool) -> CGContext {
        let c = Img.rgba(width, height)
        if allLayers {
            if let img = composite() { c.draw(img, in: fullRect) }
        } else if let l = active, let img = l.pixels.makeImage() {
            c.draw(img, in: fullRect.offsetBy(dx: l.offset.x, dy: -l.offset.y))
        }
        return c
    }

    func magicWand(at p: CGPoint, tolerance: Int, contiguous: Bool, allLayers: Bool, mode: SelMode) {
        let c = samplingContext(allLayers: allLayers)
        let m = Img.flood(c, seed: (Int(p.x), Int(p.y)), tolerance: tolerance, contiguous: contiguous)
        setSelection(mask: Img.maskContext(m, width, height), mode: mode, label: "Varita mágica")
    }

    func paintBucket(at p: CGPoint, color: CGColor, tolerance: Int, contiguous: Bool, allLayers: Bool, opacity: Double) {
        guard let l = active, !l.locked, l.isRaster || (editingMask && l.mask != nil) else { return }
        let c = samplingContext(allLayers: allLayers)
        let m = Img.flood(c, seed: (Int(p.x), Int(p.y)), tolerance: tolerance, contiguous: contiguous)
        guard let mi = Img.maskContext(m, width, height).makeImage() else { return }
        let target = (editingMask && l.mask != nil) ? l.mask! : l.pixels
        let r = IRect(x: 0, y: 0, w: width, h: height)
        let before = Img.read(target, r)
        target.saveGState()
        let lr = selectionRect(for: l)
        target.clip(to: lr, mask: mi)
        if let sel = selection?.image { target.clip(to: lr, mask: sel) }
        target.setAlpha(CGFloat(opacity))
        target.setFillColor(color)
        target.fill(fullRect)
        target.restoreGState()
        push(.region(layer: l.id, mask: editingMask && l.mask != nil, rect: r, before: before, after: Img.read(target, r), label: "Bote de pintura"))
    }

    // MARK: Degradado

    func gradient(from a: CGPoint, to b: CGPoint, kind: GradientKind, c1: CGColor, c2: CGColor, opacity: Double) {
        guard let l = active, !l.locked, l.isRaster || (editingMask && l.mask != nil), hypot(b.x - a.x, b.y - a.y) > 0.5 else { return }
        let target = (editingMask && l.mask != nil) ? l.mask! : l.pixels
        let r = IRect(x: 0, y: 0, w: width, h: height)
        let before = Img.read(target, r)
        guard let g = CGGradient(colorsSpace: Img.srgb, colors: [c1, c2] as CFArray, locations: [0, 1]) else { return }
        // Puntos en coordenadas de la capa y de Core Graphics
        let pa = CGPoint(x: a.x - l.offset.x, y: CGFloat(height) - (a.y - l.offset.y))
        let pb = CGPoint(x: b.x - l.offset.x, y: CGFloat(height) - (b.y - l.offset.y))
        target.saveGState()
        if let sel = selection?.image { target.clip(to: selectionRect(for: l), mask: sel) }
        target.setAlpha(CGFloat(opacity))
        if kind == .linear {
            target.drawLinearGradient(g, start: pa, end: pb, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else {
            target.drawRadialGradient(g, startCenter: pa, startRadius: 0, endCenter: pa, endRadius: hypot(pb.x - pa.x, pb.y - pa.y),
                                      options: [.drawsAfterEndLocation])
        }
        target.restoreGState()
        push(.region(layer: l.id, mask: editingMask && l.mask != nil, rect: r, before: before, after: Img.read(target, r), label: "Degradado"))
    }

    // MARK: Recortar

    func crop(to rect: CGRect) {
        let r = rect.integral.intersection(fullRect)
        guard r.width >= 1, r.height >= 1, Int(r.width) != width || Int(r.height) != height || r.minX != 0 || r.minY != 0 else { return }
        let before = CanvasState(width: width, height: height, layers: layers.map(LayerState.init), active: activeID, selection: selection)
        let nw = Int(r.width), nh = Int(r.height), oh = height
        for l in layers {
            let np = Img.rgba(nw, nh)
            // Píxel de capa (lx, ly) → documento (lx+ox, ly+oy) → nuevo (… − r.origin)
            let dx = l.offset.x - r.minX, dy = l.offset.y - r.minY
            if let img = l.pixels.makeImage() {
                np.draw(img, in: CGRect(x: dx, y: CGFloat(nh) - dy - CGFloat(oh), width: CGFloat(width), height: CGFloat(oh)))
            }
            l.pixels = np
            if !l.isRaster {
                l.kind = l.kind.shifted(dx: l.offset.x - r.minX, dy: l.offset.y - r.minY)
                l.pixels = LayerRender.render(l.kind, nw, nh)
            }
            if let m = l.mask, let mi = m.makeImage() {
                let nm = Img.grayCtx(nw, nh, fill: 1)
                nm.draw(mi, in: CGRect(x: dx, y: CGFloat(nh) - dy - CGFloat(oh), width: CGFloat(width), height: CGFloat(oh)))
                l.mask = nm
            }
            l.offset = .zero
        }
        setSize(nw, nh)
        selection = nil
        let after = CanvasState(width: width, height: height, layers: layers.map(LayerState.init), active: activeID, selection: nil)
        push(.canvas(before: before, after: after, label: "Recortar"))
    }

    // MARK: Transformación libre (⌘T)

    @discardableResult
    func beginTransform() -> Bool {
        guard transformSession == nil, let l = active, !l.locked, l.isRaster, let px = l.pixels.makeImage() else { return false }
        let floatCtx = Img.rgba(width, height), baseCtx = Img.rgba(width, height)
        if let sel = selection?.image {
            let lr = selectionRect(for: l)
            floatCtx.saveGState(); floatCtx.clip(to: lr, mask: sel); floatCtx.draw(px, in: fullRect); floatCtx.restoreGState()
            baseCtx.draw(px, in: fullRect)
            baseCtx.saveGState(); baseCtx.clip(to: lr, mask: sel); baseCtx.clear(fullRect); baseCtx.restoreGState()
        } else {
            floatCtx.draw(px, in: fullRect)
        }
        let box = alphaBounds(floatCtx)
        guard !box.isEmpty, let fl = floatCtx.makeImage(), let bs = baseCtx.makeImage() else { return false }
        transformSession = TransformSession(layerID: l.id, floating: fl, base: bs, box: box, t: .identity, selectionBefore: selection)
        revision += 1
        objectWillChange.send()
        return true
    }

    func updateTransform(_ t: CGAffineTransform) {
        guard var ts = transformSession else { return }
        // Evita matrices sin inversa (escala cero)
        guard abs(t.a * t.d - t.b * t.c) > 1e-6 else { return }
        ts.t = t
        transformSession = ts
        revision += 1
    }

    func applyTransform() {
        guard let ts = transformSession, let l = layers.first(where: { $0.id == ts.layerID }) else { transformSession = nil; return }
        let r = IRect(x: 0, y: 0, w: width, h: height)
        let before = Img.read(l.pixels, r)
        l.pixels.clear(fullRect)
        l.pixels.saveGState()
        l.pixels.setBlendMode(.copy)
        l.pixels.draw(ts.base, in: fullRect)
        l.pixels.restoreGState()
        l.pixels.saveGState()
        l.pixels.interpolationQuality = .high
        l.pixels.concatenate(cgTransform(ts.t))
        l.pixels.draw(ts.floating, in: fullRect)
        l.pixels.restoreGState()
        transformSession = nil
        var entries: [HistEntry] = [.region(layer: l.id, mask: false, rect: r, before: before, after: Img.read(l.pixels, r), label: "")]
        defer { push(.group(entries, label: "Transformación libre")) }
        // La selección acompaña a los píxeles transformados (y se deshace con ellos)
        if let sel = ts.selectionBefore, let mi = sel.mask.makeImage() {
            let m = Img.grayCtx(width, height, fill: 0)
            let off = CGAffineTransform(translationX: -l.offset.x, y: -l.offset.y)
            let docT = off.concatenating(ts.t).concatenating(CGAffineTransform(translationX: l.offset.x, y: l.offset.y))
            m.concatenate(cgTransform(docT))
            m.draw(mi, in: fullRect)
            let outline = Img.traceOutline(m)
            selection = outline.isEmpty ? nil : ImgSelection(mask: m, outline: outline)
            entries.append(.selection(before: sel, after: selection, label: ""))
        }
        objectWillChange.send()
    }

    func cancelTransform() {
        transformSession = nil
        revision += 1
        objectWillChange.send()
    }

    // MARK: Tampón de clonar y corrector puntual

    /// Empieza un trazo de tampón. Devuelve false si no hay origen (⌥ clic primero).
    @discardableResult
    func beginClone(at p: CGPoint, settings: BrushSettings, aligned: Bool, allLayers: Bool) -> Bool {
        guard let src = cloneSource, let l = active, !l.locked else { return false }
        // Muestra tomada al empezar (no se lee lo que se acaba de estampar)
        let sample: CGImage?
        if allLayers { sample = composite() } else {
            let c = Img.rgba(width, height)
            if let img = l.pixels.makeImage() { c.draw(img, in: fullRect.offsetBy(dx: l.offset.x, dy: -l.offset.y)) }
            sample = c.makeImage()
        }
        let off: CGPoint
        if aligned, let o = cloneOffset, lastCloneLayer == l.id { off = o } else { off = CGPoint(x: src.x - p.x, y: src.y - p.y) }
        cloneOffset = off
        lastCloneLayer = l.id
        guard beginStroke(at: p, color: CGColor(gray: 0, alpha: 1), settings: settings, erase: false, kind: .clone, sample: sample, sampleOffset: off) else { return false }
        return true
    }

    @discardableResult
    func beginHeal(at p: CGPoint, settings: BrushSettings) -> Bool {
        var s = settings
        s.hardness = 0.5
        s.flow = 1
        s.opacity = 1
        return beginStroke(at: p, color: CGColor(srgbRed: 1, green: 0.3, blue: 0.3, alpha: 1), settings: s, erase: false, kind: .heal)
    }

    /// Corrector puntual: rellena la zona pintada con textura cercana y la luz/color del entorno.
    func endHeal(_ s: Stroke) {
        stroke = nil
        let l = s.layer
        guard let holeImg = s.buffer.makeImage(), let src = l.pixels.makeImage() else { revision += 1; return }
        let r = s.dirty.clamped(width, height)
        guard !r.isEmpty else { revision += 1; return }
        let full = fullRect
        let ciSrc = CIImage(cgImage: src)
        let hole = CIImage(cgImage: holeImg)
        let holeMask = hole.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        let sigma = max(3, s.settings.size * 0.45)
        // 1) Luz y color: interpolación suave desde el borde (convolución normalizada)
        let keep = CIImage(color: .clear).cropped(to: full)
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: ciSrc, kCIInputMaskImageKey: holeMask])
        let low = keep.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: full)
            .applyingFilter("CIUnpremultiply")
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                          "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .cropped(to: full)
        let blurSrc = ciSrc.clampedToExtent().applyingGaussianBlur(sigma: sigma * 0.5).cropped(to: full)
        let ctx = ANKCompositor.ciContext
        let lowCtx = Img.rgba(width, height), blurCtx = Img.rgba(width, height)
        guard let li = ctx.createCGImage(low, from: full, format: .RGBA8, colorSpace: Img.srgb),
              let bi = ctx.createCGImage(blurSrc, from: full, format: .RGBA8, colorSpace: Img.srgb) else { revision += 1; return }
        lowCtx.draw(li, in: full)
        blurCtx.draw(bi, in: full)
        // 2) Textura: detalle fino (imagen − su desenfoque) de la zona vecina que mejor encaja
        let off = bestHealOffset(l.pixels, hole: r, radius: s.settings.size)
        let ox = Int(off.x), oy = Int(off.y)
        let rr = IRect(x: 0, y: 0, w: width, h: height)
        let before = Img.read(l.pixels, rr)
        guard let px = l.pixels.data?.assumingMemoryBound(to: UInt8.self),
              let lo = lowCtx.data?.assumingMemoryBound(to: UInt8.self),
              let bl = blurCtx.data?.assumingMemoryBound(to: UInt8.self),
              let hm = s.buffer.data?.assumingMemoryBound(to: UInt8.self) else { revision += 1; return }
        let bpr = l.pixels.bytesPerRow, lbpr = lowCtx.bytesPerRow, bbpr = blurCtx.bytesPerRow, hbpr = s.buffer.bytesPerRow
        let orig = before
        orig.withUnsafeBytes { (ob: UnsafeRawBufferPointer) in
            let o = ob.bindMemory(to: UInt8.self)
            let obpr = width * 4
            for y in r.y..<(r.y + r.h) {
                for x in r.x..<(r.x + r.w) {
                    let m = Int(hm[y * hbpr + x * 4 + 3])
                    guard m > 0 else { continue }
                    let sx = min(width - 1, max(0, x + ox)), sy = min(height - 1, max(0, y + oy))
                    let d = y * bpr + x * 4
                    for c in 0..<4 {
                        let detail = c == 3 ? 0 : Int(o[sy * obpr + sx * 4 + c]) - Int(bl[sy * bbpr + sx * 4 + c])
                        let healed = min(255, max(0, Int(lo[y * lbpr + x * 4 + c]) + detail))
                        let cur = Int(o[y * obpr + x * 4 + c])
                        px[d + c] = UInt8((healed * m + cur * (255 - m)) / 255)
                    }
                }
            }
        }
        push(.region(layer: l.id, mask: false, rect: rr, before: before, after: Img.read(l.pixels, rr), label: "Corrector puntual"))
    }

    /// Busca alrededor una zona con textura parecida al borde de la zona dañada.
    private func bestHealOffset(_ ctx: CGContext, hole: IRect, radius: Double) -> CGPoint {
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return CGPoint(x: radius * 1.5, y: 0) }
        let bpr = ctx.bytesPerRow, w = width, h = height
        let d = max(4.0, Double(max(hole.w, hole.h)) * 1.1)
        var best = CGPoint(x: d, y: 0), bestScore = Double.infinity
        let ring = 3
        for k in 0..<8 {
            let a = Double(k) * .pi / 4
            let ox = Int((cos(a) * d).rounded()), oy = Int((sin(a) * d).rounded())
            guard hole.x + ox >= 0, hole.y + oy >= 0, hole.x + hole.w + ox < w, hole.y + hole.h + oy < h else { continue }
            var score = 0.0, n = 0
            // Compara el contorno de la zona con el contorno de la candidata
            for y in stride(from: hole.y - ring, to: hole.y + hole.h + ring, by: 2) {
                for x in stride(from: hole.x - ring, to: hole.x + hole.w + ring, by: 2) {
                    let edge = x < hole.x || y < hole.y || x >= hole.x + hole.w || y >= hole.y + hole.h
                    guard edge, x >= 0, y >= 0, x < w, y < h, x + ox < w, y + oy < h, x + ox >= 0, y + oy >= 0 else { continue }
                    let o1 = y * bpr + x * 4, o2 = (y + oy) * bpr + (x + ox) * 4
                    for c in 0..<3 { score += abs(Double(base[o1 + c]) - Double(base[o2 + c])) }
                    n += 1
                }
            }
            if n > 0 && score / Double(n) < bestScore { bestScore = score / Double(n); best = CGPoint(x: ox, y: oy) }
        }
        return best
    }
}

extension ImageDoc {
    /// ¿El punto (documento) está dentro de la selección?
    func selectionContains(_ p: CGPoint) -> Bool {
        guard let sel = selection, let base = sel.mask.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let x = Int(p.x), y = Int(p.y)
        guard x >= 0, y >= 0, x < width, y < height else { return false }
        return base[y * sel.mask.bytesPerRow + x] >= 128
    }

    /// Cortar: borra lo seleccionado o, sin selección, la capa entera.
    func fillSelectionOrClear() { fillSelection(nil) }

    /// Capa que se está transformando y su caja transformada (documento).
    var transformCorners: [CGPoint]? {
        guard let ts = transformSession, let l = layers.first(where: { $0.id == ts.layerID }) else { return nil }
        let b = ts.box
        return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
            .map { $0.applying(ts.t) }
            .map { CGPoint(x: $0.x + l.offset.x, y: $0.y + l.offset.y) }
    }

    var transformLayerOffset: CGPoint {
        guard let ts = transformSession, let l = layers.first(where: { $0.id == ts.layerID }) else { return .zero }
        return l.offset
    }
}
