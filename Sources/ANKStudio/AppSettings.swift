import Foundation
import AppKit
import SwiftUI
import AVFoundation
import CoreAudio
import Speech

// MARK: - Ajustes generales: cámaras, micrófono, salida de sonido y permisos

@MainActor
final class AppPrefs: ObservableObject {
    static let shared = AppPrefs()
    private let ud = UserDefaults.standard

    /// Cámaras que el usuario ha desactivado (no se usan ni se eligen solas).
    @Published var disabledCameras: Set<String> { didSet { ud.set(Array(disabledCameras), forKey: "disabledCameras"); changed() } }
    @Published var preferredCamera: String? { didSet { ud.set(preferredCamera, forKey: "preferredCamera"); changed() } }
    @Published var preferredMic: String? { didSet { ud.set(preferredMic, forKey: "preferredMic"); changed() } }
    @Published var outputDevice: String? { didSet { ud.set(outputDevice, forKey: "outputDevice"); applyOutput() } }
    @Published var cameras: [AVCaptureDevice] = []
    @Published var mics: [AVCaptureDevice] = []
    @Published var outputs: [(uid: String, name: String)] = []
    @Published var camStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var speechStatus = SFSpeechRecognizer.authorizationStatus()

    private init() {
        disabledCameras = Set(ud.stringArray(forKey: "disabledCameras") ?? [])
        preferredCamera = ud.string(forKey: "preferredCamera")
        preferredMic = ud.string(forKey: "preferredMic")
        outputDevice = ud.string(forKey: "outputDevice")
    }

    func refresh() {
        cameras = PrompterCapture.videoDevices()
        mics = PrompterCapture.audioDevices()
        outputs = Self.outputDevices()
        camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        speechStatus = SFSpeechRecognizer.authorizationStatus()
    }

    func isEnabled(_ d: AVCaptureDevice) -> Bool { !disabledCameras.contains(d.uniqueID) }

    func setEnabled(_ d: AVCaptureDevice, _ on: Bool) {
        if on { disabledCameras.remove(d.uniqueID) } else { disabledCameras.insert(d.uniqueID) }
    }

    /// Avisar al Teleprompter de que cambie de cámara o micrófono.
    private func changed() { Prompter.shared.prefsChanged() }

    /// Reconectar: vuelve a buscar dispositivos y reinicia la cámara.
    func reconnect() {
        refresh()
        Prompter.shared.reconnect()
    }

    // MARK: Permisos

    func ask(_ media: AVMediaType) {
        let st = AVCaptureDevice.authorizationStatus(for: media)
        if st == .notDetermined {
            AVCaptureDevice.requestAccess(for: media) { _ in DispatchQueue.main.async { MainActor.assumeIsolated { self.reconnect() } } }
        } else {
            openPrivacy(media == .video ? "Privacy_Camera" : "Privacy_Microphone")
        }
    }

    func askSpeech() {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in DispatchQueue.main.async { MainActor.assumeIsolated { self.refresh() } } }
        } else {
            openPrivacy("Privacy_SpeechRecognition")
        }
    }

    func openPrivacy(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }

    // MARK: Salida de sonido (CoreAudio)

    static func outputDevices() -> [(uid: String, name: String)] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [(String, String)] = []
        for id in ids {
            // ¿Tiene canales de salida?
            var sa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput,
                                                mElement: kAudioObjectPropertyElementMain)
            var ss: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &sa, 0, nil, &ss) == noErr, ss > 0 else { continue }
            func str(_ sel: AudioObjectPropertySelector) -> String? {
                var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                var cf: Unmanaged<CFString>?
                var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                guard AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &cf) == noErr, let v = cf?.takeRetainedValue() else { return nil }
                return v as String
            }
            if let uid = str(kAudioDevicePropertyDeviceUID), let name = str(kAudioObjectPropertyName) { out.append((uid, name)) }
        }
        return out
    }

    /// El sonido del programa (monitor de vídeo) sale por el dispositivo elegido; vacío = el del sistema.
    func applyOutput() {
        // Si el dispositivo guardado ya no existe (AirPods apagados…), se vuelve al del sistema
        var uid = outputDevice
        if let u = uid, !Self.outputDevices().contains(where: { $0.uid == u }) { uid = nil }
        let players = [Project.shared.player, Project.shared.sourcePlayer]
        for pl in players where pl.audioOutputDeviceUniqueID != uid { pl.audioOutputDeviceUniqueID = uid }
    }
}

// MARK: - Ventana de Ajustes (⌘,)

struct SettingsView: View {
    @ObservedObject var a = AppPrefs.shared
    @ObservedObject var p = Prompter.shared

    var body: some View {
        TabView {
            devices.tabItem { Label("Cámara y sonido", systemImage: "video") }
            permissions.tabItem { Label("Permisos", systemImage: "lock.shield") }
            general.tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 600, height: 560)
        .onAppear { a.refresh() }
    }

