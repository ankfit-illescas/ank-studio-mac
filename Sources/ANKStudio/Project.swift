import Foundation
import AVFoundation
import AVKit
import AppKit
import Combine
import UniformTypeIdentifiers

/// Estado de reproducción (separado para no redibujar toda la interfaz 60 veces por segundo).
final class Transport: ObservableObject {
    @Published var time: Double = 0
    @Published var playing = false
}

@MainActor
final class Project: ObservableObject {
    static let shared = Project()
    static let vCount = Lanes.video
    static let aCount = Lanes.audio
    static let fpsChoices = [24, 25, 30, 50, 60]

    @Published var workspace: Workspace = .video
    @Published var media: [MediaItem] = []
    @Published var clips: [Clip] = [] {
        didSet {
            RenderStore.shared.set(clips)
            scheduleAutosave()
            if !loadingProject && clips != oldValue { unsaved = true }
            guard !interacting else { return }
            if clips.map(\.structural) == oldValue.map(\.structural) { refreshFrame() } else { scheduleRebuild() }
        }
    }
    @Published var settings = SeqSettings() { didSet { if settings != oldValue { scheduleRebuild() } } }
    @Published var selection: Set<UUID> = []
    @Published var tool: Tool = .select
    @Published var snapping = true
    @Published var hiddenV: Set<Int> = [] { didSet { scheduleRebuild() } }
    @Published var mutedA: Set<Int> = [] { didSet { scheduleRebuild() } }
    @Published var targetV = 0
    @Published var pps: Double = 40
    @Published var scrollX: Double = 0
    @Published var sourceMedia: MediaItem?
    @Published var sourceIn: Double?
    @Published var sourceOut: Double?
    @Published var exportProgress: Double?
    @Published var showExport = false
    @Published var fileURL: URL?
    @Published var message: String? {
        didSet {
            guard let m = message else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
                MainActor.assumeIsolated {
                    if self?.message == m { self?.message = nil }
                }
            }
        }
    }

    let transport = Transport()
    let cache = MediaCache()
    let player = AVPlayer()
    let sourcePlayer = AVPlayer()
    var loaded: [UUID: LoadedMedia] = [:]
    var timelineWidth: Double = 800
    var interacting = false {
        didSet { if oldValue && !interacting { scheduleRebuild() } }
    }

    private var undoStack: [[Clip]] = []
    private var redoStack: [[Clip]] = []
    private var rebuildWork: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()
    private var timeObserver: Any?
    private var seeking = false
    private var pendingSeek: Double?
    private var exportSession: AVAssetExportSession?
    private var exportTimer: Timer?
    private var keyMonitor: Any?

    private init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
        player.publisher(for: \.timeControlStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] s in self?.transport.playing = (s != .paused) }
            .store(in: &bag)
        cache.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
        customFonts = FontLibrary.registerAll()
        Task {
            await BlankStore.shared.prepare()
            self.scheduleRebuild()
        }
    }

    // MARK: Títulos FX

    @Published var customFonts: [String] = []

    func addTitle(_ preset: String) {
        let t = transport.time
        let busy = clips.filter { !$0.isAudioOnly && $0.start <= t + 0.01 && $0.end > t }.map(\.track)
        let lane = min(Project.vCount - 1, (busy.max() ?? -1) + 1)
        var c = Clip(mediaId: Clip.titleMediaID, track: lane, isAudioOnly: false, start: t, inPoint: 0, outPoint: 5, linkedAudio: false)
        c.title = TitleSpec.preset(preset)
        edit { cs in
            cs.append(c)
            ClipOps.resolveOverlaps(&cs, priority: [c.id])
        }
        selection = [c.id]
        message = "Título «\(preset)» añadido en V\(lane + 1). Edítalo en la pestaña Clip."
    }

    func modifyTitle(_ id: UUID, _ f: (inout TitleSpec) -> Void) {
        modifyClip(id) { c in
            guard var s = c.title else { return }
            f(&s)
            c.title = s
        }
    }

    func importFontsDialog() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [.font, .zip]
        p.message = "Elige las tipografías (.ttf, .otf) o el .zip que has descargado de dafont"
        guard p.runModal() == .OK else { return }
        let n = FontLibrary.importFonts(p.urls)
        customFonts = FontLibrary.registerAll()
        message = n > 0 ? "\(n) tipografía(s) añadidas." : "No se encontraron tipografías en esos archivos."
    }

    func importFonts(_ urls: [URL]) {
        let n = FontLibrary.importFonts(urls)
        customFonts = FontLibrary.registerAll()
        message = n > 0 ? "\(n) tipografía(s) añadidas." : "No se encontraron tipografías en esos archivos."
    }

    func openFontsFolder() {
        NSWorkspace.shared.open(FontLibrary.folder)
    }

    func reloadFonts() {
        customFonts = FontLibrary.registerAll()
        message = "\(customFonts.count) tipografía(s) propias cargadas."
        refreshFrame()
    }

    var duration: Double { clips.map(\.end).max() ?? 0 }

    func usage(_ id: UUID) -> Int { rootClips().reduce(0) { $0 + $1.uses(id) } }

    // MARK: Reproducción

    private func tick(_ t: CMTime) {
        guard transport.playing, !seeking else { return }
        let s = t.seconds
        if s.isFinite { transport.time = s }
    }

    func scheduleRebuild() {
        rebuildWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.rebuildNow() }
        }
        rebuildWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: w)
    }

    func rebuildNow() {
        let rate = player.rate
        let built = CompositionBuilder.build(clips: clips, loaded: loaded, settings: settings,
                                             hiddenV: hiddenV, mutedA: mutedA)
        let item = AVPlayerItem(asset: built.composition)
        item.videoComposition = built.videoComposition
        item.audioMix = built.audioMix
        item.audioTimePitchAlgorithm = .spectral
        item.seekingWaitsForVideoCompositionRendering = true
        player.replaceCurrentItem(with: item)
        player.seek(to: cm(transport.time), toleranceBefore: .zero, toleranceAfter: .zero)
        if rate != 0 { player.rate = rate }
    }

    /// Vuelve a dibujar el fotograma actual (al cambiar un efecto con el vídeo en pausa).
    func refreshFrame() {
        guard player.rate == 0, let item = player.currentItem, let vc = item.videoComposition,
              let copy = vc.mutableCopy() as? AVVideoComposition else { return }
        item.videoComposition = copy
    }

    func seek(_ t: Double) {
        let t = max(0, t)
        transport.time = t
        if seeking { pendingSeek = t; return }
        seeking = true
        player.seek(to: cm(t), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.seekDone() }
        }
    }

    private func seekDone() {
        seeking = false
        if let p = pendingSeek {
            pendingSeek = nil
            seek(p)
        }
    }

    func togglePlay() {
        if player.rate != 0 { player.pause() } else { play(rate: 1) }
    }

    func play(rate: Float) {
        if rate > 0 && transport.time >= duration - 0.02 { seek(0) }
        player.rate = rate
    }

    func shuttle(_ dir: Int) {
        let r = player.rate
        if dir > 0 { play(rate: r <= 0 ? 1 : min(r * 2, 8)) } else { play(rate: r >= 0 ? -1 : max(r * 2, -8)) }
    }

    func step(frames: Int) {
        player.pause()
        let f = 1.0 / Double(settings.fps)
        seek((transport.time / f).rounded() * f + Double(frames) * f)
    }

    func jumpEdit(_ dir: Int) {
        player.pause()
        var pts = Set<Double>([0])
        for c in clips { pts.insert(c.start); pts.insert(c.end) }
        let sorted = pts.sorted()
        let t = transport.time
        if dir > 0 { if let n = sorted.first(where: { $0 > t + 1e-3 }) { seek(n) } } else { if let p = sorted.last(where: { $0 < t - 1e-3 }) { seek(p) } }
    }

    // MARK: Zoom

    func zoom(by f: Double, anchorTime: Double, anchorX: Double) {
        pps = min(4000, max(1, pps * f))
        scrollX = max(0, anchorTime * pps - anchorX)
    }

    func zoomAroundPlayhead(_ f: Double) {
        let ax = transport.time * pps - scrollX
        let anchor = (ax >= 0 && ax <= timelineWidth) ? ax : timelineWidth / 2
        zoom(by: f, anchorTime: (anchor + scrollX) / pps, anchorX: anchor)
    }

    func setZoom(_ newPps: Double) { zoomAroundPlayhead(newPps / pps) }

    func fit() {
        pps = min(4000, max(1, (timelineWidth - 40) / max(duration, 1)))
        scrollX = 0
    }

    // MARK: Deshacer

    func pushUndo(_ before: [Clip]) {
        undoStack.append(before)
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func edit(_ f: (inout [Clip]) -> Void) {
        let before = clips
        var c = clips
        f(&c)
        if c != before {
            if studioBefore == nil { pushUndo(before) }
            clips = c
        }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(clips)
        clips = last
        pruneSelection()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(clips)
        clips = next
        pruneSelection()
    }

    func undoAction() {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) } else { undo() }
    }

    func redoAction() {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) } else { redo() }
    }

    private func pruneSelection() {
        let ids = Set(clips.map(\.id))
        selection = selection.intersection(ids)
    }

    // MARK: Importar

    func importDialog() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [.movie, .audio, .image]
        p.message = "Elige vídeos, audios o fotos para el proyecto"
        if p.runModal() == .OK { importURLs(p.urls) }
    }

    func importURLs(_ urls: [URL]) {
        Task {
            for u in urls { await importOne(u) }
        }
    }

    @discardableResult
    func importOne(_ url: URL, id: UUID? = nil, name: String? = nil) async -> MediaItem? {
        if id == nil, let existing = media.first(where: { $0.path == url.path }) { return existing }
        if MediaLoader.isImage(url) { message = "Preparando foto «\(url.lastPathComponent)»…" }
        do {
            let (item, lm) = try await MediaLoader.load(url, id: id, name: name)
            loaded[item.id] = lm
            media.append(item)
            if !loadingProject { unsaved = true }
            cache.generate(item: item, asset: lm.asset)
            scheduleRebuild()
            return item
        } catch {
            message = "No se pudo abrir «\(url.lastPathComponent)»: \(error.localizedDescription)"
            return nil
        }
    }

    func rename(_ id: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = media.firstIndex(where: { $0.id == id }) else { return }
        media[i].name = n
        if sourceMedia?.id == id { sourceMedia = media[i] }
    }

    func removeMedia(_ id: UUID) {
        edit { $0.removeAll { $0.mediaId == id } }
        media.removeAll { $0.id == id }
        loaded[id] = nil
        if sourceMedia?.id == id { sourceMedia = nil; sourcePlayer.replaceCurrentItem(with: nil) }
        pruneSelection()
    }

    // MARK: Edición

    func makeClip(_ m: MediaItem, at t: Double, track: Int, inP: Double? = nil, outP: Double? = nil) -> Clip {
        let i = max(0, inP ?? 0)
        let o = min(m.duration, outP ?? (m.isStill ? i + 5 : m.duration))
        let maxTrack = (m.hasVideo ? Project.vCount : Project.aCount) - 1
        return Clip(mediaId: m.id, track: max(0, min(maxTrack, track)), isAudioOnly: !m.hasVideo,
                    start: max(0, t), inPoint: i, outPoint: max(i + 0.01, o), linkedAudio: m.hasVideo && m.hasAudio)
    }

    func place(_ m: MediaItem, at t: Double, track: Int, inP: Double? = nil, outP: Double? = nil, insert: Bool = false) {
        if clips.isEmpty, m.hasVideo, m.width > 0, m.height > 0 {
            let fps = Project.fpsChoices.min(by: { abs(Double($0) - m.fps) < abs(Double($1) - m.fps) }) ?? 30
            settings = SeqSettings(width: Int(m.width.rounded()), height: Int(m.height.rounded()), fps: fps)
            message = "Secuencia ajustada al primer clip: \(settings.label)"
        }
        let c = makeClip(m, at: t, track: track, inP: inP, outP: outP)
        edit { clips in
            if insert { ClipOps.rippleInsert(&clips, at: c.start, length: c.length, like: c) }
            clips.append(c)
            ClipOps.resolveOverlaps(&clips, priority: [c.id])
        }
        selection = [c.id]
    }

    func cutAtPlayhead() {
        let t = transport.time
        let targets = selection.isEmpty ? Set(clips.map(\.id)) : selection
        edit { clips in
            clips = clips.flatMap { targets.contains($0.id) ? ClipOps.split($0, at: t) : [$0] }
        }
    }

    func razor(_ id: UUID, at t: Double) {
        edit { clips in
            clips = clips.flatMap { $0.id == id ? ClipOps.split($0, at: t) : [$0] }
        }
    }

    func deleteSelected(ripple: Bool) {
        guard !selection.isEmpty else { return }
        let sel = selection
        edit { clips in
            if ripple { ClipOps.rippleDelete(&clips, removing: sel) } else { clips.removeAll { sel.contains($0.id) } }
        }
        selection = []
    }

    func selectAll() { selection = Set(clips.map(\.id)) }

    // MARK: Ajustes de clip (panel «Clip»)

    private var liveSnapshot: [Clip]?

    var selectedClips: [Clip] { clips.filter { selection.contains($0.id) } }

    /// Empieza un cambio continuo (deslizador): un solo paso de deshacer al terminar.
    func beginLive() {
        if liveSnapshot == nil { liveSnapshot = clips }
    }

    func endLive() {
        guard let before = liveSnapshot else { return }
        liveSnapshot = nil
        var c = clips
        ClipOps.resolveOverlaps(&c, priority: selection)
        clips = c
        if before != clips && studioBefore == nil { pushUndo(before) }
    }

    func modifySelected(_ f: (inout Clip) -> Void) {
        let sel = selection
        if liveSnapshot != nil {
            var c = clips
            for i in c.indices where sel.contains(c[i].id) { f(&c[i]) }
            clips = c
        } else {
            edit { c in
                for i in c.indices where sel.contains(c[i].id) { f(&c[i]) }
                ClipOps.resolveOverlaps(&c, priority: sel)
            }
        }
    }

    var primaryClip: Clip? { selectedClips.min(by: { $0.start < $1.start }) }

    func modifyClip(_ id: UUID, _ f: (inout Clip) -> Void) {
        if liveSnapshot != nil {
            var c = clips
            if let i = c.firstIndex(where: { $0.id == id }) { f(&c[i]) }
            clips = c
        } else {
            edit { c in
                if let i = c.firstIndex(where: { $0.id == id }) { f(&c[i]) }
            }
        }
    }

    // MARK: Parámetros y fotogramas clave

    private var kfTolerance: Double { 0.5 / Double(max(1, settings.fps)) }

    /// Cambia un parámetro; si está animado, crea o actualiza el fotograma clave en el cabezal.
    func setParam(_ id: UUID, _ key: String, _ v: Double) {
        let now = transport.time
        let tol = kfTolerance
        modifyClip(id) { c in
            if var ks = c.keyframes[key], !ks.isEmpty {
                let kt = c.kfTime(now)
                if let i = ks.firstIndex(where: { abs($0.t - kt) < tol }) { ks[i].v = v } else {
                    ks.append(Keyframe(t: kt, v: v))
                    ks.sort { $0.t < $1.t }
                }
                c.keyframes[key] = ks
            } else {
                c.setBase(key, v)
            }
        }
    }

    /// Cronómetro: activa o quita la animación de un parámetro.
    func toggleAnimation(_ id: UUID, _ key: String) {
        let now = transport.time
        modifyClip(id) { c in
            let kt = c.kfTime(now)
            if let ks = c.keyframes[key], !ks.isEmpty {
                let cur = c.value(key, at: kt)
                c.keyframes[key] = nil
                c.setBase(key, cur)
            } else {
                c.keyframes[key] = [Keyframe(t: kt, v: c.baseValue(key))]
            }
        }
    }

    /// Diamante: añade un fotograma clave en el cabezal o borra el que haya.
    func toggleKeyframeHere(_ id: UUID, _ key: String) {
        let now = transport.time
        let tol = kfTolerance
        modifyClip(id) { c in
            let kt = c.kfTime(now)
            var ks = c.keyframes[key] ?? []
            if let i = ks.firstIndex(where: { abs($0.t - kt) < tol }) {
                let removed = ks.remove(at: i)
                if ks.isEmpty { c.setBase(key, removed.v) }
            } else {
                ks.append(Keyframe(t: kt, v: c.value(key, at: kt)))
                ks.sort { $0.t < $1.t }
            }
            c.keyframes[key] = ks.isEmpty ? nil : ks
        }
    }

    func jumpKeyframe(_ c: Clip, _ key: String, _ dir: Int) {
        guard let ks = c.keyframes[key], !ks.isEmpty else { return }
        let kt = c.kfTime(transport.time)
        let tol = kfTolerance
        let target = dir > 0 ? ks.first(where: { $0.t > kt + tol }) : ks.last(where: { $0.t < kt - tol })
        guard let k = target else { return }
        player.pause()
        seek(c.seqTime(k.t))
    }

    func removeEffect(_ clipID: UUID, _ effectID: UUID) {
        modifyClip(clipID) { c in
            c.effects.removeAll { $0.id == effectID }
            let prefix = "fx.\(effectID.uuidString)."
            for k in c.keyframes.keys where k.hasPrefix(prefix) { c.keyframes[k] = nil }
        }
    }

    /// Clip que se mueve al arrastrar en el visor: el seleccionado o el de más arriba en el cabezal.
    func monitorTarget() -> Clip? {
        if let c = primaryClip, !c.isAudioOnly { return c }
        let t = transport.time
        guard let c = clips.filter({ !$0.isAudioOnly && $0.start <= t && t < $0.end })
            .max(by: { $0.track < $1.track }) else { return nil }
        selection = [c.id]
        return c
    }

    // MARK: Copiar / cortar / pegar clips

    private var clipboard: [Clip] = []

    func copySelection(cut: Bool = false) {
        let sel = selectedClips.sorted { $0.start < $1.start }
        guard !sel.isEmpty else { message = "Selecciona primero los clips que quieres copiar."; return }
        clipboard = sel
        if cut {
            deleteSelected(ripple: false)
            message = "\(sel.count) clip(s) cortados. Pégalos con ⌘V donde esté el cabezal."
        } else {
            message = "\(sel.count) clip(s) copiados con sus efectos. Pégalos con ⌘V donde esté el cabezal."
        }
    }

    func paste() {
        guard let first = clipboard.map(\.start).min() else { message = "No hay clips copiados."; return }
        let t = transport.time
        func fresh(_ c: Clip) -> Clip {
            var k = c
            k.id = UUID()
            for i in k.effects.indices {
                let old = k.effects[i].id
                let new = UUID()
                k.effects[i].id = new
                let prefix = "fx.\(old.uuidString)."
                for key in k.keyframes.keys where key.hasPrefix(prefix) {
                    let param = String(key.dropFirst(prefix.count))
                    k.keyframes[Clip.fxKey(new, param)] = k.keyframes[key]
                    k.keyframes[key] = nil
                }
            }
            k.children = k.children?.map(fresh)
            return k
        }
        let pasted = clipboard.map { c -> Clip in
            var k = fresh(c)
            k.start = t + (c.start - first)
            return k
        }
        let ids = Set(pasted.map(\.id))
        edit { c in
            c += pasted
            ClipOps.resolveOverlaps(&c, priority: ids)
        }
        selection = ids
        let end = pasted.map(\.end).max() ?? t
        seek(end)
        message = "\(pasted.count) clip(s) pegados."
    }

    // MARK: Pulse FX

    func modifyPulse(_ clipID: UUID, _ effectID: UUID, _ f: (inout PulseConfig) -> Void) {
        modifyClip(clipID) { c in
            guard let i = c.effects.firstIndex(where: { $0.id == effectID }) else { return }
            var cfg = c.effects[i].pulse ?? PulseConfig()
            f(&cfg)
            c.effects[i].pulse = cfg
        }
    }

    /// «Añadir golpe»: inserta un golpe en el cabezal.
    func addPulseHit(_ clipID: UUID, _ effectID: UUID) {
        guard let c = clips.first(where: { $0.id == clipID }) else { return }
        let t = transport.time
        guard t >= c.start - 1e-6, t <= c.end + 1e-6 else {
            message = "Coloca el cabezal encima del clip para añadir el golpe."
            return
        }
        let kt = c.kfTime(t)
        modifyPulse(clipID, effectID) { $0.events.append(PulseEvent(t: kt)); $0.events.sort { $0.t < $1.t } }
    }

    /// Borra el golpe manual más cercano al cabezal.
    func removePulseHit(_ clipID: UUID, _ effectID: UUID) {
        guard let c = clips.first(where: { $0.id == clipID }) else { return }
        let kt = c.kfTime(transport.time)
        modifyPulse(clipID, effectID) { cfg in
            guard let i = cfg.events.indices.min(by: { abs(cfg.events[$0].t - kt) < abs(cfg.events[$1].t - kt) }) else { return }
            cfg.events.remove(at: i)
        }
    }

    /// Convierte el patrón automático/rítmico en golpes manuales editables.
    func bakePulse(_ clipID: UUID, _ effectID: UUID) {
        guard let c = clips.first(where: { $0.id == clipID }) else { return }
        modifyPulse(clipID, effectID) { cfg in
            let gen = PulseEngine.events(cfg, from: c.kfStart, to: c.kfStart + c.length)
            var manual = cfg.events
            let manualKeys = Set(manual.map { PulseEngine.stableKey($0.id) })
            for e in gen where !manualKeys.contains(e.key) {
                manual.append(PulseEvent(t: e.t, strength: e.strength))
            }
            cfg.events = manual.sorted { $0.t < $1.t }
            cfg.trigger = .manual
        }
        message = "Patrón convertido en golpes editables."
    }

    func jumpPulse(_ c: Clip, _ cfg: PulseConfig, _ dir: Int) {
        let kt = c.kfTime(transport.time)
        let evs = PulseEngine.events(cfg, from: c.kfStart, to: c.kfStart + c.length)
        let tol = 0.5 / Double(max(1, settings.fps))
        let target = dir > 0 ? evs.first(where: { $0.t > kt + tol }) : evs.last(where: { $0.t < kt - tol })
        guard let e = target else { return }
        player.pause()
        seek(c.seqTime(e.t))
    }

    // MARK: Color Studio

    /// Estado guardado al abrir el Estudio (Cancelar lo recupera; Aplicar crea un solo paso de deshacer).
    private var studioBefore: [Clip]?
    private var studioPlayhead: Double = 0
    @Published var studioTarget: (clip: UUID, effect: UUID)?
    @Published var showSkinOverlay = false {
        didSet {
            ColorPreview.shared.showSkin = showSkinOverlay
            refreshFrame()
        }
    }

    func openStudio(_ clipID: UUID, _ effectID: UUID) {
        studioBefore = clips
        studioPlayhead = transport.time
        player.pause()
        studioTarget = (clipID, effectID)
    }

    func applyStudio() {
        if let before = studioBefore, before != clips { pushUndo(before) }
        studioBefore = nil
        studioTarget = nil
        ColorPreview.shared.clearAll()
        seek(studioPlayhead)
    }

    func cancelStudio() {
        if let before = studioBefore { clips = before }
        studioBefore = nil
        studioTarget = nil
        ColorPreview.shared.clearAll()
        seek(studioPlayhead)
    }

    func modifyStudio(_ clipID: UUID, _ effectID: UUID, _ f: (inout ColorStudioConfig) -> Void) {
        modifyClip(clipID) { c in
            guard let i = c.effects.firstIndex(where: { $0.id == effectID }) else { return }
            var cfg = c.effects[i].studio ?? ColorStudioConfig.neutral()
            f(&cfg)
            c.effects[i].studio = cfg
        }
    }

    func applyRecipe(_ clipID: UUID, _ effectID: UUID, _ name: String) {
        modifyClip(clipID) { c in
            guard let i = c.effects.firstIndex(where: { $0.id == effectID }) else { return }
            let (cfg, strength) = ColorStudioConfig.recipe(name, keeping: c.effects[i].studio)
            c.effects[i].studio = cfg
            c.effects[i].values["fuerza"] = strength
        }
    }

    func applySavedStyle(_ clipID: UUID, _ effectID: UUID, _ s: StyleLibrary.Saved) {
        modifyStudio(clipID, effectID) { $0 = StyleLibrary.apply(s, keeping: $0) }
    }

    /// Vista temporal al pasar el ratón por una receta (no cambia el proyecto).
    func previewRecipe(_ clipID: UUID, _ effectID: UUID, _ cfg: ColorStudioConfig?) {
        ColorPreview.shared.setOverride(effectID, cfg)
        refreshFrame()
    }

    func saveStyle(_ c: ColorStudioConfig) {
        let alert = NSAlert()
        alert.messageText = "Guardar estilo"
        alert.informativeText = "Se guarda el estilo sin la exposición ni el balance de este plano."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = c.recipe == "Neutro" ? "Mi estilo" : c.recipe + " (mío)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Guardar")
        alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            try StyleLibrary.save(name, c)
            message = "Estilo «\(name)» guardado."
            objectWillChange.send()
        } catch {
            message = "No se pudo guardar el estilo: \(error.localizedDescription)"
        }
    }

    func importLUT(_ clipID: UUID, _ effectID: UUID) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        p.message = "Elige una LUT 3D (.cube)"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            let text = try String(contentsOf: u, encoding: .utf8)
            let lut = try LUTStore.parse(text)
            let dest = LUTLibrary.folder.appendingPathComponent(u.lastPathComponent)
            if dest.path != u.path {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: u, to: dest)
            }
            var node = CSNode(.lut)
            node.path = dest.path
            modifyStudio(clipID, effectID) { cfg in
                let at = cfg.nodes.firstIndex(where: { !$0.kind.isPointwise }) ?? cfg.nodes.count
                cfg.nodes.insert(node, at: at)
            }
            message = "LUT \(lut.size)×\(lut.size)×\(lut.size) añadida a la cadena."
        } catch {
            message = "LUT no válida: \(error.localizedDescription)"
        }
    }

    enum ColorCopyMode { case correction, style, chain }
    private var colorClipboard: (ColorCopyMode, [CSNode])?

    func copyColor(_ cfg: ColorStudioConfig, _ mode: ColorCopyMode) {
        let nodes: [CSNode]
        switch mode {
        case .correction: nodes = cfg.nodes.filter { $0.kind.isCorrection }
        case .style: nodes = cfg.nodes.filter { !$0.kind.isCorrection }
        case .chain: nodes = cfg.nodes
        }
        colorClipboard = (mode, nodes)
        message = mode == .correction ? "Corrección copiada." : mode == .style ? "Estilo copiado." : "Cadena completa copiada."
    }

    /// Pega en todos los clips seleccionados (añade Color Studio si no lo tienen).
    func pasteColor() {
        guard let cb = colorClipboard else { message = "No hay color copiado."; return }
        let (mode, nodes) = cb
        var count = 0
        modifySelected { c in
            guard !c.isAudioOnly else { return }
            var i = c.effects.firstIndex(where: { $0.kind == .colorStudio })
            if i == nil { c.effects.append(Effect(kind: .colorStudio)); i = c.effects.count - 1 }
            guard let idx = i else { return }
            var cfg = c.effects[idx].studio ?? ColorStudioConfig.neutral()
            let fresh = nodes.map { n -> CSNode in var k = n; k.id = UUID(); return k }
            switch mode {
            case .chain: cfg.nodes = fresh
            case .correction: cfg.nodes = fresh + cfg.nodes.filter { !$0.kind.isCorrection }
            case .style: cfg.nodes = cfg.nodes.filter { $0.kind.isCorrection } + fresh
            }
            c.effects[idx].studio = cfg
            count += 1
        }
        message = "Color pegado en \(count) clip(s)."
    }

    /// Fotograma de entrada para el Estudio y las miniaturas (lo que recibe el efecto).
    func studioSourceFrame(_ clipID: UUID, _ effectID: UUID, maxWidth: CGFloat = 1280) async -> CGImage? {
        guard let c = clips.first(where: { $0.id == clipID }) else { return nil }
        let t = min(max(transport.time, c.start), max(c.start, c.end - 0.02))
        if let lm = loaded[c.mediaId], lm.video != nil {
            let gen = AVAssetImageGenerator(asset: lm.asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: maxWidth, height: maxWidth)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            return try? await gen.image(at: cm(c.mediaTime(at: t))).image
        }
        var others = clips
        if let i = others.firstIndex(where: { $0.id == clipID }) { others[i].effects.removeAll { $0.id == effectID } }
        let b = CompositionBuilder.build(clips: others, loaded: loaded, settings: settings, hiddenV: hiddenV, mutedA: mutedA)
        guard b.composition.duration.seconds > 0 else { return nil }
        let gen = AVAssetImageGenerator(asset: b.composition)
        gen.videoComposition = b.videoComposition
        gen.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return try? await gen.image(at: cm(t)).image
    }

    func moveEffect(_ clipID: UUID, _ effectID: UUID, _ dir: Int) {
        modifyClip(clipID) { c in
            guard let i = c.effects.firstIndex(where: { $0.id == effectID }) else { return }
            let j = i + dir
            guard j >= 0, j < c.effects.count else { return }
            c.effects.swapAt(i, j)
        }
    }

    func addAdjustmentLayer() {
        let t = transport.time
        let busy = clips.filter { !$0.isAudioOnly && $0.start <= t + 0.01 && $0.end > t }.map(\.track)
        let lane = min(Project.vCount - 1, (busy.max() ?? -1) + 1)
        var c = Clip(mediaId: Clip.adjustMediaID, track: lane, isAudioOnly: false, start: t, inPoint: 0, outPoint: 5, linkedAudio: false)
        c.isAdjustment = true
        c.effects = [Effect(kind: .colorStudio)]
        edit { cs in
            cs.append(c)
            ClipOps.resolveOverlaps(&cs, priority: [c.id])
        }
        selection = [c.id]
        message = "Capa de ajuste en V\(lane + 1): afecta a todo lo que tiene debajo. Los títulos por encima no se tocan."
    }

    // MARK: Stable Cam

    struct StabJob { var progress: Double; var phase: String }
    @Published var stabJobs: [UUID: StabJob] = [:]
    private var stabTasks: [UUID: Task<Void, Never>] = [:]

    func modifyStab(_ clipID: UUID, _ effectID: UUID, _ f: (inout StabConfig) -> Void) {
        modifyClip(clipID) { c in
            guard let i = c.effects.firstIndex(where: { $0.id == effectID }) else { return }
            var cfg = c.effects[i].stab ?? StabConfig()
            let sigBefore = cfg.analysisSignature()
            f(&cfg)
            // Cambiar zona excluida, método o calidad invalida el análisis
            if cfg.analysisSignature() != sigBefore { cfg.analysisKey = nil }
            c.effects[i].stab = cfg
        }
    }

    /// Analiza en segundo plano solo el tramo usado del clip (con un pequeño margen).
    func analyzeStab(_ clipID: UUID, _ effectID: UUID) {
        guard let c = clips.first(where: { $0.id == clipID }), let e = c.effects.first(where: { $0.id == effectID }),
              let lm = loaded[c.mediaId], lm.video != nil, let m = media.first(where: { $0.id == c.mediaId }) else {
            message = "Stable Cam funciona con clips de vídeo."
            return
        }
        guard !m.isStill else {
            message = "Una foto no necesita estabilizarse."
            return
        }
        let cfg = e.stab ?? StabConfig()
        let range = max(0, c.inPoint - 0.5)...min(m.duration, c.outPoint + 0.5)
        let key = StabAnalyzer.key(path: m.path, range: range, cfg: cfg)
        if StabStore.shared.hasTracking(key) {
            modifyStab(clipID, effectID) { $0.analysisKey = key }
            message = "Estabilización lista (análisis reutilizado)."
            return
        }
        stabTasks[effectID]?.cancel()
        stabJobs[effectID] = StabJob(progress: 0, phase: "Analizando movimiento…")
        let started = Date()
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let tr = try await StabAnalyzer.analyze(lm, range: range, cfg: cfg, key: key) { p in
                    Task { @MainActor in self?.stabJobs[effectID]?.progress = p }
                }
                StabStore.shared.put(tr)
                await MainActor.run {
                    guard let self else { return }
                    self.stabJobs[effectID] = nil
                    self.stabTasks[effectID] = nil
                    self.modifyStab(clipID, effectID) { $0.analysisKey = key }
                    let secs = Date().timeIntervalSince(started)
                    self.message = String(format: "Estabilización lista: %d fotogramas analizados en %.1f s.", tr.frames.count, secs)
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.stabJobs[effectID] = nil
                    self.stabTasks[effectID] = nil
                    self.message = error is CancellationError ? "Análisis cancelado (no se ha guardado nada)." : "No se pudo analizar: \(error.localizedDescription)"
                }
            }
        }
        stabTasks[effectID] = task
    }

    func cancelStab(_ effectID: UUID) {
        stabTasks[effectID]?.cancel()
    }

    func addEffect(_ kind: EffectKind) {
        let targets = selectedClips.filter { !$0.isAudioOnly }
        guard !targets.isEmpty else {
            message = "Selecciona primero uno o varios clips de vídeo en la línea de tiempo."
            return
        }
        modifySelected { if !$0.isAudioOnly { $0.effects.append(Effect(kind: kind)) } }
        message = "«\(kind.name)» añadido a \(targets.count) clip(s)."
        if kind == .stabilize {
            for c in clips where targets.contains(where: { $0.id == c.id }) {
                if let e = c.effects.last(where: { $0.kind == .stabilize }) { analyzeStab(c.id, e.id) }
            }
        }
    }

    func setTransition(in isIn: Bool, _ kind: TransitionKind?, duration: Double? = nil) {
        guard selectedClips.contains(where: { !$0.isAudioOnly }) else {
            message = "Selecciona primero uno o varios clips de vídeo en la línea de tiempo."
            return
        }
        modifySelected { c in
            guard !c.isAudioOnly else { return }
            let cur = isIn ? c.transIn : c.transOut
            let tr = kind.map { Transition(kind: $0, duration: duration ?? cur?.duration ?? 1) }
            if isIn { c.transIn = tr } else { c.transOut = tr }
        }
    }

    func setSpeed(_ v: Double) {
        let sp = max(0.1, min(10, v))
        modifySelected { if !$0.isNest && !$0.isTitle { $0.speed = sp } }
    }

    // MARK: Anidar

    struct NestFrame {
        let nestID: UUID
        let parentClips: [Clip]
        let undo: [[Clip]]
        let redo: [[Clip]]
        let playhead: Double
        let name: String
    }

    @Published var nestStack: [NestFrame] = []

    /// Los clips de la secuencia principal, con los cambios hechos dentro de los anidados abiertos.
    func rootClips() -> [Clip] {
        var current = clips
        for f in nestStack.reversed() {
            var parent = f.parentClips
            if let i = parent.firstIndex(where: { $0.id == f.nestID }) {
                Self.writeBack(&parent[i], children: current)
            }
            current = parent
        }
        return current
    }

    private static func writeBack(_ n: inout Clip, children: [Clip]) {
        let oldDur = n.nestDuration
        n.children = children
        let newDur = n.nestDuration
        if abs(n.outPoint - oldDur) < 1e-3 || n.outPoint > newDur {
            n.outPoint = max(n.inPoint + 0.01, newDur)
        }
        if !n.isAudioOnly { n.linkedAudio = children.contains { $0.audioLane != nil } }
    }

    private var nextNestNumber: Int {
        func count(_ cs: [Clip]) -> Int { cs.reduce(0) { $0 + ($1.isNest ? 1 + count($1.children ?? []) : 0) } }
        return count(rootClips()) + 1
    }

    func nestSelection() {
        let sel = selectedClips
        guard !sel.isEmpty, let minS = sel.map(\.start).min(), let maxE = sel.map(\.end).max() else {
            message = "Selecciona primero los clips que quieres anidar."
            return
        }
        let kids = sel.map { c -> Clip in
            var k = c
            k.start -= minS
            return k
        }
        let vLanes = sel.compactMap(\.videoLane)
        let audioOnly = vLanes.isEmpty
        let track = audioOnly ? (sel.compactMap(\.audioLane).min() ?? 0) : (vLanes.min() ?? 0)
        var n = Clip(mediaId: Clip.nestMediaID, track: track, isAudioOnly: audioOnly, start: minS,
                     inPoint: 0, outPoint: max(0.01, maxE - minS),
                     linkedAudio: !audioOnly && kids.contains { $0.audioLane != nil })
        n.children = kids
        n.nestName = "Anidado \(nextNestNumber)"
        let ids = Set(sel.map(\.id))
        edit { c in
            c.removeAll { ids.contains($0.id) }
            c.append(n)
            ClipOps.resolveOverlaps(&c, priority: [n.id])
        }
        selection = [n.id]
        message = "\(sel.count) clips anidados en «\(n.nestName ?? "")». Doble clic para editarlo por dentro."
    }

    func unnestSelection() {
        let nests = selectedClips.filter(\.isNest)
        guard !nests.isEmpty else {
            message = "Selecciona un clip anidado para desanidarlo."
            return
        }
        var newSel = Set<UUID>()
        edit { c in
            for n in nests {
                c.removeAll { $0.id == n.id }
                let kids = n.absoluteChildren()
                kids.forEach { newSel.insert($0.id) }
                c += kids
            }
            ClipOps.resolveOverlaps(&c, priority: newSel)
        }
        selection = newSel
        message = "Desanidado. (Los efectos del anidado se han quitado.)"
    }

    func enterNest(_ id: UUID) {
        guard let n = clips.first(where: { $0.id == id }), let kids = n.children else { return }
        player.pause()
        nestStack.append(NestFrame(nestID: id, parentClips: clips, undo: undoStack, redo: redoStack,
                                   playhead: transport.time, name: n.nestName ?? "Anidado"))
        undoStack = []
        redoStack = []
        selection = []
        clips = kids
        seek(max(0, transport.time - n.start + n.inPoint))
        fit()
    }

    func exitNest() {
        guard let f = nestStack.popLast() else { return }
        player.pause()
        var parent = f.parentClips
        let before = parent
        if let i = parent.firstIndex(where: { $0.id == f.nestID }) {
            Self.writeBack(&parent[i], children: clips)
        }
        ClipOps.resolveOverlaps(&parent, priority: [f.nestID])
        undoStack = f.undo
        redoStack = f.redo
        selection = [f.nestID]
        clips = parent
        if before != parent { pushUndo(before) }
        seek(f.playhead)
    }

    func exitAllNests() {
        while !nestStack.isEmpty { exitNest() }
    }

    /// Separa el audio del vídeo (o los vuelve a unir si eliges un vídeo y su audio).
    func toggleLink() {
        let sel = selectedClips
        if sel.count == 2,
           let v = sel.first(where: { !$0.isAudioOnly && !$0.linkedAudio }),
           let a = sel.first(where: { $0.isAudioOnly }),
           v.mediaId == a.mediaId, abs(v.start - a.start) < 0.02, abs(v.inPoint - a.inPoint) < 0.02,
           abs(v.length - a.length) < 0.02, media.first(where: { $0.id == v.mediaId })?.hasAudio == true {
            edit { c in
                c.removeAll { $0.id == a.id }
                if let i = c.firstIndex(where: { $0.id == v.id }) {
                    c[i].linkedAudio = true
                    c[i].track = a.track
                    c[i].volume = a.volume
                    c[i].fadeIn = a.fadeIn
                    c[i].fadeOut = a.fadeOut
                }
                ClipOps.resolveOverlaps(&c, priority: [v.id])
            }
            selection = [v.id]
            message = "Audio y vídeo vinculados."
            return
        }
        let linked = sel.filter { !$0.isAudioOnly && $0.linkedAudio }
        guard !linked.isEmpty else {
            message = "Elige un clip de vídeo con sonido para separar el audio."
            return
        }
        var newSel = Set<UUID>()
        edit { c in
            for v in linked {
                guard let i = c.firstIndex(where: { $0.id == v.id }) else { continue }
                c[i].linkedAudio = false
                var a = v
                a.id = UUID()
                a.isAudioOnly = true
                a.linkedAudio = false
                c.append(a)
                newSel.insert(v.id)
                newSel.insert(a.id)
            }
        }
        selection = newSel
        message = "Audio separado: ya puedes moverlo por su cuenta."
    }

    // MARK: Visor de origen

    func openSource(_ m: MediaItem) {
        sourceMedia = m
        sourceIn = nil
        sourceOut = nil
        if let lm = loaded[m.id] {
            sourcePlayer.replaceCurrentItem(with: AVPlayerItem(asset: lm.asset))
        } else {
            sourcePlayer.replaceCurrentItem(with: AVPlayerItem(url: m.url))
        }
    }

    func markSource(in isIn: Bool) {
        guard sourceMedia != nil else { return }
        let t = sourcePlayer.currentTime().seconds
        guard t.isFinite else { return }
        if isIn { sourceIn = t } else { sourceOut = t }
    }

    func sourceToTimeline(insert: Bool) {
        guard let m = sourceMedia else { return }
        let full = m.isStill ? 5 : m.duration
        var i = sourceIn ?? 0, o = sourceOut ?? (m.isStill ? i + 5 : m.duration)
        if o <= i + 0.02 { i = 0; o = full }
        let t = transport.time
        place(m, at: t, track: m.hasVideo ? targetV : 0, inP: i, outP: o, insert: insert)
        seek(t + (o - i))
    }

    // MARK: Autoguardado

    private var autosaveWork: DispatchWorkItem?

    static var autosaveURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("ANK Studio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Autoguardado.ankstudio")
    }

    static var previousAutosaveURL: URL? {
        autosaveURL?.deletingLastPathComponent().appendingPathComponent("Autoguardado anterior.ankstudio")
    }

    func scheduleAutosave() {
        autosaveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.autosaveNow() }
        }
        autosaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    private var loadingProject = false
    /// Hay cambios sin guardar en el proyecto de vídeo.
    var unsaved = false

    func autosaveNow() {
        guard !loadingProject else { return }
        let root = rootClips()
        guard !root.isEmpty || !media.isEmpty, let url = Self.autosaveURL else { return }
        if let data = try? JSONEncoder().encode(ProjectFile(settings: settings, media: media, clips: root)) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Abre el último autoguardado (o el anterior a empezar un proyecto nuevo).
    func recoverAutosave() {
        let fm = FileManager.default
        let candidates = [Self.autosaveURL, Self.previousAutosaveURL].compactMap { $0 }.filter { fm.fileExists(atPath: $0.path) }
        guard !candidates.isEmpty else {
            message = "No hay ningún autoguardado todavía."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Recuperar proyecto"
        alert.informativeText = "Elige qué copia quieres abrir. Lo que tengas ahora en pantalla se sustituirá."
        let names = candidates.map { u -> String in
            let d = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? Date()
            let f = DateFormatter()
            f.dateStyle = .short
            f.timeStyle = .short
            f.locale = Locale(identifier: "es_ES")
            return (u == Self.autosaveURL ? "Último autoguardado" : "Antes del último proyecto nuevo") + " (" + f.string(from: d) + ")"
        }
        for n in names { alert.addButton(withTitle: n) }
        alert.addButton(withTitle: "Cancelar")
        let r = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard r >= 0, r < candidates.count else { return }
        let keepURL = fileURL
        load(candidates[r])
        fileURL = keepURL
        message = "Proyecto recuperado. Guárdalo con ⌘S para no perderlo."
    }

    /// «Nuevo proyecto» pide confirmación si hay trabajo en pantalla.
    func confirmNewProject() {
        if !rootClips().isEmpty || !media.isEmpty {
            let alert = NSAlert()
            alert.messageText = "¿Empezar un proyecto nuevo?"
            alert.informativeText = "Se cerrará el montaje actual. Siempre podrás recuperarlo en Archivo → Recuperar proyecto."
            alert.addButton(withTitle: "Proyecto nuevo")
            alert.addButton(withTitle: "Cancelar")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        newProject()
    }

    // MARK: Archivo de proyecto

    private var projectType: UTType { UTType(filenameExtension: "ankstudio") ?? .json }

    func newProject() {
        player.pause()
        autosaveWork?.cancel()
        autosaveNow()
        if let a = Self.autosaveURL, let b = Self.previousAutosaveURL, FileManager.default.fileExists(atPath: a.path),
           !rootClips().isEmpty {
            try? FileManager.default.removeItem(at: b)
            try? FileManager.default.copyItem(at: a, to: b)
        }
        nestStack = []
        clips = []
        media = []
        loaded = [:]
        cache.clear()
        selection = []
        undoStack = []
        redoStack = []
        fileURL = nil
        sourceMedia = nil
        sourcePlayer.replaceCurrentItem(with: nil)
        settings = SeqSettings()
        seek(0)
        unsaved = false
    }

    func save(as saveAs: Bool) {
        var url = fileURL
        if saveAs || url == nil {
            let p = NSSavePanel()
            p.allowedContentTypes = [projectType]
            p.nameFieldStringValue = "Proyecto.ankstudio"
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        guard let url else { return }
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted]
            try enc.encode(ProjectFile(settings: settings, media: media, clips: rootClips())).write(to: url)
            fileURL = url
            unsaved = false
            message = "Proyecto guardado: \(url.lastPathComponent)"
        } catch {
            message = "No se pudo guardar: \(error.localizedDescription)"
        }
    }

    func openDialog() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [projectType]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { load(u) }
    }

    func load(_ url: URL) {
        guard let data = try? Data(contentsOf: url),
              let f = try? JSONDecoder().decode(ProjectFile.self, from: data) else {
            message = "No se pudo abrir el proyecto."
            return
        }
        newProject()
        loadingProject = true
        settings = f.settings
        clips = f.clips
        fileURL = url
        Task {
            defer { self.loadingProject = false }
            var missing = 0
            for m in f.media {
                if await importOne(m.url, id: m.id, name: m.name) == nil { missing += 1 }
            }
            if missing > 0 { message = "Faltan \(missing) archivo(s) del proyecto (¿se movieron de carpeta?)." }
        }
    }

    // MARK: Exportar

    func export(_ fmt: ExportFormat) {
        guard duration > 0 else { message = "La línea de tiempo está vacía."; return }
        let p = NSSavePanel()
        p.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "CreAnk-Te") + "." + fmt.ext
        p.allowedContentTypes = [fmt == .prores ? .quickTimeMovie : .mpeg4Movie]
        guard p.runModal() == .OK, let url = p.url else { return }
        let built = CompositionBuilder.build(clips: clips, loaded: loaded, settings: settings,
                                             hiddenV: hiddenV, mutedA: mutedA)
        guard let s = AVAssetExportSession(asset: built.composition, presetName: fmt.preset) else {
            message = "Este Mac no admite ese formato de exportación."
            return
        }
        try? FileManager.default.removeItem(at: url)
        s.outputURL = url
        s.outputFileType = fmt.fileType
        s.videoComposition = built.videoComposition
        s.audioMix = built.audioMix
        s.audioTimePitchAlgorithm = .spectral
        s.shouldOptimizeForNetworkUse = fmt != .prores
        player.pause()
        ColorPreview.shared.showSkin = false
        ColorPreview.shared.clearAll()
        exportSession = s
        exportProgress = 0
        exportTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if let s = self?.exportSession { self?.exportProgress = Double(s.progress) }
            }
        }
        let started = Date()
        s.exportAsynchronously { [weak self] in
            Task { @MainActor in self?.exportDone(url: url, started: started) }
        }
    }

    private func exportDone(url: URL, started: Date) {
        ColorPreview.shared.showSkin = showSkinOverlay
        exportTimer?.invalidate()
        exportTimer = nil
        guard let s = exportSession else { return }
        exportSession = nil
        exportProgress = nil
        switch s.status {
        case .completed:
            let secs = Int(Date().timeIntervalSince(started))
            message = "Exportado en \(secs) s: \(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .cancelled:
            message = "Exportación cancelada."
        default:
            message = "Error al exportar: \(s.error?.localizedDescription ?? "desconocido")"
        }
    }

    func cancelExport() { exportSession?.cancelExport() }

    // MARK: Teclado

    func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.handleKey(e) ? nil : e }
        }
    }

    func handleKey(_ e: NSEvent) -> Bool {
        guard workspace == .video, NSApp.keyWindow?.attachedSheet == nil else { return false }
        let responder = NSApp.keyWindow?.firstResponder
        if responder is NSText { return false }
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""

        // Dentro del visor de origen: solo marcas de entrada/salida.
        if let v = responder as? NSView, sequence(first: v, next: { $0.superview }).contains(where: { $0 is AVPlayerView }) {
            if mods.isEmpty && ch == "i" { markSource(in: true); return true }
            if mods.isEmpty && ch == "o" { markSource(in: false); return true }
            return false
        }

        if mods.contains(.command) {
            if ch == "l" && !mods.contains(.shift) { toggleLink(); return true }
            if ch == "c" && mods == .command { copySelection(); return true }
            if ch == "x" && mods == .command { copySelection(cut: true); return true }
            if ch == "v" && mods == .command { paste(); return true }
            if ch == "a" {
                if mods.contains(.shift) { selection = [] } else { selectAll() }
                return true
            }
            return false
        }
        switch e.keyCode {
        case 49: togglePlay(); return true
        case 51, 117: deleteSelected(ripple: mods.contains(.shift)); return true
        case 123: step(frames: mods.contains(.shift) ? -5 : -1); return true
        case 124: step(frames: mods.contains(.shift) ? 5 : 1); return true
        case 126: jumpEdit(-1); return true
        case 125: jumpEdit(1); return true
        case 115: player.pause(); seek(0); return true
        case 119: player.pause(); seek(duration); return true
        case 53: selection = []; tool = .select; return true
        default: break
        }
        switch ch {
        case "v": tool = .select
        case "c": tool = .razor
        case "s": snapping.toggle()
        case "j": shuttle(-1)
        case "k": player.pause()
        case "l": shuttle(1)
        case "=", "+": zoomAroundPlayhead(1.5)
        case "-": zoomAroundPlayhead(1 / 1.5)
        case "\\", "º": fit()
        case "i": markSource(in: true)
        case "o": markSource(in: false)
        case ",": sourceToTimeline(insert: true)
        case ".": sourceToTimeline(insert: false)
        default: return false
        }
        return true
    }
}
