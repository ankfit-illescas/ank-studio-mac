import SwiftUI
import AppKit

@main
struct ANKStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("ANK Studio") {
            RootView()
                .frame(minWidth: 1100, minHeight: 700)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum Workspace: String, CaseIterable, Identifiable {
    case foto = "Fotos y diseño"
    case video = "Vídeo"
    case historias = "Historias"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .foto: return "paintbrush.pointed"
        case .video: return "film"
        case .historias: return "rectangle.portrait.on.rectangle.portrait"
        }
    }
}

struct RootView: View {
    @State private var ws: Workspace = .video

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Text("ANK STUDIO")
                    .font(.system(size: 15, weight: .black))
                    .tracking(2)
                ForEach(Workspace.allCases) { w in
                    Button {
                        ws = w
                    } label: {
                        Label(w.rawValue, systemImage: w.icon)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(ws == w ? Color.white.opacity(0.14) : .clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("Versión nativa · en construcción")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.leading, 80).padding(.trailing, 16).padding(.vertical, 10)
            .background(Color(white: 0.09))

            Divider()

            ZStack {
                Color(white: 0.13)
                VStack(spacing: 12) {
                    Image(systemName: ws.icon).font(.system(size: 54, weight: .light))
                    Text(ws.rawValue).font(.title2.bold())
                    Text("Base nativa funcionando en \(machineDescription())")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func machineDescription() -> String {
        #if arch(arm64)
        let arch = "chip Apple"
        #else
        let arch = "Intel"
        #endif
        let ram = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
        return "\(arch) · \(ram) GB RAM · \(ProcessInfo.processInfo.activeProcessorCount) núcleos"
    }
}