    private var devices: some View {
        Form {
            Section("Cámaras") {
                if a.camStatus != .authorized {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("CreAnk-Te no tiene permiso para usar la cámara.")
                        Spacer()
                        Button(a.camStatus == .notDetermined ? "Dar permiso" : "Abrir Ajustes del Sistema") { a.ask(.video) }
                    }
                }
                if a.cameras.isEmpty {
                    Text("No se encuentra ninguna cámara. Acerca el iPhone, bloquéalo y pulsa «Buscar de nuevo».").foregroundStyle(.secondary)
                }
                ForEach(a.cameras, id: \.uniqueID) { d in
                    HStack {
                        Image(systemName: d.deviceType == .continuityCamera ? "iphone" : "web.camera").frame(width: 22)
                        VStack(alignment: .leading) {
                            Text(d.localizedName)
                            Text(status(d)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if a.isEnabled(d) {
                            Button(a.preferredCamera == d.uniqueID ? "Preferida ✓" : "Usar esta") { a.preferredCamera = d.uniqueID }
                                .disabled(a.preferredCamera == d.uniqueID)
                        }
                        Toggle("", isOn: Binding(get: { a.isEnabled(d) }, set: { a.setEnabled(d, $0) }))
                            .toggleStyle(.switch).labelsHidden()
                            .help(a.isEnabled(d) ? "Activada: desactívala para que el programa no la use" : "Desactivada")
                    }
                }
                HStack {
                    Button { a.reconnect(); p.searchIPhone() } label: { Label("Buscar de nuevo / reconectar", systemImage: "arrow.clockwise") }
                    if p.searching { ProgressView().controlSize(.small); Text("Buscando el iPhone…").font(.caption) }
                    Spacer()
                    Button("Efectos de vídeo del sistema…") { AVCaptureDevice.showSystemUserInterface(.videoEffects) }
                }
                Text("¿Desconectaste el iPhone? Pulsa «Buscar de nuevo», bloquea el iPhone y déjalo quieto en horizontal cerca del Mac (o conéctalo por cable): en unos segundos aparece. Si no aparece, revisa en el iPhone Ajustes › General › AirPlay y Continuidad › Cámara de Continuidad (activada), y que Mac e iPhone tengan la misma cuenta de Apple, wifi y Bluetooth.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Micrófono (entrada de sonido)") {
                Picker("Micrófono", selection: Binding(get: { a.preferredMic ?? "" }, set: { a.preferredMic = $0.isEmpty ? nil : $0 })) {
                    Text("Automático (el del iPhone si está)").tag("")
                    ForEach(a.mics, id: \.uniqueID) { d in Text(d.localizedName).tag(d.uniqueID) }
                }
                if a.micStatus != .authorized {
                    Button(a.micStatus == .notDetermined ? "Dar permiso al micrófono" : "Abrir Ajustes del Sistema › Micrófono") { a.ask(.audio) }
                }
            }
            Section("Salida de sonido") {
                Picker("Escuchar por", selection: Binding(get: { a.outputDevice ?? "" }, set: { a.outputDevice = $0.isEmpty ? nil : $0 })) {
                    Text("La del sistema").tag("")
                    ForEach(a.outputs, id: \.uid) { o in Text(o.name).tag(o.uid) }
                }
                Text("Por dónde suena el monitor de vídeo de CreAnk-Te (altavoces, auriculares, AirPods…).").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func status(_ d: AVCaptureDevice) -> String {
        var s: [String] = []
        s.append(d.deviceType == .continuityCamera ? "iPhone (Cámara de Continuidad)" : "Cámara del Mac o externa")
        if !a.isEnabled(d) { s.append("desactivada") }
        if d.isSuspended { s.append("en pausa en el iPhone") }
        if p.videoID == d.uniqueID && p.cameraReady { s.append("en uso") }
        return s.joined(separator: " · ")
    }

    private var permissions: some View {
        Form {
            Section {
                perm("Cámara", a.camStatus.rawValue, ok: a.camStatus == .authorized) { a.ask(.video) }
                perm("Micrófono", a.micStatus.rawValue, ok: a.micStatus == .authorized) { a.ask(.audio) }
                perm("Reconocimiento de voz (texto que sigue tu voz)", 0, ok: a.speechStatus == .authorized, denied: a.speechStatus == .denied) { a.askSpeech() }
            } footer: {
                Text("Si has dicho que no alguna vez, el Mac no vuelve a preguntar: el botón abre Ajustes del Sistema › Privacidad y seguridad, donde tienes que activar CreAnk-Te.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func perm(_ name: String, _ raw: Int, ok: Bool, denied: Bool = false, _ action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? .green : .red)
            Text(name)
            Spacer()
            if !ok { Button("Arreglar") { action() } } else { Text("Permitido").foregroundStyle(.secondary) }
        }
    }

    private var general: some View {
        Form {
            Section("Teleprompter") {
                LabeledContent("Carpeta de tomas") {
                    Button("Abrir en el Finder") {
                        try? FileManager.default.createDirectory(at: Prompter.takesFolder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Prompter.takesFolder)
                    }
                }
                Picker("Calidad", selection: $p.quality) { ForEach(PrompterQuality.allCases) { Text($0.name).tag($0) } }
                    .onChange(of: p.quality) { _, _ in p.applyQuality() }
                Picker("Fotogramas", selection: $p.fps) {
                    Text("24 (cine)").tag(24); Text("25").tag(25); Text("30").tag(30); Text("60").tag(60)
                }
                .onChange(of: p.fps) { _, _ in p.applyQuality() }
                Picker("Códec", selection: $p.codec) { ForEach(PrompterCodec.allCases) { Text($0.name).tag($0) } }
                    .onChange(of: p.codec) { _, _ in p.applyQuality() }
            }
            Section("Proyectos") {
                LabeledContent("Autoguardado de vídeo") {
                    Button("Abrir carpeta") {
                        if let u = Project.autosaveURL?.deletingLastPathComponent() { NSWorkspace.shared.open(u) }
                    }
                }
                Text("Al cerrar CreAnk-Te te avisa si hay proyectos sin guardar.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
