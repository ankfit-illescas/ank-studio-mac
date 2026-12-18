import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - Image Studio · estado de la aplicación

enum ImgTool: String, CaseIterable, Identifiable {
    case move, marquee, ellipse, rowMarquee, colMarquee, lasso, polyLasso, wand, crop, eyedropper, heal, brush, pencil, clone,
         historyBrush, eraser, magicEraser, gradient, bucket, blur, sharpen, smudge, dodge, burn, sponge, text,
         rectShape, ellipseShape, lineShape, polygonShape, hand, zoom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .move: return "Mover"
        case .marquee: return "Marco rectangular"
        case .ellipse: return "Marco elíptico"
        case .rowMarquee: return "Marco de fila única"
        case .colMarquee: return "Marco de columna única"
        case .lasso: return "Lazo"
        case .polyLasso: return "Lazo poligonal"
        case .wand: return "Varita mágica"
        case .crop: return "Recortar"
        case .eyedropper: return "Cuentagotas"
        case .heal: return "Pincel corrector puntual"
        case .brush: return "Pincel"
        case .pencil: return "Lápiz"
        case .clone: return "Tampón de clonar"
        case .historyBrush: return "Pincel de historia"
        case .eraser: return "Borrador"
        case .magicEraser: return "Borrador mágico"
        case .gradient: return "Degradado"
        case .bucket: return "Bote de pintura"
        case .blur: return "Desenfocar"
        case .sharpen: return "Enfocar"
        case .smudge: return "Dedo"
        case .dodge: return "Sobreexponer"
        case .burn: return "Subexponer"
        case .sponge: return "Esponja"
        case .text: return "Texto horizontal"
        case .rectShape: return "Rectángulo"
        case .ellipseShape: return "Elipse"
        case .lineShape: return "Línea"
        case .polygonShape: return "Polígono"
        case .hand: return "Mano"
        case .zoom: return "Zoom"
        }
    }
    /// Para qué sirve, en una frase.
    var help: String {
        switch self {
        case .move: return "Mueve la capa activa o lo seleccionado. Arrástralo fuera del lienzo hasta otra pestaña para llevarlo a otro proyecto."
        case .marquee: return "Selecciona una zona rectangular. ⇧ cuadrado · ⌥ desde el centro."
        case .ellipse: return "Selecciona una zona redonda u ovalada. ⇧ círculo · ⌥ desde el centro."
        case .rowMarquee: return "Selecciona una fila de 1 píxel de alto en todo el ancho."
        case .colMarquee: return "Selecciona una columna de 1 píxel de ancho en todo el alto."
        case .lasso: return "Selecciona a mano alzada arrastrando alrededor de lo que quieras."
        case .polyLasso: return "Selecciona con líneas rectas, clic a clic. Doble clic para cerrar."
        case .wand: return "Selecciona de un clic las zonas de color parecido. Incluye Seleccionar sujeto y Eliminar fondo."
        case .crop: return "Recorta la imagen. Elige proporción (1:1, 4:5, 9:16…) y pulsa Intro."
        case .eyedropper: return "Toma un color de la imagen. ⌥ clic para el color de fondo."
        case .heal: return "Borra granos, manchas o cables pintando encima: rellena con lo de alrededor."
        case .brush: return "Pinta con bordes suaves con el color frontal."
        case .pencil: return "Pinta con borde duro, píxel a píxel."
        case .clone: return "Copia una zona sobre otra. ⌥ clic para elegir de dónde copiar."
        case .historyBrush: return "Devuelve lo que pintes a como estaba al abrir (o al estado que fijes en Historia)."
        case .eraser: return "Borra píxeles de la capa (quedan transparentes)."
        case .magicEraser: return "Borra de un clic las zonas de color parecido."
        case .gradient: return "Rellena con un degradado arrastrando de un punto a otro."
        case .bucket: return "Rellena una zona de color parecido con el color frontal."
        case .blur: return "Suaviza y desenfoca la zona que pintes."
        case .sharpen: return "Da más nitidez a la zona que pintes."
        case .smudge: return "Arrastra el color como si pasaras el dedo por pintura fresca."
        case .dodge: return "Aclara la zona que pintes."
        case .burn: return "Oscurece la zona que pintes."
        case .sponge: return "Quita o añade saturación (color) donde pintes."
        case .text: return "Escribe texto. Clic para empezar, clic sobre un texto para editarlo."
        case .rectShape: return "Dibuja rectángulos (con esquinas redondeadas si quieres) como capa editable."
        case .ellipseShape: return "Dibuja círculos y elipses como capa editable."
        case .lineShape: return "Dibuja líneas rectas. ⇧ ángulos de 45°."
        case .polygonShape: return "Dibuja polígonos (triángulo, hexágono…) como capa editable."
        case .hand: return "Desplaza la vista. También manteniendo la barra espaciadora."
        case .zoom: return "Acerca con clic, aleja con ⌥ clic."
        }
    }
    var key: String {
        switch self {
        case .move: return "V"
        case .marquee, .ellipse, .rowMarquee, .colMarquee: return "M"
        case .lasso, .polyLasso: return "L"
        case .wand: return "W"
        case .crop: return "C"
        case .eyedropper: return "I"
        case .heal: return "J"
        case .brush, .pencil: return "B"
        case .clone: return "S"
        case .historyBrush: return "Y"
        case .eraser, .magicEraser: return "E"
        case .gradient, .bucket: return "G"
        case .blur, .sharpen, .smudge: return ""
        case .dodge, .burn, .sponge: return "O"
        case .text: return "T"
        case .rectShape, .ellipseShape, .lineShape, .polygonShape: return "U"
        case .hand: return "H"
        case .zoom: return "Z"
        }
    }
    var icon: String {
        switch self {
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .marquee: return "rectangle.dashed"
        case .ellipse: return "circle.dashed"
        case .rowMarquee: return "arrow.left.and.right"
        case .colMarquee: return "arrow.up.and.down"
        case .lasso: return "lasso"
        case .polyLasso: return "skew"
        case .wand: return "wand.and.stars"
        case .crop: return "crop"
        case .eyedropper: return "eyedropper"
        case .heal: return "bandage.fill"
        case .brush: return "paintbrush.pointed.fill"
        case .pencil: return "pencil"
        case .clone: return "seal.fill"
        case .historyBrush: return "clock.arrow.circlepath"
        case .eraser: return "eraser.fill"
        case .magicEraser: return "eraser.line.dashed"
        case .gradient: return "square.bottomhalf.filled"
        case .bucket: return "drop.fill"
        case .blur: return "drop"
        case .sharpen: return "triangle"
        case .smudge: return "hand.point.up.left.fill"
        case .dodge: return "circle.lefthalf.filled"
        case .burn: return "flame.fill"
        case .sponge: return "cloud.fill"
        case .text: return "textformat"
        case .rectShape: return "rectangle"
        case .ellipseShape: return "circle"
        case .lineShape: return "line.diagonal"
        case .polygonShape: return "hexagon"
        case .hand: return "hand.raised.fill"
        case .zoom: return "magnifyingglass"
        }
    }
    var isSelection: Bool { [.marquee, .ellipse, .lasso, .polyLasso, .wand, .rowMarquee, .colMarquee].contains(self) }
    var usesBrushCircle: Bool { [.brush, .pencil, .eraser, .clone, .heal, .historyBrush, .blur, .sharpen, .smudge, .dodge, .burn, .sponge].contains(self) }
    var isShape: Bool { [.rectShape, .ellipseShape, .lineShape, .polygonShape].contains(self) }
    var shapeKind: ShapeKind? {
        switch self {
        case .rectShape: return .rect
        case .ellipseShape: return .ellipse
        case .lineShape: return .line
        case .polygonShape: return .polygon
        default: return nil
        }
    }
    var retouchKind: ImageDoc.StrokeKind? {
        switch self {
        case .pencil: return .pencil
        case .historyBrush: return .history
        case .blur: return .blur
        case .sharpen: return .sharpen
        case .smudge: return .smudge
        case .dodge: return .dodge
        case .burn: return .burn
        case .sponge: return .sponge
        default: return nil
        }
    }

    /// Grupos de la barra, en el orden de Photoshop.
    static let groups: [[ImgTool]] = [
        [.move], [.marquee, .ellipse, .rowMarquee, .colMarquee], [.lasso, .polyLasso], [.wand], [.crop], [.eyedropper],
        [.heal], [.brush, .pencil], [.clone], [.historyBrush], [.eraser, .magicEraser], [.gradient, .bucket],
        [.blur, .sharpen, .smudge], [.dodge, .burn, .sponge], [.text], [.rectShape, .ellipseShape, .lineShape, .polygonShape],
        [.hand], [.zoom]
    ]
    var group: Int { Self.groups.firstIndex { $0.contains(self) } ?? 0 }
}

enum CropAspect: String, CaseIterable, Identifiable {
    case free, square, r45, r916, r169, r32
    var id: String { rawValue }
    var name: String {
        switch self {
        case .free: return "Libre"
        case .square: return "1:1"
        case .r45: return "4:5"
        case .r916: return "9:16"
        case .r169: return "16:9"
        case .r32: return "3:2"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .r45: return 4.0 / 5
        case .r916: return 9.0 / 16
        case .r169: return 16.0 / 9
        case .r32: return 3.0 / 2
        }
    }
}

@MainActor
final class ImageStudio: ObservableObject {
    static let shared = ImageStudio()

