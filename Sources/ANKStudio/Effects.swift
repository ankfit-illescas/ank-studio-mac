import Foundation
import CoreImage
import CoreGraphics

// MARK: - Modelo de efectos, movimiento y transiciones

struct EffectParam {
    let key: String
    let label: String
    let min: Double
    let max: Double
    let def: Double
}

enum EffectKind: String, Codable, CaseIterable, Identifiable {
    case stabilize, colorStudio, pulse, color, bw, vignette, grain, blur, glitch, vhs, rgbSplit, shake, kenBurns, sharpen

    var id: String { rawValue }

    var name: String {
        switch self {
        case .stabilize: return "Stable Cam (estabilizar)"
        case .colorStudio: return "Color Studio"
        case .pulse: return "Pulse FX (golpes)"
        case .color: return "Corrección de color"
        case .bw: return "Blanco y negro"
        case .vignette: return "Viñeta"
        case .grain: return "Grano de película"
        case .blur: return "Desenfoque"
        case .glitch: return "Glitch"
        case .vhs: return "VHS"
        case .rgbSplit: return "Separación RGB"
        case .shake: return "Sacudida de cámara"
        case .kenBurns: return "Zoom lento"
        case .sharpen: return "Nitidez"
        }
    }

    var icon: String {
        switch self {
        case .stabilize: return "video.badge.checkmark"
        case .colorStudio: return "camera.filters"
        case .pulse: return "bolt.fill"
        case .color: return "paintpalette"
        case .bw: return "circle.lefthalf.filled"
        case .vignette: return "circle.dashed"
        case .grain: return "aqi.medium"
        case .blur: return "drop"
        case .glitch: return "waveform.path.ecg"
        case .vhs: return "videoprojector"
        case .rgbSplit: return "square.3.layers.3d"
        case .shake: return "iphone.radiowaves.left.and.right"
        case .kenBurns: return "plus.magnifyingglass"
        case .sharpen: return "triangle"
        }
    }

    var params: [EffectParam] {
        switch self {
        case .stabilize:
            return []
        case .colorStudio:
            return [EffectParam(key: "fuerza", label: "Fuerza (todo el efecto)", min: 0, max: 1, def: 1),
                    EffectParam(key: "creativo", label: "Intensidad del estilo", min: 0, max: 1.5, def: 1)]
        case .pulse:
            return [EffectParam(key: "intensidad", label: "Intensidad", min: 0, max: 2, def: 1),
                    EffectParam(key: "mezcla", label: "Mezcla", min: 0, max: 1, def: 1)]
        case .color:
            return [EffectParam(key: "brillo", label: "Brillo", min: -1, max: 1, def: 0),
                    EffectParam(key: "contraste", label: "Contraste", min: -1, max: 1, def: 0),
                    EffectParam(key: "saturacion", label: "Saturación", min: 0, max: 2, def: 1),
                    EffectParam(key: "exposicion", label: "Exposición", min: -2, max: 2, def: 0),
                    EffectParam(key: "temperatura", label: "Temperatura (frío ↔ cálido)", min: -1, max: 1, def: 0)]
        case .bw:
            return [EffectParam(key: "intensidad", label: "Intensidad", min: 0, max: 1, def: 1),
                    EffectParam(key: "contraste", label: "Contraste", min: -1, max: 1, def: 0.25)]
        case .vignette:
            return [EffectParam(key: "intensidad", label: "Intensidad", min: 0, max: 2, def: 0.9),
                    EffectParam(key: "tamano", label: "Tamaño", min: 0.3, max: 1.5, def: 0.85)]
        case .grain:
            return [EffectParam(key: "cantidad", label: "Cantidad", min: 0, max: 1, def: 0.35),
                    EffectParam(key: "tamano", label: "Tamaño", min: 1, max: 4, def: 1.5)]
        case .blur:
            return [EffectParam(key: "radio", label: "Radio", min: 0, max: 60, def: 12)]
        case .glitch:
            return [EffectParam(key: "intensidad", label: "Intensidad", min: 0, max: 1, def: 0.5),
                    EffectParam(key: "frecuencia", label: "Frecuencia", min: 0, max: 1, def: 0.5)]
        case .vhs:
            return [EffectParam(key: "intensidad", label: "Intensidad", min: 0, max: 1, def: 0.7)]
        case .rgbSplit:
            return [EffectParam(key: "distancia", label: "Distancia", min: 0, max: 40, def: 8)]
        case .shake:
            return [EffectParam(key: "intensidad", label: "Intensidad", min: 0, max: 1, def: 0.4),
                    EffectParam(key: "velocidad", label: "Velocidad", min: 0.2, max: 3, def: 1)]
        case .kenBurns:
            return [EffectParam(key: "zoom", label: "Zoom (− aleja, + acerca)", min: -0.5, max: 0.5, def: 0.15)]
        case .sharpen:
            return [EffectParam(key: "cantidad", label: "Cantidad", min: 0, max: 2, def: 0.6)]
        }
    }
}

