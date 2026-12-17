import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - Image Studio · estado de la aplicación

enum ImgTool: String, CaseIterable, Identifiable {
    case move, marquee, ellipse, brush, eraser, eyedropper, hand, zoom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .move: return "Mover (V)"
        case .marquee: return "Marco rectangular (M)"
        case .ellipse: return "Marco elíptico (M)"
        case .brush: return "Pincel (B)"
        case .eraser: return "Borrador (E)"
        case .eyedropper: return "Cuentagotas (I)"
        case .hand: return "Mano (H · espacio)"
        case .zoom: return "Zoom (Z)"
        }
    }
    var icon: String {
        switch self {
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .marquee: return "rectangle.dashed"
        case .ellipse: return "circle.dashed"
        case .brush: return "paintbrush.pointed.fill"
        case .eraser: return "eraser.fill"
        case .eyedropper: return "eyedropper"
        case .hand: return "hand.raised.fill"
        case .zoom: return "magnifyingglass"
        }
    }
}

@MainActor
final class ImageStudio: ObservableObject {
    static let shared = ImageStudio()

    @Published var docs: [ImageDoc] = []
    @Published var activeDocID: UUID? { didSet { observeActive() } }
    @Published var tool: ImgTool = .brush
    @Published var brush = BrushSettings()
    @Published var eraser = BrushSettings(size: 60, hardness: 0.5)
    @Published var fg = NSColor.black
    @Published var bg = NSColor.white
    @Published var selMode: SelMode = .replace
    @Published var feather = 0.0
    @Published var showNewDoc = false
    @Published var message: String?
    @Published var tempHand = false
    @Published var recents: [String] = UserDefaults.standard.stringArray(forKey: "imgRecents") ?? []

    private var docBag = Set<AnyCancellable>()
    private var keyMonitor: Any?

    var doc: ImageDoc? { docs.first { $0.id == activeDocID } }

