import SwiftUI
import AppKit
import UniformTypeIdentifiers

private let azul = Color(red: 0.208, green: 0.482, blue: 0.98)
private let panel = Color(red: 0.157, green: 0.165, blue: 0.18)

// MARK: - Barra de herramientas (distribución de Photoshop)

struct ToolsBar: View {
    @ObservedObject var s: ImageStudio
    @Binding var hovered: ImgTool?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 1) {
                    ForEach(Array(ImgTool.groups.enumerated()), id: \.offset) { i, g in
                        ToolButton(s: s, group: i, tools: g, hovered: $hovered)
                        if [0, 5, 13, 15].contains(i) { Divider().frame(width: 26).padding(.vertical, 3) }
                    }
                }
                .padding(.top, 6)
            }
            Divider().frame(width: 30).padding(.vertical, 4)
            ColorChips(s: s)
            HStack(spacing: 6) {
                Button { s.doc?.toggleQuickMask() } label: {
                    Image(systemName: s.doc?.quickMask != nil ? "circle.dashed.inset.filled" : "circle.dashed.rectangle")
                        .font(.system(size: 13))
                        .foregroundStyle(s.doc?.quickMask != nil ? azul : Color.primary)
                }
                .buttonStyle(.plain)
                .help("Máscara rápida (Q): pinta en negro lo que NO quieres seleccionar y vuelve a pulsar para convertirlo en selección")
                Button { s.screenMode = (s.screenMode + 1) % 3; s.applyScreenMode() } label: {
                    Image(systemName: ["macwindow", "rectangle", "arrow.up.left.and.arrow.down.right"][s.screenMode]).font(.system(size: 13))
                }
                .buttonStyle(.plain)
                .help("Modo de pantalla (F): normal · sin paneles · pantalla completa")
            }
            .padding(.vertical, 8)
        }
        .frame(width: 44)
        .frame(maxHeight: .infinity)
        .background(panel)
    }
}

struct ToolButton: View {
    @ObservedObject var s: ImageStudio
    let group: Int
    let tools: [ImgTool]
    @Binding var hovered: ImgTool?
    @State private var over = false
    @State private var showMenu = false

    private var current: ImgTool { tools.contains(s.tool) ? s.tool : (s.groupCurrent[group] ?? tools[0]) }
    private var selected: Bool { tools.contains(s.tool) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: current.icon)
                .font(.system(size: 14))
                .frame(width: 34, height: 28)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selected ? azul.opacity(0.9) : (over ? azul.opacity(0.35) : Color.clear))
                )
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(over && !selected ? azul : Color.clear, lineWidth: 1))
            if tools.count > 1 {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 4))
                    .rotationEffect(.degrees(45))
                    .padding(2)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onHover { h in
            over = h
            if h { hovered = current } else if hovered == current { hovered = nil }
        }
        .onTapGesture { s.tool = current }
        .onLongPressGesture(minimumDuration: 0.35) { if tools.count > 1 { showMenu = true } }
        .contextMenu { if tools.count > 1 { menuItems } }
        .popover(isPresented: $showMenu, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(tools) { t in
                    Button {
                        s.tool = t
                        showMenu = false
                    } label: {
                        HStack {
                            Image(systemName: s.tool == t ? "checkmark" : "").frame(width: 12)
                            Image(systemName: t.icon).frame(width: 20)
                            Text(t.name)
                            Spacer(minLength: 20)
                            Text(t.key).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverRowStyle())
                }
            }
            .padding(6)
            .frame(minWidth: 240)
        }
    }

    @ViewBuilder private var menuItems: some View {
        ForEach(tools) { t in
            Button { s.tool = t } label: { Label("\(t.name)\(t.key.isEmpty ? "" : "  (\(t.key))")", systemImage: t.icon) }
        }
    }
}