    @Published var docs: [ImageDoc] = []
    @Published var activeDocID: UUID? { didSet { observeActive() } }
    @Published var tool: ImgTool = .brush { didSet { toolChanged(from: oldValue) } }
    @Published var brush = BrushSettings()
    @Published var eraser = BrushSettings(size: 60, hardness: 0.5)
    @Published var cloneBrush = BrushSettings(size: 60, hardness: 0.6)
    @Published var healBrush = BrushSettings(size: 40, hardness: 0.5)
    // Varita mágica
    @Published var wandTolerance = 32.0
    @Published var wandContiguous = true
    @Published var wandAllLayers = false
    // Bote de pintura
    @Published var fillTolerance = 32.0
    @Published var fillContiguous = true
    @Published var fillAllLayers = false
    @Published var fillOpacity = 1.0
    // Degradado
    @Published var gradKind: GradientKind = .linear
    @Published var gradToTransparent = false
    @Published var gradReverse = false
    @Published var gradOpacity = 1.0
    // Recortar
    @Published var cropAspect: CropAspect = .free { didSet { applyAspect() } }
    @Published var cropRect: CGRect?
    // Tampón
    @Published var cloneAligned = true
    @Published var cloneAllLayers = false
    // Lápiz, pincel de historia y retoque
    @Published var pencil = BrushSettings(size: 4, hardness: 1)
    @Published var histBrush = BrushSettings(size: 60, hardness: 0.5)
    @Published var retouch = BrushSettings(size: 60, hardness: 0.5, opacity: 1, flow: 0.5)
    @Published var spongeMode: SpongeMode = .desaturate
    // Borrador mágico
    @Published var meTolerance = 32.0
    @Published var meContiguous = true
    // Texto
    @Published var textFamily = "Helvetica Neue"
    @Published var textFont = "HelveticaNeue-Bold"
    @Published var textSize = 120.0
    @Published var textAlign = 0
    @Published var textTracking = 0.0
    @Published var textLeading = 1.2
    @Published var editingText = false
    let textCommand = PassthroughSubject<Bool, Never>()       // true = aplicar · false = cancelar
    // Formas
    @Published var shapeFillOn = true
    @Published var shapeStrokeOn = false
    @Published var shapeStroke = NSColor.black
    @Published var shapeStrokeWidth = 6.0
    @Published var shapeRadius = 0.0
    @Published var shapeSides = 6
    // Barra de herramientas y pantalla
    @Published var groupCurrent: [Int: ImgTool] = [:]
    @Published var screenMode = 0          // 0 normal · 1 sin paneles · 2 pantalla completa
    @Published var showExport = false
    @Published var busy: String?
    @Published var swatches: [String] = UserDefaults.standard.stringArray(forKey: "imgSwatches") ?? []
    // Pestañas
    @Published var draggingTab: UUID?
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
        p.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .image, UTType("com.adobe.photoshop-image") ?? .image,
                                 UTType(filenameExtension: "creankimg") ?? .data]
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
                } else if u.pathExtension.lowercased() == "psd" {
                    d = try ImageDoc.openPSD(u)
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
            let psd = UTType("com.adobe.photoshop-image") ?? UTType(filenameExtension: "psd") ?? .data
            p.allowedContentTypes = [psd, UTType(filenameExtension: "creankimg") ?? .data]
            if #available(macOS 15.0, *) { p.showsContentTypes = true }
            p.nameFieldStringValue = d.name + ".psd"
            p.message = "PSD: se abre en Photoshop con sus capas · CreAnk-Te: además mantiene textos y formas editables"
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        guard let url else { return }
        do {
            if url.pathExtension.lowercased() == "psd" {
                try d.savePSD(to: url)
                if d.layers.contains(where: { !$0.isRaster }) {
                    message = "Guardado en PSD (los textos y formas van como píxeles; para seguir editándolos guarda también en formato CreAnk-Te)"
                    addRecent(url)
                    return
                }
            } else {
                try d.save(to: url)
            }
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

    // MARK: Portapapeles, transformar, recortar

    /// Lo último copiado desde aquí (para pegar en el mismo sitio).
    private var clip: (count: Int, pos: CGPoint, size: CGSize)?

    func copy(merged: Bool, cut: Bool = false) {
        guard let d = doc else { return }
        guard let (img, pos) = d.selectedImage(merged: merged), let png = Img.pngData(img) else {
            message = "No hay nada que copiar (la selección o la capa están vacías)."
            NSSound.beep()
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let tiff = NSBitmapImageRep(cgImage: img).tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        clip = (pb.changeCount, pos, CGSize(width: img.width, height: img.height))
        if cut && !merged { d.fillSelectionOrClear() }
        message = cut ? "Cortado" : (merged ? "Copiado (combinado)" : "Copiado")
    }

    func paste() {
        let pb = NSPasteboard.general
        var img: CGImage?
        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) { img = NSBitmapImageRep(data: data)?.cgImage }
        if img == nil, let ni = NSImage(pasteboard: pb) { img = ni.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        guard let img else { message = "El portapapeles no tiene ninguna imagen."; NSSound.beep(); return }
        guard let d = doc else {
            // Sin documento: crea uno del tamaño de la imagen
            newDoc(name: "Pegado", width: img.width, height: img.height, dpi: 72, background: nil)
            doc?.addLayer(name: "Pegado", image: img, at: .zero)
            return
        }
        var pos: CGPoint? = nil
        if let c = clip, c.count == pb.changeCount, c.size == CGSize(width: img.width, height: img.height) { pos = c.pos }
        d.addLayer(name: "Pegado", image: img, at: pos)
        tool = .move
    }

    func freeTransform() {
        guard let d = doc else { return }
        if d.transformSession != nil { return }
        if let l = d.active, !l.isRaster, !l.locked {
            d.rasterize(l.id)
            message = "La capa se ha rasterizado para poder transformarla."
        }
        if !d.beginTransform() { message = "No hay píxeles que transformar en la capa activa (o está bloqueada)."; NSSound.beep() }
    }

    /// Intro: confirma lo que esté en curso.
    @discardableResult
    func commitActive() -> Bool {
        guard let d = doc else { return false }
        if d.transformSession != nil { d.applyTransform(); return true }
        if !polyPoints.isEmpty { closePoly(); return true }
        if tool == .crop, let r = cropRect {
            d.crop(to: r)
            cropRect = CGRect(x: 0, y: 0, width: d.width, height: d.height)
            fitRequest.send()
            return true
        }
        return false
    }

    /// Esc: cancela lo que esté en curso.
    @discardableResult
    func cancelActive() -> Bool {
        guard let d = doc else { return false }
        if d.transformSession != nil { d.cancelTransform(); return true }
        if !polyPoints.isEmpty { polyPoints = []; canvasRefresh.send(); return true }
        if tool == .crop, let dd = doc { cropRect = CGRect(x: 0, y: 0, width: dd.width, height: dd.height); return true }
        d.cancelStroke()
        return true
    }

    // Lazo poligonal (los puntos se guardan aquí para que el teclado pueda editarlos)
    var polyPoints: [CGPoint] = []
    var polyMode: SelMode = .replace
    let canvasRefresh = PassthroughSubject<Void, Never>()

    func closePoly() {
        guard let d = doc else { polyPoints = []; return }
        if polyPoints.count >= 3 {
            let p = CGMutablePath()
            p.addLines(between: polyPoints)
            p.closeSubpath()
            d.makeSelection(path: p, mode: polyMode, feather: feather)
        }
        polyPoints = []
        canvasRefresh.send()
    }

    /// Al elegir una proporción, el marco se ajusta centrado y lo más grande posible.
    private func applyAspect() {
        guard let d = doc, tool == .crop, let ratio = cropAspect.ratio else { return }
        let W = CGFloat(d.width), H = CGFloat(d.height)
        var w = W, h = W / ratio
        if h > H { h = H; w = H * ratio }
        cropRect = CGRect(x: ((W - w) / 2).rounded(), y: ((H - h) / 2).rounded(), width: w.rounded(), height: h.rounded())
    }

    private func toolChanged(from old: ImgTool) {
        if old == tool { return }
        groupCurrent[tool.group] = tool
        if editingText { textCommand.send(true) }
        if let d = doc, d.transformSession != nil { d.applyTransform() }
        if old == .polyLasso { polyPoints = [] }
        if tool == .crop, let d = doc { cropRect = CGRect(x: 0, y: 0, width: d.width, height: d.height) } else { cropRect = nil }
    }

    // MARK: Teclado

    func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.handle(e) ? nil : e }
        }
    }

    // Teclas de herramienta «con muelle»: mantener pulsada y soltar vuelve a la anterior
    private var spring: (key: UInt16, prev: ImgTool, time: Date)?

    func handle(_ e: NSEvent) -> Bool {
        guard Project.shared.workspace == .foto, NSApp.keyWindow?.attachedSheet == nil else { return false }
        if NSApp.keyWindow?.firstResponder is NSText { return false }
        if e.type == .flagsChanged { return false }
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if e.type == .keyUp {
            if e.keyCode == 49 { tempHand = false; return true }
            if let sp = spring, sp.key == e.keyCode {
                spring = nil
                if Date().timeIntervalSince(sp.time) > 0.35 { tool = sp.prev }
                return true
            }
            return false
        }
        if e.keyCode == 49 {   // espacio: mano temporal
            if !e.isARepeat { tempHand = true }
            return true
        }
        if mods.contains(.command), ch == "v", !mods.contains(.shift) { paste(); return true }
        guard let d = doc else { return false }
        if mods.contains(.command) {
            switch (ch, mods.contains(.shift)) {
            case ("c", false): copy(merged: false); return true
            case ("c", true): copy(merged: true); return true
            case ("x", false): copy(merged: false, cut: true); return true
            case ("a", false): d.selectAll(); return true
            case ("d", false): d.deselect(); return true
            case ("i", true): d.invertSelection(); return true
            case ("j", false): d.layerVia(cut: false); return true
            case ("j", true): d.layerVia(cut: true); return true
            case ("t", false): freeTransform(); return true
            case ("n", true): d.addLayer(); return true
            case ("0", false): fitRequest.send(); return true
            case ("1", false): zoomRequest.send(1); return true
            case ("=", _), ("+", _): zoomStep.send(1.25); return true
            case ("-", false): zoomStep.send(0.8); return true
            default: return false
            }
        }
        switch e.keyCode {
        case 36, 76:
            return commitActive()
        case 51, 117:
            if !polyPoints.isEmpty { polyPoints.removeLast(); canvasRefresh.send(); return true }
            if d.transformSession != nil { return true }
            if mods.contains(.option) { d.fillSelection(fg.cgColor) } else { d.fillSelection(nil) }
            return true
        case 123: if tool == .move { d.nudge(mods.contains(.shift) ? -10 : -1, 0); return true }
        case 124: if tool == .move { d.nudge(mods.contains(.shift) ? 10 : 1, 0); return true }
        case 126: if tool == .move { d.nudge(0, mods.contains(.shift) ? -10 : -1); return true }
        case 125: if tool == .move { d.nudge(0, mods.contains(.shift) ? 10 : 1); return true }
        case 53: cancelActive(); return true
        default: break
        }
        guard !e.isARepeat || ch == "[" || ch == "]" else { return true }
        let before = tool
        if ch.count == 1, let g = ImgTool.groups.firstIndex(where: { $0.first?.key.lowercased() == ch }) {
            let tools = ImgTool.groups[g]
            if mods.contains(.shift), tools.count > 1 {
                // ⇧ + tecla: pasa a la siguiente herramienta del grupo
                let cur = tools.firstIndex(of: tool) ?? tools.firstIndex(of: groupCurrent[g] ?? tools[0]) ?? 0
                tool = tools[(cur + 1) % tools.count]
            } else {
                tool = groupCurrent[g] ?? tools[0]
            }
            if tool != before { spring = (e.keyCode, before, Date()) }
            return true
        }
        switch ch {
        case "q": d.toggleQuickMask(); return true
        case "f": screenMode = (screenMode + 1) % 3; applyScreenMode(); return true
        case "x": swap(&fg, &bg); return true
        case "d": fg = .black; bg = .white; return true
        case "[": adjustSize(1 / 1.15); return true
        case "]": adjustSize(1.15); return true
        default: return false
        }
        _ = before
        return true
    }

    func applyScreenMode() {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let full = w.styleMask.contains(.fullScreen)
        if (screenMode == 2) != full { w.toggleFullScreen(nil) }
    }

    func addSwatch(_ c: NSColor) {
        let h = ImgRGBA(c)
        let hex = String(format: "#%02X%02X%02X", Int(h.r * 255), Int(h.g * 255), Int(h.b * 255))
        swatches.removeAll { $0 == hex }
        swatches.insert(hex, at: 0)
        UserDefaults.standard.set(swatches, forKey: "imgSwatches")
    }

    func removeSwatch(_ hex: String) {
        swatches.removeAll { $0 == hex }
        UserDefaults.standard.set(swatches, forKey: "imgSwatches")
    }

    // MARK: Texto y formas

    func textSpec(at p: CGPoint) -> TextSpec {
        TextSpec(text: "", font: textFont, size: textSize, color: ImgRGBA(fg), align: textAlign, tracking: textTracking, leading: textLeading,
                 x: Double(p.x), y: Double(p.y))
    }

    /// Las opciones de la barra se aplican al texto activo (como Photoshop).
    func applyTextOptions() {
        guard !editingText, let d = doc, let l = d.active, var t = l.kind.text else { return }
        let old = t
        t.font = textFont; t.size = textSize; t.align = textAlign; t.tracking = textTracking; t.leading = textLeading
        if t != old { d.updateKind(l.id, .text(t), label: "Opciones de texto") }
    }

    func applyTextColor() {
        guard !editingText, let d = doc, let l = d.active, var t = l.kind.text, tool == .text else { return }
        t.color = ImgRGBA(fg)
        d.updateKind(l.id, .text(t), label: "Color del texto")
    }

    func shapeSpec(kind: ShapeKind, rect: CGRect) -> ShapeSpec {
        ShapeSpec(kind: kind, x: Double(rect.minX), y: Double(rect.minY), w: Double(rect.width), h: Double(rect.height),
                  fill: shapeFillOn || kind == .line ? ImgRGBA(fg) : nil, stroke: shapeStrokeOn ? ImgRGBA(shapeStroke) : nil,
                  strokeWidth: shapeStrokeWidth, radius: shapeRadius, sides: shapeSides)
    }

    private var shapeEditTimer: Timer?
    /// Cambios en la barra de formas: se aplican a la forma activa con un único paso de deshacer.
    func applyShapeOptions(fillColor: Bool = false) {
        guard tool.isShape, let d = doc, let l = d.active, var sh = l.kind.shape else { return }
        let old = sh
        if sh.kind != .line { sh.fill = shapeFillOn ? (fillColor ? ImgRGBA(fg) : (sh.fill ?? ImgRGBA(fg))) : nil }
        else if fillColor { sh.fill = ImgRGBA(fg) }
        sh.stroke = shapeStrokeOn ? ImgRGBA(shapeStroke) : nil
        sh.strokeWidth = shapeStrokeWidth; sh.radius = shapeRadius; sh.sides = shapeSides
        guard sh != old else { return }
        d.beginLayerEdit()
        d.setKind(l.id, .shape(sh))
        shapeEditTimer?.invalidate()
        shapeEditTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak d] _ in
            MainActor.assumeIsolated { d?.endLayerEdit("Opciones de forma") }
        }
    }

    // MARK: Seleccionar sujeto / eliminar fondo

    func selectSubject(removeBackground: Bool) {
        guard let d = doc, busy == nil else { return }
        if removeBackground, d.active?.mask != nil { message = "La capa ya tiene máscara."; return }
        busy = removeBackground ? "Eliminando fondo…" : "Buscando el sujeto…"
        let mode = selMode
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)      // deja ver el aviso «Buscando…»
            let result = Result { try d.subjectMask() }
            do {
                self.busy = nil
                switch result {
                case .success(let m):
                    if removeBackground { d.removeBackground(with: m) } else { d.applySubjectSelection(m, mode: mode) }
                case .failure(let e):
                    self.message = "No se pudo: \(e.localizedDescription)"
                }
            }
        }
    }

    func adjustSize(_ f: Double) {
        func adj(_ b: inout BrushSettings) { b.size = max(1, min(2000, b.size * f)) }
        switch tool {
        case .eraser: adj(&eraser)
        case .clone: adj(&cloneBrush)
        case .heal: adj(&healBrush)
        case .pencil: adj(&pencil)
        case .historyBrush: adj(&histBrush)
        case .blur, .sharpen, .smudge, .dodge, .burn, .sponge: adj(&retouch)
        case .text: textSize = max(1, min(2000, textSize * f)); applyTextOptions()
        default: adj(&brush)
        }
    }

    var currentBrush: BrushSettings {
        switch tool {
        case .eraser: return eraser
        case .clone: return cloneBrush
        case .heal: return healBrush
        case .pencil: return pencil
        case .historyBrush: return histBrush
        case .blur, .sharpen, .smudge, .dodge, .burn, .sponge: return retouch
        default: return brush
        }
    }

    var currentBrushSize: Double { currentBrush.size }

    let fitRequest = PassthroughSubject<Void, Never>()
    let zoomRequest = PassthroughSubject<Double, Never>()
    let zoomStep = PassthroughSubject<Double, Never>()
}

