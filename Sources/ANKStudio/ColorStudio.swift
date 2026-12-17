import Foundation
import CoreImage
import CoreGraphics
import AppKit

// MARK: - Color Studio · modelo (versión 1 del esquema)
//
// Dominio de trabajo: RGB sRGB normalizado (0…1, con su curva de gamma), el mismo que usa el motor de render.
// La exposición se aplica en luz lineal (RGB × 2^EV). Los vídeos HDR llegan ya convertidos a SDR por el sistema.

struct CSParam {
    let key: String
    let label: String
    let min: Double
    let max: Double
    let def: Double
}

enum CSKind: String, Codable, CaseIterable, Identifiable {
    case balance, basics, character, depth, bleach, fade, blueSqueeze, skinSqueeze, skinTone, bw, lut
    case vignette, diffusion, halation, sharpen, grain

    var id: String { rawValue }

    var name: String {
        switch self {
        case .balance: return "Balance y exposición"
        case .basics: return "Básicas"
        case .character: return "Carácter"
        case .depth: return "Profundidad"
        case .bleach: return "Lavado"
        case .fade: return "Negros levantados"
        case .blueSqueeze: return "Unificar azules"
        case .skinSqueeze: return "Unificar piel"
        case .skinTone: return "Piel amarillo / rosa"
        case .bw: return "Blanco y negro"
        case .lut: return "LUT (.cube)"
        case .vignette: return "Viñeta"
        case .diffusion: return "Difusión"
        case .halation: return "Halación"
        case .sharpen: return "Nitidez de bordes"
        case .grain: return "Grano"
        }
    }

    var icon: String {
        switch self {
        case .balance: return "sun.max"
        case .basics: return "slider.horizontal.3"
        case .character: return "theatermasks"
        case .depth: return "square.3.layers.3d.down.right"
        case .bleach: return "drop.halffull"
        case .fade: return "circle.bottomhalf.filled"
        case .blueSqueeze: return "drop"
        case .skinSqueeze: return "person.crop.circle"
        case .skinTone: return "face.smiling"
        case .bw: return "circle.lefthalf.filled"
        case .lut: return "cube"
        case .vignette: return "circle.dashed"
        case .diffusion: return "sparkles"
        case .halation: return "flashlight.on.fill"
        case .sharpen: return "triangle"
        case .grain: return "aqi.medium"
        }
    }

    /// Operaciones de color de cada píxel (se agrupan en una tabla 3D).
    var isPointwise: Bool {
        switch self {
        case .vignette, .diffusion, .halation, .sharpen, .grain: return false
        default: return true
        }
    }

    /// Corrección técnica (se copia aparte del estilo y se conserva al cambiar de receta).
    var isCorrection: Bool { self == .balance || self == .basics }

