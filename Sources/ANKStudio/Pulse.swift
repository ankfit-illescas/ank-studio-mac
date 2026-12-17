import Foundation
import CoreImage
import CoreGraphics

// MARK: - Pulse FX · modelo (versión 1 del esquema)

enum PulseTrigger: String, Codable, CaseIterable, Identifiable {
    case manual, auto, rhythm
    var id: String { rawValue }
    var name: String {
        switch self {
        case .manual: return "Manual"
        case .auto: return "Automático"
        case .rhythm: return "Rítmico (BPM)"
        }
    }
}

enum PulseCurve: String, Codable, CaseIterable, Identifiable {
    case linear, smooth, expo, step
    var id: String { rawValue }
    var name: String {
        switch self {
        case .linear: return "Lineal"
        case .smooth: return "Suave"
        case .expo: return "Exponencial"
        case .step: return "Escalonada"
        }
    }
}

enum SlideDir: String, Codable, CaseIterable, Identifiable {
    case horizontal, vertical, angle, random
    var id: String { rawValue }
    var name: String {
        switch self {
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical"
        case .angle: return "Ángulo"
        case .random: return "Aleatoria"
        }
    }
}

enum EdgeMode: String, Codable, CaseIterable, Identifiable {
    case mirror, repeatTile, extend, clear, cover
    var id: String { rawValue }
    var name: String {
        switch self {
        case .mirror: return "Espejo"
        case .repeatTile: return "Repetir"
        case .extend: return "Extender borde"
        case .clear: return "Transparente"
        case .cover: return "Zoom de cobertura"
        }
    }
}

enum PulseOutput: String, Codable, CaseIterable, Identifiable {
    case normal, onlyPulses, onlyPulsesFade
    var id: String { rawValue }
    var name: String {
        switch self {
        case .normal: return "Normal"
        case .onlyPulses: return "Solo impulsos"
        case .onlyPulsesFade: return "Solo impulsos (alfa con envolvente)"
        }
    }
}

struct PulseEvent: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Instante del golpe (tiempo anclado al material, como los fotogramas clave).
    var t: Double
    var strength: Double = 1
}

struct PulseOp: Codable, Equatable {
    var on = false
    var intensity = 1.0
    var delayMs = 0.0
    var probability = 1.0
}

struct PulseConfig: Codable, Equatable {
    var version = 1
    var presetName = "Personalizado"
    var trigger: PulseTrigger = .manual
    var events: [PulseEvent] = []
    // Generación automática / rítmica
    var frequency = 1.0
    var patternSpeed = 1.0
    var timeVar = 0.3
    var strengthVar = 0.2
    var probability = 1.0
    var minGapMs = 80.0
    var bpm = 120.0
    var division = 1.0
    var phaseMs = 0.0
    var seed = 1
    var seedLocked = false
    // Envolvente
    var attackMs = 12.0
    var holdMs = 24.0
    var releaseMs = 145.0
    var curve: PulseCurve = .smooth
    var anchorPeak = true
    var bypass = false
    var output: PulseOutput = .normal
    // A · Desplazamiento
    var slide = PulseOp(on: true)
    var slideDistance = 2.8
    var slideDir: SlideDir = .horizontal
    var slideAngle = 0.0
    var slideTendency = 0.0
    var slideCone = 30.0
    var rgbPx = 3.0
    var trail = 0.5
    var edge: EdgeMode = .mirror
    // B · Zoom
    var scale = PulseOp(on: true)
    var scaleTarget = 1.12
    var anchorX = 0.5
    var anchorY = 0.5
    // C · Desenfoque
    var blur = PulseOp()
    var blurRadius = 8.0
    var blurGlow = false
    var glowThreshold = 0.75
    // D · Color
    var color = PulseOp()
    var colorAmount = 0.2
    var tint1 = [0.35, 0.55, 1.0]
    var tint2 = [1.0, 0.45, 0.1]
    var alternateColors = false
    // E · Luz
    var light = PulseOp(on: true)
    var ev = 0.35
    var veil = false
    var lightAlternate = false

    static let presetNames = ["Golpe deportivo", "Corte lateral", "Pulso limpio", "Fallo digital", "Recuerdo",
                              "Óptica inestable", "Cinta desplazada", "Impacto de marca", "Bajo musical", "Corte oscuro"]