// MARK: - Lienzo

final class ImageCanvasView: NSView, NSDraggingSource, NSTextViewDelegate {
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
    private var lassoPoints: [CGPoint] = []
    private var selMoveDelta: CGSize?
    private var gradLine: (CGPoint, CGPoint)?
    private var antsPhase: CGFloat = 0
    private var antsTimer: Timer?
    private var lastStrokePoint: CGPoint?
    private var currentDoc: UUID?
    private var startFlags: NSEvent.ModifierFlags = []
    // Transformación libre
    private enum THandle { case move, rotate, scale(hx: CGFloat, hy: CGFloat) }
    private var tHandle: THandle?
    private var tStart = CGAffineTransform.identity
    // Recortar
    private enum CHandle { case move, new, edge(hx: CGFloat, hy: CGFloat) }
    private var cHandle: CHandle?
    private var cropStart = CGRect.zero
    private enum Gesture { case none, pan, move, marquee, lasso, selMove, paint, transform, crop, gradient, shape }
    private var shapeDrag: ShapeSpec?
    // Texto en edición
    private var textView: CanvasTextView?
    private var textLayerID: UUID?
    private var textIsNew = false
    private var textPrevActive: UUID?
    private var textOriginal: TextSpec?
    private var textSpec: TextSpec?
    private var gesture: Gesture = .none

    init(studio: ImageStudio) {
        self.studio = studio
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        registerForDraggedTypes([.fileURL, .png, .tiff])
        studio.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.rebind() }.store(in: &bag)
        studio.canvasRefresh.sink { [weak self] in self?.needsDisplay = true }.store(in: &bag)
        studio.textCommand.sink { [weak self] apply in self?.endText(apply: apply) }.store(in: &bag)
        studio.fitRequest.sink { [weak self] in self?.fit() }.store(in: &bag)
        studio.zoomRequest.sink { [weak self] z in self?.setZoom(CGFloat(z), around: nil) }.store(in: &bag)
        studio.zoomStep.sink { [weak self] f in
            guard let self else { return }
            self.setZoom(self.zoom * CGFloat(f), around: nil)
        }.store(in: &bag)
        antsTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.studio.doc?.selection != nil || self.marquee != nil || !self.lassoPoints.isEmpty
                        || !self.studio.polyPoints.isEmpty else { return }
                self.antsPhase += 1
                self.needsDisplay = true
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no usado") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func rebind() {
        if textView != nil { syncTextStyle() }
        if currentDoc != studio.activeDocID {
            if textView != nil { endText(apply: true) }
            currentDoc = studio.activeDocID
            docBag.removeAll()
            studio.doc?.redraw.receive(on: RunLoop.main).sink { [weak self] in self?.needsDisplay = true }.store(in: &docBag)
            if let d = studio.doc, views[d.id] == nil { DispatchQueue.main.async { self.fit() } }
            if studio.tool == .crop, let d = studio.doc { studio.cropRect = CGRect(x: 0, y: 0, width: d.width, height: d.height) }
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Vista ↔ documento

    var zoom: CGFloat { studio.doc.flatMap { views[$0.id]?.zoom } ?? 1 }
    var origin: CGPoint { studio.doc.flatMap { views[$0.id]?.origin } ?? .zero }

    func toDoc(_ v: CGPoint) -> CGPoint { CGPoint(x: (v.x - origin.x) / zoom, y: (v.y - origin.y) / zoom) }
    func toView(_ d: CGPoint) -> CGPoint { CGPoint(x: origin.x + d.x * zoom, y: origin.y + d.y * zoom) }
    private var docToView: CGAffineTransform { CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: origin.x, ty: origin.y) }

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