/// Fila que se ilumina en azul al pasar por encima.
struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HoverRow(configuration: configuration) }
    struct HoverRow: View {
        let configuration: Configuration
        @State private var over = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 5).fill(over || configuration.isPressed ? azul.opacity(0.8) : Color.clear))
                .foregroundStyle(over ? Color.white : Color.primary)
                .onHover { over = $0 }
        }
    }
}

/// Ayuda inmediata junto a la barra: qué es y para qué sirve.
struct ToolTipCard: View {
    let tool: ImgTool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: tool.icon)
                Text(tool.name).font(.callout.bold())
                if !tool.key.isEmpty {
                    Text(tool.key).font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.15)))
                }
            }
            Text(tool.help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ImgTool.groups[tool.group].count > 1 {
                Text("Mantén pulsado o clic derecho para ver más herramientas").font(.caption2).foregroundStyle(azul)
            }
        }
        .padding(10)
        .frame(width: 250, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.12, green: 0.125, blue: 0.14)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(azul.opacity(0.7)))
        .shadow(radius: 8)
        .allowsHitTesting(false)
    }
}

// MARK: - Colores frontal y de fondo (bajo la barra)

struct ColorChips: View {
    @ObservedObject var s: ImageStudio
    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .topLeading) {
                chip(s.bg) { pick(bg: true) }.offset(x: 12, y: 12).help("Color de fondo · clic para cambiarlo")
                chip(s.fg) { pick(bg: false) }.help("Color frontal · clic para cambiarlo")
            }
            .frame(width: 36, height: 36)
            HStack(spacing: 8) {
                Button { s.fg = .black; s.bg = .white } label: { Image(systemName: "square.on.square").font(.system(size: 9)) }
                    .buttonStyle(.plain).help("Colores por defecto: negro y blanco (D)")
                Button { swap(&s.fg, &s.bg) } label: { Image(systemName: "arrow.left.arrow.right").font(.system(size: 9)) }
                    .buttonStyle(.plain).help("Intercambiar colores (X)")
            }
        }
    }

    private func chip(_ c: NSColor, _ action: @escaping () -> Void) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: c)).frame(width: 22, height: 22)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.8), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 2).inset(by: -1).stroke(Color.black.opacity(0.6), lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    private func pick(bg: Bool) {
        ColorPanelBridge.shared.open(initial: bg ? s.bg : s.fg) { c in
            if bg { s.bg = c } else { s.fg = c }
        }
    }
}

/// Selector de color del sistema conectado a frontal o fondo.
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    private var apply: ((NSColor) -> Void)?
    func open(initial: NSColor, _ f: @escaping (NSColor) -> Void) {
        apply = f
        let p = NSColorPanel.shared
        p.setTarget(self)
        p.setAction(#selector(changed(_:)))
        p.color = initial
        p.showsAlpha = false
        p.makeKeyAndOrderFront(nil)
    }
    @objc func changed(_ p: NSColorPanel) { apply?(p.color) }
}

// MARK: - Panel Color / Muestras (arriba a la derecha)

struct ColorPanelView: View {
    @ObservedObject var s: ImageStudio
    @State private var tab = 0
    @State private var hex = ""

