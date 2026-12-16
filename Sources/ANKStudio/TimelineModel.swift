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

    var length: Double { outPoint - inPoint }
    var end: Double { start + length }
    var videoLane: Int? { isAudioOnly ? nil : track }
    var audioLane: Int? { (isAudioOnly || linkedAudio) ? track : nil }

    func sharesLane(_ o: Clip) -> Bool {
        if let a = videoLane, a == o.videoLane { return true }
        if let a = audioLane, a == o.audioLane { return true }
        return false
    }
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
        a.outPoint = c.inPoint + (t - c.start)
        var b = c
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
            l.outPoint = c.inPoint + (a - c.start)
            out.append(l)
        }
        if b < c.end - eps {
            var r = c
            if !out.isEmpty { r.id = UUID() }
            r.inPoint = c.inPoint + (b - c.start)
            r.start = b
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
