import Foundation
import AVFoundation

struct SeqSettings: Codable, Equatable {
    var width: Int = 1920
    var height: Int = 1080
    var fps: Int = 30
    var label: String { "\(width)×\(height) · \(fps) fps" }
}

enum Tool: Hashable { case select, razor }

/// Un clip en la línea de tiempo. Un clip de vídeo con sonido ocupa V[track] y A[track] (vinculados).
struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var mediaId: UUID
    var track: Int
    var isAudioOnly: Bool
    var start: Double
    var inPoint: Double
    var outPoint: Double
    var linkedAudio: Bool
    var speed: Double = 1
    var volume: Double = 1
    var fadeIn: Double = 0
    var fadeOut: Double = 0
    var effects: [Effect] = []
    var motion = Motion()
    var transIn: Transition?
    var transOut: Transition?
    /// Si no es nil, es un clip anidado: contiene otros clips (tiempos relativos a su propio inicio).
    var children: [Clip]?
    var nestName: String?
    /// Fotogramas clave por parámetro («m.scale», «fx.<id>.<param>»…). Tiempo anclado al material.
    var keyframes: [String: [Keyframe]] = [:]
    /// Si no es nil, es un título (Títulos FX).
    var title: TitleSpec?
    /// Capa de ajuste: aplica sus efectos a todo lo que hay debajo durante su duración.
    var isAdjustment = false
    /// Audio Studio: limpieza de voz (nil = sonido original).
    var audioFX: AudioFX?

    static let nestMediaID = UUID(uuidString: "00000000-0000-0000-0000-00000000A11D")!
    static let adjustMediaID = UUID(uuidString: "00000000-0000-0000-0000-00000000AD15")!
    static let titleMediaID = UUID(uuidString: "00000000-0000-0000-0000-0000000071E7")!
    var isTitle: Bool { title != nil }
    var isNest: Bool { children != nil }
    var nestDuration: Double { children?.map(\.end).max() ?? 0 }

    /// Duración en la línea de tiempo (tiene en cuenta la velocidad).
    var length: Double { (outPoint - inPoint) / speed }
    /// Segundos de archivo que avanza por cada segundo de línea de tiempo.
    func mediaTime(at t: Double) -> Double { inPoint + (t - start) * speed }
    var end: Double { start + length }
    var videoLane: Int? { isAudioOnly ? nil : track }
    var audioLane: Int? { (isAudioOnly || linkedAudio) ? track : nil }

    func sharesLane(_ o: Clip) -> Bool {
        if let a = videoLane, a == o.videoLane { return true }
        if let a = audioLane, a == o.audioLane { return true }
        return false
    }
}

extension Clip {
    enum CodingKeys: String, CodingKey {
        case id, mediaId, track, isAudioOnly, start, inPoint, outPoint, linkedAudio, speed, volume, fadeIn, fadeOut, effects, motion, transIn, transOut, children, nestName, keyframes, title, isAdjustment, audioFX
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        mediaId = try c.decode(UUID.self, forKey: .mediaId)
        track = try c.decode(Int.self, forKey: .track)
        isAudioOnly = try c.decode(Bool.self, forKey: .isAudioOnly)
        start = try c.decode(Double.self, forKey: .start)
        inPoint = try c.decode(Double.self, forKey: .inPoint)
        outPoint = try c.decode(Double.self, forKey: .outPoint)
        linkedAudio = try c.decode(Bool.self, forKey: .linkedAudio)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        effects = try c.decodeIfPresent([Effect].self, forKey: .effects) ?? []
        motion = try c.decodeIfPresent(Motion.self, forKey: .motion) ?? Motion()
        transIn = try c.decodeIfPresent(Transition.self, forKey: .transIn)
        transOut = try c.decodeIfPresent(Transition.self, forKey: .transOut)
        children = try c.decodeIfPresent([Clip].self, forKey: .children)
        nestName = try c.decodeIfPresent(String.self, forKey: .nestName)
        keyframes = try c.decodeIfPresent([String: [Keyframe]].self, forKey: .keyframes) ?? [:]
        title = try c.decodeIfPresent(TitleSpec.self, forKey: .title)
        isAdjustment = try c.decodeIfPresent(Bool.self, forKey: .isAdjustment) ?? false
        audioFX = try c.decodeIfPresent(AudioFX.self, forKey: .audioFX)
    }

    // MARK: Fotogramas clave

    /// Tiempo de fotograma clave (anclado al material, no cambia al recortar o cortar).
    func kfTime(_ seqT: Double) -> Double { seqT - start + inPoint / speed }
    func seqTime(_ kt: Double) -> Double { kt + start - inPoint / speed }
    var kfStart: Double { inPoint / speed }

    static func fxKey(_ effect: UUID, _ param: String) -> String { "fx.\(effect.uuidString).\(param)" }

    func baseValue(_ key: String) -> Double {
        switch key {
        case "m.scale": return motion.scale
        case "m.x": return motion.x
        case "m.y": return motion.y
        case "m.rotation": return motion.rotation
        case "m.opacity": return motion.opacity
        default:
            let parts = key.split(separator: ".")
            guard parts.count == 3, parts[0] == "fx", let id = UUID(uuidString: String(parts[1])),
                  let e = effects.first(where: { $0.id == id }) else { return 0 }
            return e.v(String(parts[2]))
        }
    }