    private func handleBox(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.16, alpha: 1).setFill()
        bounds.fill()
        guard let d = studio.doc, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = CGRect(x: origin.x, y: origin.y, width: CGFloat(d.width) * zoom, height: CGFloat(d.height) * zoom)
        checker().setFill()
        r.fill()
        let img: CGImage?
        if let c = cache, c.0 == d.id, c.1 == d.revision { img = c.2 } else {
            img = d.composite(display: true)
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
        let t = docToView
        func ants(_ path: CGPath, extra: CGAffineTransform = .identity) {
            var tt = extra.concatenating(t)
            let vp = path.copy(using: &tt) ?? path
            ctx.saveGState()
            ctx.addPath(vp)
            ctx.setLineWidth(1)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.strokePath()
            ctx.addPath(vp)
            ctx.setLineDash(phase: antsPhase, lengths: [4, 4])
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let s = d.selection, d.transformSession == nil {
            let off = selMoveDelta.map { CGAffineTransform(translationX: $0.width, y: $0.height) } ?? .identity
            ants(s.outline, extra: off)
        }
        if let m = marquee {
            ants(studio.tool == .ellipse ? CGPath(ellipseIn: m, transform: nil) : CGPath(rect: m, transform: nil))
        }
        if lassoPoints.count > 1 {
            let p = CGMutablePath(); p.addLines(between: lassoPoints); ants(p)
        }
        if !studio.polyPoints.isEmpty {
            let p = CGMutablePath()
            p.addLines(between: studio.polyPoints)
            if let mp = mouse { p.addLine(to: toDoc(mp)) }
            ants(p)
            NSColor.white.setFill()
            for q in studio.polyPoints.prefix(1) { NSBezierPath(ovalIn: handleBox(toView(q))).fill() }
        }
        // Degradado: línea guía
        if let (a, b) = gradLine {
            let pa = toView(a), pb = toView(b)
            let l = NSBezierPath(); l.move(to: pa); l.line(to: pb)
            NSColor.black.setStroke(); l.lineWidth = 3; l.stroke()
            NSColor.white.setStroke(); l.lineWidth = 1; l.stroke()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: handleBox(pa)).fill(); NSBezierPath(ovalIn: handleBox(pb)).fill()
        }
        // Transformación libre: caja con tiradores
        if let corners = d.transformCorners {
            let v = corners.map(toView)
            let box = NSBezierPath()
            box.move(to: v[0]); for q in v.dropFirst() { box.line(to: q) }; box.close()
            NSColor.black.withAlphaComponent(0.7).setStroke(); box.lineWidth = 2.5; box.stroke()
            NSColor.white.setStroke(); box.lineWidth = 1; box.stroke()
            for (_, q) in transformHandles(d) {
                let hb = NSBezierPath(rect: handleBox(q))
                NSColor.white.setFill(); hb.fill()
                NSColor.black.setStroke(); hb.lineWidth = 1; hb.stroke()
            }
        }
        // Recortar: zona exterior oscurecida, regla de tercios y tiradores
        if studio.tool == .crop, let cr = studio.cropRect {
            let vr = cr.applying(t)
            let outside = NSBezierPath(rect: r)
            outside.append(NSBezierPath(rect: vr))
            outside.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.55).setFill()
            outside.fill()
            NSColor.white.withAlphaComponent(0.5).setStroke()
            for i in 1...2 {
                let x = vr.minX + vr.width * CGFloat(i) / 3, y = vr.minY + vr.height * CGFloat(i) / 3
                let g = NSBezierPath(); g.move(to: CGPoint(x: x, y: vr.minY)); g.line(to: CGPoint(x: x, y: vr.maxY))
                g.move(to: CGPoint(x: vr.minX, y: y)); g.line(to: CGPoint(x: vr.maxX, y: y)); g.lineWidth = 0.5; g.stroke()
            }
            NSColor.white.setStroke()
            let bp = NSBezierPath(rect: vr); bp.lineWidth = 1.5; bp.stroke()
            for (_, q) in cropHandles(vr) {
                let hb = NSBezierPath(rect: handleBox(q))
                NSColor.white.setFill(); hb.fill()
                NSColor.black.setStroke(); hb.stroke()
            }
            let label = "\(Int(cr.width.rounded())) × \(Int(cr.height.rounded())) px" as NSString
            label.draw(at: CGPoint(x: vr.minX + 4, y: vr.maxY + 6),
                       withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 11, weight: .medium)])
        }
        // Tampón: origen (cruz) que acompaña al pincel
        if studio.tool == .clone, let mp = mouse {
            var src: CGPoint?
            if gesture == .paint, let off = d.cloneOffset { let p = toDoc(mp); src = CGPoint(x: p.x + off.x, y: p.y + off.y) }
            else if let cs = d.cloneSource { src = cs }
            if let s = src {
                let c = toView(s)
                let cross = NSBezierPath()
                cross.move(to: CGPoint(x: c.x - 7, y: c.y)); cross.line(to: CGPoint(x: c.x + 7, y: c.y))
                cross.move(to: CGPoint(x: c.x, y: c.y - 7)); cross.line(to: CGPoint(x: c.x, y: c.y + 7))
                NSColor.black.setStroke(); cross.lineWidth = 3; cross.stroke()
                NSColor.white.setStroke(); cross.lineWidth = 1; cross.stroke()
            }
        }
        // Forma en construcción
        if let sh = shapeDrag {
            var tt = t
            if let vp = LayerRender.shapePath(sh).copy(using: &tt) {
                ctx.saveGState()
                ctx.addPath(vp); ctx.setStrokeColor(NSColor.systemBlue.cgColor); ctx.setLineWidth(1.5); ctx.strokePath()
                ctx.restoreGState()
            }
        }
        if textView != nil { layoutTextView() }
        // Punta del pincel: diámetro real × zoom
        if let mp = mouse, studio.tool.usesBrushCircle, !studio.tempHand, d.transformSession == nil {
            let size = studio.currentBrushSize * Double(zoom)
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

    // MARK: Tiradores

    /// 8 tiradores de la caja transformada, en la vista.
    private func transformHandles(_ d: ImageDoc) -> [((CGFloat, CGFloat), CGPoint)] {
        guard let ts = d.transformSession else { return [] }
        let off = d.transformLayerOffset
        let b = ts.box
        var out: [((CGFloat, CGFloat), CGPoint)] = []
        for (hx, hy) in [(0, 0), (0.5, 0), (1, 0), (1, 0.5), (1, 1), (0.5, 1), (0, 1), (0, 0.5)] as [(CGFloat, CGFloat)] {
            let lp = CGPoint(x: b.minX + b.width * hx, y: b.minY + b.height * hy).applying(ts.t)
            out.append(((hx, hy), toView(CGPoint(x: lp.x + off.x, y: lp.y + off.y))))
        }
        return out
    }

    private func cropHandles(_ vr: CGRect) -> [((CGFloat, CGFloat), CGPoint)] {
        let hs: [(CGFloat, CGFloat)] = [(0, 0), (0.5, 0), (1, 0), (1, 0.5), (1, 1), (0.5, 1), (0, 1), (0, 0.5)]
        return hs.map { h in (h, CGPoint(x: vr.minX + vr.width * h.0, y: vr.minY + vr.height * h.1)) }
    }

    private func insideTransform(_ v: CGPoint, _ d: ImageDoc) -> Bool {
        guard let c = d.transformCorners else { return false }
        let p = CGMutablePath(); p.addLines(between: c.map(toView)); p.closeSubpath()
        return p.contains(v)
    }

    // MARK: Cursores

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: baseCursor())
    }

    private func baseCursor() -> NSCursor {
        if studio.tempHand || studio.tool == .hand { return gesture == .pan ? .closedHand : .openHand }
        switch studio.tool {
        case .move: return TimelineCursors.move
        case .marquee, .ellipse, .brush, .eraser, .lasso, .polyLasso, .clone, .heal, .gradient, .crop, .rowMarquee, .colMarquee,
             .pencil, .historyBrush, .blur, .sharpen, .smudge, .dodge, .burn, .sponge, .rectShape, .ellipseShape, .lineShape, .polygonShape:
            return .crosshair
        case .text: return .iBeam
        case .magicEraser: return TimelineCursors.wand
        case .wand: return TimelineCursors.wand
        case .bucket: return TimelineCursors.bucket
        case .eyedropper: return TimelineCursors.eyedropper
        case .zoom: return TimelineCursors.zoomIn
        case .hand: return .openHand
        }
    }

    /// Cursor según lo que hay bajo el ratón (tiradores, selección…).
    private func hoverCursor(_ v: CGPoint) {
        guard let d = studio.doc, gesture == .none, !studio.tempHand else { return }
        if d.transformSession != nil {
            if transformHandles(d).contains(where: { handleBox($0.1).insetBy(dx: -4, dy: -4).contains(v) }) { NSCursor.crosshair.set() }
            else if insideTransform(v, d) { TimelineCursors.move.set() }
            else { TimelineCursors.rotate.set() }
            return
        }
        if studio.tool == .crop, let cr = studio.cropRect {
            let vr = cr.applying(docToView)
            if cropHandles(vr).contains(where: { handleBox($0.1).insetBy(dx: -4, dy: -4).contains(v) }) { NSCursor.crosshair.set() }
            else if vr.contains(v) { TimelineCursors.move.set() } else { NSCursor.crosshair.set() }
            return
        }
        if studio.tool.isSelection, studio.tool != .polyLasso, d.selectionContains(toDoc(v)) { TimelineCursors.moveSel.set(); return }
        if studio.tool == .text, d.textLayer(at: toDoc(v)) != nil { NSCursor.iBeam.set(); return }
        baseCursor().set()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with e: NSEvent) {
        let v = convert(e.locationInWindow, from: nil)
        mouse = v
        hoverCursor(v)
        if studio.tool.usesBrushCircle || !studio.polyPoints.isEmpty || studio.tool == .clone { needsDisplay = true }
    }

    override func mouseExited(with e: NSEvent) {
        mouse = nil
        needsDisplay = true
    }

    // MARK: Ratón

    private func selMode(_ f: NSEvent.ModifierFlags) -> SelMode {
        if f.contains(.shift) && f.contains(.option) { return .intersect }
        if f.contains(.shift) { return .add }
        if f.contains(.option) { return .subtract }
        return studio.selMode
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(e.locationInWindow, from: nil)
        guard let d = studio.doc else { return }
        let p = toDoc(v)
        dragStart = p
        dragView = v
        startFlags = e.modifierFlags
        if studio.tempHand || studio.tool == .hand {
            gesture = .pan
            originAtDrag = origin
            window?.invalidateCursorRects(for: self)
            return
        }
        // Transformación libre en curso: los tiradores mandan
        if let ts = d.transformSession {
            if e.clickCount == 2 && insideTransform(v, d) { d.applyTransform(); return }
            tStart = ts.t
            if let h = transformHandles(d).first(where: { handleBox($0.1).insetBy(dx: -4, dy: -4).contains(v) }) {
                tHandle = .scale(hx: h.0.0, hy: h.0.1)
            } else if insideTransform(v, d) {
                tHandle = .move
            } else {
                tHandle = .rotate
            }
            gesture = .transform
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
        case .marquee, .ellipse, .lasso, .wand:
            let f = e.modifierFlags.intersection([.shift, .option])
            if f.isEmpty, d.selectionContains(p) {
                gesture = .selMove
                selMoveDelta = .zero
                return
            }
            if studio.tool == .wand {
                d.magicWand(at: p, tolerance: Int(studio.wandTolerance), contiguous: studio.wandContiguous,
                            allLayers: studio.wandAllLayers, mode: selMode(e.modifierFlags))
                return
            }
            if studio.tool == .lasso {
                gesture = .lasso
                lassoPoints = [p]
            } else {
                gesture = .marquee
                marquee = CGRect(origin: p, size: .zero)
            }
        case .polyLasso:
            if studio.polyPoints.isEmpty {
                studio.polyMode = selMode(e.modifierFlags)
                studio.polyPoints = [p]
            } else if e.clickCount >= 2 {
                studio.closePoly()
            } else if let first = studio.polyPoints.first, studio.polyPoints.count >= 3,
                      hypot(toView(first).x - v.x, toView(first).y - v.y) < 9 {
                studio.closePoly()
            } else {
                studio.polyPoints.append(e.modifierFlags.contains(.shift) ? snap45(from: studio.polyPoints.last!, to: p) : p)
            }
            needsDisplay = true
        case .crop:
            guard let cr = studio.cropRect else { return }
            let vr = cr.applying(docToView)
            if e.clickCount == 2 && vr.contains(v) { studio.commitActive(); return }
            cropStart = cr
            if let h = cropHandles(vr).first(where: { handleBox($0.1).insetBy(dx: -4, dy: -4).contains(v) }) {
                cHandle = .edge(hx: h.0.0, hy: h.0.1)
            } else if vr.contains(v) {
                cHandle = .move
            } else {
                cHandle = .new
            }
            gesture = .crop
        case .rowMarquee:
            d.selectRow(Int(p.y), mode: selMode(e.modifierFlags))
        case .colMarquee:
            d.selectColumn(Int(p.x), mode: selMode(e.modifierFlags))
        case .pencil, .historyBrush, .blur, .sharpen, .smudge, .dodge, .burn, .sponge:
            guard let k = studio.tool.retouchKind else { return }
            if d.beginToolStroke(at: p, kind: k, settings: studio.currentBrush, color: studio.fg.cgColor, sponge: studio.spongeMode) {
                gesture = .paint
            } else {
                paintRefused(d, history: k == .history)
            }
        case .magicEraser:
            if let l = d.active, !l.isRaster || l.locked { paintRefused(d); return }
            d.magicErase(at: p, tolerance: Int(studio.meTolerance), contiguous: studio.meContiguous, allLayers: false)
        case .text:
            beginText(at: p)
        case .rectShape, .ellipseShape, .lineShape, .polygonShape:
            gesture = .shape
            shapeDrag = studio.shapeSpec(kind: studio.tool.shapeKind ?? .rect, rect: CGRect(origin: p, size: .zero))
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
                paintRefused(d)
            }
        case .clone:
            if e.modifierFlags.contains(.option) {
                d.cloneSource = p
                d.cloneOffset = nil
                studio.message = "Origen del tampón fijado. Ahora pinta donde quieras copiar."
                needsDisplay = true
                return
            }
            if d.cloneSource == nil {
                studio.message = "Primero mantén ⌥ (Opción) y haz clic donde quieras tomar la muestra."
                NSSound.beep()
                return
            }
            if d.beginClone(at: p, settings: studio.cloneBrush, aligned: studio.cloneAligned, allLayers: studio.cloneAllLayers) {
                gesture = .paint
            } else { paintRefused(d) }
        case .heal:
            if d.beginHeal(at: p, settings: studio.healBrush) { gesture = .paint } else { paintRefused(d) }
        case .bucket:
            if let l = d.active, l.locked || (!l.isRaster && !d.editingMask) { paintRefused(d); return }
            d.paintBucket(at: p, color: studio.fg.cgColor, tolerance: Int(studio.fillTolerance), contiguous: studio.fillContiguous,
                          allLayers: studio.fillAllLayers, opacity: studio.fillOpacity)
        case .gradient:
            if let l = d.active, l.locked || (!l.isRaster && !d.editingMask) { paintRefused(d); return }
            gesture = .gradient
            gradLine = (p, p)
        case .hand:
            break
        }
    }

    /// Explica por qué no se puede pintar y ofrece rasterizar.
    private func paintRefused(_ d: ImageDoc, history: Bool = false) {
        NSSound.beep()
        guard let l = d.active else { return }
        if l.locked { studio.message = "La capa está bloqueada (candado): desbloquéala para pintar."; return }
        if !l.visible { studio.message = "La capa está oculta: enciende el ojo para pintar en ella."; return }
        if !l.isRaster {
            let a = NSAlert()
            a.messageText = "«\(l.name)» es una capa de \(l.kind.text != nil ? "texto" : "forma")"
            a.informativeText = "Para pintar o retocar encima hay que rasterizarla (convertirla en píxeles). Después ya no se podrá editar como \(l.kind.text != nil ? "texto" : "forma")."
            a.addButton(withTitle: "Rasterizar")
            a.addButton(withTitle: "Cancelar")
            if a.runModal() == .alertFirstButtonReturn { d.rasterize(l.id) }
            return
        }
        if history { studio.message = "Esta capa es nueva y no tiene estado de origen. Usa «Fijar origen» en el panel Historia."; return }
        studio.message = "No se puede pintar en esta capa."
    }

    private func snap45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let ang = atan2(b.y - a.y, b.x - a.x), len = hypot(b.x - a.x, b.y - a.y)
        let s = (ang / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: a.x + cos(s) * len, y: a.y + sin(s) * len)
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
            if studio.docs.count > 1, !bounds.insetBy(dx: -8, dy: -8).contains(v) {
                d.moveTo(.zero)
                d.endMove()
                gesture = .none
                startDragOut(d, event: e)
                return
            }
            d.moveTo(CGSize(width: p.x - s.x, height: p.y - s.y))
        case .shape:
            guard var sh = shapeDrag else { return }
            var w = p.x - s.x, h = p.y - s.y
            if e.modifierFlags.contains(.shift) {
                if sh.kind == .line { let q = snap45(from: s, to: p); w = q.x - s.x; h = q.y - s.y }
                else { let m = max(abs(w), abs(h)); w = w < 0 ? -m : m; h = h < 0 ? -m : m }
            }
            if sh.kind == .line {
                sh.x = Double(s.x); sh.y = Double(s.y); sh.w = Double(w); sh.h = Double(h)
            } else {
                var r = CGRect(x: s.x, y: s.y, width: w, height: h).standardized
                if e.modifierFlags.contains(.option) { r = CGRect(x: s.x - abs(w), y: s.y - abs(h), width: abs(w) * 2, height: abs(h) * 2) }
                sh.x = Double(r.minX); sh.y = Double(r.minY); sh.w = Double(r.width); sh.h = Double(r.height)
            }
            shapeDrag = sh
            needsDisplay = true
        case .marquee:
            var w = p.x - s.x, h = p.y - s.y
            if e.modifierFlags.contains(.shift) && !startFlags.contains(.shift) {
                let m = max(abs(w), abs(h)); w = w < 0 ? -m : m; h = h < 0 ? -m : m
            }
            var r = CGRect(x: s.x, y: s.y, width: w, height: h).standardized
            if e.modifierFlags.contains(.option) && !startFlags.contains(.option) {
                r = CGRect(x: s.x - abs(w), y: s.y - abs(h), width: abs(w) * 2, height: abs(h) * 2)
            }
            marquee = r
            needsDisplay = true
        case .lasso:
            if let last = lassoPoints.last, hypot(last.x - p.x, last.y - p.y) * zoom >= 2 { lassoPoints.append(p) }
            needsDisplay = true
        case .selMove:
            selMoveDelta = CGSize(width: (p.x - s.x).rounded(), height: (p.y - s.y).rounded())
            needsDisplay = true
        case .paint:
            d.strokeTo(p)
        case .gradient:
            var q = p
            if e.modifierFlags.contains(.shift) { q = snap45(from: s, to: p) }
            gradLine = (s, q)
            needsDisplay = true
        case .transform:
            dragTransform(d, p: p, start: s, flags: e.modifierFlags)
        case .crop:
            dragCrop(d, p: p, start: s, flags: e.modifierFlags)
        case .none:
            break
        }
    }

    private func dragTransform(_ d: ImageDoc, p: CGPoint, start s: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let ts = d.transformSession, let h = tHandle else { return }
        let off = d.transformLayerOffset
        let lp = CGPoint(x: p.x - off.x, y: p.y - off.y), ls = CGPoint(x: s.x - off.x, y: s.y - off.y)
        let b = ts.box
        switch h {
        case .move:
            d.updateTransform(tStart.concatenating(CGAffineTransform(translationX: lp.x - ls.x, y: lp.y - ls.y)))
        case .rotate:
            let c = CGPoint(x: b.midX, y: b.midY).applying(tStart)
            var delta = atan2(lp.y - c.y, lp.x - c.x) - atan2(ls.y - c.y, ls.x - c.x)
            if flags.contains(.shift) {
                let step = CGFloat.pi / 12
                let base = atan2(tStart.b, tStart.a)
                delta = ((base + delta) / step).rounded() * step - base
            }
            let r = CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(CGAffineTransform(rotationAngle: delta))
                .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
            d.updateTransform(tStart.concatenating(r))
        case .scale(let hx, let hy):
            let inv = tStart.inverted()
            let q = lp.applying(inv)
            let fromCenter = flags.contains(.option)
            let ax = fromCenter ? b.midX : b.minX + b.width * (1 - hx)
            let ay = fromCenter ? b.midY : b.minY + b.height * (1 - hy)
            let hxPos = b.minX + b.width * hx, hyPos = b.minY + b.height * hy
            var sx: CGFloat = 1, sy: CGFloat = 1
            if hx != 0.5, abs(hxPos - ax) > 0.01 { sx = (q.x - ax) / (hxPos - ax) }
            if hy != 0.5, abs(hyPos - ay) > 0.01 { sy = (q.y - ay) / (hyPos - ay) }
            let corner = hx != 0.5 && hy != 0.5
            // En las esquinas: proporcional por defecto; ⇧ lo libera
            if corner && !flags.contains(.shift) {
                let m = abs(sx) > abs(sy) ? sx : sy
                sx = m; sy = m
            }
            if abs(sx) < 0.01 { sx = sx < 0 ? -0.01 : 0.01 }
            if abs(sy) < 0.01 { sy = sy < 0 ? -0.01 : 0.01 }
            let sc = CGAffineTransform(translationX: -ax, y: -ay).concatenating(CGAffineTransform(scaleX: sx, y: sy))
                .concatenating(CGAffineTransform(translationX: ax, y: ay))
            d.updateTransform(sc.concatenating(tStart))
        }
        needsDisplay = true
    }

    private func dragCrop(_ d: ImageDoc, p: CGPoint, start s: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let h = cHandle else { return }
        let full = CGRect(x: 0, y: 0, width: d.width, height: d.height)
        let ratio = studio.cropAspect.ratio
        var r = cropStart
        switch h {
        case .move:
            r = cropStart.offsetBy(dx: p.x - s.x, dy: p.y - s.y)
            r.origin.x = min(max(0, r.minX), full.width - r.width)
            r.origin.y = min(max(0, r.minY), full.height - r.height)
        case .new:
            let w = p.x - s.x
            var hh = p.y - s.y
            if let ratio { hh = (abs(w) / ratio) * (hh < 0 ? -1 : 1) }
            r = CGRect(x: s.x, y: s.y, width: w, height: hh).standardized
        case .edge(let hx, let hy):
            var x0 = cropStart.minX, y0 = cropStart.minY, x1 = cropStart.maxX, y1 = cropStart.maxY
            if hx == 0 { x0 = p.x } else if hx == 1 { x1 = p.x }
            if hy == 0 { y0 = p.y } else if hy == 1 { y1 = p.y }
            if let ratio {
                var w = x1 - x0, hh = y1 - y0
                if hx == 0.5 { w = hh * ratio; let cx = cropStart.midX; x0 = cx - w / 2; x1 = cx + w / 2 }
                else if hy == 0.5 { hh = w / ratio; let cy = cropStart.midY; y0 = cy - hh / 2; y1 = cy + hh / 2 }
                else {
                    hh = abs(w) / ratio * (hh < 0 ? -1 : 1)
                    if hy == 0 { y0 = y1 - hh } else { y1 = y0 + hh }
                }
            }
            r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).standardized
        }
        r = r.intersection(full)
        if r.width >= 1 && r.height >= 1 { studio.cropRect = r }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        guard let d = studio.doc else { gesture = .none; return }
        switch gesture {
        case .move:
            d.endMove()
        case .marquee:
            if let m = marquee, m.width >= 1, m.height >= 1 {
                let rect = CGRect(x: m.minX.rounded(), y: m.minY.rounded(), width: m.width.rounded(), height: m.height.rounded())
                let path = studio.tool == .ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
                d.makeSelection(path: path, mode: selMode(startFlags), feather: studio.feather)
            } else if selMode(startFlags) == .replace {
                d.deselect()
            }
            marquee = nil
        case .lasso:
            if lassoPoints.count >= 3 {
                let p = CGMutablePath(); p.addLines(between: lassoPoints); p.closeSubpath()
                d.makeSelection(path: p, mode: selMode(startFlags), feather: studio.feather)
            } else if selMode(startFlags) == .replace {
                d.deselect()
            }
            lassoPoints = []
        case .selMove:
            if let dl = selMoveDelta, dl != .zero, let sel = d.selection {
                let before = d.selection
                d.selection = d.translateSelection(sel, by: dl)
                d.commitSelectionMove(from: before)
            }
            selMoveDelta = nil
        case .paint:
            d.endStroke()
            lastStrokePoint = toDoc(convert(e.locationInWindow, from: nil))
        case .gradient:
            if let (a, b) = gradLine {
                var c1 = studio.fg.cgColor
                var c2 = studio.gradToTransparent ? studio.fg.withAlphaComponent(0).cgColor : studio.bg.cgColor
                if studio.gradReverse { swap(&c1, &c2) }
                d.gradient(from: a, to: b, kind: studio.gradKind, c1: c1, c2: c2, opacity: studio.gradOpacity)
            }
            gradLine = nil
        case .transform:
            tHandle = nil
        case .crop:
            cHandle = nil
        case .shape:
            if let sh = shapeDrag, hypot(sh.w, sh.h) >= 2 {
                d.addVectorLayer(.shape(sh), name: sh.kind.name)
            }
            shapeDrag = nil
        default:
            break
        }
        gesture = .none
        dragStart = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Menú contextual (botón derecho)

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let d = studio.doc else { return nil }
        let m = NSMenu()
        func add(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command], enabled: Bool = true, _ f: @escaping () -> Void) {
            let it = ClosureMenuItem(title: title, keyEquivalent: key, action: f)
            it.keyEquivalentModifierMask = mods
            it.isEnabled = enabled
            m.addItem(it)
        }
        let s = studio
        if d.transformSession != nil {
            add("Aplicar transformación", "\r", []) { d.applyTransform() }
            add("Cancelar transformación", "\u{1b}", []) { d.cancelTransform() }
            return m
        }
        let hasSel = d.selection != nil
        add(hasSel ? "Capa vía copiar" : "Duplicar capa", "j") { d.layerVia(cut: false) }
        add("Capa vía cortar", "j", [.command, .shift], enabled: hasSel) { d.layerVia(cut: true) }
        add("Transformación libre", "t") { s.freeTransform() }
        if let l = d.active, !l.isRaster { add("Rasterizar capa", "", []) { d.rasterize(l.id) } }
        m.addItem(.separator())
        add("Copiar", "c") { s.copy(merged: false) }
        add("Copiar combinado", "c", [.command, .shift]) { s.copy(merged: true) }
        add("Cortar", "x") { s.copy(merged: false, cut: true) }
        add("Pegar", "v") { s.paste() }
        m.addItem(.separator())
        add("Seleccionar todo", "a") { d.selectAll() }
        add("Deseleccionar", "d", enabled: hasSel) { d.deselect() }
        add("Invertir selección", "i", [.command, .shift], enabled: hasSel) { d.invertSelection() }
        return m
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
        let pb = sender.draggingPasteboard
        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff), let img = NSBitmapImageRep(data: data)?.cgImage,
           pb.availableType(from: [.fileURL]) == nil {
            guard let d = studio.doc else { return false }
            let v = convert(sender.draggingLocation, from: nil)
            let p = toDoc(v)
            d.addLayer(name: pb.string(forType: .string) ?? "Capa arrastrada", image: img,
                       at: CGPoint(x: (p.x - CGFloat(img.width) / 2).rounded(), y: (p.y - CGFloat(img.height) / 2).rounded()))
            studio.tool = .move
            return true
        }
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        let docs = urls.filter { ["creankimg", "psd"].contains($0.pathExtension.lowercased()) }
        let imgs = urls.filter { !["creankimg", "psd"].contains($0.pathExtension.lowercased()) }
        if !docs.isEmpty { studio.open(docs) }
        if !imgs.isEmpty { studio.place(imgs) }
        return true
    }
}