    /// Presets propios de CreAnk-Te (A/M/R = ataque, mantenimiento, recuperación en ms).
    static func preset(_ name: String, keeping base: PulseConfig? = nil) -> PulseConfig {
        var c = PulseConfig()
        c.events = base?.events ?? []
        c.seed = base?.seed ?? 1
        c.presetName = name
        func amr(_ a: Double, _ m: Double, _ r: Double) { c.attackMs = a; c.holdMs = m; c.releaseMs = r }
        c.slide.on = false; c.scale.on = false; c.blur.on = false; c.color.on = false; c.light.on = false
        c.rgbPx = 0; c.trail = 0
        switch name {
        case "Golpe deportivo":
            amr(12, 24, 145)
            c.scale.on = true; c.scaleTarget = 1.12
            c.slide.on = true; c.slideDistance = 2.8; c.slideDir = .horizontal; c.rgbPx = 3; c.trail = 0.5
            c.light.on = true; c.ev = 0.35
        case "Corte lateral":
            amr(65, 12, 105)
            c.slide.on = true; c.slideDistance = 14; c.rgbPx = 7; c.trail = 0.9; c.edge = .mirror
            c.scale.on = true; c.scaleTarget = 1.08
        case "Pulso limpio":
            amr(30, 20, 230)
            c.scale.on = true; c.scaleTarget = 1.04
            c.light.on = true; c.ev = 0.15
        case "Fallo digital":
            amr(0, 35, 55)
            c.slide.on = true; c.slideDistance = 6; c.slideDir = .horizontal; c.rgbPx = 10; c.edge = .repeatTile
        case "Recuerdo":
            amr(85, 55, 380)
            c.blur.on = true; c.blurGlow = true; c.blurRadius = 16
            c.color.on = true; c.colorAmount = 0.18; c.tint1 = [0.35, 0.55, 1.0]
            c.scale.on = true; c.scaleTarget = 1.03
        case "Óptica inestable":
            amr(55, 25, 230)
            c.trigger = .auto; c.frequency = 0.7
            c.blur.on = true; c.blurRadius = 8
            c.scale.on = true; c.scaleTarget = 1.02
            c.slide.on = true; c.slideDistance = 0.45; c.slideDir = .random
        case "Cinta desplazada":
            amr(0, 40, 85)
            c.trigger = .auto; c.frequency = 1.3
            c.slide.on = true; c.slideDistance = 4; c.slideDir = .vertical; c.edge = .repeatTile; c.rgbPx = 2
            c.light.on = true; c.ev = -0.25
        case "Impacto de marca":
            amr(15, 35, 200)
            c.scale.on = true; c.scaleTarget = 1.18
            c.slide.on = true; c.slideDistance = 3; c.rgbPx = 4; c.edge = .clear
            c.blur.on = true; c.blurGlow = true; c.blurRadius = 9
            c.light.on = true; c.ev = 0.45
        case "Bajo musical":
            amr(10, 20, 160)
            c.trigger = .rhythm; c.bpm = 120; c.division = 1
            c.scale.on = true; c.scaleTarget = 1.10
            c.slide.on = true; c.slideDistance = 1; c.slideDir = .vertical
            c.strengthVar = 0.3
        case "Corte oscuro":
            amr(65, 35, 120)
            c.light.on = true; c.ev = -2.4
            c.scale.on = true; c.scaleTarget = 1.06
            c.blur.on = true; c.blurRadius = 12
        default:
            break
        }
        return c
    }
}

// MARK: - Pulse FX · evaluador determinista

struct PulseFrame: Equatable {
    var slideDX = 0.0          // fracción del lado corto (positivo = derecha)
    var slideDY = 0.0          // fracción del lado corto (positivo = abajo)
    var dirX = 1.0
    var dirY = 0.0
    var rgb = 0.0              // píxeles a 1080
    var trail = 0.0
    var scale = 1.0
    var blur = 0.0             // píxeles a 1080
    var colorAmount = 0.0
    var color = [1.0, 1.0, 1.0]
    var ev = 0.0
    var envelope = 0.0         // máximo de todos los operadores
    var isNeutral: Bool { envelope < 1e-6 }
}

