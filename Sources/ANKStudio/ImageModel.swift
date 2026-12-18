import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Combine

// MARK: - Image Studio · modelo de documento (Fase 1)
//
// Coordenadas de documento: píxeles, origen arriba-izquierda, y hacia abajo (como en pantalla).
// Las capas guardan sus píxeles en contextos de Core Graphics del tamaño del documento.
// En los datos del contexto la fila 0 es la de arriba, así que las filas coinciden con la «y» del documento.

enum ImgBlend: String, Codable, CaseIterable, Identifiable {
    case normal, multiply, screen, overlay, softLight, hardLight, darken, lighten, colorDodge, colorBurn,
         difference, exclusion, hue, saturation, color, luminosity
    var id: String { rawValue }
    var name: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiplicar"
        case .screen: return "Trama"
        case .overlay: return "Superponer"
        case .softLight: return "Luz suave"
        case .hardLight: return "Luz fuerte"
        case .darken: return "Oscurecer"
        case .lighten: return "Aclarar"
        case .colorDodge: return "Sobreexponer color"
        case .colorBurn: return "Subexponer color"
        case .difference: return "Diferencia"
        case .exclusion: return "Exclusión"
        case .hue: return "Tono"
        case .saturation: return "Saturación"
        case .color: return "Color"
        case .luminosity: return "Luminosidad"
        }
    }
    var cg: CGBlendMode {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .softLight: return .softLight
        case .hardLight: return .hardLight
        case .darken: return .darken
        case .lighten: return .lighten
        case .colorDodge: return .colorDodge
        case .colorBurn: return .colorBurn
        case .difference: return .difference
        case .exclusion: return .exclusion
        case .hue: return .hue
        case .saturation: return .saturation
        case .color: return .color
        case .luminosity: return .luminosity
        }
    }
}

enum Img {
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let gray = CGColorSpaceCreateDeviceGray()

    static func rgba(_ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        return c
    }

    static func grayCtx(_ w: Int, _ h: Int, fill: CGFloat) -> CGContext {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: gray,
                          bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.setFillColor(gray: fill, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return c
    }

    static func copy(_ src: CGContext) -> CGContext {
        let c = src.colorSpace?.model == .monochrome ? grayCtx(src.width, src.height, fill: 0) : rgba(src.width, src.height)
        if let img = src.makeImage() {
            c.setBlendMode(.copy)
            c.draw(img, in: CGRect(x: 0, y: 0, width: src.width, height: src.height))
        }
        return c
    }

    /// Lee un rectángulo (coordenadas de documento, y hacia abajo) como bytes.
    static func read(_ ctx: CGContext, _ r: IRect) -> Data {
        let bpp = ctx.bitsPerPixel / 8, bpr = ctx.bytesPerRow
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self), r.w > 0, r.h > 0 else { return Data() }
        var d = Data(count: r.w * r.h * bpp)
        d.withUnsafeMutableBytes { raw in
            let dst = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<r.h {
                memcpy(dst + row * r.w * bpp, base + (r.y + row) * bpr + r.x * bpp, r.w * bpp)
            }
        }
        return d
    }

    static func write(_ ctx: CGContext, _ r: IRect, _ d: Data) {
        let bpp = ctx.bitsPerPixel / 8, bpr = ctx.bytesPerRow
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self), d.count == r.w * r.h * bpp else { return }
        d.withUnsafeBytes { raw in
            let src = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<r.h {
                memcpy(base + (r.y + row) * bpr + r.x * bpp, src + row * r.w * bpp, r.w * bpp)
            }
        }
    }

    static func loadImage(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard w > 0, h > 0, w * h < 400_000_000 else { return nil }
        // Respeta la orientación EXIF (fotos del móvil)
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(w, h)]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func pngData(_ img: CGImage) -> Data? {
        let d = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(d, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? d as Data : nil
    }
}

struct IRect: Codable, Equatable {
    var x: Int, y: Int, w: Int, h: Int
    static let zero = IRect(x: 0, y: 0, w: 0, h: 0)
    var isEmpty: Bool { w <= 0 || h <= 0 }

    func union(_ o: IRect) -> IRect {
        if isEmpty { return o }
        if o.isEmpty { return self }
        let x0 = min(x, o.x), y0 = min(y, o.y), x1 = max(x + w, o.x + o.w), y1 = max(y + h, o.y + o.h)
        return IRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    func clamped(_ W: Int, _ H: Int) -> IRect {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(W, x + w), y1 = min(H, y + h)
        return IRect(x: x0, y: y0, w: max(0, x1 - x0), h: max(0, y1 - y0))
    }

    /// Rectángulo de Core Graphics equivalente (origen abajo).
    func cg(_ H: Int) -> CGRect { CGRect(x: x, y: H - y - h, width: w, height: h) }
}

final class ImgLayer: Identifiable {
    let id: UUID
    var name: String
    var visible = true
    var opacity: Double = 1
    var blend: ImgBlend = .normal
    var locked = false
    /// Desplazamiento de la capa en el documento (píxeles, y hacia abajo).
    var offset = CGPoint.zero
    var pixels: CGContext
    var mask: CGContext?
    var maskEnabled = true
    /// Píxeles, texto o forma (texto y forma se vuelven a dibujar desde su descripción).
    var kind: LayerKind = .raster
    var isRaster: Bool { if case .raster = kind { return true }; return false }