struct Effect: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: EffectKind
    var values: [String: Double]
    var enabled = true
    var pulse: PulseConfig?
    var studio: ColorStudioConfig?
    var stab: StabConfig?

    init(kind: EffectKind) {
        self.kind = kind
        self.values = Dictionary(uniqueKeysWithValues: kind.params.map { ($0.key, $0.def) })
        if kind == .pulse { pulse = PulseConfig.preset("Golpe deportivo") }
        if kind == .colorStudio { studio = ColorStudioConfig.neutral() }
        if kind == .stabilize { stab = StabConfig() }
    }

    func v(_ key: String) -> Double {
        values[key] ?? kind.params.first(where: { $0.key == key })?.def ?? 0
    }
}

struct Motion: Codable, Equatable {
    var scale: Double = 1
    var x: Double = 0
    var y: Double = 0
    var rotation: Double = 0
    var opacity: Double = 1
}

enum TransitionKind: String, Codable, CaseIterable, Identifiable {
    case dissolve, dip, slide, zoom, blur, glitch, flash
    var id: String { rawValue }
    var name: String {
        switch self {
        case .dissolve: return "Fundido encadenado"
        case .dip: return "Fundido a negro"
        case .slide: return "Deslizar"
        case .zoom: return "Zoom"
        case .blur: return "Desenfoque"
        case .glitch: return "Glitch"
        case .flash: return "Destello blanco"
        }
    }
}

struct Transition: Codable, Equatable {
    var kind: TransitionKind
    var duration: Double
}

// MARK: - Implementación con Core Image

enum FX {
    /// Número pseudoaleatorio estable (0…1) para que el glitch salga igual al ver y al exportar.
    static func rnd(_ n: Int) -> Double {
        var x = UInt64(bitPattern: Int64(n)) &+ 0x9E3779B97F4A7C15
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        x ^= x >> 31
        return Double(x % 1_000_000) / 1_000_000
    }