enum PulseEngine {
    struct REvent: Equatable {
        let key: Int
        let t: Double
        let strength: Double
    }

    /// Clave estable a partir de un UUID (no depende de la sesión).
    static func stableKey(_ id: UUID) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        withUnsafeBytes(of: id.uuid) { raw in
            for b in raw { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        }
        return Int(truncatingIfNeeded: h)
    }

    /// Aleatorio reproducible por semilla / golpe / operador / propiedad.
    static func h(_ a: Int, _ b: Int, _ c: Int) -> Double {
        FX.rnd(a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791)
    }

    static func shape(_ u: Double, _ curve: PulseCurve) -> Double {
        let x = max(0, min(1, u))
        switch curve {
        case .linear: return x
        case .smooth: return x * x * (3 - 2 * x)
        case .expo: return (1 - exp(-5 * x)) / (1 - exp(-5))
        case .step: return x > 0 ? 1 : 0
        }
    }

    static func totalDuration(_ c: PulseConfig) -> Double { (c.attackMs + c.holdMs + c.releaseMs) / 1000 }

    /// Envolvente E(dt) de un golpe, dt = tiempo − instante del golpe.
    static func envelope(_ c: PulseConfig, _ dt: Double, frame: Double = 1.0 / 30) -> Double {
        let a = max(0, c.attackMs / 1000), m = max(0, c.holdMs / 1000), r = max(0, c.releaseMs / 1000)
        let x = dt - (c.anchorPeak ? -a : 0)
        if x < 0 { return 0 }
        if a + m + r <= 0 { return x < frame ? 1 : 0 }
        if x < a { return a > 0 ? shape(x / a, c.curve) : 1 }
        if x < a + m { return 1 }
        if x < a + m + r { return r > 0 ? shape(1 - (x - a - m) / r, c.curve) : 0 }
        return 0
    }

    /// Golpes (manuales y generados) dentro de un intervalo de tiempo.
    static func events(_ c: PulseConfig, from lo: Double, to hi: Double) -> [REvent] {
        var out: [REvent] = []
        for e in c.events where e.t >= lo && e.t <= hi {
            out.append(REvent(key: stableKey(e.id), t: e.t, strength: max(0, e.strength)))
        }
        switch c.trigger {
        case .manual:
            break
        case .auto:
            guard c.frequency > 0.001 else { break }
            let interval = 1 / c.frequency
            let sp = max(0.1, c.patternSpeed)
            func cand(_ k: Int) -> Double {
                let jitter = 0.45 * c.timeVar * (2 * h(c.seed, k, 1) - 1)
                return (Double(k) + jitter) * interval / sp
            }
            func accepted(_ k: Int) -> Bool { h(c.seed, k, 2) < c.probability }
            let k0 = Int(floor(lo * sp / interval)) - 1
            let k1 = Int(ceil(hi * sp / interval)) + 1
            guard k1 - k0 < 20000 else { break }
            for k in k0...k1 where accepted(k) {
                let t = cand(k)
                guard t >= lo && t <= hi else { continue }
                if accepted(k - 1) && t - cand(k - 1) < c.minGapMs / 1000 { continue }
                out.append(REvent(key: Int(truncatingIfNeeded: UInt64(bitPattern: Int64(c.seed)) &* 7_777 &+ UInt64(bitPattern: Int64(k))),
                                  t: t, strength: 1 - c.strengthVar * h(c.seed, k, 3)))
            }
        case .rhythm:
            guard c.bpm > 1 else { break }
            let period = 60 / c.bpm * max(0.0625, c.division)
            let ph = c.phaseMs / 1000
            let n0 = Int(floor((lo - ph) / period)) - 1
            let n1 = Int(ceil((hi - ph) / period)) + 1
            guard n1 - n0 < 20000 else { break }
            for n in n0...n1 where h(c.seed, n, 4) < c.probability {
                let t = ph + Double(n) * period
                guard t >= lo && t <= hi else { continue }
                out.append(REvent(key: Int(truncatingIfNeeded: UInt64(bitPattern: Int64(c.seed)) &* 9_901 &+ UInt64(bitPattern: Int64(n))),
                                  t: t, strength: 1 - c.strengthVar * h(c.seed, n, 5)))
            }
        }
        return out.sorted { $0.t < $1.t || ($0.t == $1.t && $0.key < $1.key) }
    }