    static let base: [String] = [
        "#000000", "#404040", "#808080", "#BFBFBF", "#FFFFFF", "#FF0000", "#FF8000", "#FFFF00", "#80FF00", "#00FF00",
        "#00FF80", "#00FFFF", "#0080FF", "#0000FF", "#8000FF", "#FF00FF", "#FF0080", "#800000", "#804000", "#808000",
        "#008000", "#008080", "#000080", "#400080", "#E91E63", "#F48FB1", "#FFD54F", "#A1887F", "#1E88E5", "#26A69A"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                tabButton("Color", 0)
                tabButton("Muestras", 1)
                Spacer()
            }
            if tab == 0 {
                HStack(alignment: .top, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: s.bg)).frame(width: 20, height: 20).offset(x: 10, y: 10)
                            .onTapGesture { ColorPanelBridge.shared.open(initial: s.bg) { s.bg = $0 } }
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: s.fg)).frame(width: 20, height: 20)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.7)))
                            .onTapGesture { ColorPanelBridge.shared.open(initial: s.fg) { s.fg = $0 } }
                    }
                    .frame(width: 32, height: 32)
                    SBSquare(color: Binding(get: { s.fg }, set: { s.fg = $0 }))
                        .frame(height: 120)
                    HueStrip(color: Binding(get: { s.fg }, set: { s.fg = $0 }))
                        .frame(width: 14, height: 120)
                }
                HStack {
                    Text("#").font(.caption.monospaced())
                    TextField("", text: Binding(get: { hexOf(s.fg) }, set: { hex = $0 }))
                        .font(.caption.monospaced()).frame(width: 70)
                        .onSubmit { if let c = colorFrom(hex) { s.fg = c } }
                    Spacer()
                    Button { s.addSwatch(s.fg) } label: { Image(systemName: "plus.square") }.buttonStyle(.plain).help("Guardar en Muestras")
                }
            } else {
                let all = s.swatches + Self.base
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(20), spacing: 3), count: 11), spacing: 3) {
                    ForEach(Array(all.enumerated()), id: \.offset) { i, h in
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: colorFrom(h) ?? .black)).frame(width: 20, height: 20)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.25)))
                            .onTapGesture {
                                guard let c = colorFrom(h) else { return }
                                if NSEvent.modifierFlags.contains(.option) { s.bg = c } else { s.fg = c }
                            }
                            .contextMenu { if i < s.swatches.count { Button("Eliminar muestra") { s.removeSwatch(h) } } }
                            .help("\(h) · clic: frontal · ⌥ clic: fondo")
                    }
                }
                Button { s.addSwatch(s.fg) } label: { Label("Añadir el color frontal", systemImage: "plus") }.font(.caption)
            }
        }
        .padding(10)
    }

    private func tabButton(_ t: String, _ i: Int) -> some View {
        Text(t).font(.caption.bold()).foregroundStyle(tab == i ? Color.primary : Color.secondary)
            .padding(.bottom, 2)
            .overlay(alignment: .bottom) { Rectangle().fill(tab == i ? azul : .clear).frame(height: 2) }
            .onTapGesture { tab = i }
    }
}

func hexOf(_ c: NSColor) -> String {
    let s = c.usingColorSpace(.sRGB) ?? c
    return String(format: "%02X%02X%02X", Int(s.redComponent * 255), Int(s.greenComponent * 255), Int(s.blueComponent * 255))
}

func colorFrom(_ h: String) -> NSColor? {
    var t = h.trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("#") { t.removeFirst() }
    guard t.count == 6, let v = Int(t, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

/// Cuadro de saturación/brillo del tono actual.
struct SBSquare: View {
    @Binding var color: NSColor
    var body: some View {
        GeometryReader { g in
            let c = color.usingColorSpace(.sRGB) ?? .black
            let hue = c.hueComponent
            ZStack {
                Rectangle().fill(Color(hue: hue, saturation: 1, brightness: 1))
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                Circle().stroke(Color.white, lineWidth: 1.5).frame(width: 9, height: 9)
                    .position(x: c.saturationComponent * g.size.width, y: (1 - c.brightnessComponent) * g.size.height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let sat = min(1, max(0, v.location.x / g.size.width)), bri = min(1, max(0, 1 - v.location.y / g.size.height))
                color = NSColor(hue: hue, saturation: sat, brightness: bri, alpha: 1)
            })
        }
    }
}

struct HueStrip: View {
    @Binding var color: NSColor
    var body: some View {
        GeometryReader { g in
            LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 12).map { Color(hue: $0, saturation: 1, brightness: 1) },
                           startPoint: .top, endPoint: .bottom)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let c = color.usingColorSpace(.sRGB) ?? .red
                    let h = min(0.999, max(0, v.location.y / g.size.height))
                    color = NSColor(hue: h, saturation: max(0.05, c.saturationComponent), brightness: max(0.05, c.brightnessComponent), alpha: 1)
                })
        }
    }
}