extension ImageCanvasView {
    // MARK: Arrastrar a otro proyecto

    func startDragOut(_ d: ImageDoc, event: NSEvent) {
        guard let (img, _) = d.selectedImage(merged: false), let png = Img.pngData(img) else { return }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setString(d.active?.name ?? "Capa", forType: .string)
        let di = NSDraggingItem(pasteboardWriter: item)
        let ns = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        let maxSide: CGFloat = 160
        let k = min(1, maxSide / max(ns.size.width, ns.size.height))
        let v = convert(event.locationInWindow, from: nil)
        di.setDraggingFrame(NSRect(x: v.x - ns.size.width * k / 2, y: v.y - ns.size.height * k / 2, width: ns.size.width * k, height: ns.size.height * k),
                            contents: ns)
        studio.message = "Llévalo a otra pestaña y espera un momento: se abrirá para soltarlo."
        beginDraggingSession(with: [di], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    // MARK: Texto sobre el lienzo

    func beginText(at p: CGPoint) {
        guard let d = studio.doc else { return }
        if textView != nil { endText(apply: true) }
        let spec: TextSpec
        let id: UUID
        if let l = d.textLayer(at: p), let t = l.kind.text {
            if l.locked { studio.message = "La capa está bloqueada."; NSSound.beep(); return }
            textIsNew = false
            d.activeID = l.id
            d.beginLayerEdit()
            spec = t
            id = l.id
            textOriginal = t
        } else {
            textIsNew = true
            textPrevActive = d.activeID
            d.beginLayerEdit()
            let sp = studio.textSpec(at: p)
            let l = ImgLayer(name: "Texto", width: d.width, height: d.height)
            l.kind = .text(sp)
            d.insertLayerSilently(l)
            spec = sp
            id = l.id
            textOriginal = nil
        }
        textLayerID = id
        textSpec = spec
        d.hiddenWhileEditing = id
        d.revision += 1
        studio.editingText = true
        // La barra muestra las opciones del texto que se edita
        studio.textFont = spec.font
        studio.textFamily = NSFont(name: spec.font, size: 12)?.familyName ?? studio.textFamily
        studio.textSize = spec.size; studio.textAlign = spec.align; studio.textTracking = spec.tracking; studio.textLeading = spec.leading
        studio.fg = spec.color.ns
        let tv = CanvasTextView(frame: .zero)
        tv.isRichText = false
        tv.drawsBackground = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainerInset = .zero
        tv.allowsUndo = true
        tv.delegate = self
        tv.onCommit = { [weak self] apply in self?.endText(apply: apply) }
        tv.string = spec.text
        addSubview(tv)
        textView = tv
        styleTextView()
        layoutTextView()
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
    }

    private func styleTextView() {
        guard let tv = textView, let t = textSpec else { return }
        let a = LayerRender.attributed(TextSpec(text: "x", font: t.font, size: t.size * Double(zoom), color: t.color, align: t.align,
                                                tracking: t.tracking, leading: t.leading, x: 0, y: 0))
        var attrs = a.attributes(at: 0, effectiveRange: nil)
        attrs[.foregroundColor] = t.color.ns
        tv.typingAttributes = attrs
        tv.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: tv.string.utf16.count))
        tv.insertionPointColor = t.color.ns
        tv.alignment = [NSTextAlignment.left, .center, .right][max(0, min(2, t.align))]
    }