    /// Fuerza efectiva de un operador y el golpe dominante (el más fuerte; desempate estable por clave).
    private static func opForce(_ c: PulseConfig, _ op: PulseOp, _ opIndex: Int, _ evs: [REvent], _ kt: Double) -> (Double, REvent?) {
        guard op.on, op.intensity > 0 else { return (0, nil) }
        var best = 0.0
        var bestE: REvent?
        let t = kt - op.delayMs / 1000
        for e in evs where h(e.key, opIndex, 11) < op.probability {
            let v = envelope(c, t - e.t) * e.strength
            if v > best + 1e-12 || (abs(v - best) <= 1e-12 && v > 0 && e.key < (bestE?.key ?? Int.max)) {
                best = v
                bestE = e
            }
        }
        return (best * op.intensity, bestE)
    }

    static func evaluate(_ c: PulseConfig, master: Double, kt: Double) -> PulseFrame {
        var f = PulseFrame()
        guard !c.bypass, master > 0 else { return f }
        let dur = totalDuration(c) + 1
        let maxDelay = [c.slide, c.scale, c.blur, c.color, c.light].map { abs($0.delayMs) / 1000 }.max() ?? 0
        let evs = events(c, from: kt - dur - maxDelay, to: kt + dur + maxDelay)
        guard !evs.isEmpty else { return f }

        let (fs, es) = opForce(c, c.slide, 1, evs, kt)
        if fs > 0, let e = es {
            let ang: Double
            switch c.slideDir {
            case .horizontal: ang = h(e.key, 1, 1) < 0.5 + c.slideTendency / 2 ? 0 : 180
            case .vertical: ang = h(e.key, 1, 1) < 0.5 + c.slideTendency / 2 ? 90 : 270
            case .angle: ang = c.slideAngle + (h(e.key, 1, 2) - 0.5) * c.slideCone
            case .random: ang = h(e.key, 1, 3) * 360
            }
            let rad = ang * .pi / 180
            let k = fs * master
            f.dirX = cos(rad)
            f.dirY = sin(rad)
            f.slideDX = f.dirX * c.slideDistance / 100 * k
            f.slideDY = f.dirY * c.slideDistance / 100 * k
            f.rgb = c.rgbPx * k
            f.trail = min(1, c.trail * min(1, k))
            f.envelope = max(f.envelope, k)
        }
        let (fz, _) = opForce(c, c.scale, 2, evs, kt)
        if fz > 0 {
            f.scale = max(0.05, 1 + fz * master * (c.scaleTarget - 1))
            f.envelope = max(f.envelope, fz * master)
        }
        let (fb, _) = opForce(c, c.blur, 3, evs, kt)
        if fb > 0 {
            f.blur = c.blurRadius * fb * master
            f.envelope = max(f.envelope, fb * master)
        }
        let (fc, ec) = opForce(c, c.color, 4, evs, kt)
        if fc > 0, let e = ec {
            f.colorAmount = min(1, c.colorAmount * fc * master)
            f.color = (c.alternateColors && h(e.key, 4, 1) < 0.5) ? c.tint2 : c.tint1
            f.envelope = max(f.envelope, fc * master)
        }
        let (fl, el) = opForce(c, c.light, 5, evs, kt)
        if fl > 0, let e = el {
            let sign = (c.lightAlternate && h(e.key, 5, 1) < 0.5) ? -1.0 : 1.0
            f.ev = max(-4, min(4, c.ev * fl * master * sign))
            f.envelope = max(f.envelope, fl * master)
        }
        return f
    }
}

// MARK: - Pulse FX · render con Core Image

