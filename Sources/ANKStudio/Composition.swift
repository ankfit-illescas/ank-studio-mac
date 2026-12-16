import Foundation
import AVFoundation
import CoreGraphics

struct BuiltComp {
    let composition: AVMutableComposition
    let videoComposition: AVMutableVideoComposition?
    let audioMix: AVMutableAudioMix?
}

/// Convierte la línea de tiempo en una composición de AVFoundation (la reproduce y exporta el chip del Mac).
enum CompositionBuilder {
    private struct VP {
        let clip: Clip
        let track: AVMutableCompositionTrack
        let lm: LoadedMedia
    }

    static func build(clips: [Clip], loaded: [UUID: LoadedMedia], settings: SeqSettings,
                      hiddenV: Set<Int> = [], mutedA: Set<Int> = []) -> BuiltComp {
        let comp = AVMutableComposition()
        var vt: [Int: AVMutableCompositionTrack] = [:]
        var at: [Int: AVMutableCompositionTrack] = [:]
        var vps: [VP] = []
        var aps: [(clip: Clip, lane: Int)] = []

        for c in clips.sorted(by: { $0.start < $1.start }) {
            guard let lm = loaded[c.mediaId], c.length > 0.001 else { continue }
            if let lane = c.videoLane, let src = lm.video, !hiddenV.contains(lane) {
                let t = vt[lane] ?? comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                if let t {
                    vt[lane] = t
                    if insert(c, src, lm.videoRange, into: t) { vps.append(VP(clip: c, track: t, lm: lm)) }
                }
            }
            if let lane = c.audioLane, let src = lm.audio, !mutedA.contains(lane) {
                let t = at[lane] ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                if let t {
                    at[lane] = t
                    if insert(c, src, lm.audioRange, into: t) { aps.append((c, lane)) }
                }
            }
        }

        let mix = audioMix(at, aps)
        let total = comp.duration
        guard !vps.isEmpty, total.seconds > 0 else {
            return BuiltComp(composition: comp, videoComposition: nil, audioMix: mix)
        }

        let W = CGFloat(settings.width), H = CGFloat(settings.height)
        var cuts = Set<Double>([0, total.seconds])
        for p in vps { cuts.insert(p.clip.start); cuts.insert(p.clip.end) }
        let pts = cuts.filter { $0 >= 0 && $0 <= total.seconds }.sorted()

        var instrs: [AVMutableVideoCompositionInstruction] = []
        var cursor = CMTime.zero
        if pts.count >= 2 {
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                let end = (i == pts.count - 2) ? total : cm(b)
                guard b - a > 1e-6, end > cursor else { continue }
                let ins = AVMutableVideoCompositionInstruction()
                ins.timeRange = CMTimeRange(start: cursor, end: end)
                ins.backgroundColor = CGColor(gray: 0, alpha: 1)
                let mid = (a + b) / 2
                let active = vps.filter { $0.clip.start <= mid && $0.clip.end >= mid }
                    .sorted { $0.clip.track > $1.clip.track }
                var seen = Set<CMPersistentTrackID>()
                var layers: [AVMutableVideoCompositionLayerInstruction] = []
                for p in active where !seen.contains(p.track.trackID) {
                    seen.insert(p.track.trackID)
                    let li = AVMutableVideoCompositionLayerInstruction(assetTrack: p.track)
                    li.setTransform(fit(p.lm, W, H), at: cursor)
                    layers.append(li)
                }
                ins.layerInstructions = layers
                instrs.append(ins)
                cursor = end
            }
        }
        if cursor < total {
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = CMTimeRange(start: cursor, end: total)
            ins.backgroundColor = CGColor(gray: 0, alpha: 1)
            instrs.append(ins)
        }

        let vc = AVMutableVideoComposition()
        vc.renderSize = CGSize(width: W, height: H)
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, settings.fps)))
        vc.instructions = instrs
        return BuiltComp(composition: comp, videoComposition: vc, audioMix: mix)
    }

    /// Volumen por clip y fundidos de entrada/salida.
    private static func audioMix(_ tracks: [Int: AVMutableCompositionTrack],
                                 _ aps: [(clip: Clip, lane: Int)]) -> AVMutableAudioMix? {
        guard !aps.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        var params: [AVMutableAudioMixInputParameters] = []
        for (lane, track) in tracks {
            let pr = AVMutableAudioMixInputParameters(track: track)
            for p in aps.filter({ $0.lane == lane }).sorted(by: { $0.clip.start < $1.clip.start }) {
                let c = p.clip
                let v = Float(max(0, min(1, c.volume)))
                let fi = min(max(0, c.fadeIn), c.length / 2)
                let fo = min(max(0, c.fadeOut), c.length / 2)
                if fi > 0.01 {
                    pr.setVolumeRamp(fromStartVolume: 0, toEndVolume: v, timeRange: CMTimeRange(start: cm(c.start), duration: cm(fi)))
                } else {
                    pr.setVolume(v, at: cm(c.start))
                }
                if fo > 0.01 {
                    pr.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: cm(c.end - fo), duration: cm(fo)))
                }
            }
            params.append(pr)
        }
        mix.inputParameters = params
        return mix
    }

    private static func insert(_ c: Clip, _ src: AVAssetTrack, _ avail: CMTimeRange,
                               into t: AVMutableCompositionTrack) -> Bool {
        var s = cm(c.inPoint), e = cm(c.outPoint)
        if avail.duration.seconds > 0 {
            s = CMTimeMaximum(s, avail.start)
            e = CMTimeMinimum(e, avail.end)
        }
        guard e > s else { return false }
        let speed = max(0.01, c.speed)
        var at = cm(c.start + (s.seconds - c.inPoint) / speed)
        let trackEnd = t.segments.isEmpty ? CMTime.zero : t.timeRange.end
        if at < trackEnd && (trackEnd - at).seconds < 0.05 { at = trackEnd }
        if at > trackEnd {
            t.insertEmptyTimeRange(CMTimeRange(start: trackEnd, end: at))
        }
        do {
            let srcRange = CMTimeRange(start: s, end: e)
            try t.insertTimeRange(srcRange, of: src, at: at)
            if abs(speed - 1) > 1e-4 {
                t.scaleTimeRange(CMTimeRange(start: at, duration: srcRange.duration),
                                 toDuration: cm(srcRange.duration.seconds / speed))
            }
            return true
        } catch {
            return false
        }
    }

    /// Encaja el vídeo (respetando la rotación del móvil) dentro del cuadro de la secuencia.
    static func fit(_ lm: LoadedMedia, _ W: CGFloat, _ H: CGFloat) -> CGAffineTransform {
        let r = CGRect(origin: .zero, size: lm.naturalSize).applying(lm.transform)
        guard r.width > 0, r.height > 0 else { return lm.transform }
        let s = min(W / r.width, H / r.height)
        return lm.transform
            .concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: (W - r.width * s) / 2, y: (H - r.height * s) / 2))
    }
}