    var params: [CSParam] {
        switch self {
        case .balance:
            return [CSParam(key: "exposicion", label: "Exposición (pasos)", min: -4, max: 4, def: 0),
                    CSParam(key: "temperatura", label: "Frío ↔ cálido", min: -1, max: 1, def: 0),
                    CSParam(key: "verdeMagenta", label: "Verde ↔ magenta", min: -1, max: 1, def: 0)]
        case .basics:
            return [CSParam(key: "contraste", label: "Contraste", min: -1, max: 1, def: 0),
                    CSParam(key: "pivote", label: "Pivote", min: 0.2, max: 0.8, def: 0.45),
                    CSParam(key: "sombras", label: "Sombras", min: -1, max: 1, def: 0),
                    CSParam(key: "luces", label: "Luces", min: -1, max: 1, def: 0),
                    CSParam(key: "negros", label: "Negros", min: -1, max: 1, def: 0),
                    CSParam(key: "blancos", label: "Blancos", min: -1, max: 1, def: 0),
                    CSParam(key: "saturacion", label: "Saturación", min: 0, max: 2, def: 1),
                    CSParam(key: "intensidad", label: "Intensidad selectiva", min: -1, max: 1, def: 0)]
        case .character:
            return [CSParam(key: "caracter", label: "Carácter", min: 0, max: 100, def: 0),
                    CSParam(key: "matiz", label: "Matiz (− cálido · + frío)", min: -100, max: 100, def: 0),
                    CSParam(key: "proteccion", label: "Protección de piel", min: 0, max: 100, def: 80),
                    CSParam(key: "tonoPiel", label: "Tono de piel (°)", min: 0, max: 60, def: 25)]
        case .depth:
            return [CSParam(key: "profundidad", label: "Profundidad", min: -100, max: 100, def: 0)]
        case .bleach:
            return [CSParam(key: "lavado", label: "Lavado", min: -100, max: 100, def: 0)]
        case .fade:
            return [CSParam(key: "negros", label: "Negros levantados", min: 0, max: 100, def: 0)]
        case .blueSqueeze:
            return [CSParam(key: "cantidad", label: "Cantidad", min: 0, max: 100, def: 0),
                    CSParam(key: "tono", label: "Tono azul (°)", min: 180, max: 260, def: 215)]
        case .skinSqueeze:
            return [CSParam(key: "cantidad", label: "Cantidad", min: 0, max: 100, def: 0),
                    CSParam(key: "tono", label: "Tono de referencia (°)", min: 0, max: 60, def: 25)]
        case .skinTone:
            return [CSParam(key: "amarilloRosa", label: "Rosa ↔ amarillo", min: -100, max: 100, def: 0),
                    CSParam(key: "tono", label: "Tono de piel (°)", min: 0, max: 60, def: 25),
                    CSParam(key: "tolerancia", label: "Tolerancia (°)", min: 5, max: 60, def: 25)]
        case .bw:
            return [CSParam(key: "rojo", label: "Rojo %", min: -50, max: 150, def: 30),
                    CSParam(key: "verde", label: "Verde %", min: -50, max: 150, def: 59),
                    CSParam(key: "azul", label: "Azul %", min: -50, max: 150, def: 11),
                    CSParam(key: "contraste", label: "Contraste", min: -1, max: 1, def: 0)]
        case .lut:
            return []
        case .vignette:
            return [CSParam(key: "fuerza", label: "Fuerza", min: 0, max: 100, def: 30),
                    CSParam(key: "radio", label: "Radio", min: 0.3, max: 1.5, def: 0.9),
                    CSParam(key: "suavidad", label: "Suavidad", min: 0.1, max: 1, def: 0.6),
                    CSParam(key: "centroX", label: "Centro X", min: 0, max: 1, def: 0.5),
                    CSParam(key: "centroY", label: "Centro Y", min: 0, max: 1, def: 0.5)]
        case .diffusion:
            return [CSParam(key: "cantidad", label: "Cantidad", min: 0, max: 100, def: 0),
                    CSParam(key: "radio", label: "Radio (px)", min: 2, max: 60, def: 20)]
        case .halation:
            return [CSParam(key: "cantidad", label: "Cantidad", min: 0, max: 100, def: 0),
                    CSParam(key: "umbral", label: "Umbral de luces", min: 0.5, max: 0.98, def: 0.8),
                    CSParam(key: "radio", label: "Radio (px)", min: 2, max: 60, def: 14)]
        case .sharpen:
            return [CSParam(key: "cantidad", label: "Cantidad", min: 0, max: 100, def: 0)]
        case .grain:
            return [CSParam(key: "cantidad", label: "Cantidad", min: 0, max: 100, def: 0),
                    CSParam(key: "tamano", label: "Tamaño", min: 0.5, max: 4, def: 1.2)]
        }
    }
}

struct CSNode: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: CSKind
    var enabled = true
    var mix = 1.0
    var params: [String: Double] = [:]
    /// Para LUT: ruta del archivo .cube.
    var path: String?

    init(_ kind: CSKind, _ p: [String: Double] = [:]) {
        self.kind = kind
        self.params = Dictionary(uniqueKeysWithValues: kind.params.map { ($0.key, $0.def) })
        for (k, v) in p { self.params[k] = v }
    }

    func v(_ k: String) -> Double { params[k] ?? kind.params.first(where: { $0.key == k })?.def ?? 0 }
}

struct ColorStudioConfig: Codable, Equatable {
    var version = 1
    var recipe = "Neutro"
    var nodes: [CSNode]

    /// Nodos del modo rápido en el orden por defecto:
    /// Limpieza → Balance → Secundaria → Piel → Estilo → Óptica → Película → Textura.
    static let quickKinds: [CSKind] = [.balance, .basics, .skinTone, .character, .depth, .bleach, .fade,
                                       .blueSqueeze, .skinSqueeze, .vignette, .diffusion, .halation, .sharpen, .grain]

    static func neutral() -> ColorStudioConfig {
        // En neutro todo a cero (la viñeta empieza apagada aunque al añadirla suelta venga al 30 %)
        ColorStudioConfig(nodes: quickKinds.map { $0 == .vignette ? CSNode($0, ["fuerza": 0]) : CSNode($0) })
    }

    var isCustom: Bool { Set(Self.quickKinds).subtracting(Set(nodes.map(\.kind))).isEmpty == false }

    func node(_ k: CSKind) -> CSNode? { nodes.first { $0.kind == k } }

    static let recipeNames = ["Neutro", "ANKFIT Acero", "SheStrong Natural", "PIVOT Naranja", "Retrato de autor",
                              "Noche urbana", "Documental cálido", "Titanio", "Verano 90", "Neón frío", "Producto limpio"]