    static func opacity(_ img: CIImage, _ a: Double) -> CIImage {
        if a >= 0.999 { return img }
        return img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, a)))])
    }

    static func add(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }

    static func blur(_ img: CIImage, _ r: Double, _ ext: CGRect) -> CIImage {
        guard r > 0.05 else { return img }
        return img.clampedToExtent().applyingGaussianBlur(sigma: r).cropped(to: ext)
    }

    static func around(_ ext: CGRect, scale: Double, rotation: Double = 0, dx: Double = 0, dy: Double = 0) -> CGAffineTransform {
        CGAffineTransform(translationX: -ext.midX, y: -ext.midY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(rotationAngle: rotation))
            .concatenating(CGAffineTransform(translationX: ext.midX + dx, y: ext.midY + dy))
    }

    static func rgbSplit(_ img: CIImage, dx: CGFloat, dy: CGFloat = 0) -> CIImage {
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        let keepA = CIVector(x: 0, y: 0, z: 0, w: 1)
        // Cada canal conserva el alfa (si no, Core Image anula el color al premultiplicar)
        let r = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": zero, "inputBVector": zero, "inputAVector": keepA
        ]).transformed(by: CGAffineTransform(translationX: dx, y: dy))
        let g = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": zero, "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputBVector": zero, "inputAVector": keepA
        ])
        let b = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": zero, "inputGVector": zero, "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0), "inputAVector": keepA
        ]).transformed(by: CGAffineTransform(translationX: -dx, y: -dy))
        return r.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: g])
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }

    static func noise(_ ext: CGRect, seed: Int, size: Double) -> CIImage {
        let base = CIImage(color: .black).cropped(to: .zero)
        guard let gen = CIFilter(name: "CIRandomGenerator")?.outputImage else { return base }
        let ox = rnd(seed) * 4000, oy = rnd(seed &* 7 &+ 3) * 4000
        return gen
            .transformed(by: CGAffineTransform(translationX: -ox, y: -oy))
            .transformed(by: CGAffineTransform(scaleX: size, y: size))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
            .cropped(to: ext)
    }

    static func grain(_ img: CIImage, _ ext: CGRect, amount: Double, size: Double, frame: Int) -> CIImage {
        guard amount > 0.001 else { return img }
        let n = noise(ext, seed: frame, size: size * ext.height / 1080)
        let soft = n.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
        return img.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: soft, kCIInputTimeKey: min(1, amount)])
            .cropped(to: ext)
    }

    static func glitch(_ img: CIImage, _ ext: CGRect, amount: Double, freq: Double, frame: Int) -> CIImage {
        guard amount > 0.001 else { return img }
        let r = rnd(frame)
        guard r < 0.15 + freq * 0.8 else { return img }
        let u = ext.height / 1080
        var out = rgbSplit(img, dx: CGFloat(amount * 28 * (rnd(frame &* 7 &+ 1) - 0.5) * 2) * u)
        let bands = Int(2 + amount * 7)
        for i in 0..<bands {
            let y = ext.minY + CGFloat(rnd(frame &* 31 &+ i &* 3)) * ext.height
            let h = CGFloat(0.008 + rnd(frame &* 17 &+ i) * 0.07 * amount) * ext.height
            let dx = CGFloat((rnd(frame &* 13 &+ i &* 5) - 0.5) * amount * 0.25) * ext.width
            let band = out.cropped(to: CGRect(x: ext.minX, y: y, width: ext.width, height: h))
                .transformed(by: CGAffineTransform(translationX: dx, y: 0))
            out = band.composited(over: out)
        }
        return out.cropped(to: ext)
    }

    static func vhs(_ img: CIImage, _ ext: CGRect, amount: Double, frame: Int, t: Double) -> CIImage {
        guard amount > 0.001 else { return img }
        let u = ext.height / 1080
        var out = img.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1 - 0.3 * amount, kCIInputContrastKey: 1 + 0.08 * amount, kCIInputBrightnessKey: 0.02 * amount
        ])
        out = blur(out, 1.2 * amount * u, ext)
        let jitter = (rnd(frame) - 0.5) * 2
        out = rgbSplit(out, dx: CGFloat((3 + jitter) * amount * u)).cropped(to: ext)
        // Líneas de barrido
        if let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.28 * amount),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
            "inputWidth": max(1.5, 2 * u), "inputSharpness": 0.6
        ])?.outputImage {
            let horiz = stripes.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: ext)
            out = horiz.composited(over: out)
        }
        // Banda de «tracking» que sube
        let bandY = ext.minY + CGFloat((t * 0.15).truncatingRemainder(dividingBy: 1)) * ext.height
        let band = out.cropped(to: CGRect(x: ext.minX, y: bandY, width: ext.width, height: 40 * u))
            .transformed(by: CGAffineTransform(translationX: CGFloat(12 * amount * u), y: 0))
        out = band.composited(over: out)
        out = grain(out, ext, amount: 0.25 * amount, size: 1.2, frame: frame)
        return out.cropped(to: ext)
    }

    static func apply(_ effects: [Effect], to input: CIImage, ext: CGRect, t: Double, length: Double, kfStart: Double = 0) -> CIImage {
        var img = input
        let frame = Int((t * 24).rounded(.down))
        for e in effects where e.enabled {
            switch e.kind {
            case .stabilize:
                break   // se aplica antes que todo en el motor (ver ANKCompositor.layer)
            case .colorStudio:
                if let base = e.studio {
                    let cfg = ColorPreview.shared.override(e.id) ?? base
                    img = ColorStudio.render(img, ext: ext, config: cfg, t: t, strength: e.v("fuerza"),
                                             creative: e.v("creativo"), skin: ColorPreview.shared.showSkin)
                }
            case .pulse:
                if let cfg = e.pulse {
                    img = pulse(img, ext, cfg, master: e.v("intensidad"), mix: e.v("mezcla"), kt: t + kfStart)
                }
            case .color:
                img = img.applyingFilter("CIColorControls", parameters: [
                    kCIInputBrightnessKey: e.v("brillo") * 0.25,
                    kCIInputContrastKey: 1 + e.v("contraste") * 0.5,
                    kCIInputSaturationKey: e.v("saturacion")
                ])
                let ev = e.v("exposicion")
                if abs(ev) > 0.001 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) }
                let temp = e.v("temperatura")
                if abs(temp) > 0.001 {
                    img = img.applyingFilter("CITemperatureAndTint", parameters: [
                        "inputNeutral": CIVector(x: 6500, y: 0),
                        "inputTargetNeutral": CIVector(x: 6500 - temp * 3000, y: 0)
                    ])
                }
            case .bw:
                img = img.applyingFilter("CIColorControls", parameters: [
                    kCIInputSaturationKey: 1 - e.v("intensidad"),
                    kCIInputContrastKey: 1 + e.v("contraste") * 0.5
                ])
            case .vignette:
                img = img.applyingFilter("CIVignetteEffect", parameters: [
                    kCIInputCenterKey: CIVector(x: ext.midX, y: ext.midY),
                    kCIInputRadiusKey: max(ext.width, ext.height) * 0.5 * e.v("tamano"),
                    kCIInputIntensityKey: e.v("intensidad"),
                    "inputFalloff": 0.6
                ])
            case .grain:
                img = grain(img, ext, amount: e.v("cantidad"), size: e.v("tamano"), frame: frame)
            case .blur:
                img = blur(img, e.v("radio") * ext.height / 1080, ext)
            case .glitch:
                img = glitch(img, ext, amount: e.v("intensidad"), freq: e.v("frecuencia"), frame: frame)
            case .vhs:
                img = vhs(img, ext, amount: e.v("intensidad"), frame: frame, t: t)
            case .rgbSplit:
                img = rgbSplit(img, dx: CGFloat(e.v("distancia") * ext.height / 1080))
            case .shake:
                let a = e.v("intensidad"), s = e.v("velocidad")
                let dx = (sin(t * 13 * s) * 0.6 + sin(t * 29 * s + 1.3) * 0.4) * a * 0.035 * ext.width
                let dy = (sin(t * 17 * s + 0.7) * 0.6 + sin(t * 23 * s + 2.1) * 0.4) * a * 0.035 * ext.height
                let rot = sin(t * 11 * s + 0.4) * a * 1.5 * .pi / 180
                img = img.transformed(by: around(ext, scale: 1 + a * 0.09, rotation: rot, dx: dx, dy: dy))
            case .kenBurns:
                let z = e.v("zoom")
                let u = length > 0 ? max(0, min(1, t / length)) : 0
                let sc = z >= 0 ? 1 + z * u : 1 + (-z) * (1 - u)
                img = img.transformed(by: around(ext, scale: sc))
            case .sharpen:
                img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: e.v("cantidad")])
            }
            img = img.cropped(to: ext)
        }
        return img
    }

    static func motion(_ m: Motion, _ img: CIImage, _ rect: CGRect) -> CIImage {
        var o = img
        if abs(m.scale - 1) > 1e-4 || abs(m.rotation) > 1e-4 || abs(m.x) > 1e-4 || abs(m.y) > 1e-4 {
            o = o.transformed(by: around(rect, scale: max(0.01, m.scale), rotation: -m.rotation * .pi / 180,
                                         dx: m.x * rect.width, dy: -m.y * rect.height))
        }
        return opacity(o, m.opacity)
    }

    static func smooth(_ p: Double) -> Double { p * p * (3 - 2 * p) }

    /// Mezcla A (sale) y B (entra) con progreso p (0…1).
    static func transition(_ kind: TransitionKind, a: CIImage?, b: CIImage?, p: Double, rect: CGRect, frame: Int) -> CIImage {
        let clear = CIImage(color: .clear).cropped(to: rect)
        let A = (a ?? clear).cropped(to: rect)
        let B = (b ?? clear).cropped(to: rect)
        let e = smooth(p)
        switch kind {
        case .dissolve:
            return add(opacity(A, 1 - p), opacity(B, p))
        case .dip:
            return p < 0.5 ? opacity(A, 1 - 2 * p) : opacity(B, 2 * p - 1)
        case .slide:
            let a2 = A.transformed(by: CGAffineTransform(translationX: -e * rect.width, y: 0)).cropped(to: rect)
            let b2 = B.transformed(by: CGAffineTransform(translationX: (1 - e) * rect.width, y: 0)).cropped(to: rect)
            return b2.composited(over: a2)
        case .zoom:
            let a2 = opacity(A.transformed(by: around(rect, scale: 1 + e * 0.8)).cropped(to: rect), 1 - e)
            let b2 = opacity(B.transformed(by: around(rect, scale: 1.5 - 0.5 * e)).cropped(to: rect), e)
            return add(a2, b2)
        case .blur:
            let r = sin(.pi * p) * 30 * rect.height / 1080
            return add(opacity(blur(A, r, rect), 1 - p), opacity(blur(B, r, rect), p))
        case .glitch:
            let base = p < 0.5 ? A : B
            return glitch(base, rect, amount: max(0.2, sin(.pi * p)), freq: 1, frame: frame)
        case .flash:
            let base = add(opacity(A, 1 - p), opacity(B, p))
            let white = opacity(CIImage(color: .white).cropped(to: rect), sin(.pi * p))
            return white.composited(over: base)
        }
    }
}
