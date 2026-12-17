import SwiftUI
import AppKit
import AVKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Vistas de reproductor

final class PlayerLayerView: NSView {
    private let playerLayer = AVPlayerLayer()

    init(player: AVPlayer) {
        super.init(frame: .zero)
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        layer = root
        wantsLayer = true
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        root.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no usado") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

struct PlayerRep: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> PlayerLayerView { PlayerLayerView(player: player) }
    func updateNSView(_ nsView: PlayerLayerView, context: Context) {}
}

struct SourcePlayerRep: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .inline
        v.showsFrameSteppingButtons = true
        v.videoGravity = .resizeAspect
        return v
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}

// MARK: - Espacio de trabajo de vídeo

struct VideoWorkspace: View {
    @ObservedObject var p: Project

    var body: some View {
        VSplitView {
            HSplitView {
                LeftPanel(p: p)
                    .frame(minWidth: 240, idealWidth: 300, maxWidth: 460)
                SourceMonitor(p: p)
                    .frame(minWidth: 280)
                ProgramMonitor(p: p, t: p.transport)
                    .frame(minWidth: 360)
            }
            .frame(minHeight: 260, idealHeight: 420)
            VStack(spacing: 0) {
                if !p.nestStack.isEmpty {
                    HStack(spacing: 8) {
                        Button { p.exitNest() } label: { Label("Volver", systemImage: "chevron.left") }
                        Text((["Secuencia principal"] + p.nestStack.map(\.name)).joined(separator: "  ›  "))
                            .font(.callout.bold())
                        Spacer()
                        Text("Estás editando por dentro un clip anidado").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.16, green: 0.56, blue: 0.52).opacity(0.35))
                }
                TimelineToolbar(p: p)
                Divider()
                TimelineRep(project: p)
                    .frame(minHeight: TimelineNSView.totalHeight, idealHeight: TimelineNSView.totalHeight)
            }
        }
        .sheet(isPresented: $p.showExport) { ExportSheet(p: p) }
    }
}

// MARK: - Biblioteca del proyecto