    /// Receta original de CreAnk-Te. Conserva la corrección (balance y básicas) del plano.
    /// Devuelve también la fuerza sugerida (0…1).
    static func recipe(_ name: String, keeping base: ColorStudioConfig? = nil) -> (ColorStudioConfig, Double) {
        var c = neutral()
        c.recipe = name
        var strength = 1.0
        func set(_ k: CSKind, _ p: [String: Double]) {
            if let i = c.nodes.firstIndex(where: { $0.kind == k }) { for (key, v) in p { c.nodes[i].params[key] = v } }
        }
        switch name {
        case "ANKFIT Acero":
            set(.character, ["caracter": 38, "matiz": 20, "proteccion": 85]); set(.depth, ["profundidad": 18])
            set(.bleach, ["lavado": 8]); set(.grain, ["cantidad": 5])
        case "SheStrong Natural":
            set(.character, ["caracter": 12, "proteccion": 90]); set(.depth, ["profundidad": -6]); set(.diffusion, ["cantidad": 4])
            strength = 0.8
        case "PIVOT Naranja":
            set(.character, ["caracter": 28, "proteccion": 70]); set(.depth, ["profundidad": 14])
        case "Retrato de autor":
            if let i = c.nodes.firstIndex(where: { $0.kind == .vignette }) {
                c.nodes.insert(CSNode(.bw, ["rojo": 32, "verde": 55, "azul": 13]), at: i)
            }
            set(.basics, ["blancos": -0.2]); set(.grain, ["cantidad": 12]); set(.vignette, ["fuerza": 18])
        case "Noche urbana":
            set(.character, ["caracter": 50, "proteccion": 80]); set(.depth, ["profundidad": 10])
            set(.blueSqueeze, ["cantidad": 35]); set(.halation, ["cantidad": 8])
        case "Documental cálido":
            set(.character, ["caracter": 15, "matiz": -12]); set(.fade, ["negros": 6]); set(.grain, ["cantidad": 8])
            strength = 0.75
        case "Titanio":
            set(.character, ["caracter": 32, "proteccion": 75]); set(.depth, ["profundidad": 25]); set(.bleach, ["lavado": 38])
            set(.sharpen, ["cantidad": 8])
        case "Verano 90":
            set(.character, ["caracter": 20, "matiz": -20]); set(.fade, ["negros": 18]); set(.bleach, ["lavado": 12])
            set(.grain, ["cantidad": 17])
        case "Neón frío":
            set(.character, ["caracter": 45, "matiz": 25, "proteccion": 88]); set(.blueSqueeze, ["cantidad": 25])
            set(.diffusion, ["cantidad": 9])
        case "Producto limpio":
            set(.character, ["caracter": 0, "proteccion": 0]); set(.basics, ["luces": -0.15]); set(.sharpen, ["cantidad": 5])
        default:
            break
        }
        if let base { c = c.keepingCorrection(of: base) }
        return (c, strength)
    }

    /// Mantiene la corrección técnica (exposición, balance, básicas) de otro ajuste.
    func keepingCorrection(of base: ColorStudioConfig) -> ColorStudioConfig {
        var c = self
        for k in [CSKind.balance, .basics] {
            guard let src = base.node(k) else { continue }
            if let i = c.nodes.firstIndex(where: { $0.kind == k }) {
                if k == .basics {
                    // Las recetas pueden tocar «blancos» o «luces»; el resto viene del plano
                    var merged = src
                    merged.id = c.nodes[i].id
                    for key in ["blancos", "luces"] where c.nodes[i].v(key) != 0 { merged.params[key] = c.nodes[i].v(key) }
                    c.nodes[i] = merged
                } else {
                    var n = src
                    n.id = c.nodes[i].id
                    c.nodes[i] = n
                }
            }
        }
        return c
    }

    /// Recupera los nodos del modo rápido que falten sin tocar los demás.
    mutating func rebuildQuick() {
        for (i, k) in Self.quickKinds.enumerated() where node(k) == nil {
            nodes.insert(CSNode(k), at: min(i, nodes.count))
        }
    }
}

// MARK: - Matemática de color (por píxel)

