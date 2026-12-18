import SwiftUI
import AppKit

@main
struct ANKStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("CreAnk-Te") {
            RootView(p: Project.shared)
                .frame(minWidth: 1100, minHeight: 720)
                .preferredColorScheme(.dark)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuevo…") {
                    if Project.shared.workspace == .foto { ImageStudio.shared.showNewDoc = true } else { Project.shared.confirmNewProject() }
                }
                    .keyboardShortcut("n")
                Button("Abrir…") {
                    if Project.shared.workspace == .foto { ImageStudio.shared.openDialog() } else { Project.shared.openDialog() }
                }
                    .keyboardShortcut("o")
                Button("Recuperar proyecto (autoguardado)…") { Project.shared.recoverAutosave() }
                Divider()
                Button("Importar medios…") { Project.shared.importDialog() }
                    .keyboardShortcut("i")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Guardar") {
                    if Project.shared.workspace == .foto { ImageStudio.shared.save(as: false) } else { Project.shared.save(as: false) }
                }
                    .keyboardShortcut("s")
                Button("Guardar como…") {
                    if Project.shared.workspace == .foto { ImageStudio.shared.save(as: true) } else { Project.shared.save(as: true) }
                }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Exportar vídeo…") { Project.shared.showExport = true }
                    .keyboardShortcut("m")
                Button("Exportar imagen como…") { ImageStudio.shared.showExport = ImageStudio.shared.doc != nil }
                    .keyboardShortcut("w", modifiers: [.command, .option, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Deshacer") {
                    if Project.shared.workspace == .foto && !(NSApp.keyWindow?.firstResponder is NSText) { ImageStudio.shared.undo() } else { Project.shared.undoAction() }
                }
                    .keyboardShortcut("z")
                Button("Rehacer") {
                    if Project.shared.workspace == .foto && !(NSApp.keyWindow?.firstResponder is NSText) { ImageStudio.shared.redo() } else { Project.shared.redoAction() }
                }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Secuencia") {
                Button("Cortar en el cabezal") { Project.shared.cutAtPlayhead() }
                    .keyboardShortcut("k")
                Button("Eliminar selección  (⌫)") { Project.shared.deleteSelected(ripple: false) }
                Button("Eliminar y cerrar hueco  (⇧⌫)") { Project.shared.deleteSelected(ripple: true) }
                Button("Separar / vincular audio  (⌘L)") { Project.shared.toggleLink() }
                Divider()
                Button("Anidar selección") { Project.shared.nestSelection() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("Desanidar") { Project.shared.unnestSelection() }
                Button("Volver a la secuencia principal") { Project.shared.exitAllNests() }
                Divider()
                Button("Seleccionar todo  (⌘A)") { Project.shared.selectAll() }
                Button("Deseleccionar  (⇧⌘A)") { Project.shared.selection = [] }
                Divider()
                Button("Acercar  (+)") { Project.shared.zoomAroundPlayhead(1.5) }
                Button("Alejar  (-)") { Project.shared.zoomAroundPlayhead(1 / 1.5) }
                Button("Ver toda la secuencia") { Project.shared.fit() }
            }
        }
        Settings {
            SettingsView().preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var splash: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Project.shared.installKeys()
        ImageStudio.shared.installKeys()
        Prompter.shared.installKeys()
        AppPrefs.shared.applyOutput()
        showSplash()
    }

    /// Pantalla de carga al abrir.
    private func showSplash() {
        guard let url = Bundle.main.url(forResource: "splash", withExtension: "jpg"),
              let img = NSImage(contentsOf: url) else { return }
        let size = NSSize(width: 836, height: 470)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .floating
        let iv = NSImageView(frame: NSRect(origin: .zero, size: size))
        iv.image = img
        iv.imageScaling = .scaleAxesIndependently
        iv.wantsLayer = true
        iv.layer?.cornerRadius = 14
        iv.layer?.masksToBounds = true
        w.contentView = iv
        w.center()
        w.orderFrontRegardless()
        splash = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            MainActor.assumeIsolated {
                guard let s = self?.splash else { return }
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.4
                    s.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        s.orderOut(nil)
                        self?.splash = nil
                    }
                })
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Project.shared.autosaveNow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Antes de salir: avisa si hay proyectos sin guardar o una grabación en curso.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { UnsavedGuard.canQuit() ? .terminateNow : .terminateCancel }
    }
}

enum Workspace: String, CaseIterable, Identifiable {
    case foto = "Fotos y diseño"
    case video = "Vídeo"
    case prompter = "Teleprompter"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .foto: return "paintbrush.pointed"
        case .video: return "film"
        case .prompter: return "text.viewfinder"
        }
    }
}

struct RootView: View {
    @ObservedObject var p: Project

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                HStack(spacing: 7) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 22, height: 22)
                    Text("CreAnk-Te")
                        .font(.system(size: 15, weight: .bold))
                }
                .padding(.trailing, 6)
                ForEach(Workspace.allCases) { w in
                    Button {
                        p.workspace = w
                    } label: {
                        Label(w.rawValue, systemImage: w.icon)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(p.workspace == w ? Color.white.opacity(0.14) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if let u = p.fileURL {
                    Text(u.deletingPathExtension().lastPathComponent).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(white: 0.08))
            Divider()
            switch p.workspace {
            case .video:
                VideoWorkspace(p: p)
            case .foto:
                PhotoWorkspace(s: ImageStudio.shared)
            case .prompter:
                PrompterWorkspace(p: Prompter.shared)
            }
        }
    }
}


@MainActor
enum UnsavedGuard {
    static func pending() -> [String] {
        var out: [String] = []
        let p = Project.shared
        if p.unsaved && (!p.clips.isEmpty || !p.media.isEmpty) {
            out.append("Vídeo: «\(p.fileURL?.deletingPathExtension().lastPathComponent ?? "Proyecto sin título")»")
        }
        for d in ImageStudio.shared.docs where d.dirty { out.append("Fotos y diseño: «\(d.name)»") }
        return out
    }

    static func canQuit() -> Bool {
        if Prompter.shared.recording {
            let a = NSAlert()
            a.messageText = "Hay una grabación en curso"
            a.informativeText = "Para la grabación en el Teleprompter antes de salir para que la toma se guarde bien."
            a.addButton(withTitle: "Parar y no salir")
            a.addButton(withTitle: "Cancelar")
            if a.runModal() == .alertFirstButtonReturn { Prompter.shared.stop() }
            return false
        }
        let list = pending()
        guard !list.isEmpty else { return true }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = list.count == 1 ? "Tienes un proyecto sin guardar" : "Tienes \(list.count) proyectos sin guardar"
        a.informativeText = list.joined(separator: "\n") + "\n\nSi sales sin guardar, perderás los cambios."
        a.addButton(withTitle: "Guardar todo")
        a.addButton(withTitle: "Salir sin guardar")
        a.addButton(withTitle: "Cancelar")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            let p = Project.shared
            if p.unsaved && (!p.clips.isEmpty || !p.media.isEmpty) {
                p.workspace = .video
                p.save(as: false)
                if p.unsaved { return false }
            }
            let st = ImageStudio.shared
            for d in st.docs where d.dirty {
                st.activeDocID = d.id
                st.save(as: false)
                if d.dirty { return false }
            }
            return true
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }
}