    private func observeActive() {
        docBag.removeAll()
        doc?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &docBag)
    }

    // MARK: Documentos

    func newDoc(name: String, width: Int, height: Int, dpi: Double, background: CGColor?) {
        let d = ImageDoc(name: name, width: width, height: height, background: background)
        d.dpi = dpi
        d.dirty = false
        docs.append(d)
        activeDocID = d.id
    }

    func openDialog() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .image, UTType(filenameExtension: "creankimg") ?? .data]
        p.message = "Abre fotos o documentos de Image Studio"
        guard p.runModal() == .OK else { return }
        open(p.urls)
    }

    func open(_ urls: [URL]) {
        for u in urls {
            do {
                let d: ImageDoc
                if u.pathExtension.lowercased() == "creankimg" {
                    d = try ImageDoc.open(u)
                } else {
                    guard let x = ImageDoc.fromImage(u) else { throw LoadError(errorDescription: "formato no compatible") }
                    d = x
                }
                docs.append(d)
                activeDocID = d.id
                addRecent(u)
            } catch {
                message = "No se pudo abrir «\(u.lastPathComponent)»: \(error.localizedDescription)"
            }
        }
    }

    /// Soltar fotos sobre un documento abierto: se colocan como capas nuevas.
    func place(_ urls: [URL]) {
        guard let d = doc else { open(urls); return }
        for u in urls {
            guard let img = Img.loadImage(u) else { continue }
            d.addLayer(name: u.deletingPathExtension().lastPathComponent, image: img)
        }
    }

    private func addRecent(_ u: URL) {
        recents.removeAll { $0 == u.path }
        recents.insert(u.path, at: 0)
        recents = Array(recents.prefix(12))
        UserDefaults.standard.set(recents, forKey: "imgRecents")
    }

    func removeRecent(_ path: String) {
        recents.removeAll { $0 == path }
        UserDefaults.standard.set(recents, forKey: "imgRecents")
    }

    func save(as saveAs: Bool) {
        guard let d = doc else { return }
        var url = d.fileURL
        if saveAs || url == nil {
            let p = NSSavePanel()
            p.allowedContentTypes = [UTType(filenameExtension: "creankimg") ?? .data]
            p.nameFieldStringValue = d.name + ".creankimg"
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        guard let url else { return }
        do {
            try d.save(to: url)
            addRecent(url)
            message = "Guardado: \(url.lastPathComponent)"
        } catch {
            message = "No se pudo guardar: \(error.localizedDescription)"
        }
    }

    func export(_ kind: ImageDoc.ExportKind) {
        guard let d = doc else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [kind.type]
        p.nameFieldStringValue = d.name + "." + kind.ext
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            try d.export(kind, to: u)
            message = "Exportado: \(u.lastPathComponent)" + (kind == .jpeg ? " (las zonas transparentes quedan en blanco)" : "")
        } catch {
            message = "No se pudo exportar: \(error.localizedDescription)"
        }
    }

    func close(_ id: UUID) {
        guard let d = docs.first(where: { $0.id == id }) else { return }
        if d.dirty {
            let a = NSAlert()
            a.messageText = "¿Guardar los cambios de «\(d.name)»?"
            a.addButton(withTitle: "Guardar")
            a.addButton(withTitle: "No guardar")
            a.addButton(withTitle: "Cancelar")
            let r = a.runModal()
            if r == .alertThirdButtonReturn { return }
            if r == .alertFirstButtonReturn {
                activeDocID = id
                save(as: false)
                if d.dirty { return }
            }
        }
        docs.removeAll { $0.id == id }
        if activeDocID == id { activeDocID = docs.last?.id }
    }

    func undo() { doc?.undo() }
    func redo() { doc?.redo() }

    // MARK: Teclado

    func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.handle(e) ? nil : e }
        }
    }

    func handle(_ e: NSEvent) -> Bool {
        guard Project.shared.workspace == .foto, NSApp.keyWindow?.attachedSheet == nil else { return false }
        if NSApp.keyWindow?.firstResponder is NSText { return false }
        if e.type == .flagsChanged { return false }
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if e.type == .keyUp {
            if e.keyCode == 49 { tempHand = false; return true }
            return false
        }
        if e.keyCode == 49 {   // espacio: mano temporal
            if !e.isARepeat { tempHand = true }
            return true
        }
        guard let d = doc else { return false }
        if mods.contains(.command) {
            switch (ch, mods.contains(.shift)) {
            case ("a", false): d.selectAll(); return true
            case ("d", false): d.deselect(); return true
            case ("i", true): d.invertSelection(); return true
            case ("j", false): d.duplicateLayer(); return true
            case ("n", true): d.addLayer(); return true
            case ("0", false): fitRequest.send(); return true
            case ("1", false): zoomRequest.send(1); return true
            case ("=", _), ("+", _): zoomStep.send(1.25); return true
            case ("-", false): zoomStep.send(0.8); return true
            default: return false
            }
        }
        switch e.keyCode {
        case 51, 117:
            if mods.contains(.option) { d.fillSelection(fg.cgColor) } else { d.fillSelection(nil) }
            return true
        case 123: if tool == .move { d.nudge(mods.contains(.shift) ? -10 : -1, 0); return true }
        case 124: if tool == .move { d.nudge(mods.contains(.shift) ? 10 : 1, 0); return true }
        case 126: if tool == .move { d.nudge(0, mods.contains(.shift) ? -10 : -1); return true }
        case 125: if tool == .move { d.nudge(0, mods.contains(.shift) ? 10 : 1); return true }
        case 53: d.cancelStroke(); return true
        default: break
        }
        guard !e.isARepeat || ch == "[" || ch == "]" else { return true }
        switch ch {
        case "v": tool = .move
        case "m": tool = mods.contains(.shift) ? (tool == .marquee ? .ellipse : .marquee) : (tool == .ellipse ? .ellipse : .marquee)
        case "b": tool = .brush
        case "e": tool = .eraser
        case "i": tool = .eyedropper
        case "h": tool = .hand
        case "z": tool = .zoom
        case "x": swap(&fg, &bg)
        case "d": fg = .black; bg = .white
        case "[": adjustSize(1 / 1.15)
        case "]": adjustSize(1.15)
        default: return false
        }
        return true
    }

    func adjustSize(_ f: Double) {
        if tool == .eraser { eraser.size = max(1, min(2000, eraser.size * f)) } else { brush.size = max(1, min(2000, brush.size * f)) }
    }

    let fitRequest = PassthroughSubject<Void, Never>()
    let zoomRequest = PassthroughSubject<Double, Never>()
    let zoomStep = PassthroughSubject<Double, Never>()
}

// MARK: - Lienzo

final class ImageCanvasView: NSView {
    let studio: ImageStudio
    private var bag = Set<AnyCancellable>()
    private var docBag = Set<AnyCancellable>()
    private var views: [UUID: (zoom: CGFloat, origin: CGPoint)] = [:]
    private var cache: (UUID, Int, CGImage)?
    private var mouse: CGPoint?
    private var dragStart: CGPoint?        // documento
    private var dragView: CGPoint?         // vista
    private var originAtDrag = CGPoint.zero
    private var marquee: CGRect?
    private var antsPhase: CGFloat = 0
    private var antsTimer: Timer?
    private var lastStrokePoint: CGPoint?
    private var currentDoc: UUID?
    private enum Gesture { case none, pan, move, marquee, paint }
    private var gesture: Gesture = .none