    func layoutTextView() {
        guard let tv = textView, let t = textSpec, let d = studio.doc, let id = textLayerID,
              let l = d.layers.first(where: { $0.id == id }) else { return }
        var probe = t
        probe.text = tv.string
        let b = LayerRender.textBounds(probe).offsetBy(dx: l.offset.x, dy: l.offset.y)
        let o = toView(CGPoint(x: b.minX, y: b.minY))
        let f = NSRect(x: o.x, y: o.y, width: max(b.width * zoom, 30), height: max(b.height * zoom, CGFloat(t.size) * zoom))
        if tv.frame != f { tv.frame = f }
    }

    private func syncTextStyle() {
        guard textView != nil, var t = textSpec else { return }
        let old = t
        t.font = studio.textFont; t.size = studio.textSize; t.align = studio.textAlign; t.tracking = studio.textTracking
        t.leading = studio.textLeading; t.color = ImgRGBA(studio.fg)
        guard t != old else { return }
        textSpec = t
        styleTextView()
        layoutTextView()
    }

    func textDidChange(_ notification: Notification) {
        layoutTextView()
    }

    func endText(apply: Bool) {
        guard let tv = textView, let d = studio.doc, let id = textLayerID, var t = textSpec else { return }
        let text = tv.string
        textView = nil
        tv.removeFromSuperview()
        d.hiddenWhileEditing = nil
        studio.editingText = false
        textLayerID = nil
        if apply && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            t.text = text
            d.setKind(id, .text(t))
            if textIsNew, let l = d.layers.first(where: { $0.id == id }) {
                l.name = String(text.replacingOccurrences(of: "\n", with: " ").prefix(30))
            }
            d.endLayerEdit(textIsNew ? "Texto" : "Editar texto")
        } else if textIsNew {
            d.removeLayerSilently(id, activate: textPrevActive)
            d.cancelLayerEdit()
        } else {
            if let o = textOriginal { d.setKind(id, .text(o)) }
            d.cancelLayerEdit()
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}

/// Cuadro de texto sobre el lienzo: Esc o ⌘Intro aplican.
final class CanvasTextView: NSTextView {
    var onCommit: ((Bool) -> Void)?
    override func cancelOperation(_ sender: Any?) { onCommit?(true) }
    override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.command), e.keyCode == 36 || e.keyCode == 76 { onCommit?(true); return }
        if e.keyCode == 76 { onCommit?(true); return }
        super.keyDown(with: e)
    }
}