enum ColorMath {
    @inline(__always) static func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    @inline(__always) static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x - a) / (b - a))
        return t * t * (3 - 2 * t)
    }
    @inline(__always) static func s2l(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    @inline(__always) static func l2s(_ c: Double) -> Double { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(max(0, c), 1 / 2.4) - 0.055 }
    @inline(__always) static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    static func toHSV(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 1e-9 {
            if mx == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / d + 2) }
            else { h = 60 * ((r - g) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, mx > 1e-9 ? d / mx : 0, mx)
    }

    static func fromHSV(_ h0: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let h = (h0.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let c = v * s, x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Double, Double, Double)
        switch h {
        case ..<60: (r, g, b) = (c, x, 0)
        case ..<120: (r, g, b) = (x, c, 0)
        case ..<180: (r, g, b) = (0, c, x)
        case ..<240: (r, g, b) = (0, x, c)
        case ..<300: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return (r + m, g + m, b + m)
    }

    /// Distancia angular mínima (−180…+180) de `h` a `target`.
    @inline(__always) static func angDist(_ h: Double, _ target: Double) -> Double {
        var d = (target - h).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// Máscara continua de piel (0…1) por tono, saturación y luminosidad.
    static func skinMask(_ r: Double, _ g: Double, _ b: Double, hue h0: Double = 25, tol: Double = 25) -> Double {
        let (h, s, _) = toHSV(r, g, b)
        let y = luma(r, g, b)
        let dh = abs(angDist(h, h0))
        let mh = 1 - smooth(tol * 0.6, tol * 1.4, dh)
        let ms = smooth(0.08, 0.2, s) * (1 - smooth(0.72, 0.95, s))
        let my = smooth(0.06, 0.18, y) * (1 - smooth(0.93, 1.0, y))
        return mh * ms * my
    }

    /// Cambia el tono conservando la luminancia original.
    static func shiftHue(_ r: Double, _ g: Double, _ b: Double, by dh: Double) -> (Double, Double, Double) {
        guard abs(dh) > 1e-6 else { return (r, g, b) }
        let (h, s, v) = toHSV(r, g, b)
        var (nr, ng, nb) = fromHSV(h + dh, s, v)
        let y0 = luma(r, g, b), y1 = luma(nr, ng, nb)
        if y1 > 1e-6 {
            let k = y0 / y1
            nr *= k; ng *= k; nb *= k
        }
        return (clamp(nr), clamp(ng), clamp(nb))
    }

    /// Aplica un nodo de color a un píxel. `k` escala la intensidad (grupo creativo).
    static func apply(_ n: CSNode, _ rgb: (Double, Double, Double), k: Double = 1, lut: LUTData? = nil) -> (Double, Double, Double) {
        var (r, g, b) = rgb
        switch n.kind {
        case .balance:
            let ev = n.v("exposicion"), t = n.v("temperatura"), m = n.v("verdeMagenta")
            var lr = s2l(r), lg = s2l(g), lb = s2l(b)
            let e = pow(2, ev)
            lr *= e * (1 + 0.18 * t); lg *= e * (1 - 0.12 * m); lb *= e * (1 - 0.18 * t)
            r = l2s(lr); g = l2s(lg); b = l2s(lb)
        case .basics:
            let c = n.v("contraste"), p = n.v("pivote")
            r = (r - p) * (1 + c * 0.6) + p; g = (g - p) * (1 + c * 0.6) + p; b = (b - p) * (1 + c * 0.6) + p
            let y = luma(r, g, b)
            let sh = n.v("sombras"), hl = n.v("luces")
            let ws = 1 - smooth(0, 0.5, y), wh = smooth(0.5, 1, y)
            func tone(_ x: Double) -> Double {
                var v = x
                v += sh * 0.25 * ws * (sh > 0 ? (1 - v) : v)
                v += hl * 0.25 * wh * (hl > 0 ? (1 - v) : v)
                return v
            }
            r = tone(r); g = tone(g); b = tone(b)
            let bp = -n.v("negros") * 0.08
            let wp = 1 - n.v("blancos") * 0.12
            func levels(_ x: Double) -> Double { (x - bp) / max(0.05, wp - bp) }
            r = levels(r); g = levels(g); b = levels(b)
            let sat = n.v("saturacion"), vib = n.v("intensidad")
            let (_, s0, _) = toHSV(clamp(r), clamp(g), clamp(b))
            let f = sat * (1 + vib * (1 - s0))
            let y2 = luma(r, g, b)
            r = y2 + (r - y2) * f; g = y2 + (g - y2) * f; b = y2 + (b - y2) * f
        case .character:
            let a = n.v("caracter") / 100 * k
            guard a > 1e-6 else { break }
            let y = luma(r, g, b)
            // Contraste suave en S
            func s(_ x: Double) -> Double { let c = clamp(x); return x + a * 0.45 * (c * c * (3 - 2 * c) - c) }
            r = s(r); g = s(g); b = s(b)
            // Sombras frías y luces cálidas, rotadas por el matiz (+ frío / − cálido)
            let t = n.v("matiz") / 100
            var cs = (-0.045, 0.006, 0.06), ch = (0.06, 0.015, -0.05)
            if t > 0 { ch = (ch.0 + (cs.0 * 0.6 - ch.0) * t, ch.1 + (cs.1 * 0.6 - ch.1) * t, ch.2 + (cs.2 * 0.6 - ch.2) * t) }
            if t < 0 { cs = (cs.0 + (ch.0 * 0.6 - cs.0) * -t, cs.1 + (ch.1 * 0.6 - cs.1) * -t, cs.2 + (ch.2 * 0.6 - cs.2) * -t) }
            let ws = 1 - smooth(0.10, 0.48, y), wh = smooth(0.52, 0.92, y)
            let protect = n.v("proteccion") / 100 * skinMask(clamp(rgb.0), clamp(rgb.1), clamp(rgb.2), hue: n.v("tonoPiel"))
            let w = a * (1 - protect)
            r += w * (cs.0 * ws + ch.0 * wh); g += w * (cs.1 * ws + ch.1 * wh); b += w * (cs.2 * ws + ch.2 * wh)
        case .depth:
            let p = n.v("profundidad") / 100 * k
            let y = luma(r, g, b)
            let ws = 1 - smooth(0.05, 0.5, y)
            let y2 = p >= 0 ? y * (1 - 0.35 * p * ws) : y + (-p) * 0.18 * ws * (1 - y)
            if y > 1e-5 { let q = y2 / y; r *= q; g *= q; b *= q } else { r += y2; g += y2; b += y2 }
        case .bleach:
            let w = n.v("lavado") / 100 * k
            let y = luma(r, g, b)
            let f = 1 - 0.65 * w
            r = y + (r - y) * f; g = y + (g - y) * f; b = y + (b - y) * f
            if w > 0 {
                func s(_ x: Double) -> Double { let c = clamp(x); return x + w * 0.25 * (c * c * (3 - 2 * c) - c) }
                r = s(r); g = s(g); b = s(b)
            }
        case .fade:
            let f = n.v("negros") / 100 * k
            func lift(_ x: Double) -> Double { x + f * 0.18 * (1 - smooth(0, 0.65, x)) }
            r = lift(r); g = lift(g); b = lift(b)
        case .blueSqueeze, .skinSqueeze:
            let q = n.v("cantidad") / 100 * k
            guard q > 1e-6 else { break }
            let target = n.v("tono")
            let range = n.kind == .blueSqueeze ? 45.0 : 22.0
            let (h, s, _) = toHSV(clamp(r), clamp(g), clamp(b))
            let d = angDist(h, target)
            var w = 1 - smooth(range * 0.5, range, abs(d))
            w *= smooth(0.05, 0.18, s)
            if n.kind == .skinSqueeze { w *= skinMask(clamp(r), clamp(g), clamp(b), hue: target, tol: range) }
            (r, g, b) = shiftHue(clamp(r), clamp(g), clamp(b), by: d * q * w * (n.kind == .skinSqueeze ? 0.5 : 0.85))
        case .skinTone:
            let v = n.v("amarilloRosa") / 100 * k
            guard abs(v) > 1e-6 else { break }
            let m = skinMask(clamp(r), clamp(g), clamp(b), hue: n.v("tono"), tol: n.v("tolerancia"))
            (r, g, b) = shiftHue(clamp(r), clamp(g), clamp(b), by: v * 10 * m)
        case .bw:
            let wr = n.v("rojo"), wg = n.v("verde"), wb = n.v("azul")
            let sum = max(1, wr + wg + wb)
            var y = (wr * r + wg * g + wb * b) / sum
            let c = n.v("contraste")
            y = (y - 0.5) * (1 + c * 0.6) + 0.5
            r = y; g = y; b = y
        case .lut:
            if let lut { (r, g, b) = lut.sample(clamp(r), clamp(g), clamp(b)) }
        default:
            break
        }
        let mix = n.mix
        if mix < 0.999 {
            r = rgb.0 + (r - rgb.0) * mix
            g = rgb.1 + (g - rgb.1) * mix
            b = rgb.2 + (b - rgb.2) * mix
        }
        return (clamp(r), clamp(g), clamp(b))
    }
}

// MARK: - LUT .cube

struct LUTData {
    let size: Int
    let data: [Float]   // RGB, r más rápido
    let domainMin: (Double, Double, Double)
    let domainMax: (Double, Double, Double)

    func sample(_ r0: Double, _ g0: Double, _ b0: Double) -> (Double, Double, Double) {
        let n = size - 1
        func norm(_ v: Double, _ a: Double, _ b: Double) -> Double { max(0, min(1, (v - a) / max(1e-9, b - a))) * Double(n) }
        let fr = norm(r0, domainMin.0, domainMax.0), fg = norm(g0, domainMin.1, domainMax.1), fb = norm(b0, domainMin.2, domainMax.2)
        let r = min(n - 1, Int(fr)), g = min(n - 1, Int(fg)), b = min(n - 1, Int(fb))
        let dr = fr - Double(r), dg = fg - Double(g), db = fb - Double(b)
        func at(_ i: Int, _ j: Int, _ k: Int, _ c: Int) -> Double { Double(data[((k * size + j) * size + i) * 3 + c]) }
        var out = [0.0, 0.0, 0.0]
        for c in 0..<3 {
            let c00 = at(r, g, b, c) * (1 - dr) + at(r + 1, g, b, c) * dr
            let c10 = at(r, g + 1, b, c) * (1 - dr) + at(r + 1, g + 1, b, c) * dr
            let c01 = at(r, g, b + 1, c) * (1 - dr) + at(r + 1, g, b + 1, c) * dr
            let c11 = at(r, g + 1, b + 1, c) * (1 - dr) + at(r + 1, g + 1, b + 1, c) * dr
            let c0 = c00 * (1 - dg) + c10 * dg, c1 = c01 * (1 - dg) + c11 * dg
            out[c] = c0 * (1 - db) + c1 * db
        }
        return (out[0], out[1], out[2])
    }
}

enum LUTError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let s) = self { return s }; return nil }
}