struct BinView: View {
    @ObservedObject var p: Project
    @State private var renaming: UUID?
    @State private var newName = ""
    @State private var dropHover = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Proyecto").font(.headline)
                Spacer()
                Button { p.importDialog() } label: { Label("Importar", systemImage: "plus") }
                    .help("Importar vídeos y audios (⌘I)")
            }
            .padding(8)
            Divider()
            if p.media.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 34, weight: .light))
                    Text("Arrastra aquí tus vídeos y audios\no pulsa Importar (⌘I)")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(p.media) { m in row(m) }
                    }
                    .padding(6)
                }
            }
        }
        .background(dropHover ? Color.accentColor.opacity(0.15) : Color(white: 0.12))
        .onDrop(of: [UTType.fileURL], isTargeted: $dropHover) { providers in
            let project = p
            for pr in providers {
                _ = pr.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in project.importURLs([url]) } }
                }
            }
            return true
        }
    }

    private func row(_ m: MediaItem) -> some View {
        let uses = p.usage(m.id)
        return HStack(spacing: 8) {
            ZStack {
                Color.black
                if let img = p.cache.posters[m.id] {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: m.hasVideo ? "film" : "waveform").foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 2) {
                if renaming == m.id {
                    TextField("Nombre", text: $newName, onCommit: {
                        p.rename(m.id, newName)
                        renaming = nil
                    })
                    .textFieldStyle(.roundedBorder)
                } else {
                    Text(m.name).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(tc(m.duration, fps: 30, short: true)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if m.hasVideo {
                        Text("\(Int(m.width))×\(Int(m.height))").font(.caption).foregroundStyle(.secondary)
                    }
                    if uses > 0 {
                        Text("● en uso ×\(uses)").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .background(p.sourceMedia?.id == m.id ? Color.white.opacity(0.09) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { p.openSource(m) }
        .onDrag { NSItemProvider(object: "ankmedia:\(m.id.uuidString)" as NSString) }
        .contextMenu {
            Button("Abrir en el visor de origen") { p.openSource(m) }
            Button("Añadir a la línea de tiempo en el cabezal") {
                p.place(m, at: p.transport.time, track: m.hasVideo ? p.targetV : 0)
            }
            Button("Cambiar nombre…") {
                newName = m.name
                renaming = m.id
            }
            Divider()
            Button("Mostrar en el Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.url]) }
            Button("Quitar del proyecto") { p.removeMedia(m.id) }
        }
    }
}

// MARK: - Visor de origen

struct SourceMonitor: View {
    @ObservedObject var p: Project

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Origen: \(p.sourceMedia?.name ?? "—")").font(.headline).lineLimit(1)
                Spacer()
            }
            .padding(8)
            ZStack {
                Color.black
                if p.sourceMedia != nil {
                    SourcePlayerRep(player: p.sourcePlayer)
                } else {
                    Text("Doble clic en un clip para verlo aquí").foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Button("Entrada (I)") { p.markSource(in: true) }
                Button("Salida (O)") { p.markSource(in: false) }
                Text(inOutText).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Button { p.sourceToTimeline(insert: true) } label: { Image(systemName: "arrow.down.to.line") }
                    .help("Insertar en el cabezal, empujando lo demás ( , )")
                Button { p.sourceToTimeline(insert: false) } label: { Image(systemName: "square.and.arrow.down.on.square") }
                    .help("Sobrescribir en el cabezal ( . )")
            }
            .padding(8)
            .disabled(p.sourceMedia == nil)
        }
    }

    private var inOutText: String {
        let f = p.settings.fps
        return "\(p.sourceIn.map { tc($0, fps: f) } ?? "--") → \(p.sourceOut.map { tc($0, fps: f) } ?? "--")"
    }
}

// MARK: - Visor de programa

struct ProgramMonitor: View {
    @ObservedObject var p: Project
    @ObservedObject var t: Transport

    static let sizes: [(String, Int, Int)] = [
        ("Horizontal HD · 1920×1080", 1920, 1080),
        ("Horizontal 4K · 3840×2160", 3840, 2160),
        ("Vertical Reels/Historias · 1080×1920", 1080, 1920),
        ("Vertical 4K · 2160×3840", 2160, 3840),
        ("Cuadrado · 1080×1080", 1080, 1080),
        ("Instagram 4:5 · 1080×1350", 1080, 1350)
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Programa").font(.headline)
                Spacer()
                Menu {
                    Section("Tamaño de la secuencia") {
                        ForEach(0..<Self.sizes.count, id: \.self) { i in
                            Button(Self.sizes[i].0) {
                                p.settings.width = Self.sizes[i].1
                                p.settings.height = Self.sizes[i].2
                            }
                        }
                    }
                    Section("Fotogramas por segundo") {
                        ForEach(Project.fpsChoices, id: \.self) { f in
                            Button("\(f) fps") { p.settings.fps = f }
                        }
                    }
                } label: {
                    Text(p.settings.label)
                }
                .fixedSize()
            }
            .padding(8)
            PlayerRep(player: p.player)
                .overlay(MonitorDragOverlay(p: p))
            HStack(spacing: 14) {
                Text(tc(t.time, fps: p.settings.fps))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.yellow)
                Spacer()
                Button { p.player.pause(); p.seek(0) } label: { Image(systemName: "backward.end.fill") }
                Button { p.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }
                Button { p.togglePlay() } label: {
                    Image(systemName: t.playing ? "pause.fill" : "play.fill").frame(width: 22)
                }
                .help("Reproducir / pausa (espacio)")
                Button { p.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }
                Button { p.player.pause(); p.seek(p.duration) } label: { Image(systemName: "forward.end.fill") }
                Spacer()
                Text(tc(p.duration, fps: p.settings.fps))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 15))
            .padding(8)
        }
    }
}

// MARK: - Barra de la línea de tiempo

struct TimelineToolbar: View {
    @ObservedObject var p: Project