    init(studio: ImageStudio) {
        self.studio = studio
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
        studio.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.rebind() }.store(in: &bag)
        studio.fitRequest.sink { [weak self] in self?.fit() }.store(in: &bag)
        studio.zoomRequest.sink { [weak self] z in self?.setZoom(CGFloat(z), around: nil) }.store(in: &bag)
        studio.zoomStep.sink { [weak self] f in
            guard let self else { return }
            self.setZoom(self.zoom * CGFloat(f), around: nil)
        }.store(in: &bag)
        antsTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.studio.doc?.selection != nil || self.marquee != nil else { return }
                self.antsPhase += 1
                self.needsDisplay = true
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no usado") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func rebind() {
        if currentDoc != studio.activeDocID {
            currentDoc = studio.activeDocID
            docBag.removeAll()
            studio.doc?.redraw.receive(on: RunLoop.main).sink { [weak self] in self?.needsDisplay = true }.store(in: &docBag)
            if let d = studio.doc, views[d.id] == nil { DispatchQueue.main.async { self.fit() } }
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Vista ↔ documento

    var zoom: CGFloat { studio.doc.flatMap { views[$0.id]?.zoom } ?? 1 }
    var origin: CGPoint { studio.doc.flatMap { views[$0.id]?.origin } ?? .zero }

    func toDoc(_ v: CGPoint) -> CGPoint { CGPoint(x: (v.x - origin.x) / zoom, y: (v.y - origin.y) / zoom) }
    func toView(_ d: CGPoint) -> CGPoint { CGPoint(x: origin.x + d.x * zoom, y: origin.y + d.y * zoom) }

    func fit() {
        guard let d = studio.doc, bounds.width > 10 else { return }
        let z = min((bounds.width - 60) / CGFloat(d.width), (bounds.height - 60) / CGFloat(d.height), 8)
        views[d.id] = (z, CGPoint(x: (bounds.width - CGFloat(d.width) * z) / 2, y: (bounds.height - CGFloat(d.height) * z) / 2))
        needsDisplay = true
    }

    func setZoom(_ z: CGFloat, around v: CGPoint?) {
        guard let d = studio.doc else { return }
        let nz = max(0.02, min(64, z))
        let anchor = v ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let dp = toDoc(anchor)
        views[d.id] = (nz, CGPoint(x: anchor.x - dp.x * nz, y: anchor.y - dp.y * nz))
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        if let d = studio.doc, views[d.id] == nil { fit() }
    }

    // MARK: Dibujo

    private func checker() -> NSColor {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            NSColor(white: 0.85, alpha: 1).setFill(); r.fill()
            NSColor(white: 0.68, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 8, height: 8).fill()
            NSRect(x: 8, y: 8, width: 8, height: 8).fill()
            return true
        }
        return NSColor(patternImage: img)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.16, alpha: 1).setFill()
        bounds.fill()
        guard let d = studio.doc, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = CGRect(x: origin.x, y: origin.y, width: CGFloat(d.width) * zoom, height: CGFloat(d.height) * zoom)
        checker().setFill()
        r.fill()
        let img: CGImage?
        if let c = cache, c.0 == d.id, c.1 == d.revision { img = c.2 } else {
            img = d.composite()
            if let img { cache = (d.id, d.revision, img) }
        }
        if let img {
            ctx.saveGState()
            ctx.interpolationQuality = zoom >= 2 ? .none : .high
            ctx.translateBy(x: 0, y: r.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(x: r.minX, y: 0, width: r.width, height: r.height))
            ctx.restoreGState()
        }
        NSColor(white: 0, alpha: 0.6).setStroke()
        NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5)).stroke()

        // Hormigas de la selección (solo en pantalla)
        let t = CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: origin.x, ty: origin.y)
        func ants(_ path: CGPath) {
            ctx.saveGState()
            ctx.addPath(path.copy(using: [t]) ?? path)
            ctx.setLineWidth(1)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.strokePath()
            ctx.addPath(path.copy(using: [t]) ?? path)
            ctx.setLineDash(phase: antsPhase, lengths: [4, 4])
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let s = d.selection { ants(s.outline) }
        if let m = marquee {
            ants(studio.tool == .ellipse ? CGPath(ellipseIn: m, transform: nil) : CGPath(rect: m, transform: nil))
        }
        // Punta del pincel: diámetro real × zoom
        if let mp = mouse, studio.tool == .brush || studio.tool == .eraser, !studio.tempHand {
            let size = (studio.tool == .eraser ? studio.eraser.size : studio.brush.size) * Double(zoom)
            let dia = max(4, CGFloat(size))
            let c = NSBezierPath(ovalIn: CGRect(x: mp.x - dia / 2, y: mp.y - dia / 2, width: dia, height: dia))
            NSColor.black.withAlphaComponent(0.8).setStroke()
            c.lineWidth = 2.5
            c.stroke()
            NSColor.white.setStroke()
            c.lineWidth = 1
            c.stroke()
        }
    }

    // MARK: Cursores

    override func resetCursorRects() {
        let cur: NSCursor
        if studio.tempHand || studio.tool == .hand { cur = gesture == .pan ? .closedHand : .openHand }
        else {
            switch studio.tool {
            case .move: cur = TimelineCursors.move
            case .marquee, .ellipse, .brush, .eraser: cur = .crosshair
            case .eyedropper: cur = TimelineCursors.eyedropper
            case .zoom: cur = TimelineCursors.zoomIn
            case .hand: cur = .openHand
            }
        }
        addCursorRect(bounds, cursor: cur)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with e: NSEvent) {
        mouse = convert(e.locationInWindow, from: nil)
        if studio.tool == .brush || studio.tool == .eraser { needsDisplay = true }
    }

    override func mouseExited(with e: NSEvent) {
        mouse = nil
        needsDisplay = true
    }

    // MARK: Ratón

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(e.locationInWindow, from: nil)
        guard let d = studio.doc else { return }
        let p = toDoc(v)
        dragStart = p
        dragView = v
        if studio.tempHand || studio.tool == .hand {
            gesture = .pan
            originAtDrag = origin
            window?.invalidateCursorRects(for: self)
            return
        }
        switch studio.tool {
        case .zoom:
            setZoom(zoom * (e.modifierFlags.contains(.option) ? 0.5 : 2), around: v)
        case .eyedropper:
            if let c = d.sample(p) {
                let col = NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
                if e.modifierFlags.contains(.option) { studio.bg = col } else { studio.fg = col }
            }
        case .move:
            gesture = .move
            d.beginMove()
        case .marquee, .ellipse:
            gesture = .marquee
            marquee = CGRect(origin: p, size: .zero)
        case .brush, .eraser:
            let settings = studio.tool == .eraser ? studio.eraser : studio.brush
            if e.modifierFlags.contains(.shift), let last = lastStrokePoint {
                if d.beginStroke(at: last, color: studio.fg.cgColor, settings: settings, erase: studio.tool == .eraser) {
                    d.strokeTo(p)
                    d.endStroke()
                }
                lastStrokePoint = p
                return
            }
            if d.beginStroke(at: p, color: studio.fg.cgColor, settings: settings, erase: studio.tool == .eraser) {
                gesture = .paint
            } else {
                studio.message = "La capa está bloqueada u oculta: no se puede pintar en ella."
                NSSound.beep()
            }
        case .hand:
            break
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let v = convert(e.locationInWindow, from: nil)
        mouse = v
        guard let d = studio.doc, let s = dragStart, let sv = dragView else { return }
        let p = toDoc(v)
        switch gesture {
        case .pan:
            views[d.id] = (zoom, CGPoint(x: originAtDrag.x + v.x - sv.x, y: originAtDrag.y + v.y - sv.y))
            needsDisplay = true
        case .move:
            d.moveTo(CGSize(width: p.x - s.x, height: p.y - s.y))
        case .marquee:
            var w = p.x - s.x, h = p.y - s.y
            if e.modifierFlags.contains(.shift) { let m = max(abs(w), abs(h)); w = w < 0 ? -m : m; h = h < 0 ? -m : m }
            var r = CGRect(x: s.x, y: s.y, width: w, height: h).standardized
            if e.modifierFlags.contains(.option) && !initialSubtract {
                r = CGRect(x: s.x - abs(w), y: s.y - abs(h), width: abs(w) * 2, height: abs(h) * 2)
            }
            marquee = r
            needsDisplay = true
        case .paint:
            d.strokeTo(p)
        case .none:
            break
        }
    }

    private var initialSubtract = false

    override func mouseUp(with e: NSEvent) {
        guard let d = studio.doc else { gesture = .none; return }
        switch gesture {
        case .move:
            d.endMove()
        case .marquee:
            if let m = marquee, m.width >= 1, m.height >= 1 {
                // Modo según las teclas al empezar (⇧ añade, ⌥ resta, ⇧⌥ intersecta) o el de la barra
                let f = e.modifierFlags
                var mode = studio.selMode
                if f.contains(.shift) && f.contains(.option) { mode = .intersect }
                let rect = CGRect(x: m.minX.rounded(), y: m.minY.rounded(), width: m.width.rounded(), height: m.height.rounded())
                let path = studio.tool == .ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
                d.makeSelection(path: path, mode: mode, feather: studio.feather)
            } else {
                d.deselect()
            }
            marquee = nil
        case .paint:
            d.endStroke()
            lastStrokePoint = toDoc(convert(e.locationInWindow, from: nil))
        default:
            break
        }
        gesture = .none
        dragStart = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func scrollWheel(with e: NSEvent) {
        guard let d = studio.doc else { return }
        let v = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.option) || e.modifierFlags.contains(.command) {
            setZoom(zoom * CGFloat(exp(Double(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1))), around: v)
            return
        }
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
        views[d.id] = (zoom, CGPoint(x: origin.x + e.scrollingDeltaX * k, y: origin.y + e.scrollingDeltaY * k))
        needsDisplay = true
    }

    override func magnify(with e: NSEvent) {
        setZoom(zoom * (1 + e.magnification), around: convert(e.locationInWindow, from: nil))
    }

    // MARK: Soltar archivos

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        let docs = urls.filter { $0.pathExtension.lowercased() == "creankimg" }
        let imgs = urls.filter { $0.pathExtension.lowercased() != "creankimg" }
        if !docs.isEmpty { studio.open(docs) }
        if !imgs.isEmpty { studio.place(imgs) }
        return true
    }
}