final class LUTStore: @unchecked Sendable {
    static let shared = LUTStore()
    private let lock = NSLock()
    private var cache: [String: LUTData] = [:]

    static func parse(_ text: String) throws -> LUTData {
        var size = 0
        var dmin = (0.0, 0.0, 0.0), dmax = (1.0, 1.0, 1.0)
        var vals: [Float] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts[0] == "LUT_1D_SIZE" { throw LUTError.invalid("Solo se admiten LUT 3D (este archivo es 1D).") }
            if parts[0] == "LUT_3D_SIZE", parts.count > 1, let n = Int(parts[1]) { size = n; continue }
            if parts[0] == "DOMAIN_MIN", parts.count > 3 { dmin = (Double(parts[1]) ?? 0, Double(parts[2]) ?? 0, Double(parts[3]) ?? 0); continue }
            if parts[0] == "DOMAIN_MAX", parts.count > 3 { dmax = (Double(parts[1]) ?? 1, Double(parts[2]) ?? 1, Double(parts[3]) ?? 1); continue }
            if parts.count >= 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                guard r.isFinite, g.isFinite, b.isFinite else { throw LUTError.invalid("La LUT tiene valores no válidos.") }
                vals += [r, g, b]
            }
        }
        guard size >= 2, size <= 128 else { throw LUTError.invalid("Falta LUT_3D_SIZE o el tamaño no es válido.") }
        guard vals.count == size * size * size * 3 else {
            throw LUTError.invalid("La LUT dice tamaño \(size) pero tiene \(vals.count / 3) muestras (deberían ser \(size * size * size)).")
        }
        return LUTData(size: size, data: vals, domainMin: dmin, domainMax: dmax)
    }

    func load(_ path: String) -> LUTData? {
        lock.lock()
        if let c = cache[path] { lock.unlock(); return c }
        lock.unlock()
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), let lut = try? Self.parse(text) else { return nil }
        lock.lock()
        cache[path] = lut
        lock.unlock()
        return lut
    }
}