    var body: some View {
        HStack(spacing: 10) {
            Picker("", selection: $p.tool) {
                Image(systemName: "cursorarrow").tag(Tool.select)
                Image(systemName: "scissors").tag(Tool.razor)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 84)
            .help("Selección (V) · Cuchilla (C)")
            Toggle(isOn: $p.snapping) { Image(systemName: "magnet") }
                .toggleStyle(.button)
                .help("Ajustar a bordes y cabezal (S)")
            Button { p.cutAtPlayhead() } label: { Label("Cortar en cabezal", systemImage: "scissors.badge.ellipsis") }
                .help("⌘K")
            Divider().frame(height: 16)
            Button { p.zoomAroundPlayhead(1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .help("Alejar (-)")
            Slider(value: zoomBinding, in: 0...1).frame(width: 130)
            Button { p.zoomAroundPlayhead(1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                .help("Acercar (+)")
            Button("Ver todo") { p.fit() }
            Spacer()
            if let m = p.message {
                Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let prog = p.exportProgress {
                ProgressView(value: prog).frame(width: 140)
                Text("\(Int(prog * 100)) %").font(.caption.monospacedDigit())
                Button("Cancelar") { p.cancelExport() }
            } else {
                Button { p.showExport = true } label: { Label("Exportar", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderedProminent)
                    .help("⌘M")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.1))
    }

    private var zoomBinding: Binding<Double> {
        Binding(get: { log(max(1, p.pps)) / log(4000) },
                set: { p.setZoom(pow(4000, $0)) })
    }
}

// MARK: - Exportar

struct ExportSheet: View {
    @ObservedObject var p: Project
    @Environment(\.dismiss) private var dismiss
    @State private var fmt: ExportFormat = .h264

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Exportar vídeo").font(.title2.bold())
            Text("Secuencia \(p.settings.label) · duración \(tc(p.duration, fps: p.settings.fps))")
                .foregroundStyle(.secondary)
            Picker("Formato", selection: $fmt) {
                ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Text("Se usa el codificador por hardware del chip de tu Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Exportar…") {
                    let f = fmt
                    let project = p
                    dismiss()
                    Task { @MainActor in project.export(f) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

// MARK: - Panel izquierdo: Proyecto / Clip

struct LeftPanel: View {
    @ObservedObject var p: Project
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Proyecto").tag(0)
                Text("Efectos").tag(2)
                Text("Clip").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 8)
            .padding(.top, 8)
            switch tab {
            case 0: BinView(p: p)
            case 2: EffectsPalette(p: p, openClip: { tab = 1 })
            default: InspectorView(p: p, t: p.transport)
            }
        }
        .background(Color(white: 0.12))
    }
}

struct InspectorView: View {
    @ObservedObject var p: Project
    @ObservedObject var t: Transport

    var body: some View {
        let sel = p.selectedClips
        if let c = sel.first {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(sel.count == 1 ? (p.media.first(where: { $0.id == c.mediaId })?.name ?? "Clip") : "\(sel.count) clips seleccionados")
                        .font(.headline)
                        .lineLimit(2)
                    Text("Duración en la secuencia: \(tc(c.length, fps: p.settings.fps))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    if sel.contains(where: { !$0.isAudioOnly }) || sel.contains(where: { $0.isAudioOnly }) {
                        section("Velocidad") {
                            HStack {
                                Slider(value: Binding(get: { log10(c.speed) }, set: { p.setSpeed(pow(10, $0)) }),
                                       in: -1...1,
                                       onEditingChanged: { $0 ? p.beginLive() : p.endLive() })
                                Text("\(Int((c.speed * 100).rounded())) %")
                                    .font(.body.monospacedDigit())
                                    .frame(width: 56, alignment: .trailing)
                            }
                            HStack(spacing: 6) {
                                ForEach([25, 50, 100, 200, 400], id: \.self) { v in
                                    Button("\(v) %") { p.setSpeed(Double(v) / 100) }
                                        .controlSize(.small)
                                }
                            }
                            Text("Menos de 100 % = cámara lenta. El sonido mantiene su tono.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if sel.contains(where: { $0.audioLane != nil }) {
                        section("Audio") {
                            HStack {
                                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                                Slider(value: Binding(get: { c.volume }, set: { v in p.modifySelected { $0.volume = v } }),
                                       in: 0...1,
                                       onEditingChanged: { $0 ? p.beginLive() : p.endLive() })
                                Text("\(Int((c.volume * 100).rounded())) %")
                                    .font(.body.monospacedDigit())
                                    .frame(width: 48, alignment: .trailing)
                            }
                            fadeRow("Entrada suave", value: c.fadeIn) { v in p.modifySelected { $0.fadeIn = v } }
                            fadeRow("Salida suave", value: c.fadeOut) { v in p.modifySelected { $0.fadeOut = v } }
                        }
                    }

                    if !c.isAudioOnly {
                        section("Transiciones") {
                            transitionRow("Entrada", c.transIn, isIn: true)
                            transitionRow("Salida", c.transOut, isIn: false)
                            Text("La de entrada se mezcla con el clip anterior si están pegados; si no, aparece desde negro.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        section("Movimiento") {
                            paramRow("Escala", c, "m.scale", 0.1...4) { "\(Int(($0 * 100).rounded())) %" }
                            paramRow("Posición X", c, "m.x", -1...1) { "\(Int(($0 * 100).rounded())) %" }
                            paramRow("Posición Y", c, "m.y", -1...1) { "\(Int(($0 * 100).rounded())) %" }
                            paramRow("Rotación", c, "m.rotation", -180...180) { "\(Int($0.rounded()))°" }
                            paramRow("Opacidad", c, "m.opacity", 0...1) { "\(Int(($0 * 100).rounded())) %" }
                            HStack {
                                Button("Restablecer") {
                                    p.modifyClip(c.id) { cl in
                                        cl.motion = Motion()
                                        for k in cl.keyframes.keys where k.hasPrefix("m.") { cl.keyframes[k] = nil }
                                    }
                                }
                                .controlSize(.small)
                                Spacer()
                                Text("Arrastra en el visor para mover · pellizca para escalar")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text("⏱ activa los fotogramas clave: cada cambio en otro punto del cabezal crea uno nuevo.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        section("Efectos") {
                            if c.effects.isEmpty {
                                Text("Sin efectos. Añádelos aquí o desde la pestaña «Efectos».")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(c.effects) { e in effectBox(c, e) }
                            Menu {
                                ForEach(EffectKind.allCases) { k in
                                    Button { p.addEffect(k) } label: { Label(k.name, systemImage: k.icon) }
                                }
                            } label: {
                                Label("Añadir efecto", systemImage: "plus")
                            }
                            .fixedSize()
                        }
                    }

                    section("Audio y vídeo") {
                        Button {
                            p.toggleLink()
                        } label: {
                            Label(sel.contains(where: { $0.linkedAudio }) ? "Separar audio del vídeo" : "Vincular audio y vídeo",
                                  systemImage: "link")
                        }
                        .help("⌘L")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 30, weight: .light))
                Text("Selecciona un clip en la línea de tiempo\npara ajustar velocidad, volumen y fundidos.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.bold()).foregroundStyle(.secondary)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func transitionRow(_ title: String, _ tr: Transition?, isIn: Bool) -> some View {
        HStack {
            Text(title).frame(width: 56, alignment: .leading)
            Picker("", selection: Binding<TransitionKind?>(get: { tr?.kind }, set: { p.setTransition(in: isIn, $0) })) {
                Text("Ninguna").tag(TransitionKind?.none)
                ForEach(TransitionKind.allCases) { k in Text(k.name).tag(TransitionKind?.some(k)) }
            }
            .labelsHidden()
            if let tr {
                Stepper(value: Binding(get: { tr.duration }, set: { p.setTransition(in: isIn, tr.kind, duration: max(0.1, $0)) }),
                        in: 0.1...5, step: 0.1) {
                    Text(String(format: "%.1f s", tr.duration)).font(.body.monospacedDigit())
                }
                .fixedSize()
            }
        }
    }

    /// Fila de parámetro con cronómetro y fotogramas clave (como en Adobe).
    private func paramRow(_ title: String, _ c: Clip, _ key: String, _ range: ClosedRange<Double>,
                          fmt: @escaping (Double) -> String) -> some View {
        let kt = c.kfTime(t.time)
        let ks = c.keyframes[key] ?? []
        let animated = !ks.isEmpty
        let v = c.value(key, at: kt)
        let tol = 0.5 / Double(max(1, p.settings.fps))
        let onKey = ks.contains { abs($0.t - kt) < tol }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Button { p.toggleAnimation(c.id, key) } label: {
                    Image(systemName: "stopwatch").foregroundStyle(animated ? Color.orange : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(animated ? "Quitar animación" : "Animar con fotogramas clave")
                Text(title).font(.caption).lineLimit(1).frame(width: 84, alignment: .leading)
                Slider(value: Binding(get: { v }, set: { p.setParam(c.id, key, $0) }), in: range,
                       onEditingChanged: { $0 ? p.beginLive() : p.endLive() })
                Text(fmt(v)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
            }
            if animated {
                HStack(spacing: 6) {
                    Button { p.jumpKeyframe(c, key, -1) } label: { Image(systemName: "chevron.left") }
                        .help("Fotograma clave anterior")
                    Button { p.toggleKeyframeHere(c.id, key) } label: {
                        Image(systemName: onKey ? "diamond.fill" : "diamond").foregroundStyle(onKey ? Color.orange : Color.primary)
                    }
                    .help(onKey ? "Borrar este fotograma clave" : "Añadir fotograma clave aquí")
                    Button { p.jumpKeyframe(c, key, 1) } label: { Image(systemName: "chevron.right") }
                        .help("Fotograma clave siguiente")
                    KeyframeStrip(start: c.kfStart, span: c.length, keys: ks, now: kt) { k in
                        p.player.pause()
                        p.seek(c.seqTime(k))
                    }
                    .frame(height: 14)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .padding(.leading, 22)
            }
        }
    }

    private func motionSlider(_ title: String, _ c: Clip, _ kp: WritableKeyPath<Clip, Double>,
                              _ range: ClosedRange<Double>, pct: Bool) -> some View {
        let v = c[keyPath: kp]
        return HStack {
            Text(title).frame(width: 74, alignment: .leading)
            Slider(value: Binding(get: { v }, set: { nv in p.modifyClip(c.id) { $0[keyPath: kp] = nv } }),
                   in: range,
                   onEditingChanged: { $0 ? p.beginLive() : p.endLive() })
            Text(pct ? "\(Int((v * 100).rounded())) %" : "\(Int(v.rounded()))°")
                .font(.caption.monospacedDigit())
                .frame(width: 46, alignment: .trailing)
        }
    }

    private func effectBox(_ c: Clip, _ e: Effect) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: Binding(get: { e.enabled }, set: { on in
                    p.modifyClip(c.id) { cl in
                        if let i = cl.effects.firstIndex(where: { $0.id == e.id }) { cl.effects[i].enabled = on }
                    }
                }))
                .labelsHidden()
                .toggleStyle(.checkbox)
                Label(e.kind.name, systemImage: e.kind.icon).font(.callout.bold())
                Spacer()
                Button {
                    p.removeEffect(c.id, e.id)
                } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Quitar efecto")
            }
            ForEach(e.kind.params, id: \.key) { prm in
                paramRow(prm.label, c, Clip.fxKey(e.id, prm.key), prm.min...prm.max) { String(format: "%.2f", $0) }
            }
            if e.kind == .pulse, let cfg = e.pulse {
                PulseEditor(p: p, t: t, clip: c, effect: e, cfg: cfg)
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .opacity(e.enabled ? 1 : 0.55)
    }

    private func fadeRow(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Stepper(value: Binding(get: { value }, set: set), in: 0...10, step: 0.25) {
                Text(value > 0 ? String(format: "%.2f s", value) : "no")
                    .font(.body.monospacedDigit())
            }
        }
    }
}

// MARK: - Pestaña «Efectos»

struct EffectsPalette: View {
    @ObservedObject var p: Project
    var openClip: () -> Void
    @State private var transDur = 1.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Selecciona clips en la línea de tiempo y pulsa un efecto para aplicarlo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("EFECTOS DE VÍDEO").font(.caption.bold()).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                    ForEach(EffectKind.allCases) { k in
                        Button {
                            p.addEffect(k)
                            if !p.selectedClips.isEmpty { openClip() }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: k.icon).font(.system(size: 18))
                                Text(k.name).font(.caption).multilineTextAlignment(.center).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Divider()
                Text("TRANSICIONES").font(.caption.bold()).foregroundStyle(.secondary)
                HStack {
                    Text("Duración")
                    Stepper(value: $transDur, in: 0.1...5, step: 0.1) {
                        Text(String(format: "%.1f s", transDur)).font(.body.monospacedDigit())
                    }
                }
                ForEach(TransitionKind.allCases) { k in
                    HStack {
                        Text(k.name)
                        Spacer()
                        Button("Entrada") { p.setTransition(in: true, k, duration: transDur) }
                            .controlSize(.small)
                            .help("Al principio del clip (o en el corte con el clip anterior)")
                        Button("Salida") { p.setTransition(in: false, k, duration: transDur) }
                            .controlSize(.small)
                            .help("Al final del clip")
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - Fotogramas clave: tira con diamantes

struct KeyframeStrip: View {
    let start: Double
    let span: Double
    let keys: [Keyframe]
    let now: Double
    let onSeek: (Double) -> Void

    private func xPos(_ t: Double, _ w: CGFloat) -> CGFloat {
        CGFloat((t - start) / max(0.001, span)) * w
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.07))
                Rectangle().fill(Color.red).frame(width: 1.5)
                    .offset(x: min(max(0, xPos(now, g.size.width)), g.size.width - 1.5))
                ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.orange)
                        .offset(x: xPos(k.t, g.size.width) - 4)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let u = Double(max(0, min(1, v.location.x / max(1, g.size.width))))
                onSeek(start + u * span)
            })
        }
    }
}

// MARK: - Mover y escalar el clip arrastrando en el visor

struct MonitorDragOverlay: View {
    @ObservedObject var p: Project
    @State private var target: UUID?
    @State private var startX = 0.0
    @State private var startY = 0.0
    @State private var startScale = 1.0
    @State private var pinching = false

    private func videoRect(_ size: CGSize) -> CGSize {
        let W = Double(p.settings.width), H = Double(p.settings.height)
        let s = min(Double(size.width) / W, Double(size.height) / H)
        return CGSize(width: W * s, height: H * s)
    }

    private func grab() -> Clip? {
        if let id = target, let c = p.clips.first(where: { $0.id == id }) { return c }
        guard let c = p.monitorTarget() else { return nil }
        target = c.id
        let kt = c.kfTime(p.transport.time)
        startX = c.value("m.x", at: kt)
        startY = c.value("m.y", at: kt)
        startScale = c.value("m.scale", at: kt)
        p.beginLive()
        return c
    }

    private func release() {
        if target != nil { p.endLive() }
        target = nil
    }

    var body: some View {
        GeometryReader { g in
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        guard !pinching, let c = grab() else { return }
                        let r = videoRect(g.size)
                        p.setParam(c.id, "m.x", startX + Double(v.translation.width / max(1, r.width)))
                        p.setParam(c.id, "m.y", startY + Double(v.translation.height / max(1, r.height)))
                    }
                    .onEnded { _ in release() })
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { m in
                        pinching = true
                        guard let c = grab() else { return }
                        p.setParam(c.id, "m.scale", max(0.05, min(8, startScale * Double(m))))
                    }
                    .onEnded { _ in
                        pinching = false
                        release()
                    })
        }
    }
}

// MARK: - Pulse FX · editor

struct PulseEditor: View {
    @ObservedObject var p: Project
    @ObservedObject var t: Transport
    let clip: Clip
    let effect: Effect
    let cfg: PulseConfig

    private func mutate(_ f: (inout PulseConfig) -> Void) { p.modifyPulse(clip.id, effect.id, f) }

    private func num(_ title: String, _ v: Double, _ range: ClosedRange<Double>, _ fmt: String,
                     help: String = "", _ apply: @escaping (inout PulseConfig, Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption).lineLimit(1).frame(width: 100, alignment: .leading)
            Slider(value: Binding(get: { v }, set: { nv in mutate { apply(&$0, nv) } }), in: range,
                   onEditingChanged: { $0 ? p.beginLive() : p.endLive() })
            Text(String(format: fmt, v)).font(.caption.monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
        .help(help)
    }

    private func opToggle(_ title: String, _ op: PulseOp, _ kp: WritableKeyPath<PulseConfig, PulseOp>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { op.on }, set: { on in mutate { $0[keyPath: kp].on = on } })) {
                Text(title).font(.caption.bold())
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            if op.on {
                num("Intensidad", op.intensity, 0...2, "%.2f") { $0[keyPath: kp].intensity = $1 }
                num("Desfase (ms)", op.delayMs, -200...200, "%.0f") { $0[keyPath: kp].delayMs = $1 }
                num("Probabilidad", op.probability, 0...1, "%.2f") { $0[keyPath: kp].probability = $1 }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // ---- Vista rápida
            HStack {
                Menu {
                    ForEach(PulseConfig.presetNames, id: \.self) { n in
                        Button(n) { mutate { $0 = PulseConfig.preset(n, keeping: $0) } }
                    }
                } label: { Text("Preset: \(cfg.presetName)") }
                .fixedSize()
                Spacer()
                Toggle("Bypass", isOn: Binding(get: { cfg.bypass }, set: { b in mutate { $0.bypass = b } }))
                    .toggleStyle(.checkbox)
                    .help("Compara antes / después")
            }
            Picker("Disparo", selection: Binding(get: { cfg.trigger }, set: { v in mutate { $0.trigger = v } })) {
                ForEach(PulseTrigger.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 6) {
                Button { p.addPulseHit(clip.id, effect.id) } label: { Label("Añadir golpe", systemImage: "bolt.fill") }
                    .buttonStyle(.borderedProminent)
                    .help("Pone un golpe donde está el cabezal")
                Button { p.removePulseHit(clip.id, effect.id) } label: { Image(systemName: "minus.circle") }
                    .help("Borrar el golpe manual más cercano al cabezal")
                Button { p.jumpPulse(clip, cfg, -1) } label: { Image(systemName: "chevron.left") }
                    .help("Golpe anterior")
                Button { p.jumpPulse(clip, cfg, 1) } label: { Image(systemName: "chevron.right") }
                    .help("Golpe siguiente")
                Spacer()
                Text("\(cfg.events.count) manual(es)").font(.caption).foregroundStyle(.secondary)
            }
            PulseBand(clip: clip, cfg: cfg, master: effect.v("intensidad"), now: clip.kfTime(t.time)) { kt in
                p.player.pause()
                p.seek(clip.seqTime(kt))
            }
            .frame(height: 46)

            if cfg.trigger == .auto {
                num("Golpes por segundo", cfg.frequency, 0...12, "%.2f") { $0.frequency = $1 }
                num("Velocidad patrón", cfg.patternSpeed, 0.1...4, "%.2f×") { $0.patternSpeed = $1 }
                num("Variación tiempo", cfg.timeVar, 0...1, "%.2f") { $0.timeVar = $1 }
                num("Probabilidad", cfg.probability, 0...1, "%.2f") { $0.probability = $1 }
                num("Separación mín. (ms)", cfg.minGapMs, 0...1000, "%.0f") { $0.minGapMs = $1 }
            }
            if cfg.trigger == .rhythm {
                num("BPM", cfg.bpm, 40...220, "%.0f") { $0.bpm = $1.rounded() }
                Picker("Figura", selection: Binding(get: { cfg.division }, set: { v in mutate { $0.division = v } })) {
                    Text("Blancas").tag(2.0)
                    Text("Negras").tag(1.0)
                    Text("Corcheas").tag(0.5)
                    Text("Semicorcheas").tag(0.25)
                }
                num("Desplazamiento (ms)", cfg.phaseMs, -1000...1000, "%.0f") { $0.phaseMs = $1 }
                num("Probabilidad", cfg.probability, 0...1, "%.2f") { $0.probability = $1 }
            }
            if cfg.trigger != .manual {
                num("Variación fuerza", cfg.strengthVar, 0...1, "%.2f") { $0.strengthVar = $1 }
                HStack {
                    Text("Semilla \(cfg.seed)").font(.caption.monospacedDigit())
                    Button("Otra variación") { mutate { if !$0.seedLocked { $0.seed = Int.random(in: 1...99_999) } } }
                        .controlSize(.small)
                        .disabled(cfg.seedLocked)
                    Toggle("🔒", isOn: Binding(get: { cfg.seedLocked }, set: { v in mutate { $0.seedLocked = v } }))
                        .toggleStyle(.checkbox)
                        .help("Bloquear el patrón")
                    Spacer()
                    Button("Convertir en golpes") { p.bakePulse(clip.id, effect.id) }
                        .controlSize(.small)
                        .help("Pasa el patrón a golpes manuales que puedes borrar uno a uno")
                }
            }

            // ---- Envolvente
            DisclosureGroup("Envolvente del golpe") {
                num("Ataque (ms)", cfg.attackMs, 0...500, "%.0f") { $0.attackMs = $1 }
                num("Mantener (ms)", cfg.holdMs, 0...1000, "%.0f") { $0.holdMs = $1 }
                num("Recuperación (ms)", cfg.releaseMs, 0...2000, "%.0f") { $0.releaseMs = $1 }
                Picker("Curva", selection: Binding(get: { cfg.curve }, set: { v in mutate { $0.curve = v } })) {
                    ForEach(PulseCurve.allCases) { Text($0.name).tag($0) }
                }
                Toggle("El golpe marca el pico (no el inicio)", isOn: Binding(get: { cfg.anchorPeak }, set: { v in mutate { $0.anchorPeak = v } }))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                if PulseEngine.totalDuration(cfg) < 1.0 / Double(max(1, p.settings.fps)) {
                    Text("⚠︎ El golpe dura menos de un fotograma: ocupará un fotograma.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .font(.caption)

            // ---- Operadores
            DisclosureGroup("A · Desplazamiento") {
                opToggle("Activar", cfg.slide, \.slide)
                if cfg.slide.on {
                    num("Distancia (% lado corto)", cfg.slideDistance, 0...30, "%.1f") { $0.slideDistance = $1 }
                    Picker("Dirección", selection: Binding(get: { cfg.slideDir }, set: { v in mutate { $0.slideDir = v } })) {
                        ForEach(SlideDir.allCases) { Text($0.name).tag($0) }
                    }
                    if cfg.slideDir == .angle {
                        num("Ángulo", cfg.slideAngle, -180...180, "%.0f°") { $0.slideAngle = $1 }
                        num("Cono", cfg.slideCone, 0...180, "%.0f°") { $0.slideCone = $1 }
                    }
                    if cfg.slideDir == .horizontal || cfg.slideDir == .vertical {
                        num("Tendencia", cfg.slideTendency, -1...1, "%.2f", help: "−1 favorece izquierda/arriba, +1 derecha/abajo") { $0.slideTendency = $1 }
                    }
                    num("Separación RGB (px)", cfg.rgbPx, 0...40, "%.1f") { $0.rgbPx = $1 }
                    num("Estela", cfg.trail, 0...1, "%.2f") { $0.trail = $1 }
                    Picker("Bordes", selection: Binding(get: { cfg.edge }, set: { v in mutate { $0.edge = v } })) {
                        ForEach(EdgeMode.allCases) { Text($0.name).tag($0) }
                    }
                }
            }
            .font(.caption)
            DisclosureGroup("B · Zoom") {
                opToggle("Activar", cfg.scale, \.scale)
                if cfg.scale.on {
                    num("Escala objetivo", cfg.scaleTarget * 100, 50...300, "%.0f %%") { $0.scaleTarget = $1 / 100 }
                    num("Ancla X", cfg.anchorX, 0...1, "%.2f") { $0.anchorX = $1 }
                    num("Ancla Y", cfg.anchorY, 0...1, "%.2f") { $0.anchorY = $1 }
                }
            }
            .font(.caption)
            DisclosureGroup("C · Desenfoque") {
                opToggle("Activar", cfg.blur, \.blur)
                if cfg.blur.on {
                    num("Radio (px)", cfg.blurRadius, 0...60, "%.1f") { $0.blurRadius = $1 }
                    Toggle("Halo solo en las luces", isOn: Binding(get: { cfg.blurGlow }, set: { v in mutate { $0.blurGlow = v } }))
                        .toggleStyle(.checkbox)
                    if cfg.blurGlow {
                        num("Umbral de luces", cfg.glowThreshold, 0...0.98, "%.2f") { $0.glowThreshold = $1 }
                    }
                }
            }
            .font(.caption)
            DisclosureGroup("D · Color") {
                opToggle("Activar", cfg.color, \.color)
                if cfg.color.on {
                    num("Cantidad de tinte", cfg.colorAmount, 0...1, "%.2f") { $0.colorAmount = $1 }
                    ColorPicker("Tinte", selection: Binding(
                        get: { Color(red: cfg.tint1[0], green: cfg.tint1[1], blue: cfg.tint1[2]) },
                        set: { col in
                            let ns = NSColor(col).usingColorSpace(.sRGB) ?? .white
                            mutate { $0.tint1 = [Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent)] }
                        }))
                    Toggle("Alternar con un segundo color", isOn: Binding(get: { cfg.alternateColors }, set: { v in mutate { $0.alternateColors = v } }))
                        .toggleStyle(.checkbox)
                    if cfg.alternateColors {
                        ColorPicker("Segundo tinte", selection: Binding(
                            get: { Color(red: cfg.tint2[0], green: cfg.tint2[1], blue: cfg.tint2[2]) },
                            set: { col in
                                let ns = NSColor(col).usingColorSpace(.sRGB) ?? .white
                                mutate { $0.tint2 = [Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent)] }
                            }))
                    }
                }
            }
            .font(.caption)
            DisclosureGroup("E · Luz") {
                opToggle("Activar", cfg.light, \.light)
                if cfg.light.on {
                    num("Exposición (EV)", cfg.ev, -4...4, "%+.2f") { $0.ev = $1 }
                    Toggle("Velo (ilumina también el negro)", isOn: Binding(get: { cfg.veil }, set: { v in mutate { $0.veil = v } }))
                        .toggleStyle(.checkbox)
                    Toggle("Alternar aclarar / oscurecer", isOn: Binding(get: { cfg.lightAlternate }, set: { v in mutate { $0.lightAlternate = v } }))
                        .toggleStyle(.checkbox)
                    Text("Los destellos repetidos pueden molestar a personas fotosensibles. Ningún ajuste lo garantiza; revisa siempre el resultado.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            DisclosureGroup("Salida") {
                Picker("Modo", selection: Binding(get: { cfg.output }, set: { v in mutate { $0.output = v } })) {
                    ForEach(PulseOutput.allCases) { Text($0.name).tag($0) }
                }
                Text("«Tiempo» (leer fotogramas anteriores o posteriores) llegará en una próxima versión.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .font(.caption)
        }
    }
}

/// Banda temporal con la curva real del evaluador y los golpes.
struct PulseBand: View {
    let clip: Clip
    let cfg: PulseConfig
    let master: Double
    let now: Double
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let lo = clip.kfStart
            let span = max(0.001, clip.length)
            let w = max(1, g.size.width), h = g.size.height
            let evs = PulseEngine.events(cfg, from: lo, to: lo + span)
            let n = Int(min(600, w))
            let pts: [CGPoint] = (0...n).map { i in
                let kt = lo + span * Double(i) / Double(n)
                let v = min(1.5, PulseEngine.evaluate(cfg, master: max(0.001, master), kt: kt).envelope)
                return CGPoint(x: CGFloat(i) / CGFloat(n) * w, y: h - 4 - CGFloat(v / 1.5) * (h - 8))
            }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.03, green: 0.05, blue: 0.12))
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h - 4))
                    for pt in pts { path.addLine(to: pt) }
                    path.addLine(to: CGPoint(x: w, y: h - 4))
                }
                .fill(Color(red: 0.1, green: 0.35, blue: 1).opacity(0.45))
                Path { path in
                    path.move(to: pts.first ?? .zero)
                    for pt in pts { path.addLine(to: pt) }
                }
                .stroke(Color(red: 0.25, green: 0.5, blue: 1), lineWidth: 1.2)
                ForEach(Array(evs.enumerated()), id: \.offset) { _, e in
                    Rectangle().fill(Color.white.opacity(0.6))
                        .frame(width: 1, height: 6)
                        .offset(x: CGFloat((e.t - lo) / span) * w, y: 0)
                }
                Rectangle().fill(Color.red)
                    .frame(width: 1.5, height: h)
                    .offset(x: min(max(0, CGFloat((now - lo) / span) * w), w - 1.5))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                onSeek(lo + span * Double(max(0, min(1, v.location.x / w))))
            })
        }
    }
}
