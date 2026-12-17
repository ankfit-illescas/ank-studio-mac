import Foundation
import AVFoundation
import CoreImage
import Metal

/// Estado actual de los clips para el motor de render (permite cambiar efectos al vuelo sin reconstruir).
final class RenderStore: @unchecked Sendable {
    static let shared = RenderStore()
    private let lock = NSLock()
    private var clips: [UUID: Clip] = [:]

    func set(_ cs: [Clip]) {
        let d = Dictionary(cs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        lock.lock()
        clips = d
        lock.unlock()
    }

    func clip(_ id: UUID) -> Clip? {
        lock.lock()
        defer { lock.unlock() }
        return clips[id]
    }
}

struct LayerSrc: @unchecked Sendable {
    let trackID: CMPersistentTrackID
    let clip: Clip
    let fit: CGAffineTransform
}

struct TransSpec: @unchecked Sendable {
    let a: LayerSrc?
    let b: LayerSrc?
    let kind: TransitionKind
    let start: Double
    let end: Double
    let handles: Bool
}

struct TitleItem: @unchecked Sendable {
    let clip: Clip
}

struct GroupSpec: @unchecked Sendable {
    let clip: Clip
    let items: [RenderItem]
}

enum RenderItem: @unchecked Sendable {
    case clip(LayerSrc)
    case transition(TransSpec)
    case group(GroupSpec)
    case title(TitleItem)
    case adjust(TitleItem)

    func collectTracks(_ ids: inout Set<CMPersistentTrackID>) {
        switch self {
        case .clip(let l): ids.insert(l.trackID)
        case .transition(let s):
            if let a = s.a { ids.insert(a.trackID) }
            if let b = s.b { ids.insert(b.trackID) }
        case .group(let g):
            for it in g.items { it.collectTracks(&ids) }
        case .title, .adjust:
            break
        }
    }
}

final class ANKInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let items: [RenderItem]

    init(timeRange: CMTimeRange, items: [RenderItem]) {
        self.timeRange = timeRange
        self.items = items
        var ids = Set<CMPersistentTrackID>()
        for it in items { it.collectTracks(&ids) }
        self.requiredSourceTrackIDs = ids.isEmpty ? nil : ids.sorted().map { NSNumber(value: $0) }
        super.init()
    }
}

/// Motor de render: compone cada fotograma con Core Image sobre Metal (GPU del Mac).
final class ANKCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    static let ciContext: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        var opts: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: srgb, .outputColorSpace: srgb]
        opts[.name] = "ANK Studio"
        if let dev = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: dev, options: opts) }
        return CIContext(options: opts)
    }()

    private let queue = DispatchQueue(label: "es.ankfit.render", qos: .userInteractive)

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()
    ]

    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool { self.render(request) }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}

    private func render(_ req: AVAsynchronousVideoCompositionRequest) {
        guard let out = req.renderContext.newPixelBuffer() else {
            req.finish(with: NSError(domain: "ANKStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "Sin memoria de vídeo"]))
            return
        }
        let size = req.renderContext.size
        let rect = CGRect(origin: .zero, size: size)
        let t = req.compositionTime.seconds
        var canvas = CIImage(color: .black).cropped(to: rect)
        if let ins = req.videoCompositionInstruction as? ANKInstruction {
            canvas = renderItems(ins.items, req, t, rect, over: canvas)
        }
        Self.ciContext.render(canvas.cropped(to: rect), to: out, bounds: rect, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        req.finish(withComposedVideoFrame: out)
    }

    private func renderItems(_ items: [RenderItem], _ req: AVAsynchronousVideoCompositionRequest, _ t: Double,
                             _ rect: CGRect, over base: CIImage) -> CIImage {
        var canvas = base
        for item in items {
            switch item {
            case .clip(let l):
                if let img = layer(l, req, t, rect) { canvas = img.composited(over: canvas) }
            case .transition(let s):
                let dur = max(0.001, s.end - s.start)
                let p = max(0, min(1, (t - s.start) / dur))
                var kind = s.kind
                if !s.handles && s.a != nil && s.b != nil && kind != .slide { kind = .dip }
                let a = s.a.flatMap { layer($0, req, t, rect) }
                let b = s.b.flatMap { layer($0, req, t, rect) }
                let img = FX.transition(kind, a: a, b: b, p: p, rect: rect, frame: Int(t * 24))
                canvas = img.composited(over: canvas)
            case .group(let g):
                // Anidado: se dibuja su contenido como una sola capa y luego sus efectos y movimiento
                let live = (RenderStore.shared.clip(g.clip.id) ?? g.clip).animated(at: t)
                var img = renderItems(g.items, req, t, rect, over: CIImage(color: .clear).cropped(to: rect))
                if !live.effects.isEmpty {
                    img = FX.apply(live.effects, to: img, ext: rect, t: t - g.clip.start, length: g.clip.length, kfStart: live.kfStart)
                }
                img = FX.motion(live.motion, img, rect).cropped(to: rect)
                canvas = img.composited(over: canvas)
            case .adjust(let ai):
                // Capa de ajuste: procesa lo que hay debajo (los títulos de encima no se tocan)
                let live = (RenderStore.shared.clip(ai.clip.id) ?? ai.clip).animated(at: t)
                guard !live.effects.isEmpty else { continue }
                let processed = FX.apply(live.effects, to: canvas, ext: rect, t: t - ai.clip.start, length: ai.clip.length,
                                         kfStart: live.kfStart).cropped(to: rect)
                canvas = FX.opacity(processed, live.motion.opacity).composited(over: canvas).cropped(to: rect)
            case .title(let ti):
                let live = (RenderStore.shared.clip(ti.clip.id) ?? ti.clip).animated(at: t)
                guard let spec = live.title else { continue }
                var img = TitleRenderer.image(spec, size: rect.size, t: t - ti.clip.start, length: ti.clip.length)
                if !live.effects.isEmpty {
                    img = FX.apply(live.effects, to: img, ext: rect, t: t - ti.clip.start, length: ti.clip.length, kfStart: live.kfStart)
                }
                img = FX.motion(live.motion, img, rect).cropped(to: rect)
                canvas = img.composited(over: canvas)
            }
        }
        return canvas
    }

    private func layer(_ l: LayerSrc, _ req: AVAsynchronousVideoCompositionRequest, _ t: Double, _ rect: CGRect) -> CIImage? {
        guard let pb = req.sourceFrame(byTrackID: l.trackID) else { return nil }
        let live = (RenderStore.shared.clip(l.clip.id) ?? l.clip).animated(at: t)
        let h = CGFloat(CVPixelBufferGetHeight(pb))
        // Las transformaciones de vídeo usan origen arriba-izquierda; Core Image, abajo-izquierda.
        let flipSrc = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.height)
        var img = CIImage(cvPixelBuffer: pb).transformed(by: flipSrc.concatenating(l.fit).concatenating(flipOut))
        let ext = img.extent.intersection(rect)
        guard !ext.isEmpty else { return nil }
        img = img.cropped(to: ext)
        // Stable Cam va primero: corrige la imagen de origen antes de color, golpes, títulos…
        if let st = live.effects.first(where: { $0.kind == .stabilize && $0.enabled }), let cfg = st.stab {
            img = FX.stabilize(img, ext: ext, cfg: cfg, mediaTime: live.mediaTime(at: t))
        }
        if !live.effects.isEmpty {
            img = FX.apply(live.effects, to: img, ext: ext, t: t - l.clip.start, length: l.clip.length, kfStart: live.kfStart)
        }
        return FX.motion(live.motion, img, rect).cropped(to: rect)
    }
}