    mutating func setBase(_ key: String, _ v: Double) {
        switch key {
        case "m.scale": motion.scale = v
        case "m.x": motion.x = v
        case "m.y": motion.y = v
        case "m.rotation": motion.rotation = v
        case "m.opacity": motion.opacity = v
        default:
            let parts = key.split(separator: ".")
            guard parts.count == 3, parts[0] == "fx", let id = UUID(uuidString: String(parts[1])),
                  let i = effects.firstIndex(where: { $0.id == id }) else { return }
            effects[i].values[String(parts[2])] = v
        }
    }

    func value(_ key: String, at kt: Double) -> Double {
        guard let ks = keyframes[key], let first = ks.first, let last = ks.last else { return baseValue(key) }
        if kt <= first.t { return first.v }
        if kt >= last.t { return last.v }
        for i in 1..<ks.count where kt <= ks[i].t {
            let a = ks[i - 1], b = ks[i]
            let u = (kt - a.t) / max(1e-9, b.t - a.t)
            return a.v + (b.v - a.v) * u
        }
        return last.v
    }

    /// El clip con los valores que tocan en ese instante de la secuencia.
    func animated(at seqT: Double) -> Clip {
        guard !keyframes.isEmpty else { return self }
        var c = self
        let kt = kfTime(seqT)
        for key in keyframes.keys { c.setBase(key, value(key, at: kt)) }
        return c
    }

    /// Hijos de un anidado con tiempos absolutos y recortados a la ventana visible del anidado.
    func absoluteChildren() -> [Clip] {
        guard let kids = children else { return [] }
        let off = start - inPoint
        var out: [Clip] = []
        for k in kids {
            var c = k
            c.start += off
            let pieces = ClipOps.subtract(c, -1e12, start).flatMap { ClipOps.subtract($0, end, 1e12) }
            out += pieces
        }
        return out
    }

    func uses(_ mediaId: UUID) -> Int {
        (self.mediaId == mediaId ? 1 : 0) + (children?.reduce(0) { $0 + $1.uses(mediaId) } ?? 0)
    }

    /// Lo que obliga a rehacer la composición (los efectos y el movimiento se cambian en vivo).
    var structural: Clip {
        var c = self
        c.effects = []
        c.motion = Motion()
        c.keyframes = [:]
        if c.title != nil { c.title = TitleSpec() }
        return c
    }
}

struct Keyframe: Codable, Equatable {
    var t: Double
    var v: Double
}

struct ProjectFile: Codable {
    var version = 1
    var settings: SeqSettings
    var media: [MediaItem]
    var clips: [Clip]
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case h264 = "H.264 (MP4) · máxima calidad"
    case hevc = "HEVC / H.265 (MP4) · archivos más pequeños"
    case prores = "Apple ProRes 422 (MOV) · para seguir editando"
    var id: String { rawValue }
    var preset: String {
        switch self {
        case .h264: return AVAssetExportPresetHighestQuality
        case .hevc: return AVAssetExportPresetHEVCHighestQuality
        case .prores: return AVAssetExportPresetAppleProRes422LPCM
        }
    }
    var fileType: AVFileType { self == .prores ? .mov : .mp4 }
    var ext: String { self == .prores ? "mov" : "mp4" }
}

/// Operaciones de edición (puras, sin interfaz) para poder probarlas automáticamente.
enum ClipOps {
    static let eps = 1e-4

    static func split(_ c: Clip, at t: Double) -> [Clip] {
        guard t > c.start + eps, t < c.end - eps else { return [c] }
        var a = c
        a.outPoint = c.mediaTime(at: t)
        a.fadeOut = 0
        a.transOut = nil
        var b = c
        b.fadeIn = 0
        b.transIn = nil
        b.id = UUID()
        b.start = t
        b.inPoint = a.outPoint
        return [a, b]
    }

    /// Quita de `c` el tramo [a, b) de la línea de tiempo (sobrescribir).
    static func subtract(_ c: Clip, _ a: Double, _ b: Double) -> [Clip] {
        if b <= c.start + eps || a >= c.end - eps { return [c] }
        var out: [Clip] = []
        if a > c.start + eps {
            var l = c
            l.outPoint = c.mediaTime(at: a)
            l.transOut = nil
            out.append(l)
        }
        if b < c.end - eps {
            var r = c
            if !out.isEmpty { r.id = UUID() }
            r.inPoint = c.mediaTime(at: b)
            r.start = b
            r.transIn = nil
            out.append(r)
        }
        return out
    }

    /// Los clips de `priority` ganan: lo que tengan debajo en su pista se recorta o se parte.
    static func resolveOverlaps(_ clips: inout [Clip], priority: Set<UUID>) {
        let pri = clips.filter { priority.contains($0.id) }
        var out = pri
        for o in clips where !priority.contains(o.id) {
            var pieces = [o]
            for p in pri where p.sharesLane(o) {
                pieces = pieces.flatMap { subtract($0, p.start, p.end) }
            }
            out += pieces
        }
        clips = out
    }

    /// Abre un hueco de `length` en `t` en las pistas que usaría `like` (insertar).
    static func rippleInsert(_ clips: inout [Clip], at t: Double, length: Double, like: Clip) {
        clips = clips.flatMap { $0.sharesLane(like) ? split($0, at: t) : [$0] }
        for i in clips.indices where clips[i].sharesLane(like) && clips[i].start >= t - eps {
            clips[i].start += length
        }
    }

    static func rippleDelete(_ clips: inout [Clip], removing ids: Set<UUID>) {
        let removed = clips.filter { ids.contains($0.id) }.sorted { $0.start > $1.start }
        clips.removeAll { ids.contains($0.id) }
        for r in removed {
            for i in clips.indices where clips[i].sharesLane(r) && clips[i].start >= r.end - eps {
                clips[i].start -= r.length
            }
        }
    }
}