    init(id: UUID = UUID(), name: String, width: Int, height: Int) {
        self.id = id
        self.name = name
        self.pixels = Img.rgba(width, height)
    }
}

/// Estado de una capa para deshacer cambios de estructura (los píxeles se comparten por referencia).
struct LayerState {
    let layer: ImgLayer
    let name: String
    let visible: Bool
    let opacity: Double
    let blend: ImgBlend
    let locked: Bool
    let offset: CGPoint
    let mask: CGContext?
    let maskEnabled: Bool
    let pixels: CGContext
    let kind: LayerKind

    init(_ l: ImgLayer) {
        layer = l; name = l.name; visible = l.visible; opacity = l.opacity; blend = l.blend; locked = l.locked
        offset = l.offset; mask = l.mask; maskEnabled = l.maskEnabled; pixels = l.pixels; kind = l.kind
    }

    func restore() -> ImgLayer {
        layer.name = name; layer.visible = visible; layer.opacity = opacity; layer.blend = blend; layer.locked = locked
        layer.offset = offset; layer.mask = mask; layer.maskEnabled = maskEnabled; layer.pixels = pixels; layer.kind = kind
        return layer
    }
}

/// Selección: mapa continuo 0…1 del documento y su contorno para dibujar las hormigas.
struct ImgSelection {
    let mask: CGContext
    let outline: CGPath
    var bounds: CGRect { outline.boundingBoxOfPath }
    var image: CGImage? { mask.makeImage() }
}

enum SelMode: String, CaseIterable, Identifiable {
    case replace, add, subtract, intersect
    var id: String { rawValue }
    var name: String {
        switch self {
        case .replace: return "Nueva"
        case .add: return "Añadir"
        case .subtract: return "Restar"
        case .intersect: return "Intersecar"
        }
    }
}

enum HistEntry {
    case region(layer: UUID, mask: Bool, rect: IRect, before: Data, after: Data, label: String)
    case structure(before: [LayerState], after: [LayerState], activeBefore: UUID?, activeAfter: UUID?, label: String)
    case selection(before: ImgSelection?, after: ImgSelection?, label: String)
    case canvas(before: CanvasState, after: CanvasState, label: String)
    indirect case group([HistEntry], label: String)

    var label: String {
        switch self {
        case .region(_, _, _, _, _, let l), .structure(_, _, _, _, let l), .selection(_, _, let l), .canvas(_, _, let l), .group(_, let l): return l
        }
    }
}

/// Estado completo para cambios de tamaño del documento (recortar).
struct CanvasState {
    let width: Int
    let height: Int
    let layers: [LayerState]
    let active: UUID?
    let selection: ImgSelection?
}

struct BrushSettings {
    var size: Double = 40
    var hardness: Double = 0.8
    var opacity: Double = 1
    var flow: Double = 1
    var spacing: Double = 0.2
}

@MainActor
final class ImageDoc: ObservableObject, Identifiable {
    let id = UUID()
    @Published var name: String
    @Published private(set) var width: Int
    @Published private(set) var height: Int
    var dpi: Double = 72
    @Published var layers: [ImgLayer] = []          // de abajo a arriba
    @Published var activeID: UUID?
    @Published var editingMask = false
    @Published var selection: ImgSelection?
    @Published var dirty = false
    /// Cambia con cada pincelada: el lienzo se redibuja sin rehacer los paneles.
    let redraw = PassthroughSubject<Void, Never>()
    var revision = 0 { didSet { redraw.send() } }
    var fileURL: URL?
    private(set) var undoStack: [HistEntry] = []
    private(set) var redoStack: [HistEntry] = []