extension FX {
    static func extended(_ img: CIImage, _ ext: CGRect, _ mode: EdgeMode) -> CIImage {
        switch mode {
        case .clear, .cover:
            return img
        case .extend:
            return img.clampedToExtent()
        case .repeatTile:
            var out = img
            for ix in -1...1 {
                for iy in -1...1 where !(ix == 0 && iy == 0) {
                    out = img.transformed(by: CGAffineTransform(translationX: CGFloat(ix) * ext.width, y: CGFloat(iy) * ext.height))
                        .composited(over: out)
                }
            }
            return out
        case .mirror:
            var out = img
            for ix in -1...1 {
                for iy in -1...1 where !(ix == 0 && iy == 0) {
                    var t = CGAffineTransform.identity
                    if ix != 0 {
                        let e = ix < 0 ? ext.minX : ext.maxX
                        t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * e, ty: 0))
                    }
                    if iy != 0 {
                        let e = iy < 0 ? ext.minY : ext.maxY
                        t = t.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * e))
                    }
                    out = img.transformed(by: t).composited(over: out)
                }
            }
            return out
        }
    }

    /// Pulse FX: evalúa el instante y aplica Zoom + Desplazamiento (con estela y RGB), Color, Luz y Desenfoque.
    static func pulse(_ img: CIImage, _ ext: CGRect, _ c: PulseConfig, master: Double, mix: Double, kt: Double) -> CIImage {
        if c.bypass || master <= 0 || mix <= 0 { return img }
        let st = PulseEngine.evaluate(c, master: master, kt: kt)
        if st.isNeutral {
            return c.output == .normal ? img : CIImage(color: .clear).cropped(to: ext)
        }
        let short = Double(min(ext.width, ext.height))
        let u = short / 1080
        let dx = st.slideDX * short, dy = st.slideDY * short
        let anchor = CGPoint(x: ext.minX + CGFloat(c.anchorX) * ext.width, y: ext.maxY - CGFloat(c.anchorY) * ext.height)
        var cover = 1.0
        if c.edge == .cover {
            cover = 1 + 2 * max(abs(dx) / Double(ext.width), abs(dy) / Double(ext.height)) + 2 * st.rgb * u / Double(ext.width)
        }
        func T(_ l: Double) -> CGAffineTransform {
            let s = (1 + (st.scale - 1) * l) * cover
            return CGAffineTransform(translationX: -anchor.x, y: -anchor.y)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: anchor.x + dx * l, y: anchor.y - dy * l))
        }
        let src = extended(img, ext, c.edge)
        var out: CIImage
        if st.trail > 0.02 {
            let n = 8
            out = CIImage(color: .clear).cropped(to: ext)
            for i in 0..<n {
                let l = 1 - st.trail * Double(i) / Double(n - 1)
                out = add(opacity(src.transformed(by: T(l)).cropped(to: ext.insetBy(dx: -64, dy: -64)), 1 / Double(n)), out)
            }
        } else {
            out = src.transformed(by: T(1))
        }
        if st.rgb * u > 0.05 {
            let d = st.rgb * u
            let len = max(1e-9, hypot(st.dirX, st.dirY))
            out = rgbSplit(out, dx: CGFloat(d * st.dirX / len), dy: CGFloat(-d * st.dirY / len))
        }
        out = out.cropped(to: ext)

        if st.colorAmount > 0.001 {
            let col = CIColor(red: st.color[0], green: st.color[1], blue: st.color[2])
            out = out.applyingFilter("CIColorMonochrome", parameters: [kCIInputColorKey: col, kCIInputIntensityKey: st.colorAmount])
        }
        if abs(st.ev) > 0.001 {
            out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: st.ev])
            if c.veil {
                let veilColor: CIColor = st.ev > 0 ? .white : .black
                out = opacity(CIImage(color: veilColor).cropped(to: ext), min(0.85, abs(st.ev) / 4)).composited(over: out)
            }
        }
        if st.blur * u > 0.2 {
            let r = st.blur * u
            if c.blurGlow {
                let th = max(0, min(0.98, c.glowThreshold))
                let k = 1 / (1 - th)
                let hi = out.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0),
                    "inputBiasVector": CIVector(x: -th * k, y: -th * k, z: -th * k, w: 0)
                ]).applyingFilter("CIColorClamp")
                let glow = blur(hi, r, ext)
                out = add(glow, out).cropped(to: ext)
            } else {
                out = blur(out, r, ext)
            }
        }
        if mix < 0.999 {
            out = img.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: out, kCIInputTimeKey: mix]).cropped(to: ext)
        }
        if c.output == .onlyPulsesFade { out = opacity(out, min(1, st.envelope)) }
        return out
    }
}
