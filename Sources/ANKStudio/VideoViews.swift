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
                Text("Clip").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 8)
            .padding(.top, 8)
            if tab == 0 { BinView(p: p) } else { InspectorView(p: p) }
        }
        .background(Color(white: 0.12))
    }
}

struct InspectorView: View {
    @ObservedObject var p: Project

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