// MARK: - Vista previa (no llega nunca al archivo exportado)

final class ColorPreview: @unchecked Sendable {
    static let shared = ColorPreview()
    private let lock = NSLock()
    private var _showSkin = false
    private var _override: [UUID: ColorStudioConfig] = [:]

    var showSkin: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _showSkin }
        set { lock.lock(); _showSkin = newValue; lock.unlock() }
    }

    func override(_ effect: UUID) -> ColorStudioConfig? {
        lock.lock(); defer { lock.unlock() }
        return _override[effect]
    }

    func setOverride(_ effect: UUID, _ c: ColorStudioConfig?) {
        lock.lock()
        _override[effect] = c
        lock.unlock()
    }

    func clearAll() {
        lock.lock()
        _override = [:]
        lock.unlock()
    }
}

// MARK: - Tabla 3D y render

final class CubeCache: @unchecked Sendable {
    static let shared = CubeCache()
    private let lock = NSLock()
    private var store: [String: Data] = [:]
    private var order: [String] = []
    static let dim = 40

    func cube(_ nodes: [CSNode], creative: Double, skin: Bool) -> Data {
        let key = (try? JSONEncoder().encode(nodes)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let full = key + "|\(creative)|\(skin)"
        lock.lock()
        if let d = store[full] { lock.unlock(); return d }
        lock.unlock()
        let n = Self.dim
        var f = [Float](repeating: 1, count: n * n * n * 4)
        let luts = nodes.map { $0.kind == .lut ? $0.path.flatMap { LUTStore.shared.load($0) } : nil }
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    var c = (Double(ri) / Double(n - 1), Double(gi) / Double(n - 1), Double(bi) / Double(n - 1))
                    let orig = c
                    for (i, node) in nodes.enumerated() where node.enabled {
                        c = ColorMath.apply(node, c, k: node.kind.isCorrection ? 1 : creative, lut: luts[i])
                    }
                    if skin {
                        let skinNode = nodes.first(where: { $0.kind == .character || $0.kind == .skinTone })
                        let m = ColorMath.skinMask(orig.0, orig.1, orig.2, hue: skinNode?.v(skinNode?.kind == .character ? "tonoPiel" : "tono") ?? 25)
                        c = (c.0 + (1 - c.0) * m * 0.75, c.1 * (1 - m * 0.75), c.2 + (1 - c.2) * m * 0.75)
                    }
                    let o = ((bi * n + gi) * n + ri) * 4
                    f[o] = Float(c.0); f[o + 1] = Float(c.1); f[o + 2] = Float(c.2); f[o + 3] = 1
                }
            }
        }
        let d = f.withUnsafeBufferPointer { Data(buffer: $0) }
        lock.lock()
        if store[full] == nil { order.append(full) }
        store[full] = d
        while order.count > 40 { store[order.removeFirst()] = nil }
        lock.unlock()
        return d
    }
}