/// Cursores propios reutilizados.
enum TimelineCursors {
    static func symbol(_ name: String, size: CGFloat, hot: NSPoint) -> NSCursor {
        let dim = NSSize(width: size + 6, height: size + 6)
        let img = NSImage(size: dim, flipped: false) { _ in
            guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return true }
            let black = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .heavy)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))) ?? base
            let white = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))) ?? base
            let r = NSRect(x: 3, y: 3, width: size, height: size)
            for (dx, dy) in [(-1.2, 0.0), (1.2, 0.0), (0.0, -1.2), (0.0, 1.2)] { black.draw(in: r.offsetBy(dx: dx, dy: dy)) }
            white.draw(in: r)
            return true
        }
        return NSCursor(image: img, hotSpot: hot)
    }
    static let move = symbol("arrow.up.and.down.and.arrow.left.and.right", size: 20, hot: NSPoint(x: 13, y: 13))
    static let eyedropper = symbol("eyedropper", size: 18, hot: NSPoint(x: 4, y: 20))
    static let zoomIn = symbol("plus.magnifyingglass", size: 18, hot: NSPoint(x: 10, y: 10))
}

struct ImageCanvasRep: NSViewRepresentable {
    let studio: ImageStudio
    func makeNSView(context: Context) -> ImageCanvasView { ImageCanvasView(studio: studio) }
    func updateNSView(_ nsView: ImageCanvasView, context: Context) {}
}