/// Elemento de menú que ejecuta un bloque.
final class ClosureMenuItem: NSMenuItem {
    private let block: () -> Void
    init(title: String, keyEquivalent: String, action: @escaping () -> Void) {
        block = action
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError("no usado") }
    @objc private func run() { block() }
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
    static let wand = symbol("wand.and.stars", size: 18, hot: NSPoint(x: 4, y: 20))
    static let bucket = symbol("drop.fill", size: 18, hot: NSPoint(x: 12, y: 21))
    static let rotate = symbol("arrow.triangle.2.circlepath", size: 18, hot: NSPoint(x: 12, y: 12))
    static let moveSel = symbol("arrow.up.and.down.and.arrow.left.and.right", size: 14, hot: NSPoint(x: 10, y: 10))
}

struct ImageCanvasRep: NSViewRepresentable {
    let studio: ImageStudio
    func makeNSView(context: Context) -> ImageCanvasView { ImageCanvasView(studio: studio) }
    func updateNSView(_ nsView: ImageCanvasView, context: Context) {}
}

// MARK: - Espacio de trabajo

struct PhotoWorkspace: View {
    @ObservedObject var s: ImageStudio
    @State private var hoveredTool: ImgTool?

    var body: some View {
        VStack(spacing: 0) {
            OptionsBar(s: s)
            Divider()
            HStack(spacing: 0) {
                ToolsBar(s: s, hovered: $hoveredTool)
                Divider()
                VStack(spacing: 0) {
                    DocTabs(s: s)
                    ZStack(alignment: .topLeading) {
                        ImageCanvasRep(studio: s)
                            .frame(minWidth: 200, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
                            .clipped()
                        if s.docs.isEmpty { StartScreen(s: s) }
                        if let t = hoveredTool { ToolTipCard(tool: t).padding(8).transition(.opacity) }
                    }
                    .clipped()
                    StatusBar(s: s)
                }
                .layoutPriority(-1)
                if s.screenMode == 0 {
                    Divider()
                    RightPanels(s: s).frame(width: 300)
                }
            }
        }
        .background(Color(red: 0.106, green: 0.114, blue: 0.129))
        .sheet(isPresented: $s.showNewDoc) { NewDocSheet(s: s) }
        .sheet(isPresented: $s.showExport) { if let d = s.doc { ImgExportSheet(s: s, d: d) } }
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
        HStack(spacing: 8) {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 12) {
            Image(systemName: s.doc?.transformSession != nil ? "skew" : s.tool.icon).frame(width: 20)
            if s.doc?.transformSession != nil {
                Text("Transformación libre").font(.caption.bold())
                Text("Tiradores: escalar (esquinas proporcional · ⇧ libre · ⌥ desde el centro) · fuera: girar (⇧ de 15 en 15°) · dentro: mover")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button { s.cancelActive() } label: { Label("Cancelar", systemImage: "xmark") }
                Button { s.commitActive() } label: { Label("Aplicar", systemImage: "checkmark") }.buttonStyle(.borderedProminent)
            } else {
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
            case .clone:
                slider("Tamaño", $s.cloneBrush.size, 1...800, "%.0f px")
                slider("Dureza", $s.cloneBrush.hardness, 0...1, "%.2f", width: 70)
                slider("Opacidad", $s.cloneBrush.opacity, 0.01...1, "%.2f", width: 70)
                Toggle("Alineado", isOn: $s.cloneAligned)
                Toggle("Todas las capas", isOn: $s.cloneAllLayers)
                Text("⌥ clic: origen").font(.caption).foregroundStyle(.secondary)
            case .heal:
                slider("Tamaño", $s.healBrush.size, 1...500, "%.0f px")
                Text("Pinta sobre granos, manchas o cables: se rellenan con la textura de alrededor").font(.caption).foregroundStyle(.secondary)
            case .pencil:
                slider("Tamaño", $s.pencil.size, 1...200, "%.0f px")
                slider("Opacidad", $s.pencil.opacity, 0.01...1, "%.2f", width: 70)
                Text("Borde duro, sin suavizado (ideal para píxel a píxel)").font(.caption).foregroundStyle(.secondary)
            case .historyBrush:
                slider("Tamaño", $s.histBrush.size, 1...800, "%.0f px")
                slider("Dureza", $s.histBrush.hardness, 0...1, "%.2f", width: 70)
                slider("Opacidad", $s.histBrush.opacity, 0.01...1, "%.2f", width: 70)
                Button("Fijar origen aquí") { s.doc?.setHistorySource(); s.message = "Origen del pincel de historia: el estado actual." }
            case .blur, .sharpen, .smudge, .dodge, .burn, .sponge:
                slider("Tamaño", $s.retouch.size, 1...800, "%.0f px")
                slider("Dureza", $s.retouch.hardness, 0...1, "%.2f", width: 70)
                slider(s.tool == .dodge || s.tool == .burn ? "Exposición" : "Intensidad", $s.retouch.flow, 0.01...1, "%.2f", width: 70)
                if s.tool == .sponge {
                    Picker("", selection: $s.spongeMode) { ForEach(SpongeMode.allCases) { Text($0.name).tag($0) } }
                        .labelsHidden().frame(width: 170)
                }
                Text("Repasa la zona para más efecto").font(.caption).foregroundStyle(.secondary)
            case .magicEraser:
                slider("Tolerancia", $s.meTolerance, 0...255, "%.0f")
                Toggle("Contiguo", isOn: $s.meContiguous)
            case .text:
                TextOptions(s: s)
            case .rectShape, .ellipseShape, .lineShape, .polygonShape:
                ShapeOptions(s: s)
            case .rowMarquee, .colMarquee:
                Picker("", selection: $s.selMode) { ForEach(SelMode.allCases) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Text("Clic para seleccionar \(s.tool == .rowMarquee ? "la fila" : "la columna") de 1 px").font(.caption).foregroundStyle(.secondary)
            case .marquee, .ellipse, .lasso, .polyLasso:
                Picker("", selection: $s.selMode) { ForEach(SelMode.allCases) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                slider("Calar", $s.feather, 0...100, "%.0f px")
                Text(s.tool == .polyLasso ? "Clic: punto · doble clic o clic en el inicio: cerrar · ⌫ quita el último · Esc cancela"
                     : (s.tool == .lasso ? "Arrastra para dibujar · ⇧ añade · ⌥ resta · arrastra dentro para mover la selección"
                        : "⇧ añade · ⌥ resta · ⇧⌥ interseca · arrastra dentro para mover · ⌘J capa · ⌘T transformar"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            case .wand:
                Picker("", selection: $s.selMode) { ForEach(SelMode.allCases) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                slider("Tolerancia", $s.wandTolerance, 0...255, "%.0f")
                Toggle("Contiguo", isOn: $s.wandContiguous)
                Toggle("Todas las capas", isOn: $s.wandAllLayers)
                Button { s.selectSubject(removeBackground: false) } label: { Label("Seleccionar sujeto", systemImage: "person.crop.rectangle") }
                    .disabled(s.busy != nil)
                Button { s.selectSubject(removeBackground: true) } label: { Label("Eliminar fondo", systemImage: "person.and.background.dotted") }
                    .disabled(s.busy != nil)
                if let b = s.busy { ProgressView().controlSize(.small); Text(b).font(.caption) }
            case .bucket:
                slider("Tolerancia", $s.fillTolerance, 0...255, "%.0f")
                slider("Opacidad", $s.fillOpacity, 0.01...1, "%.2f", width: 70)
                Toggle("Contiguo", isOn: $s.fillContiguous)
                Toggle("Todas las capas", isOn: $s.fillAllLayers)
            case .gradient:
                Picker("", selection: $s.gradKind) { ForEach(GradientKind.allCases) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 130)
                Toggle("Frontal → transparente", isOn: $s.gradToTransparent)
                Toggle("Invertir", isOn: $s.gradReverse)
                slider("Opacidad", $s.gradOpacity, 0.01...1, "%.2f", width: 70)
                Text("Arrastra · ⇧ ángulos de 45°").font(.caption).foregroundStyle(.secondary)
            case .crop:
                Picker("Proporción", selection: $s.cropAspect) { ForEach(CropAspect.allCases) { Text($0.name).tag($0) } }
                    .frame(width: 170)
                Text("Arrastra los tiradores o dibuja un marco nuevo").font(.caption).foregroundStyle(.secondary)
                Button { s.cancelActive() } label: { Label("Restablecer", systemImage: "arrow.uturn.backward") }
                Button { s.commitActive() } label: { Label("Recortar", systemImage: "checkmark") }.buttonStyle(.borderedProminent)
            case .move:
                Text("Arrastra para mover la capa activa · flechas 1 px · ⇧ flechas 10 px · ⌘T transformar").font(.caption).foregroundStyle(.secondary)
            case .eyedropper:
                Text("Clic: color frontal · ⌥ clic: color de fondo (lee la imagen combinada)").font(.caption).foregroundStyle(.secondary)
            case .zoom:
                Button("Ajustar (⌘0)") { s.fitRequest.send() }
                Button("100 % (⌘1)") { s.zoomRequest.send(1) }
                Text("Clic acerca · ⌥ clic aleja").font(.caption).foregroundStyle(.secondary)
            case .hand:
                Text("Arrastra para desplazar la vista (o mantén espacio con cualquier herramienta)").font(.caption).foregroundStyle(.secondary)
            }
            }
        }
        .padding(.vertical, 2)
        }
            Spacer(minLength: 0)
            if let m = s.message { Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 320, alignment: .trailing) }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(Color(red: 0.157, green: 0.165, blue: 0.18))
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
            Text("⌘C/⌘V copiar y pegar · ⌘J capa · ⌘T transformar · ⌘0 ajustar · [ ] tamaño · espacio mano").font(.caption2).foregroundStyle(.secondary)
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
            ColorPanelView(s: s)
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
            if l.kind.text != nil { Image(systemName: "textformat").font(.caption).help("Capa de texto (editable)") }
            if l.kind.shape != nil { Image(systemName: "square.on.circle").font(.caption).help("Capa de forma (editable)") }
            if l.locked { Image(systemName: "lock.fill").font(.caption) }
        }
        .padding(4)
        .contextMenu {
            if !l.isRaster { Button("Rasterizar capa") { d.rasterize(l.id) } }
            Button("Duplicar capa") { d.activeID = l.id; d.duplicateLayer() }
            Button(l.locked ? "Desbloquear" : "Bloquear") { d.setLayer(l.id, l.locked ? "Desbloquear" : "Bloquear") { $0.locked.toggle() } }
        }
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
                Button { d.setHistorySource() } label: { Image(systemName: "clock.arrow.circlepath") }
                    .help("Fijar origen del pincel de historia en el estado actual")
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


// MARK: - Barras de opciones de texto y formas

struct TextOptions: View {
    @ObservedObject var s: ImageStudio
    private var families: [String] { NSFontManager.shared.availableFontFamilies }
    private var members: [(String, String)] {
        (NSFontManager.shared.availableMembers(ofFontFamily: s.textFamily) ?? []).compactMap { m in
            guard let ps = m.first as? String, let style = m[1] as? String else { return nil }
            return (ps, style)
        }
    }

    var body: some View {
        Picker("", selection: Binding(get: { s.textFamily }, set: { f in
            s.textFamily = f
            let ms = (NSFontManager.shared.availableMembers(ofFontFamily: f) ?? []).compactMap { $0.first as? String }
            if let first = ms.first(where: { $0.lowercased().contains("regular") }) ?? ms.first { s.textFont = first; s.applyTextOptions() }
        })) { ForEach(families, id: \.self) { Text($0).tag($0) } }
            .labelsHidden().frame(width: 170)
        Picker("", selection: Binding(get: { s.textFont }, set: { s.textFont = $0; s.applyTextOptions() })) {
            ForEach(members, id: \.0) { Text($0.1).tag($0.0) }
        }
        .labelsHidden().frame(width: 110)
        HStack(spacing: 2) {
            TextField("", value: Binding(get: { s.textSize }, set: { s.textSize = max(1, min(3000, $0)); s.applyTextOptions() }), format: .number.precision(.fractionLength(0)))
                .frame(width: 50)
            Text("px").font(.caption)
        }
        Picker("", selection: Binding(get: { s.textAlign }, set: { s.textAlign = $0; s.applyTextOptions() })) {
            Image(systemName: "text.alignleft").tag(0)
            Image(systemName: "text.aligncenter").tag(1)
            Image(systemName: "text.alignright").tag(2)
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 96)
        HStack(spacing: 2) {
            Image(systemName: "character").font(.caption)
            TextField("", value: Binding(get: { s.textTracking }, set: { s.textTracking = $0; s.applyTextOptions() }), format: .number.precision(.fractionLength(0)))
                .frame(width: 44)
                .help("Espaciado entre letras (milésimas, como Photoshop)")
        }
        ColorPicker("", selection: Binding(get: { Color(nsColor: s.fg) }, set: { s.fg = NSColor($0); s.applyTextColor() }))
            .labelsHidden().help("Color del texto")
        if s.editingText {
            Button { s.textCommand.send(false) } label: { Image(systemName: "xmark") }.help("Cancelar")
            Button { s.textCommand.send(true) } label: { Image(systemName: "checkmark") }.buttonStyle(.borderedProminent).help("Aplicar (Esc o ⌘Intro)")
        } else if let l = s.doc?.active, l.kind.text != nil {
            Button("Rasterizar") { s.doc?.rasterize(l.id) }
        }
    }
}

struct ShapeOptions: View {
    @ObservedObject var s: ImageStudio
    var body: some View {
        if s.tool != .lineShape {
            Toggle("Relleno", isOn: Binding(get: { s.shapeFillOn }, set: { s.shapeFillOn = $0; s.applyShapeOptions() }))
        }
        ColorPicker("", selection: Binding(get: { Color(nsColor: s.fg) }, set: { s.fg = NSColor($0); s.applyShapeOptions(fillColor: true) }))
            .labelsHidden().help(s.tool == .lineShape ? "Color de la línea" : "Color de relleno")
        Toggle(s.tool == .lineShape ? "Contorno extra" : "Trazo", isOn: Binding(get: { s.shapeStrokeOn }, set: { s.shapeStrokeOn = $0; s.applyShapeOptions() }))
        ColorPicker("", selection: Binding(get: { Color(nsColor: s.shapeStroke) }, set: { s.shapeStroke = NSColor($0); s.applyShapeOptions() }))
            .labelsHidden().help("Color del trazo")
        HStack(spacing: 4) {
            Text(s.tool == .lineShape ? "Grosor" : "Trazo").font(.caption)
            Slider(value: Binding(get: { s.shapeStrokeWidth }, set: { s.shapeStrokeWidth = $0; s.applyShapeOptions() }), in: 0...100).frame(width: 80)
            Text("\(Int(s.shapeStrokeWidth)) px").font(.caption.monospacedDigit()).frame(width: 40, alignment: .leading)
        }
        if s.tool == .rectShape {
            HStack(spacing: 4) {
                Text("Esquinas").font(.caption)
                Slider(value: Binding(get: { s.shapeRadius }, set: { s.shapeRadius = $0; s.applyShapeOptions() }), in: 0...400).frame(width: 80)
                Text("\(Int(s.shapeRadius)) px").font(.caption.monospacedDigit()).frame(width: 44, alignment: .leading)
            }
        }
        if s.tool == .polygonShape {
            Stepper("Lados: \(s.shapeSides)", value: Binding(get: { s.shapeSides }, set: { s.shapeSides = $0; s.applyShapeOptions() }), in: 3...12)
                .font(.caption)
        }
        if let l = s.doc?.active, l.kind.shape != nil {
            Button("Rasterizar") { s.doc?.rasterize(l.id) }
        }
        Text("Arrastra · ⇧ proporcional · ⌥ desde el centro").font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
}