enum ColorStudio {
    static func applyCube(_ img: CIImage, _ nodes: [CSNode], creative: Double, skin: Bool) -> CIImage {
        let data = CubeCache.shared.cube(nodes, creative: creative, skin: skin)
        // El espacio de trabajo del motor ya es sRGB: la tabla se aplica directamente sobre esos valores
        return img.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": CubeCache.dim,
            "inputCubeData": data
        ])
    }

    /// Procesa la imagen con la cadena (mismo código para miniaturas, reproducción y exportación).
    static func render(_ input: CIImage, ext: CGRect, config: ColorStudioConfig, t: Double,
                       strength: Double, creative: Double, skin: Bool = false) -> CIImage {
        if strength <= 0.0001 { return input }
        var img = input
        var pending: [CSNode] = []
        let frame = Int((t * 24).rounded(.down))
        func isIdentity(_ n: CSNode) -> Bool {
            if n.kind == .lut { return false }
            let neutral = CSNode(n.kind)
            return n.kind.params.allSatisfy { abs(n.v($0.key) - neutral.v($0.key)) < 1e-9 } && n.kind != .bw
        }
        func flush() {
            let active = pending.filter { !isIdentity($0) }
            if !active.isEmpty { img = applyCube(img, active, creative: creative, skin: false).cropped(to: ext) }
            pending = []
        }
        for n in config.nodes where n.enabled {
            if n.kind.isPointwise { pending.append(n); continue }
            if !pending.isEmpty { flush() }
            let k = creative * n.mix
            let u = Double(min(ext.width, ext.height)) / 1080
            var out = img
            switch n.kind {
            case .vignette:
                let f = n.v("fuerza") / 100 * k
                guard f > 0.001 else { continue }
                out = img.applyingFilter("CIVignetteEffect", parameters: [
                    kCIInputCenterKey: CIVector(x: ext.minX + CGFloat(n.v("centroX")) * ext.width, y: ext.maxY - CGFloat(n.v("centroY")) * ext.height),
                    kCIInputRadiusKey: max(ext.width, ext.height) * 0.5 * CGFloat(n.v("radio")),
                    kCIInputIntensityKey: f * 1.6,
                    "inputFalloff": n.v("suavidad")
                ])
            case .diffusion:
                let a = n.v("cantidad") / 100 * k
                guard a > 0.001 else { continue }
                let bl = FX.blur(img, n.v("radio") * u, ext)
                let screen = bl.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img])
                out = img.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: screen, kCIInputTimeKey: min(1, a * 3)])
            case .halation:
                let a = n.v("cantidad") / 100 * k
                guard a > 0.001 else { continue }
                let th = n.v("umbral"), kk = 1 / (1 - th)
                let hi = img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: kk, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: kk, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: kk, w: 0),
                    "inputBiasVector": CIVector(x: -th * kk, y: -th * kk, z: -th * kk, w: 0)
                ]).applyingFilter("CIColorClamp")
                // Resplandor cálido alrededor de las luces (rojo-naranja), sin velar los negros
                let warm = FX.blur(hi, n.v("radio") * u, ext).applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.6, y: 0.3, z: 0.1, w: 0),
                    "inputGVector": CIVector(x: 0.15, y: 0.1, z: 0.03, w: 0),
                    "inputBVector": CIVector(x: 0.02, y: 0.02, z: 0.02, w: 0)
                ])
                out = FX.add(FX.opacity(warm, min(1, a * 4)), img).cropped(to: ext)
            case .sharpen:
                let a = n.v("cantidad") / 100 * k
                guard a > 0.001 else { continue }
                out = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a * 3, kCIInputRadiusKey: 1.5 * u])
            case .grain:
                let a = n.v("cantidad") / 100 * k
                guard a > 0.001 else { continue }
                out = FX.grain(img, ext, amount: min(1, a * 2.2), size: n.v("tamano"), frame: frame)
            default:
                break
            }
            img = out.cropped(to: ext)
        }
        if !pending.isEmpty { flush() }
        // Selección de piel en magenta: solo vista previa (nunca se exporta)
        if skin { img = applyCube(img, [], creative: 1, skin: true).cropped(to: ext) }
        if strength < 0.999 {
            img = input.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: img, kCIInputTimeKey: strength]).cropped(to: ext)
        }
        return img.cropped(to: ext)
    }
}

extension ColorStudio {
    /// Imagen procesada para el visor del Estudio y las miniaturas. `split` < 1 enseña el original a la derecha.
    static func preview(_ src: CGImage, config: ColorStudioConfig, strength: Double, creative: Double,
                        skin: Bool = false, t: Double = 0, split: Double = 1) -> CGImage? {
        let ci = CIImage(cgImage: src)
        let ext = ci.extent
        var img = render(ci, ext: ext, config: config, t: t, strength: strength, creative: creative, skin: skin)
        if split < 0.999 {
            let sx = ext.minX + ext.width * CGFloat(max(0, split))
            img = ci.cropped(to: CGRect(x: sx, y: ext.minY, width: ext.maxX - sx, height: ext.height)).composited(over: img)
        }
        return ANKCompositor.ciContext.createCGImage(img.cropped(to: ext), from: ext)
    }
}

// MARK: - Estilos guardados

