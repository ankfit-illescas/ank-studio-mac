import Foundation
import AppKit
import CoreGraphics
import CoreText

// MARK: - Image Studio · capas de texto y de forma (editables hasta rasterizarlas)

struct ImgRGBA: Codable, Equatable {
    var r: Double, g: Double, b: Double, a: Double
    init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
    init(_ c: NSColor) {
        let s = c.usingColorSpace(.sRGB) ?? NSColor.black
        r = Double(s.redComponent); g = Double(s.greenComponent); b = Double(s.blueComponent); a = Double(s.alphaComponent)
    }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

struct TextSpec: Codable, Equatable {
    var text: String
    var font: String            // nombre PostScript
    var size: Double            // píxeles
    var color: ImgRGBA
    var align: Int = 0          // 0 izquierda · 1 centro · 2 derecha
    var tracking: Double = 0    // milésimas de eme, como Photoshop
    var leading: Double = 1.2   // interlineado (× tamaño)
    var x: Double               // punto de anclaje (capa, y hacia abajo)
    var y: Double
}

enum ShapeKind: String, Codable, CaseIterable, Identifiable {
    case rect, ellipse, line, polygon
    var id: String { rawValue }
    var name: String {
        switch self {
        case .rect: return "Rectángulo"
        case .ellipse: return "Elipse"
        case .line: return "Línea"
        case .polygon: return "Polígono"
        }
    }
}

struct ShapeSpec: Codable, Equatable {
    var kind: ShapeKind
    var x: Double, y: Double, w: Double, h: Double   // capa, y hacia abajo (en la línea, w/h pueden ser negativos)
    var fill: ImgRGBA?
    var stroke: ImgRGBA?
    var strokeWidth: Double = 0
    var radius: Double = 0
    var sides: Int = 6
}

enum LayerKind: Codable, Equatable {
    case raster
    case text(TextSpec)
    case shape(ShapeSpec)

    var text: TextSpec? { if case .text(let t) = self { return t }; return nil }
    var shape: ShapeSpec? { if case .shape(let s) = self { return s }; return nil }

    func shifted(dx: Double, dy: Double) -> LayerKind {
        switch self {
        case .raster: return .raster
        case .text(var t): t.x += dx; t.y += dy; return .text(t)
        case .shape(var s): s.x += dx; s.y += dy; return .shape(s)
        }
    }
}

enum LayerRender {
    static func font(_ t: TextSpec) -> CTFont {
        CTFontCreateWithName(t.font as CFString, CGFloat(max(1, t.size)), nil)
    }

    static func attributed(_ t: TextSpec) -> NSAttributedString {
        let ps = NSMutableParagraphStyle()
        ps.alignment = [NSTextAlignment.left, .center, .right][max(0, min(2, t.align))]
        ps.lineHeightMultiple = 1
        ps.minimumLineHeight = CGFloat(t.size * t.leading)
        ps.maximumLineHeight = CGFloat(t.size * t.leading)
        return NSAttributedString(string: t.text.isEmpty ? " " : t.text, attributes: [
            .font: font(t) as NSFont,
            .foregroundColor: t.color.ns,
            .kern: CGFloat(t.tracking / 1000 * t.size),
            .paragraphStyle: ps
        ])
    }