// MARK: - Pestañas de documentos (como un navegador)

struct DocTabs: View {
    @ObservedObject var s: ImageStudio

    var body: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(s.docs) { d in
                        DocTab(s: s, d: d)
                    }
                }
            }
            Spacer(minLength: 0)
            if s.doc != nil {
                Button { s.showExport = true } label: { Label("Exportar…", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding(.trailing, 8)
                    .help("Exportar como PNG, JPEG, PSD, TIFF, GIF, HEIC, PDF… (⌥⇧⌘W)")
            }
        }
        .frame(height: 30)
        .background(Color(red: 0.106, green: 0.114, blue: 0.129))
    }
}

struct DocTab: View {
    @ObservedObject var s: ImageStudio
    @ObservedObject var d: ImageDoc
    @State private var over = false
    @State private var dropOver = false
    @State private var springTimer: Timer?

    var body: some View {
        let active = d.id == s.activeDocID
        HStack(spacing: 6) {
            Text(d.name + (d.dirty ? " *" : "")).font(.caption).lineLimit(1)
            Text("\(d.width)×\(d.height)").font(.caption2).foregroundStyle(.secondary)
            Button { s.close(d.id) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14, height: 14)
                    .background(Circle().fill(over ? Color.white.opacity(0.15) : .clear))
            }
            .buttonStyle(.plain)
            .help("Cerrar")
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(active ? panel : (dropOver ? azul.opacity(0.5) : (over ? Color.white.opacity(0.06) : Color.clear)))
        )
        .overlay(alignment: .top) { if active { Rectangle().fill(azul).frame(height: 2) } }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .onTapGesture { s.activeDocID = d.id }
        .onDrag {
            s.draggingTab = d.id
            return NSItemProvider(object: d.id.uuidString as NSString)
        }
        .onDrop(of: [.text, .png, .tiff, .fileURL], delegate: TabDrop(s: s, target: d, over: $dropOver, timer: $springTimer))
    }
}

/// Reordenar pestañas y «abrir al quedarse encima» al arrastrar una imagen.
struct TabDrop: DropDelegate {
    let s: ImageStudio
    let target: ImageDoc
    @Binding var over: Bool
    @Binding var timer: Timer?

    func dropEntered(info: DropInfo) {
        if let from = s.draggingTab {
            if from != target.id, let i = s.docs.firstIndex(where: { $0.id == from }), let j = s.docs.firstIndex(where: { $0.id == target.id }) {
                withAnimation(.easeInOut(duration: 0.15)) {
                    s.docs.move(fromOffsets: IndexSet(integer: i), toOffset: j > i ? j + 1 : j)
                }
            }
            return
        }
        over = true
        timer?.invalidate()
        let id = target.id
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in
            MainActor.assumeIsolated { s.activeDocID = id }
        }
    }

    func dropExited(info: DropInfo) {
        over = false
        timer?.invalidate()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: s.draggingTab != nil ? .move : .copy) }

    func performDrop(info: DropInfo) -> Bool {
        over = false
        timer?.invalidate()
        if s.draggingTab != nil { s.draggingTab = nil; return true }
        // Soltar directamente sobre la pestaña: se coloca centrado en ese proyecto
        let providers = info.itemProviders(for: [.png, .tiff])
        guard let p = providers.first else { return false }
        let doc = target
        p.loadDataRepresentation(forTypeIdentifier: p.hasItemConformingToTypeIdentifier(UTType.png.identifier) ? UTType.png.identifier : UTType.tiff.identifier) { data, _ in
            guard let data, let img = NSBitmapImageRep(data: data)?.cgImage else { return }
            DispatchQueue.main.async {
                doc.addLayer(name: "Capa arrastrada", image: img)
                s.activeDocID = doc.id
            }
        }
        return true
    }
}