enum StyleLibrary {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CreAnk-Te/Estilos de color", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    struct Saved: Codable {
        var version = 1
        var name: String
        var nodes: [CSNode]
    }

    static func save(_ name: String, _ c: ColorStudioConfig) throws {
        // El estilo no incluye la corrección del plano ni rutas privadas
        let nodes = c.nodes.filter { !$0.kind.isCorrection }.map { n -> CSNode in
            var k = n
            if k.kind == .lut, let p = k.path { k.path = (p as NSString).lastPathComponent }
            return k
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        let safe = name.replacingOccurrences(of: "/", with: "-")
        try enc.encode(Saved(name: name, nodes: nodes)).write(to: folder.appendingPathComponent(safe + ".json"))
    }

    static func all() -> [Saved] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { u in
            guard let d = try? Data(contentsOf: u), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return nil }
            return s
        }.sorted { $0.name < $1.name }
    }

    static func apply(_ s: Saved, keeping base: ColorStudioConfig) -> ColorStudioConfig {
        var c = ColorStudioConfig(recipe: s.name, nodes: [])
        let corr = base.nodes.filter { $0.kind.isCorrection }
        c.nodes = corr + s.nodes.map { n in
            var k = n
            k.id = UUID()
            if k.kind == .lut, let p = k.path, !p.contains("/") {
                k.path = LUTLibrary.folder.appendingPathComponent(p).path
            }
            return k
        }
        return c
    }
}

enum LUTLibrary {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CreAnk-Te/LUT", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: - Instrumentos (calculados sobre los píxeles reales)

enum Scopes {
    struct Result {
        let waveform: CGImage?
        let histogram: CGImage?
        let vectorscope: CGImage?
        let clippedHigh: Double
        let clippedLow: Double
    }

    static func compute(_ img: CGImage) -> Result {
        let w = 256, h = 144
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return Result(waveform: nil, histogram: nil, vectorscope: nil, clippedHigh: 0, clippedLow: 0)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var wave = [Int](repeating: 0, count: w * 128)
        var hist = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        var vec = [Int](repeating: 0, count: 128 * 128)
        var hiClip = 0, loClip = 0
        for y in 0..<h {
            for x in 0..<w {
                let o = (y * w + x) * 4
                let r = Int(px[o]), g = Int(px[o + 1]), b = Int(px[o + 2])
                let yl = (2126 * r + 7152 * g + 722 * b) / 10000
                wave[(yl / 2) * w + x] += 1
                hist[0][r] += 1; hist[1][g] += 1; hist[2][b] += 1
                if r >= 254 || g >= 254 || b >= 254 { hiClip += 1 }
                if r <= 1 && g <= 1 && b <= 1 { loClip += 1 }
                let fr = Double(r) / 255, fg = Double(g) / 255, fb = Double(b) / 255
                let cb = -0.1146 * fr - 0.3854 * fg + 0.5 * fb
                let cr = 0.5 * fr - 0.4542 * fg - 0.0458 * fb
                let vx = Int((cb + 0.5) * 127), vy = Int((0.5 - cr) * 127)
                if vx >= 0, vx < 128, vy >= 0, vy < 128 { vec[vy * 128 + vx] += 1 }
            }
        }
        func makeImage(_ width: Int, _ height: Int, _ fill: (UnsafeMutablePointer<UInt8>) -> Void) -> CGImage? {
            guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            fill(c.data!.assumingMemoryBound(to: UInt8.self))
            return c.makeImage()
        }
        let waveImg = makeImage(w, 128) { d in
            for yy in 0..<128 {
                for x in 0..<w {
                    let v = min(255, wave[yy * w + x] * 40)
                    let o = ((yy) * w + x) * 4   // fila 0 de la imagen = abajo en CGImage
                    d[o] = UInt8(v / 3); d[o + 1] = UInt8(v); d[o + 2] = UInt8(v / 2); d[o + 3] = 255
                }
            }
        }
        let histImg = makeImage(256, 100) { d in
            let mx = max(1, hist.flatMap { $0 }.max() ?? 1)
            for x in 0..<256 {
                for ch in 0..<3 {
                    let hgt = Int(Double(hist[ch][x]) / Double(mx) * 99)
                    for yy in 0...hgt {
                        let o = (yy * 256 + x) * 4
                        d[o + ch] = 220
                        d[o + 3] = 255
                    }
                }
            }
        }
        let vecImg = makeImage(128, 128) { d in
            for i in 0..<(128 * 128) {
                let v = min(255, vec[i] * 60)
                let yy = 127 - i / 128, x = i % 128
                let o = (yy * 128 + x) * 4
                d[o] = UInt8(v / 2); d[o + 1] = UInt8(v); d[o + 2] = UInt8(v / 2); d[o + 3] = 255
            }
            // Línea orientativa de tonos de piel (~123°)
            for t in 0..<60 {
                let a = (123.0 - 90) * .pi / 180
                let x = 64 + Int(cos(a + .pi) * Double(t)), yy = 64 + Int(sin(a + .pi) * Double(t))
                if x >= 0, x < 128, yy >= 0, yy < 128 {
                    let o = ((127 - yy) * 128 + x) * 4
                    d[o] = 255; d[o + 1] = 170; d[o + 2] = 120; d[o + 3] = 255
                }
            }
        }
        let total = Double(w * h)
        return Result(waveform: waveImg, histogram: histImg, vectorscope: vecImg,
                      clippedHigh: Double(hiClip) / total, clippedLow: Double(loClip) / total)
    }
}