    /// Caja del texto (capa, y hacia abajo).
    static func textBounds(_ t: TextSpec) -> CGRect {
        let fs = CTFramesetterCreateWithAttributedString(attributed(t))
        let sz = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(location: 0, length: 0), nil,
                                                               CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), nil)
        let w = ceil(sz.width) + 2, h = ceil(sz.height) + 2
        let x = t.align == 1 ? t.x - Double(w) / 2 : (t.align == 2 ? t.x - Double(w) : t.x)
        return CGRect(x: x, y: t.y, width: Double(w), height: Double(h))
    }

    static func shapePath(_ s: ShapeSpec) -> CGPath {
        let r = CGRect(x: s.x, y: s.y, width: s.w, height: s.h).standardized
        switch s.kind {
        case .rect:
            let rad = min(CGFloat(s.radius), r.width / 2, r.height / 2)
            return rad > 0 ? CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil) : CGPath(rect: r, transform: nil)
        case .ellipse:
            return CGPath(ellipseIn: r, transform: nil)
        case .line:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: s.x, y: s.y))
            p.addLine(to: CGPoint(x: s.x + s.w, y: s.y + s.h))
            return p
        case .polygon:
            let n = max(3, s.sides)
            let p = CGMutablePath()
            for i in 0..<n {
                let a = -Double.pi / 2 + Double(i) * 2 * .pi / Double(n)
                let q = CGPoint(x: r.midX + r.width / 2 * cos(a), y: r.midY + r.height / 2 * sin(a))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath()
            return p
        }
    }

    /// Dibuja la capa a partir de su descripción.
    static func render(_ k: LayerKind, _ w: Int, _ h: Int) -> CGContext {
        let ctx = Img.rgba(w, h)
        let H = CGFloat(h)
        switch k {
        case .raster:
            break
        case .text(let t):
            guard !t.text.isEmpty else { break }
            let b = textBounds(t)
            let fs = CTFramesetterCreateWithAttributedString(attributed(t))
            let path = CGPath(rect: CGRect(x: b.minX, y: H - b.maxY, width: b.width, height: b.height), transform: nil)
            let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
            ctx.textMatrix = .identity
            CTFrameDraw(frame, ctx)
        case .shape(let s):
            var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)
            guard let p = shapePath(s).copy(using: &flip) else { break }
            if s.kind != .line, let f = s.fill {
                ctx.addPath(p); ctx.setFillColor(f.cg); ctx.fillPath()
            }
            let sc = s.stroke ?? (s.kind == .line ? s.fill : nil)
            let sw = s.kind == .line ? max(1, s.strokeWidth) : s.strokeWidth
            if let c = sc, sw > 0 {
                ctx.addPath(p); ctx.setStrokeColor(c.cg); ctx.setLineWidth(CGFloat(sw)); ctx.setLineJoin(.miter); ctx.setLineCap(.round)
                ctx.strokePath()
            }
        }
        return ctx
    }
}

extension ImageDoc {
    @discardableResult
    func addVectorLayer(_ k: LayerKind, name: String) -> ImgLayer {
        let l = ImgLayer(name: name, width: width, height: height)
        l.kind = k
        l.pixels = LayerRender.render(k, width, height)
        structureChange(name) {
            let i = layers.firstIndex(where: { $0.id == activeID }).map { $0 + 1 } ?? layers.count
            layers.insert(l, at: i)
            activeID = l.id
            editingMask = false
        }
        return l
    }

    /// Cambia la descripción y vuelve a dibujar (sin historial: envolver con beginLayerEdit/endLayerEdit).
    func setKind(_ id: UUID, _ k: LayerKind) {
        guard let l = layers.first(where: { $0.id == id }) else { return }
        l.kind = k
        l.pixels = LayerRender.render(k, width, height)
        revision += 1
        objectWillChange.send()
    }

    func updateKind(_ id: UUID, _ k: LayerKind, label: String) {
        beginLayerEdit()
        setKind(id, k)
        endLayerEdit(label)
    }

    /// Rasterizar: la capa pasa a ser de píxeles y ya se puede pintar en ella.
    func rasterize(_ id: UUID) {
        guard let l = layers.first(where: { $0.id == id }), !l.isRaster else { return }
        structureChange("Rasterizar capa") { l.kind = .raster }
    }

    /// Capa de texto más alta bajo un punto del documento.
    func textLayer(at p: CGPoint) -> ImgLayer? {
        for l in layers.reversed() where l.visible {
            if let t = l.kind.text, LayerRender.textBounds(t).offsetBy(dx: l.offset.x, dy: l.offset.y).insetBy(dx: -4, dy: -4).contains(p) { return l }
        }
        return nil
    }

    /// Añade una capa sin historial (texto mientras se escribe; se confirma con endLayerEdit).
    func insertLayerSilently(_ l: ImgLayer) {
        let i = layers.firstIndex(where: { $0.id == activeID }).map { $0 + 1 } ?? layers.count
        layers.insert(l, at: i)
        activeID = l.id
        editingMask = false
        revision += 1
    }

    func removeLayerSilently(_ id: UUID, activate: UUID?) {
        layers.removeAll { $0.id == id }
        activeID = activate ?? layers.last?.id
        revision += 1
    }
}
