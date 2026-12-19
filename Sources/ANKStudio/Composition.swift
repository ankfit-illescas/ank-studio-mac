import Foundation
import AVFoundation
import CoreGraphics

struct BuiltComp {
    let composition: AVMutableComposition
    let videoComposition: AVMutableVideoComposition?
    let audioMix: AVMutableAudioMix?
}

/// Número de pistas de vídeo/audio (accesible desde cualquier hilo).
enum Lanes {
    static let video = 3
    static let audio = 3
}

/// Convierte la línea de tiempo en una composición de AVFoundation (la reproduce y exporta el chip del Mac).
enum CompositionBuilder {
    private struct TransRegion {
        let lane: Int
        let start: Double
        let end: Double
        let kind: TransitionKind
        let a: LayerSrc?
        let b: LayerSrc?
        let handles: Bool
    }

    /// Capas de vídeo de un nivel (la secuencia principal o el interior de un anidado).
    private struct VideoSet {
        var places: [Int: [LayerSrc]] = [:]
        var regions: [TransRegion] = []
        var nests: [Int: [NestPlace]] = [:]
        var titles: [Int: [Clip]] = [:]
        var adjusts: [Int: [Clip]] = [:]

        func collectCuts(_ s: inout Set<Double>) {
            for ps in places.values { for p in ps { s.insert(p.clip.start); s.insert(p.clip.end) } }
            for r in regions { s.insert(r.start); s.insert(r.end) }
            for ts in titles.values { for c in ts { s.insert(c.start); s.insert(c.end) } }
            for ts in adjusts.values { for c in ts { s.insert(c.start); s.insert(c.end) } }
            for ns in nests.values {
                for n in ns {
                    s.insert(n.clip.start); s.insert(n.clip.end)
                    n.inner.collectCuts(&s)
                }
            }
        }

        var isEmpty: Bool {
            !places.values.contains { !$0.isEmpty } && !nests.values.contains { !$0.isEmpty }
                && !titles.values.contains { !$0.isEmpty }
        }

        func items(at m: Double) -> [RenderItem] {
            var items: [RenderItem] = []
            for lane in 0..<Lanes.video {
                if let r = regions.first(where: { $0.lane == lane && $0.start <= m && m <= $0.end }) {
                    items.append(.transition(TransSpec(a: r.a, b: r.b, kind: r.kind, start: r.start, end: r.end, handles: r.handles)))
                } else if let p = places[lane]?.first(where: { $0.clip.start <= m && m <= $0.clip.end }) {
                    items.append(.clip(p))
                } else if let n = nests[lane]?.first(where: { $0.clip.start <= m && m <= $0.clip.end }) {
                    items.append(.group(GroupSpec(clip: n.clip, items: n.inner.items(at: m))))
                } else if let tc = titles[lane]?.first(where: { $0.start <= m && m <= $0.end }) {
                    items.append(.title(TitleItem(clip: tc)))
                } else if let ac = adjusts[lane]?.first(where: { $0.start <= m && m <= $0.end }) {
                    items.append(.adjust(TitleItem(clip: ac)))
                }
            }
            return items
        }
    }

    private struct NestPlace {
        let clip: Clip
        let inner: VideoSet
    }

    static func build(clips: [Clip], loaded: [UUID: LoadedMedia], settings: SeqSettings,
                      hiddenV: Set<Int> = [], mutedA: Set<Int> = []) -> BuiltComp {
        let comp = AVMutableComposition()
        let fps = Double(max(1, settings.fps))
        let W = CGFloat(settings.width), H = CGFloat(settings.height)

        // ---- Audio (los anidados se aplanan en pistas propias)
        var at: [String: AVMutableCompositionTrack] = [:]
        var aps: [(clip: Clip, key: String)] = []
        let audioClips = flattenAudio(clips, prefix: "", volume: 1, mutedA: mutedA)
        for (c, key) in audioClips.sorted(by: { $0.0.start < $1.0.start }) {
            guard let lm = loaded[c.mediaId], c.length > 0.001, var src = lm.audio else { continue }
            var range = lm.audioRange
            // Audio Studio: versión limpia si ya está lista
            if let fx = c.audioFX, let r = AudioFXStore.shared.track(source: lm.asset.url, fx: fx) { src = r.track; range = r.range }
            let t = at[key] ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            guard let t else { continue }
            at[key] = t
            if insert(c, src, range, pre: 0, post: 0, into: t) { aps.append((c, key)) }
        }

        // ---- Vídeo
        let set = buildVideo(clips, comp: comp, loaded: loaded, W: W, H: H, fps: fps, hiddenV: hiddenV)

        // Relleno invisible: la composición dura hasta el final del último clip (títulos incluidos)
        let wanted = clips.map(\.end).max() ?? 0
        if !set.isEmpty, comp.duration.seconds < wanted - 1e-3, let blank = BlankStore.shared.track,
           let filler = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let (ft, fr) = blank
            var cur = 0.0
            let chunk = max(1, fr.duration.seconds - 1)
            while cur < wanted - 1e-6 {
                let d = min(chunk, wanted - cur)
                try? filler.insertTimeRange(CMTimeRange(start: fr.start, duration: cm(d)), of: ft, at: cm(cur))
                cur += d
            }
        }