// MARK: - Exportar como

struct ExportSheet: View {
    @ObservedObject var s: ImageStudio
    @ObservedObject var d: ImageDoc
    @State private var o = ImgExportOptions()
    @State private var preview: NSImage?
    @State private var bytes: Int?
    @State private var working = false
    @State private var token = 0

    private var outW: Int { o.format.scalable ? max(1, Int((Double(d.width) * o.scale).rounded())) : d.width }
    private var outH: Int { o.format.scalable ? max(1, Int((Double(d.height) * o.scale).rounded())) : d.height }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack {
                ZStack {
                    Rectangle().fill(Color(white: 0.2))
                    if let p = preview { Image(nsImage: p).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                    if working { ProgressView() }
                }
                .frame(width: 420, height: 360)
                Text(bytes.map { "Tamaño del archivo: " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "Calculando…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Exportar como").font(.title3.bold())
                Picker("Formato", selection: $o.format) { ForEach(ImgExportFormat.available) { Text($0.name).tag($0) } }
                if o.format.hasQuality {
                    VStack(alignment: .leading) {
                        HStack { Text("Calidad"); Spacer(); Text("\(Int(o.quality)) %").monospacedDigit() }
                        Slider(value: $o.quality, in: 1...100, step: 1)
                        Text(qualityLabel).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if o.format.supportsAlpha && o.format != .psd {
                    Toggle("Transparencia", isOn: $o.transparency)
                }
                if o.format.scalable {
                    VStack(alignment: .leading) {
                        HStack { Text("Escala"); Spacer(); Text("\(Int((o.scale * 100).rounded())) %").monospacedDigit() }
                        Picker("", selection: $o.scale) {
                            ForEach([0.25, 0.5, 0.75, 1, 1.5, 2, 3], id: \.self) { Text("\(Int($0 * 100)) %").tag($0) }
                        }
                        .labelsHidden()
                        Text("\(outW) × \(outH) px · \(Int(d.dpi)) ppp").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("PSD guarda todas las capas, máscaras, opacidades y modos de fusión. Los textos y formas se guardan como píxeles.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                HStack {
                    Button("Cancelar") { s.showExport = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Exportar…") { export() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
            .frame(width: 260)
        }
        .padding(18)
        .onAppear { refresh() }
        .onChange(of: o.format) { _, _ in refresh() }
        .onChange(of: o.quality) { _, _ in refresh() }
        .onChange(of: o.scale) { _, _ in refresh() }
        .onChange(of: o.transparency) { _, _ in refresh() }
    }

    private var qualityLabel: String {
        switch o.quality {
        case ..<30: return "Baja: archivo muy pequeño, se nota la compresión"
        case ..<60: return "Media"
        case ..<85: return "Alta: buena para web e Instagram"
        default: return "Máxima: casi sin pérdida"
        }
    }

    private func refresh() {
        token += 1
        let t = token, opts = o
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let data = try? d.exportData(opts)
            var img: NSImage?
            if let data, opts.format != .psd, opts.format != .pdf, let rep = NSBitmapImageRep(data: data) {
                let ni = NSImage(size: rep.size); ni.addRepresentation(rep); img = ni
            } else if let c = d.composite() {
                img = NSImage(cgImage: c, size: NSSize(width: c.width, height: c.height))
            }
            DispatchQueue.main.async {
                guard t == token else { return }
                preview = img
                bytes = data?.count
                working = false
            }
        }
    }

    private func export() {
        let p = NSSavePanel()
        p.allowedContentTypes = [o.format.type]
        p.nameFieldStringValue = d.name + "." + o.format.ext
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            try d.exportData(o).write(to: u, options: .atomic)
            s.message = "Exportado: \(u.lastPathComponent)"
            s.showExport = false
        } catch {
            s.message = "No se pudo exportar: \(error.localizedDescription)"
        }
    }
}
