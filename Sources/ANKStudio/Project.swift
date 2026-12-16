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
    }

    var duration: Double { clips.map(\.end).max() ?? 0 }

    func usage(_ id: UUID) -> Int { clips.filter { $0.mediaId == id }.count }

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
            pushUndo(before)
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
        if before != clips { pushUndo(before) }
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

    func addEffect(_ kind: EffectKind) {
        let targets = selectedClips.filter { !$0.isAudioOnly }
        guard !targets.isEmpty else {
            message = "Selecciona primero uno o varios clips de vídeo en la línea de tiempo."
            return
        }
        modifySelected { if !$0.isAudioOnly { $0.effects.append(Effect(kind: kind)) } }
        message = "«\(kind.name)» añadido a \(targets.count) clip(s)."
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
        modifySelected { $0.speed = sp }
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

    // MARK: Archivo de proyecto

    private var projectType: UTType { UTType(filenameExtension: "ankstudio") ?? .json }

    func newProject() {
        player.pause()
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
            try enc.encode(ProjectFile(settings: settings, media: media, clips: clips)).write(to: url)
            fileURL = url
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
        settings = f.settings
        clips = f.clips
        fileURL = url
        Task {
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
        p.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "ANK Studio") + "." + fmt.ext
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