        let mix = audioMix(at, aps)
        let total = comp.duration
        guard !set.isEmpty, total.seconds > 0 else {
            return BuiltComp(composition: comp, videoComposition: nil, audioMix: mix)
        }

        var cuts = Set<Double>([0, total.seconds])
        set.collectCuts(&cuts)
        let pts = cuts.filter { $0 >= 0 && $0 <= total.seconds }.sorted()

        var instrs: [ANKInstruction] = []
        var cursor = CMTime.zero
        if pts.count >= 2 {
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                let end = (i == pts.count - 2) ? total : cm(b)
                guard b - a > 1e-6, end > cursor else { continue }
                instrs.append(ANKInstruction(timeRange: CMTimeRange(start: cursor, end: end), items: set.items(at: (a + b) / 2)))
                cursor = end
            }
        }
        if cursor < total {
            instrs.append(ANKInstruction(timeRange: CMTimeRange(start: cursor, end: total), items: []))
        }

        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = ANKCompositor.self
        vc.renderSize = CGSize(width: W, height: H)
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        vc.instructions = instrs
        return BuiltComp(composition: comp, videoComposition: vc, audioMix: mix)
    }

    private static func flattenAudio(_ clips: [Clip], prefix: String, volume: Double, mutedA: Set<Int>) -> [(Clip, String)] {
        var out: [(Clip, String)] = []
        for c in clips {
            guard let lane = c.audioLane, mutedA.isEmpty || prefix != "" || !mutedA.contains(lane) else { continue }
            if c.isNest {
                out += flattenAudio(c.absoluteChildren(), prefix: prefix + "n\(c.id.uuidString)-", volume: volume * c.volume, mutedA: [])
            } else {
                var k = c
                k.volume = c.volume * volume
                out.append((k, prefix + "\(lane)"))
            }
        }
        return out
    }

    private static func buildVideo(_ clips: [Clip], comp: AVMutableComposition, loaded: [UUID: LoadedMedia],
                                   W: CGFloat, H: CGFloat, fps: Double, hiddenV: Set<Int>) -> VideoSet {
        var set = VideoSet()
        let tol = 0.5 / fps
        func adjacent(_ a: Clip, _ b: Clip) -> Bool { abs(a.end - b.start) < tol }

        for lane in 0..<Lanes.video where !hiddenV.contains(lane) {
            // Anidados de este carril
            let nests = clips.filter { $0.videoLane == lane && $0.isNest && $0.length > 0.001 }
            if !nests.isEmpty {
                set.nests[lane] = nests.map { n in
                    NestPlace(clip: n, inner: buildVideo(n.absoluteChildren(), comp: comp, loaded: loaded, W: W, H: H, fps: fps, hiddenV: []))
                }
            }

            let ts = clips.filter { $0.videoLane == lane && $0.isTitle && $0.length > 0.001 }
            if !ts.isEmpty { set.titles[lane] = ts }
            let adj = clips.filter { $0.videoLane == lane && $0.isAdjustment && $0.length > 0.001 }
            if !adj.isEmpty { set.adjusts[lane] = adj }

            let lc = clips.filter { $0.videoLane == lane && !$0.isNest && !$0.isTitle && !$0.isAdjustment && loaded[$0.mediaId]?.video != nil && $0.length > 0.001 }
                .sorted { $0.start < $1.start }
            guard !lc.isEmpty else { continue }
            var subs: [AVMutableCompositionTrack] = []
            for _ in 0..<2 {
                if let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) { subs.append(t) }
            }
            guard subs.count == 2 else { continue }

            var pre = [Double](repeating: 0, count: lc.count)
            var post = [Double](repeating: 0, count: lc.count)
            for i in lc.indices where i > 0 {
                guard let tr = lc[i].transIn, tr.duration > 0.01, adjacent(lc[i - 1], lc[i]),
                      let lmA = loaded[lc[i - 1].mediaId], let lmB = loaded[lc[i].mediaId] else { continue }
                let half = tr.duration / 2
                pre[i] = min(half, max(0, (lc[i].inPoint - lmB.videoRange.start.seconds) / lc[i].speed), lc[i - 1].length)
                post[i - 1] = min(half, max(0, (lmA.videoRange.end.seconds - lc[i - 1].outPoint) / lc[i - 1].speed), lc[i].length)
            }

            var lp: [LayerSrc?] = []
            for (i, c) in lc.enumerated() {
                guard let lm = loaded[c.mediaId], let src = lm.video else { lp.append(nil); continue }
                if insert(c, src, lm.videoRange, pre: pre[i], post: post[i], into: subs[i % 2]) {
                    lp.append(LayerSrc(trackID: subs[i % 2].trackID, clip: c, fit: fit(lm, W, H)))
                } else {
                    lp.append(nil)
                }
            }
            set.places[lane] = lp.compactMap { $0 }

            for i in lc.indices {
                guard let pB = lp[i] else { continue }
                let c = lc[i]
                if let tr = c.transIn, tr.duration > 0.01 {
                    if i > 0, adjacent(lc[i - 1], c), let pA = lp[i - 1] {
                        let hB = pre[i], hA = post[i - 1]
                        if hA + hB > 0.02 {
                            set.regions.append(TransRegion(lane: lane, start: c.start - hB, end: c.start + hA, kind: tr.kind, a: pA, b: pB, handles: true))
                        } else {
                            let h = min(tr.duration / 2, c.length / 2, lc[i - 1].length / 2)
                            set.regions.append(TransRegion(lane: lane, start: c.start - h, end: c.start + h, kind: tr.kind, a: pA, b: pB, handles: false))
                        }
                    } else {
                        let d = min(tr.duration, c.length)
                        set.regions.append(TransRegion(lane: lane, start: c.start, end: c.start + d, kind: tr.kind, a: nil, b: pB, handles: false))
                    }
                }
                let nextTakes = i + 1 < lc.count && adjacent(c, lc[i + 1]) && (lc[i + 1].transIn?.duration ?? 0) > 0.01
                if let tr = c.transOut, tr.duration > 0.01, !nextTakes {
                    let d = min(tr.duration, c.length)
                    set.regions.append(TransRegion(lane: lane, start: c.end - d, end: c.end, kind: tr.kind, a: pB, b: nil, handles: false))
                }
            }
        }
        return set
    }

    /// Volumen por clip y fundidos de entrada/salida.
    private static func audioMix(_ tracks: [String: AVMutableCompositionTrack],
                                 _ aps: [(clip: Clip, key: String)]) -> AVMutableAudioMix? {
        guard !aps.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        var params: [AVMutableAudioMixInputParameters] = []
        for (key, track) in tracks {
            let pr = AVMutableAudioMixInputParameters(track: track)
            for p in aps.filter({ $0.key == key }).sorted(by: { $0.clip.start < $1.clip.start }) {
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

    /// Inserta el tramo del clip (más márgenes extra para transiciones) en la pista.
    private static func insert(_ c: Clip, _ src: AVAssetTrack, _ avail: CMTimeRange, pre: Double, post: Double,
                               into t: AVMutableCompositionTrack) -> Bool {
        let speed = max(0.01, c.speed)
        var ms = c.inPoint - pre * speed
        var me = c.outPoint + post * speed
        var startT = c.start - pre
        if avail.duration.seconds > 0 {
            let a0 = avail.start.seconds, a1 = avail.end.seconds
            if ms < a0 { startT += (a0 - ms) / speed; ms = a0 }
            me = min(me, a1)
        }
        let trackEnd = t.segments.isEmpty ? 0 : t.timeRange.end.seconds
        if startT < trackEnd {
            let d = trackEnd - startT
            if d > 0.05 { ms += d * speed }
            startT = trackEnd
        }
        if startT < 0 { ms += -startT * speed; startT = 0 }
        guard me - ms > 0.001 else { return false }
        let at = cm(startT)
        if startT > trackEnd + 1e-6 {
            t.insertEmptyTimeRange(CMTimeRange(start: cm(trackEnd), end: at))
        }
        do {
            let srcRange = CMTimeRange(start: cm(ms), end: cm(me))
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