// MARK: - Espacio de trabajo

struct PhotoWorkspace: View {
    @ObservedObject var s: ImageStudio

    var body: some View {
        VStack(spacing: 0) {
            OptionsBar(s: s)
            Divider()
            HStack(spacing: 0) {
                ToolsBar(s: s).frame(width: 44)
                Divider()
                VStack(spacing: 0) {
                    DocTabs(s: s)
                    ZStack {
                        ImageCanvasRep(studio: s)
                        if s.docs.isEmpty { StartScreen(s: s) }
                    }
                    StatusBar(s: s)
                }
                Divider()
                RightPanels(s: s).frame(width: 300)
            }
        }
        .background(Color(red: 0.106, green: 0.114, blue: 0.129))
        .sheet(isPresented: $s.showNewDoc) { NewDocSheet(s: s) }
        .onAppear { s.installKeys() }
    }
}

struct OptionsBar: View {
    @ObservedObject var s: ImageStudio

    private func slider(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ fmt: String, width: CGFloat = 90) -> some View {
        HStack(spacing: 4) {
            Text(t).font(.caption)
            Slider(value: v, in: r).frame(width: width)
            Text(String(format: fmt, v.wrappedValue)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .leading)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: s.tool.icon).frame(width: 20)
            switch s.tool {
            case .brush:
                slider("Tamaño", $s.brush.size, 1...800, "%.0f px")
                slider("Dureza", $s.brush.hardness, 0...1, "%.2f", width: 70)
                slider("Opacidad", $s.brush.opacity, 0.01...1, "%.2f", width: 70)
                slider("Flujo", $s.brush.flow, 0.01...1, "%.2f", width: 70)
            case .eraser:
                slider("Tamaño", $s.eraser.size, 1...800, "%.0f px")
                slider("Dureza", $s.eraser.hardness, 0...1, "%.2f", width: 70)
                slider("Opacidad", $s.eraser.opacity, 0.01...1, "%.2f", width: 70)
                slider("Flujo", $s.eraser.flow, 0.01...1, "%.2f", width: 70)
            case .marquee, .ellipse:
                Picker("", selection: $s.selMode) { ForEach(SelMode.allCases) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                slider("Calar", $s.feather, 0...100, "%.0f px")
                Text("⇧ cuadrado/círculo · ⌥ desde el centro · ⇧⌥ intersecar").font(.caption).foregroundStyle(.secondary)
            case .move:
                Text("Arrastra para mover la capa activa · flechas 1 px · ⇧ flechas 10 px").font(.caption).foregroundStyle(.secondary)
            case .eyedropper:
                Text("Clic: color frontal · ⌥ clic: color de fondo (lee la imagen combinada)").font(.caption).foregroundStyle(.secondary)
            case .zoom:
                Button("Ajustar (⌘0)") { s.fitRequest.send() }
                Button("100 % (⌘1)") { s.zoomRequest.send(1) }
                Text("Clic acerca · ⌥ clic aleja").font(.caption).foregroundStyle(.secondary)
            case .hand:
                Text("Arrastra para desplazar la vista (o mantén espacio con cualquier herramienta)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let m = s.message { Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(Color(red: 0.157, green: 0.165, blue: 0.18))
    }
}

struct ToolsBar: View {
    @ObservedObject var s: ImageStudio

    var body: some View {
        VStack(spacing: 4) {
            ForEach(ImgTool.allCases) { t in
                Button { s.tool = t } label: {
                    Image(systemName: t.icon)
                        .font(.system(size: 15))
                        .frame(width: 32, height: 32)
                        .background(s.tool == t ? Color(red: 0.208, green: 0.482, blue: 0.98).opacity(0.85) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(t.name)
            }
            Spacer()
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: s.bg)).frame(width: 20, height: 20)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.6)))
                    .offset(x: 11, y: 11)
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: s.fg)).frame(width: 20, height: 20)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.6)))
            }
            .frame(width: 34, height: 34)
            .help("Colores frontal y de fondo · X intercambia · D restaura")
            .onTapGesture { swap(&s.fg, &s.bg) }
        }
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity)
        .background(Color(red: 0.157, green: 0.165, blue: 0.18))
    }
}