    init(name: String, width: Int, height: Int, background: CGColor?) {
        self.name = name
        self.width = width
        self.height = height
        let bg = ImgLayer(name: "Fondo", width: width, height: height)
        if let background {
            bg.pixels.setFillColor(background)
            bg.pixels.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        layers = [bg]
        activeID = bg.id
        setHistorySource()
    }

    var active: ImgLayer? { layers.first { $0.id == activeID } }

    /// Solo para recortar (el historial guarda el tamaño anterior).
    func setSize(_ w: Int, _ h: Int) {
        width = w
        height = h
    }

    func touch() {
        revision += 1
        dirty = true
    }

    // MARK: Historial

    func push(_ e: HistEntry) {
        undoStack.append(e)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
        touch()
    }

    var undoLabel: String? { undoStack.last?.label }
    var redoLabel: String? { redoStack.last?.label }

    private func apply(_ e: HistEntry, forward: Bool) {
        switch e {
        case .region(let lid, let isMask, let r, let before, let after, _):
            if lid == quickMaskID { if let q = quickMask { Img.write(q, r, forward ? after : before) }; return }
            guard let l = layers.first(where: { $0.id == lid }) ?? allKnownLayers[lid] else { return }
            if isMask { if let m = l.mask { Img.write(m, r, forward ? after : before) } } else { Img.write(l.pixels, r, forward ? after : before) }
        case .structure(let b, let a, let ab, let aa, _):
            layers = (forward ? a : b).map { $0.restore() }
            activeID = forward ? aa : ab
        case .selection(let b, let a, _):
            selection = forward ? a : b
        case .group(let es, _):
            for x in (forward ? es : es.reversed()) { apply(x, forward: forward) }
        case .canvas(let b, let a, _):
            let st = forward ? a : b
            width = st.width
            height = st.height
            layers = st.layers.map { $0.restore() }
            activeID = st.active
            selection = st.selection
        }
    }

    /// Capas que pueden no estar en la pila (borradas) pero sí en el historial.
    private var allKnownLayers: [UUID: ImgLayer] {
        var d: [UUID: ImgLayer] = [:]
        for e in undoStack + redoStack {
            if case .structure(let b, let a, _, _, _) = e { for s in b + a { d[s.layer.id] = s.layer } }
            if case .canvas(let b, let a, _) = e { for s in b.layers + a.layers { d[s.layer.id] = s.layer } }
        }
        return d
    }

    func undo() {
        guard let e = undoStack.popLast() else { return }
        apply(e, forward: false)
        redoStack.append(e)
        touch()
    }

    func redo() {
        guard let e = redoStack.popLast() else { return }
        apply(e, forward: true)
        undoStack.append(e)
        touch()
    }

    /// Cambio de estructura de capas con un solo paso de deshacer.
    func structureChange(_ label: String, _ f: () -> Void) {
        let before = layers.map(LayerState.init), ab = activeID
        f()
        push(.structure(before: before, after: layers.map(LayerState.init), activeBefore: ab, activeAfter: activeID, label: label))
    }

    // MARK: Capas

    @discardableResult
    func addLayer(name: String? = nil, image: CGImage? = nil, above: Bool = true, at pos: CGPoint? = nil) -> ImgLayer {
        let l = ImgLayer(name: name ?? "Capa \(layers.count)", width: width, height: height)
        if let image {
            // En su posición o centrada, a su tamaño
            let x = pos.map { Int($0.x) } ?? (width - image.width) / 2
            let y = pos.map { Int($0.y) } ?? (height - image.height) / 2
            l.pixels.draw(image, in: CGRect(x: x, y: height - y - image.height, width: image.width, height: image.height))
        }
        structureChange(image == nil ? "Nueva capa" : "Colocar imagen") {
            let idx = layers.firstIndex(where: { $0.id == activeID }).map { $0 + 1 } ?? layers.count
            layers.insert(l, at: above ? idx : 0)
            activeID = l.id
            editingMask = false
        }
        return l
    }

    func deleteLayer() {
        guard layers.count > 1, let i = layers.firstIndex(where: { $0.id == activeID }) else { return }
        structureChange("Eliminar capa") {
            layers.remove(at: i)
            activeID = layers[max(0, i - 1)].id
            editingMask = false
        }
    }

    func duplicateLayer() {
        guard let l = active, let i = layers.firstIndex(where: { $0.id == l.id }) else { return }
        let c = ImgLayer(name: l.name + " copia", width: width, height: height)
        c.pixels = Img.copy(l.pixels)
        c.mask = l.mask.map(Img.copy)
        c.maskEnabled = l.maskEnabled; c.opacity = l.opacity; c.blend = l.blend; c.offset = l.offset; c.visible = l.visible
        c.kind = l.kind
        structureChange("Duplicar capa") {
            layers.insert(c, at: i + 1)
            activeID = c.id
        }
    }

    func moveLayer(_ dir: Int) {
        guard let i = layers.firstIndex(where: { $0.id == activeID }) else { return }
        let j = i + dir
        guard j >= 0, j < layers.count else { return }
        structureChange(dir > 0 ? "Subir capa" : "Bajar capa") { layers.swapAt(i, j) }
    }

    func setLayer(_ id: UUID, _ label: String, _ f: (ImgLayer) -> Void) {
        guard let l = layers.first(where: { $0.id == id }) else { return }
        structureChange(label) { f(l) }
    }

    /// Añade una máscara; con selección revela solo esa zona (⌥: al revés).
    func addMask(invert: Bool = false) {
        guard let l = active, l.mask == nil else { return }
        let m = Img.grayCtx(width, height, fill: invert ? 0 : 1)
        if let sel = selection?.image {
            m.setFillColor(gray: invert ? 1 : 0, alpha: 1)
            m.fill(CGRect(x: 0, y: 0, width: width, height: height))
            m.saveGState()
            m.clip(to: CGRect(x: -l.offset.x, y: l.offset.y, width: CGFloat(width), height: CGFloat(height)), mask: sel)
            m.setFillColor(gray: invert ? 0 : 1, alpha: 1)
            m.fill(CGRect(x: 0, y: 0, width: width, height: height))
            m.restoreGState()
        }
        structureChange("Añadir máscara") {
            l.mask = m
            l.maskEnabled = true
            editingMask = true
        }
    }

    func deleteMask(apply: Bool) {
        guard let l = active, let m = l.mask else { return }
        if apply {
            // Aplicar: lo oculto por la máscara pasa a ser transparente en los píxeles
            let r = IRect(x: 0, y: 0, w: width, h: height)
            let before = Img.read(l.pixels, r)
            if let mi = m.makeImage(), let cur = l.pixels.makeImage() {
                let tmp = Img.rgba(width, height)
                tmp.clip(to: CGRect(x: 0, y: 0, width: width, height: height), mask: mi)
                tmp.draw(cur, in: CGRect(x: 0, y: 0, width: width, height: height))
                l.pixels.clear(CGRect(x: 0, y: 0, width: width, height: height))
                if let ti = tmp.makeImage() { l.pixels.draw(ti, in: CGRect(x: 0, y: 0, width: width, height: height)) }
            }
            let after = Img.read(l.pixels, r)
            undoStack.append(.region(layer: l.id, mask: false, rect: r, before: before, after: after, label: "Aplicar máscara"))
        }
        structureChange(apply ? "Aplicar máscara" : "Eliminar máscara") {
            l.mask = nil
            editingMask = false
        }
    }

    // MARK: Composición

    /// Imagen de una capa con el trazo en curso encima (para verlo mientras se pinta).
    private func layerImage(_ l: ImgLayer) -> CGImage? {
        if let ts = transformSession, ts.layerID == l.id {
            let tmp = Img.rgba(width, height)
            let full = CGRect(x: 0, y: 0, width: width, height: height)
            tmp.draw(ts.base, in: full)
            tmp.concatenate(cgTransform(ts.t))
            tmp.draw(ts.floating, in: full)
            return tmp.makeImage()
        }
        if let s = stroke, s.layer === l, s.kind == .smudge { return s.buffer.makeImage() }
        if let s = stroke, s.layer === l, !s.onMask, let si = s.buffer.makeImage(), let base = l.pixels.makeImage() {
            let tmp = Img.rgba(width, height)
            let full = CGRect(x: 0, y: 0, width: width, height: height)
            tmp.draw(base, in: full)
            tmp.setAlpha(CGFloat(s.settings.opacity))
            tmp.setBlendMode(s.erase ? .destinationOut : .normal)
            tmp.draw(si, in: full)
            return tmp.makeImage()
        }
        return l.pixels.makeImage()
    }

    private func maskImage(_ l: ImgLayer) -> CGImage? {
        guard let m = l.mask else { return nil }
        if let s = stroke, s.layer === l, s.onMask, let si = s.buffer.makeImage(), let base = m.makeImage() {
            let tmp = Img.grayCtx(width, height, fill: 0)
            let full = CGRect(x: 0, y: 0, width: width, height: height)
            tmp.draw(base, in: full)
            tmp.setAlpha(CGFloat(s.settings.opacity))
            tmp.draw(si, in: full)
            return tmp.makeImage()
        }
        return m.makeImage()
    }

    func composite(flattenOn background: CGColor? = nil, display: Bool = false) -> CGImage? {
        let ctx = Img.rgba(width, height)
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        if let background {
            ctx.setFillColor(background)
            ctx.fill(full)
        }
        for l in layers where l.visible && !(display && l.id == hiddenWhileEditing) {
            guard let img = layerImage(l) else { continue }
            ctx.saveGState()
            ctx.setAlpha(CGFloat(l.opacity))
            ctx.setBlendMode(l.blend.cg)
            let r = full.offsetBy(dx: l.offset.x, dy: -l.offset.y)
            if l.maskEnabled, let mi = maskImage(l) { ctx.clip(to: r, mask: mi) }
            ctx.draw(img, in: r)
            ctx.restoreGState()
        }
        if display { drawQuickMaskOverlay(ctx) }
        return ctx.makeImage()
    }

    /// Color (0…255) en un punto del documento.
    func sample(_ p: CGPoint, layerOnly: Bool = false) -> (Int, Int, Int, Int)? {
        let x = Int(p.x), y = Int(p.y)
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let src: CGImage?
        if layerOnly, let l = active { src = l.pixels.makeImage() } else { src = composite() }
        guard let img = src else { return nil }
        let c = Img.rgba(1, 1)
        c.draw(img, in: CGRect(x: -x, y: -(height - 1 - y), width: width, height: height))
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        let a = Int(d[3])
        func un(_ v: UInt8) -> Int { a > 0 ? min(255, Int(v) * 255 / a) : 0 }
        return (un(d[0]), un(d[1]), un(d[2]), a)
    }

    // MARK: Selección

    func makeSelection(path: CGPath, mode: SelMode, feather: Double = 0) {
        let m = Img.grayCtx(width, height, fill: 0)
        // El trazado está en coordenadas de documento (y hacia abajo); se pasa a Core Graphics
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
        let cgPath = path.copy(using: &flip) ?? path
        m.setFillColor(gray: 1, alpha: 1)
        m.addPath(cgPath)
        m.fillPath()
        setSelection(mask: m, mode: mode, feather: feather, label: "Selección")
    }

    /// Combina una máscara nueva con la selección actual y recalcula el contorno (al 50 %).
    func setSelection(mask m: CGContext, mode: SelMode, feather: Double = 0, label: String) {
        let before = selection
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        if feather > 0.3, let img = m.makeImage() {
            let ci = CIImage(cgImage: img).clampedToExtent().applyingGaussianBlur(sigma: feather / 2).cropped(to: full)
            if let out = ANKCompositor.ciContext.createCGImage(ci, from: full, format: .L8, colorSpace: Img.gray) {
                m.clear(full)
                m.draw(out, in: full)
            }
        }
        var result = m
        if let cur = selection, mode != .replace, let curImg = cur.mask.makeImage(), let newImg = m.makeImage() {
            let r = Img.grayCtx(width, height, fill: 0)
            r.draw(curImg, in: full)
            switch mode {
            case .add:
                r.setBlendMode(.lighten)
                r.draw(newImg, in: full)
            case .subtract:
                r.clip(to: full, mask: newImg)
                r.setFillColor(gray: 0, alpha: 1)
                r.fill(full)
            case .intersect:
                r.setBlendMode(.darken)
                r.draw(newImg, in: full)
            case .replace:
                break
            }
            result = r
        }
        let outline = Img.traceOutline(result)
        selection = outline.isEmpty ? nil : ImgSelection(mask: result, outline: outline)
        push(.selection(before: before, after: selection, label: label))
    }

    func selectAll() {
        makeSelection(path: CGPath(rect: CGRect(x: 0, y: 0, width: width, height: height), transform: nil), mode: .replace)
    }

    func deselect() {
        guard selection != nil else { return }
        let before = selection
        selection = nil
        push(.selection(before: before, after: nil, label: "Deseleccionar"))
    }

    func invertSelection() {
        let before = selection
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let m = Img.grayCtx(width, height, fill: 1)
        if let cur = selection, let ci = cur.mask.makeImage() {
            m.setBlendMode(.difference)
            m.draw(ci, in: full)
        }
        let outline = Img.traceOutline(m)
        selection = outline.isEmpty ? nil : ImgSelection(mask: m, outline: outline)
        push(.selection(before: before, after: selection, label: "Invertir selección"))
    }

    /// Borra (o rellena) la selección en la capa activa.
    func fillSelection(_ color: CGColor?) {
        guard let l = active, !l.locked, l.isRaster || (editingMask && l.mask != nil) else { return }
        let target = editingMask ? (l.mask ?? l.pixels) : l.pixels
        let r = IRect(x: 0, y: 0, w: width, h: height)
        let before = Img.read(target, r)
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        target.saveGState()
        if let sel = selection?.image { target.clip(to: full.offsetBy(dx: -l.offset.x, dy: l.offset.y), mask: sel) }
        if editingMask {
            target.setFillColor(color == nil ? CGColor(gray: 0, alpha: 1) : (color ?? CGColor(gray: 1, alpha: 1)))
            target.fill(full)
        } else if let color {
            target.setFillColor(color)
            target.fill(full)
        } else {
            target.clear(full)
        }
        target.restoreGState()
        push(.region(layer: l.id, mask: editingMask && l.mask != nil, rect: r, before: before, after: Img.read(target, r),
                     label: color == nil ? "Borrar" : "Rellenar"))
    }

    // MARK: Pincel (impresiones interpoladas por distancia)

    enum StrokeKind { case paint, erase, clone, heal, pencil, history, blur, sharpen, smudge, dodge, burn, sponge }

    final class Stroke {
        let layer: ImgLayer
        let onMask: Bool
        let erase: Bool
        var kind: StrokeKind = .paint
        var sample: CGImage?          // tampón: imagen de origen (documento)
        var sampleOffset = CGPoint.zero
        var dabMask: CGImage?
        var quickTarget: CGContext?    // máscara rápida
        var prevDab: CGPoint?          // dedo: impresión anterior
        let settings: BrushSettings
        let color: CGColor
        let buffer: CGContext
        var last: CGPoint
        var leftover: Double = 0
        var dirty = IRect.zero
        init(layer: ImgLayer, onMask: Bool, erase: Bool, settings: BrushSettings, color: CGColor, buffer: CGContext, start: CGPoint) {
            self.layer = layer; self.onMask = onMask; self.erase = erase; self.settings = settings; self.color = color
            self.buffer = buffer; self.last = start
        }
    }

    var stroke: Stroke?
    // Máscara rápida (gris: blanco = seleccionado) y su identificador para el historial
    var quickMask: CGContext?
    let quickMaskID = UUID()
    // Origen del pincel de historia (estado al abrir o el fijado a mano)
    var historySource: [UUID: CGImage] = [:]
    // Capa de texto que se está escribiendo (no se dibuja en el lienzo mientras tanto)
    var hiddenWhileEditing: UUID?
    // Transformación libre en curso (⌘T)
    var transformSession: TransformSession?
    // Tampón de clonar
    @Published var cloneSource: CGPoint?
    var cloneOffset: CGPoint?
    var lastCloneLayer: UUID?

    /// Empieza un trazo en `p` (documento). Devuelve false si la capa está bloqueada.
    @discardableResult
    func beginStroke(at p: CGPoint, color: CGColor, settings: BrushSettings, erase: Bool,
                     kind: StrokeKind = .paint, sample: CGImage? = nil, sampleOffset: CGPoint = .zero) -> Bool {
        let quick = quickMask != nil && (kind == .paint || kind == .pencil || erase)
        guard let l = active, quick || (!l.locked && l.visible && l.isRaster) else { return false }
        let onMask = quick || (editingMask && l.mask != nil && (kind == .paint || kind == .pencil))
        // En la máscara: pincel = color en gris; borrador = negro (oculta)
        var c = color
        if onMask {
            let comps = NSColor(cgColor: color)?.usingColorSpace(.deviceGray)
            let g = erase ? 0 : (comps?.whiteComponent ?? 1)
            c = CGColor(srgbRed: g, green: g, blue: g, alpha: 1)
        }
        let buf = Img.rgba(width, height)
        if kind == .smudge, let base = l.pixels.makeImage() {
            buf.setBlendMode(.copy)
            buf.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
            buf.setBlendMode(.normal)
        }
        if let sel = selection?.image, !quick {
            buf.clip(to: CGRect(x: 0, y: 0, width: width, height: height).offsetBy(dx: -l.offset.x, dy: l.offset.y), mask: sel)
        }
        let s = Stroke(layer: l, onMask: onMask, erase: erase && !onMask, settings: settings, color: c, buffer: buf, start: p)
        s.kind = erase ? .erase : kind
        if quick { s.quickTarget = quickMask }
        s.sample = sample
        s.sampleOffset = sampleOffset
        stroke = s
        dab(s, at: p)
        revision += 1
        return true
    }

    func strokeTo(_ p: CGPoint) {
        guard let s = stroke else { return }
        let step = max(0.5, s.settings.size * s.settings.spacing)
        let dx = p.x - s.last.x, dy = p.y - s.last.y
        let dist = hypot(dx, dy)
        guard dist > 0 else { return }
        var d = step - s.leftover
        while d <= dist {
            let u = d / dist
            dab(s, at: CGPoint(x: s.last.x + dx * u, y: s.last.y + dy * u))
            d += step
        }
        s.leftover = dist - (d - step)
        s.last = p
        revision += 1
    }

    private func dab(_ s: Stroke, at p: CGPoint) {
        let local = CGPoint(x: p.x - s.layer.offset.x, y: p.y - s.layer.offset.y)
        let r = max(0.5, s.settings.size / 2)
        let center = CGPoint(x: local.x, y: CGFloat(height) - local.y)
        if s.kind == .smudge { smudgeDab(s, local: local, r: r); return }
        if s.kind == .pencil {
            let comps = s.color.converted(to: Img.srgb, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0, 1]
            s.buffer.saveGState()
            s.buffer.setShouldAntialias(false)
            s.buffer.setFillColor(CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: 1))
            let d = max(1, (2 * r).rounded())
            let rect = CGRect(x: (center.x - d / 2).rounded(), y: (center.y - d / 2).rounded(), width: d, height: d)
            if d <= 2 { s.buffer.fill(rect) } else { s.buffer.fillEllipse(in: rect) }
            s.buffer.restoreGState()
            s.dirty = s.dirty.union(IRect(x: Int(local.x - r) - 2, y: Int(local.y - r) - 2, w: Int(2 * r) + 5, h: Int(2 * r) + 5))
            return
        }
        if s.kind != .paint && s.kind != .erase && s.kind != .heal, let sample = s.sample {
            // Tampón: copia la muestra desplazada dentro de la huella del pincel
            if s.dabMask == nil { s.dabMask = Img.dabMask(radius: r, hardness: s.settings.hardness) }
            let dr = CGRect(x: center.x - CGFloat(r), y: center.y - CGFloat(r), width: CGFloat(2 * r), height: CGFloat(2 * r))
            s.buffer.saveGState()
            if let dm = s.dabMask { s.buffer.clip(to: dr, mask: dm) }
            s.buffer.setAlpha(CGFloat(max(0.01, min(1, s.settings.flow))))
            let full = CGRect(x: 0, y: 0, width: width, height: height)
            s.buffer.draw(sample, in: full.offsetBy(dx: -(s.layer.offset.x + s.sampleOffset.x), dy: s.layer.offset.y + s.sampleOffset.y))
            s.buffer.restoreGState()
            s.dirty = s.dirty.union(IRect(x: Int(local.x - r) - 2, y: Int(local.y - r) - 2, w: Int(2 * r) + 5, h: Int(2 * r) + 5))
            return
        }
        let flow = CGFloat(max(0.01, min(1, s.settings.flow)))
        let comps = s.color.converted(to: Img.srgb, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0, 1]
        let solid = CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: flow)
        let clear = CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: 0)
        let h = max(0, min(0.99, s.settings.hardness))
        if let g = CGGradient(colorsSpace: Img.srgb, colors: [solid, solid, clear] as CFArray, locations: [0, CGFloat(h), 1]) {
            s.buffer.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(r), options: [])
        }
        let ir = IRect(x: Int(local.x - r) - 2, y: Int(local.y - r) - 2, w: Int(2 * r) + 5, h: Int(2 * r) + 5)
        s.dirty = s.dirty.union(ir)
    }

    /// Termina el trazo: se aplica a la capa (o a la máscara) y crea un único paso de deshacer.
    func endStroke() {
        guard let s = stroke else { return }
        if s.kind == .heal { endHeal(s); return }
        stroke = nil
        let target = s.quickTarget ?? (s.onMask ? s.layer.mask! : s.layer.pixels)
        let r = s.dirty.clamped(width, height)
        guard !r.isEmpty, let si = s.buffer.makeImage() else { revision += 1; return }
        let before = Img.read(target, r)
        if s.kind == .smudge {
            Img.write(target, r, Img.read(s.buffer, r))
            push(.region(layer: s.layer.id, mask: false, rect: r, before: before, after: Img.read(target, r), label: "Dedo"))
            return
        }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        target.saveGState()
        target.setAlpha(CGFloat(s.settings.opacity))
        target.setBlendMode(s.erase ? .destinationOut : .normal)
        target.draw(si, in: full)
        target.restoreGState()
        push(.region(layer: s.quickTarget != nil ? quickMaskID : s.layer.id, mask: s.onMask, rect: r, before: before,
                     after: Img.read(target, r), label: s.quickTarget != nil ? "Máscara rápida" : strokeLabel(s)))
    }

    // MARK: Edición continua de propiedades (un solo paso de deshacer)

    private var editBefore: [LayerState]?

    func beginLayerEdit() {
        if editBefore == nil { editBefore = layers.map(LayerState.init) }
    }

    func cancelLayerEdit() { editBefore = nil }
    var isEditingLayers: Bool { editBefore != nil }

    func endLayerEdit(_ label: String) {
        guard let b = editBefore else { return }
        editBefore = nil
        push(.structure(before: b, after: layers.map(LayerState.init), activeBefore: activeID, activeAfter: activeID, label: label))
    }

    func cancelStroke() {
        stroke = nil
        revision += 1
    }

    // MARK: Mover capa

    private var moveStart: (UUID, CGPoint, [LayerState])?

    func beginMove() {
        guard let l = active, !l.locked else { return }
        moveStart = (l.id, l.offset, layers.map(LayerState.init))
    }

    func moveTo(_ delta: CGSize) {
        guard let (id, start, _) = moveStart, let l = layers.first(where: { $0.id == id }) else { return }
        l.offset = CGPoint(x: (start.x + delta.width).rounded(), y: (start.y + delta.height).rounded())
        revision += 1
    }

    func endMove() {
        guard let (_, start, before) = moveStart else { return }
        moveStart = nil
        if active?.offset != start {
            push(.structure(before: before, after: layers.map(LayerState.init), activeBefore: activeID, activeAfter: activeID, label: "Mover"))
        }
    }

    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let l = active, !l.locked else { return }
        structureChange("Mover") { l.offset = CGPoint(x: l.offset.x + dx, y: l.offset.y + dy) }
    }

    // MARK: Archivo propio (.creankimg) y exportación

    struct FileLayer: Codable {
        var id: UUID
        var name: String
        var visible: Bool
        var opacity: Double
        var blend: ImgBlend
        var locked: Bool
        var offsetX: Double
        var offsetY: Double
        var pixels: Data
        var mask: Data?
        var maskEnabled: Bool
        var kind: LayerKind?
    }

    struct FileDoc: Codable {
        var format = "CreAnk-Te Image Studio"
        var version = 1
        var name: String
        var width: Int
        var height: Int
        var dpi: Double
        var active: UUID?
        var layers: [FileLayer]
    }

    func encoded() throws -> Data {
        let fl = try layers.map { l -> FileLayer in
            guard let pi = l.pixels.makeImage(), let pd = Img.pngData(pi) else { throw LoadError(errorDescription: "no se pudo guardar la capa «\(l.name)»") }
            let md = l.mask?.makeImage().flatMap(Img.pngData)
            return FileLayer(id: l.id, name: l.name, visible: l.visible, opacity: l.opacity, blend: l.blend, locked: l.locked,
                             offsetX: l.offset.x, offsetY: l.offset.y, pixels: pd, mask: md, maskEnabled: l.maskEnabled,
                             kind: l.isRaster ? nil : l.kind)
        }
        return try JSONEncoder().encode(FileDoc(name: name, width: width, height: height, dpi: dpi, active: activeID, layers: fl))
    }

    /// Guarda de forma segura: escribe en un temporal, comprueba que se puede leer y sustituye el original.
    func save(to url: URL) throws {
        let data = try encoded()
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmp)
        _ = try JSONDecoder().decode(FileDoc.self, from: try Data(contentsOf: tmp))
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
        fileURL = url
        name = url.deletingPathExtension().lastPathComponent
        dirty = false
    }

    static func open(_ url: URL) throws -> ImageDoc {
        let data = try Data(contentsOf: url)
        let f = try JSONDecoder().decode(FileDoc.self, from: data)
        guard f.width > 0, f.height > 0, f.width * f.height <= 400_000_000 else { throw LoadError(errorDescription: "tamaño de documento no válido") }
        let doc = ImageDoc(name: url.deletingPathExtension().lastPathComponent, width: f.width, height: f.height, background: nil)
        doc.dpi = f.dpi
        var ls: [ImgLayer] = []
        let full = CGRect(x: 0, y: 0, width: f.width, height: f.height)
        for fl in f.layers {
            let l = ImgLayer(id: fl.id, name: fl.name, width: f.width, height: f.height)
            l.visible = fl.visible; l.opacity = fl.opacity; l.blend = fl.blend; l.locked = fl.locked
            l.offset = CGPoint(x: fl.offsetX, y: fl.offsetY); l.maskEnabled = fl.maskEnabled
            l.kind = fl.kind ?? .raster
            if let src = CGImageSourceCreateWithData(fl.pixels as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                l.pixels.setBlendMode(.copy)
                l.pixels.draw(img, in: full)
                l.pixels.setBlendMode(.normal)
            }
            if let md = fl.mask, let src = CGImageSourceCreateWithData(md as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                let m = Img.grayCtx(f.width, f.height, fill: 0)
                m.draw(img, in: full)
                l.mask = m
            }
            ls.append(l)
        }
        doc.layers = ls
        doc.activeID = f.active ?? ls.last?.id
        doc.setHistorySource()
        doc.fileURL = url
        doc.dirty = false
        return doc
    }

    static func fromImage(_ url: URL) -> ImageDoc? {
        guard let img = Img.loadImage(url) else { return nil }
        let doc = ImageDoc(name: url.deletingPathExtension().lastPathComponent, width: img.width, height: img.height, background: nil)
        doc.layers[0].pixels.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        doc.setHistorySource()
        doc.dirty = false
        return doc
    }

    enum ExportKind: String, CaseIterable, Identifiable {
        case png, jpeg
        var id: String { rawValue }
        var name: String { self == .png ? "PNG (con transparencia)" : "JPEG (sin transparencia)" }
        var type: UTType { self == .png ? .png : .jpeg }
        var ext: String { self == .png ? "png" : "jpg" }
    }

    /// Exporta la imagen combinada. No cambia el estado «con cambios» del documento editable.
    func export(_ kind: ExportKind, to url: URL, quality: Double = 0.92) throws {
        guard let img = composite(flattenOn: kind == .jpeg ? CGColor(gray: 1, alpha: 1) : nil),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, kind.type.identifier as CFString, 1, nil) else {
            throw LoadError(errorDescription: "no se pudo crear el archivo")
        }
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if kind == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw LoadError(errorDescription: "no se pudo escribir el archivo") }
    }
}