struct DocTabs: View {
    @ObservedObject var s: ImageStudio

    var body: some View {
        HStack(spacing: 2) {
            ForEach(s.docs) { d in
                HStack(spacing: 6) {
                    Text(d.name + (d.dirty ? " *" : "")).font(.caption).lineLimit(1)
                    Text("\(d.width)×\(d.height)").font(.caption2).foregroundStyle(.secondary)
                    Button { s.close(d.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(d.id == s.activeDocID ? Color(red: 0.157, green: 0.165, blue: 0.18) : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture { s.activeDocID = d.id }
            }
            Spacer()
            if s.doc != nil {
                Menu("Exportar") {
                    Button("PNG (con transparencia)…") { s.export(.png) }
                    Button("JPEG…") { s.export(.jpeg) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.trailing, 8)
            }
        }
        .frame(height: 28)
        .background(Color(red: 0.106, green: 0.114, blue: 0.129))
    }
}

struct StatusBar: View {
    @ObservedObject var s: ImageStudio
    var body: some View {
        HStack {
            if let d = s.doc {
                Text("\(d.width) × \(d.height) px · \(Int(d.dpi)) ppp · \(d.layers.count) capa(s)").font(.caption)
                if d.editingMask { Text("· editando MÁSCARA (blanco revela, negro oculta)").font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Text("⌘0 ajustar · ⌘1 100 % · [ ] tamaño · espacio mano").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Color(red: 0.106, green: 0.114, blue: 0.129))
    }
}

struct StartScreen: View {
    @ObservedObject var s: ImageStudio
    var body: some View {
        VStack(spacing: 18) {
            Text("Image Studio").font(.largeTitle.bold())
            HStack(spacing: 14) {
                Button { s.showNewDoc = true } label: { Label("Nuevo…", systemImage: "doc.badge.plus") }
                    .buttonStyle(.borderedProminent)
                Button { s.openDialog() } label: { Label("Abrir…", systemImage: "folder") }
            }
            .controlSize(.large)
            Text("O arrastra aquí tus fotos").foregroundStyle(.secondary)
            if !s.recents.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("RECIENTES").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(s.recents, id: \.self) { path in
                        let exists = FileManager.default.fileExists(atPath: path)
                        HStack {
                            Image(systemName: exists ? "photo" : "exclamationmark.triangle").foregroundStyle(exists ? Color.secondary : Color.orange)
                            Button((path as NSString).lastPathComponent) { s.open([URL(fileURLWithPath: path)]) }
                                .buttonStyle(.link)
                                .disabled(!exists)
                            Text((path as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Button { s.removeRecent(path) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain)
                                .help("Quitar de recientes (no borra el archivo)")
                        }
                    }
                }
                .frame(width: 460)
            }
        }
        .padding(30)
        .background(Color(red: 0.106, green: 0.114, blue: 0.129).opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Nuevo documento

struct NewDocSheet: View {
    @ObservedObject var s: ImageStudio
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Sin título"
    @State private var w = 1080.0
    @State private var h = 1350.0
    @State private var dpi = 72.0
    @State private var bgKind = 0
    @State private var bgColor = Color.black

    static let presets: [(String, Int, Int, Double)] = [
        ("Instagram vertical 4:5", 1080, 1350, 72), ("Historias / Reels 9:16", 1080, 1920, 72),
        ("Cuadrado", 1080, 1080, 72), ("Horizontal HD", 1920, 1080, 72), ("A4 a 300 ppp", 2480, 3508, 300)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Nuevo documento").font(.title2.bold())
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Self.presets, id: \.0) { p in
                        Button { name = p.0; w = Double(p.1); h = Double(p.2); dpi = p.3 } label: {
                            VStack(alignment: .leading) {
                                Text(p.0)
                                Text("\(p.1) × \(p.2) px").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                            .background(Int(w) == p.1 && Int(h) == p.2 ? Color.blue.opacity(0.25) : Color.white.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(width: 220)
                Form {
                    TextField("Nombre", text: $name)
                    TextField("Ancho (px)", value: $w, format: .number)
                    TextField("Alto (px)", value: $h, format: .number)
                    TextField("Resolución (ppp)", value: $dpi, format: .number)
                    Picker("Fondo", selection: $bgKind) {
                        Text("Blanco").tag(0)
                        Text("Transparente").tag(1)
                        Text("Color").tag(2)
                    }
                    if bgKind == 2 { ColorPicker("Color de fondo", selection: $bgColor) }
                    Button("Intercambiar ancho y alto") { swap(&w, &h) }
                    let mb = w * h * 4 / 1_048_576
                    Text(String(format: "Tamaño impreso: %.1f × %.1f cm · memoria por capa ≈ %.0f MB",
                                w / max(1, dpi) * 2.54, h / max(1, dpi) * 2.54, mb))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 330)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Crear") {
                    let bg: CGColor? = bgKind == 0 ? CGColor(gray: 1, alpha: 1) : bgKind == 1 ? nil : NSColor(bgColor).cgColor
                    s.newDoc(name: name, width: max(1, min(30000, Int(w))), height: max(1, min(30000, Int(h))), dpi: dpi, background: bg)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

// MARK: - Paneles de la derecha

struct RightPanels: View {
    @ObservedObject var s: ImageStudio

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("COLOR").font(.caption.bold()).foregroundStyle(.secondary)
                HStack {
                    ColorPicker("Frontal", selection: Binding(get: { Color(nsColor: s.fg) }, set: { s.fg = NSColor($0) }))
                    ColorPicker("Fondo", selection: Binding(get: { Color(nsColor: s.bg) }, set: { s.bg = NSColor($0) }))
                    Button { swap(&s.fg, &s.bg) } label: { Image(systemName: "arrow.left.arrow.right") }
                        .help("Intercambiar (X)")
                }
                .font(.caption)
                Text(hex(s.fg)).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding(10)
            Divider()
            if let d = s.doc {
                LayersPanel(d: d)
                Divider()
                HistoryPanel(d: d).frame(height: 150)
            } else {
                Spacer()
            }
        }
        .background(Color(red: 0.157, green: 0.165, blue: 0.18))
    }

    private func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02X%02X%02X", Int(s.redComponent * 255), Int(s.greenComponent * 255), Int(s.blueComponent * 255))
    }
}

struct LayersPanel: View {
    @ObservedObject var d: ImageDoc
    @State private var renaming: UUID?
    @State private var newName = ""

    private func thumb(_ ctx: CGContext?) -> NSImage? {
        guard let ctx, let img = ctx.makeImage() else { return nil }
        return NSImage(cgImage: img, size: NSSize(width: 40, height: 40 * CGFloat(d.height) / CGFloat(max(1, d.width))))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CAPAS").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
            }
            if let l = d.active {
                HStack(spacing: 6) {
                    Picker("", selection: Binding(get: { l.blend }, set: { v in d.setLayer(l.id, "Modo de fusión") { $0.blend = v } })) {
                        ForEach(ImgBlend.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Text("Opac.").font(.caption)
                    Slider(value: Binding(get: { l.opacity }, set: { v in
                        l.opacity = v
                        d.revision += 1
                        d.objectWillChange.send()
                    }), in: 0...1, onEditingChanged: { $0 ? d.beginLayerEdit() : d.endLayerEdit("Opacidad") })
                    Text("\(Int(l.opacity * 100))").font(.caption.monospacedDigit()).frame(width: 26)
                }
                .controlSize(.small)
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(d.layers.reversed()) { l in row(l) }
                }
            }
            HStack(spacing: 10) {
                Button { d.addLayer() } label: { Image(systemName: "plus.square") }.help("Nueva capa (⇧⌘N)")
                Button { d.addMask(invert: NSEvent.modifierFlags.contains(.option)) } label: { Image(systemName: "circle.rectangle.filled.pattern.diagonalline") }
                    .help("Añadir máscara (con selección: revela esa zona · ⌥ al revés)")
                    .disabled(d.active?.mask != nil)
                Button { d.duplicateLayer() } label: { Image(systemName: "plus.square.on.square") }.help("Duplicar capa (⌘J)")
                Button { d.moveLayer(1) } label: { Image(systemName: "arrow.up") }.help("Subir")
                Button { d.moveLayer(-1) } label: { Image(systemName: "arrow.down") }.help("Bajar")
                Button {
                    if let l = d.active { d.setLayer(l.id, l.locked ? "Desbloquear" : "Bloquear") { $0.locked.toggle() } }
                } label: { Image(systemName: d.active?.locked == true ? "lock.fill" : "lock.open") }.help("Bloquear capa")
                Spacer()
                Button { d.deleteLayer() } label: { Image(systemName: "trash") }.help("Eliminar capa").disabled(d.layers.count < 2)
            }
            .buttonStyle(.borderless)
            if let l = d.active, l.mask != nil {
                HStack {
                    Button("Aplicar máscara") { d.deleteMask(apply: true) }
                    Button("Eliminar máscara") { d.deleteMask(apply: false) }
                    Toggle("Activa", isOn: Binding(get: { l.maskEnabled }, set: { v in d.setLayer(l.id, "Máscara activa") { $0.maskEnabled = v } }))
                        .toggleStyle(.checkbox)
                }
                .controlSize(.small)
                .font(.caption)
            }
        }
        .padding(10)
    }

    private func row(_ l: ImgLayer) -> some View {
        let isActive = l.id == d.activeID
        return HStack(spacing: 6) {
            Button { d.setLayer(l.id, l.visible ? "Ocultar capa" : "Mostrar capa") { $0.visible.toggle() } } label: {
                Image(systemName: l.visible ? "eye" : "eye.slash").frame(width: 18)
            }
            .buttonStyle(.plain)
            thumbView(thumb(l.pixels), selected: isActive && !d.editingMask)
                .onTapGesture { d.activeID = l.id; d.editingMask = false }
            if l.mask != nil {
                thumbView(thumb(l.mask), selected: isActive && d.editingMask)
                    .opacity(l.maskEnabled ? 1 : 0.4)
                    .onTapGesture { d.activeID = l.id; d.editingMask = true }
                    .help("Máscara: clic para pintarla (blanco revela, negro oculta)")
            }
            if renaming == l.id {
                TextField("", text: $newName, onCommit: {
                    let n = newName
                    d.setLayer(l.id, "Cambiar nombre") { $0.name = n }
                    renaming = nil
                })
                .textFieldStyle(.roundedBorder)
            } else {
                Text(l.name).font(.callout).lineLimit(1)
                    .onTapGesture(count: 2) { newName = l.name; renaming = l.id }
                    .onTapGesture { d.activeID = l.id; d.editingMask = false }
            }
            Spacer()
            if l.locked { Image(systemName: "lock.fill").font(.caption) }
        }
        .padding(4)
        .background(isActive ? Color(red: 0.208, green: 0.482, blue: 0.98).opacity(0.3) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture { d.activeID = l.id; d.editingMask = false }
    }

    private func thumbView(_ img: NSImage?, selected: Bool) -> some View {
        ZStack {
            Color(white: 0.7)
            if let img { Image(nsImage: img).resizable().aspectRatio(contentMode: .fit) }
        }
        .frame(width: 40, height: 32)
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(selected ? Color.white : Color.clear, lineWidth: 2))
    }
}

struct HistoryPanel: View {
    @ObservedObject var d: ImageDoc
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("HISTORIA").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Button { d.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(d.undoLabel == nil).help("Deshacer (⌘Z)")
                Button { d.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(d.redoLabel == nil).help("Rehacer (⇧⌘Z)")
            }
            .buttonStyle(.borderless)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Abrir").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(d.undoStack.enumerated()), id: \.offset) { _, e in Text(e.label).font(.caption) }
                    ForEach(Array(d.redoStack.reversed().enumerated()), id: \.offset) { _, e in
                        Text(e.label).font(.caption).foregroundStyle(.secondary).italic()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
    }
}
