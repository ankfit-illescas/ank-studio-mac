import Foundation
import AppKit
import SwiftUI
import AVFoundation
import Speech
import Combine

// MARK: - Teleprompter · guion (palabras, alineación con la voz, tramos cortos)

struct PrompterScript {
    let text: String
    let ranges: [NSRange]          // posición de cada palabra en el texto
    let words: [String]            // tal cual
    let norm: [String]             // normalizadas (minúsculas, sin tildes ni signos)

    init(_ text: String) {
        self.text = text
        let ns = text as NSString
        var r: [NSRange] = [], w: [String] = []
        let re = try! NSRegularExpression(pattern: "\\S+")
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            r.append(m.range); w.append(ns.substring(with: m.range))
        }
        ranges = r; words = w
        norm = w.map(PrompterScript.normalize)
    }

    static func normalize(_ s: String) -> String {
        let f = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "es_ES"))
        return String(f.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b { return true }
        // Tolera terminaciones (plural, «haciendo» / «hacienda»…)
        if a.count >= 5 && b.count >= 5 { return a.prefix(a.count - 1) == b.prefix(a.count - 1) || a.hasPrefix(b) || b.hasPrefix(a) }
        return false
    }

    /// Busca dónde va la voz: devuelve el índice de la palabra siguiente a la última reconocida.
    func align(recognized: [String], cursor: Int, window: Int = 40) -> Int? {
        let rec = recognized.map(PrompterScript.normalize).filter { !$0.isEmpty }
        guard !rec.isEmpty, !norm.isEmpty else { return nil }
        let k = min(4, rec.count)
        let tail = Array(rec.suffix(k))
        var best: (score: Int, start: Int)?
        let lo = max(0, cursor - 3), hi = min(norm.count - 1, cursor + window)
        guard lo <= hi else { return nil }
        for s in lo...hi {
            var score = 0
            for j in 0..<k where s + j < norm.count && PrompterScript.same(norm[s + j], tail[j]) { score += 1 }
            guard score > 0 else { continue }
            if best == nil || score > best!.score || (score == best!.score && abs(s - cursor) < abs(best!.start - cursor)) {
                best = (score, s)
            }
        }
        guard let b = best else { return nil }
        let needed = k == 1 ? 1 : max(2, k - 1)
        if b.score < needed { return nil }
        // Una sola palabra: solo si está muy cerca y es larga (evita saltos con «de», «la»…)
        if k == 1 && (abs(b.start - cursor) > 3 || tail[0].count < 4) { return nil }
        return min(norm.count, b.start + k)
    }

    /// Tramo corto (modo mirada): palabras alrededor de la posición, sin pasar de un fin de frase.
    func chunk(at index: Int, size: Int = 4) -> Range<Int> {
        guard !words.isEmpty else { return 0..<0 }
        let start = max(0, min(words.count - 1, (index / size) * size))
        var end = min(words.count, start + size)
        for i in start..<end where i > start && words[i - 1].last.map({ ".!?…:".contains($0) }) == true { end = i; break }
        return start..<end
    }
}

// MARK: - Captura (iPhone por Cámara de Continuidad o cámara del Mac)

final class PrompterCapture: NSObject, AVCaptureFileOutputRecordingDelegate, AVCaptureAudioDataOutputSampleBufferDelegate,
                             AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let audioData = AVCaptureAudioDataOutput()
    private let videoData = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "creankte.prompter.capture")
    private let audioQueue = DispatchQueue(label: "creankte.prompter.audio")
    private let videoQueue = DispatchQueue(label: "creankte.prompter.preview")
    var onAudio: ((CMSampleBuffer) -> Void)?
    /// Fotograma reducido para la vista previa (con o sin filtro).
    var onFrame: ((CIImage) -> Void)?
    var onFinish: ((URL, Error?) -> Void)?
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?

    /// Búsqueda permanente: mientras existe, el Mac sigue buscando el iPhone cerca (Cámara de Continuidad).
    static let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .builtInWideAngleCamera, .external],
                                                            mediaType: .video, position: .unspecified)

    static func videoDevices() -> [AVCaptureDevice] {
        discovery.devices
            .sorted { a, b in (a.deviceType == .continuityCamera ? 0 : 1) < (b.deviceType == .continuityCamera ? 0 : 1) }
    }

    static func audioDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    func configure(video: AVCaptureDevice?, audio: AVCaptureDevice?, quality: PrompterQuality, fps: Int, codec: PrompterCodec,
                   completion: @escaping (String?, String) -> Void) {
        queue.async {
            var err: String?
            var info = ""

            self.session.beginConfiguration()
            if let v = self.videoInput { self.session.removeInput(v); self.videoInput = nil }
            if let a = self.audioInput { self.session.removeInput(a); self.audioInput = nil }
            if let video {
                do {
                    let i = try AVCaptureDeviceInput(device: video)
                    if self.session.canAddInput(i) { self.session.addInput(i); self.videoInput = i }
                } catch { err = "No se pudo usar la cámara: \(error.localizedDescription)" }
            }
            if let audio {
                do {
                    let i = try AVCaptureDeviceInput(device: audio)
                    if self.session.canAddInput(i) { self.session.addInput(i); self.audioInput = i }
                } catch { err = "No se pudo usar el micrófono: \(error.localizedDescription)" }
            }
            if !self.session.outputs.contains(self.movie), self.session.canAddOutput(self.movie) { self.session.addOutput(self.movie) }
            if !self.session.outputs.contains(self.audioData), self.session.canAddOutput(self.audioData) {
                self.session.addOutput(self.audioData)
                self.audioData.setSampleBufferDelegate(self, queue: self.audioQueue)
            }
            if !self.session.outputs.contains(self.videoData), self.session.canAddOutput(self.videoData) {
                // Vista previa ligera (1280 px): la grabación va aparte y a calidad completa
                self.videoData.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                kCVPixelBufferWidthKey as String: 1280, kCVPixelBufferHeightKey as String: 720]
                self.videoData.alwaysDiscardsLateVideoFrames = true
                self.session.addOutput(self.videoData)
                self.videoData.setSampleBufferDelegate(self, queue: self.videoQueue)
            }
            if quality == .max, let video, let f = PrompterCapture.bestFormat(video, fps: fps) {
                // Calidad máxima: el mejor formato que ofrezca la cámara (resolución y fotogramas)
                do {
                    try video.lockForConfiguration()
                    video.activeFormat = f
                    let d = CMTime(value: 1, timescale: CMTimeScale(fps))
                    if f.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }) {
                        video.activeVideoMinFrameDuration = d
                        video.activeVideoMaxFrameDuration = d
                    }
                    video.unlockForConfiguration()
                } catch { err = "No se pudo ajustar la cámara: \(error.localizedDescription)" }
            } else {
                for p in quality.presets where self.session.canSetSessionPreset(p) { self.session.sessionPreset = p; break }
            }
            if let c = self.movie.connection(with: .video) {
                self.movie.setOutputSettings([AVVideoCodecKey: codec.type], for: c)
            }
            if let video {
                let dims = CMVideoFormatDescriptionGetDimensions(video.activeFormat.formatDescription)
                let rate = video.activeVideoMinFrameDuration.seconds > 0 ? Int((1 / video.activeVideoMinFrameDuration.seconds).rounded()) : fps
                info = "\(dims.width)×\(dims.height) · \(rate) fps · \(codec.short)"
            }
            self.session.commitConfiguration()
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { completion(err, info) }
        }
    }

    /// Formato con más resolución que admita los fotogramas pedidos.
    static func bestFormat(_ d: AVCaptureDevice, fps: Int) -> AVCaptureDevice.Format? {
        func px(_ f: AVCaptureDevice.Format) -> Int {
            let dm = CMVideoFormatDescriptionGetDimensions(f.formatDescription); return Int(dm.width) * Int(dm.height)
        }
        func ok(_ f: AVCaptureDevice.Format) -> Bool {
            f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
        }
        return d.formats.filter(ok).max { px($0) < px($1) } ?? d.formats.max { px($0) < px($1) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoData {
            if let pb = CMSampleBufferGetImageBuffer(sampleBuffer) { onFrame?(CIImage(cvPixelBuffer: pb)) }
        } else {
            onAudio?(sampleBuffer)
        }
    }

    func stopSession() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    func startRecording(to url: URL) { queue.async { self.movie.startRecording(to: url, recordingDelegate: self) } }
    func stopRecording() { queue.async { if self.movie.isRecording { self.movie.stopRecording() } } }
    var isRecording: Bool { movie.isRecording }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async { self.onFinish?(url, error) }
    }

}

enum PrompterCodec: String, CaseIterable, Identifiable {
    case hevc, prores
    var id: String { rawValue }
    var name: String { self == .hevc ? "HEVC (alta calidad, archivos medianos)" : "ProRes 422 HQ (cine, archivos muy grandes)" }
    var short: String { self == .hevc ? "HEVC" : "ProRes 422 HQ" }
    var type: AVVideoCodecType { self == .hevc ? .hevc : .proRes422HQ }
}

enum PrompterQuality: String, CaseIterable, Identifiable {
    case max, hd1080, hd720
    var id: String { rawValue }
    var name: String { self == .max ? "Máxima" : (self == .hd1080 ? "1080p" : "720p") }
    var presets: [AVCaptureSession.Preset] {
        switch self {
        case .max: return [.hd4K3840x2160, .hd1920x1080, .high]
        case .hd1080: return [.hd1920x1080, .high]
        case .hd720: return [.hd1280x720, .high]
        }
    }
}

// MARK: - Seguir la voz (reconocimiento en el propio Mac)

final class VoiceFollower {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "es-ES"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var restart: Timer?
    private let lock = NSLock()
    var onWords: (([String]) -> Void)?
    private(set) var running = false

    static func authorize(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { st in DispatchQueue.main.async { done(st == .authorized) } }
    }

    var available: Bool { recognizer?.isAvailable ?? false }

    func start() {
        running = true
        newTask()
        // Cada 50 s se renueva la escucha (el reconocimiento tiene límite de duración)
        restart = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in self?.newTask() }
    }

    private func newTask() {
        lock.lock(); defer { lock.unlock() }
        task?.finish()
        request?.endAudio()
        guard running, let r = recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.taskHint = .dictation
        request = req
        task = r.recognitionTask(with: req) { [weak self] res, _ in
            guard let self, let res else { return }
            let words = res.bestTranscription.segments.map(\.substring)
            DispatchQueue.main.async { self.onWords?(words) }
        }
    }

    func append(_ sb: CMSampleBuffer) {
        lock.lock(); let r = request; lock.unlock()
        r?.appendAudioSampleBuffer(sb)
    }

    func stop() {
        running = false
        restart?.invalidate(); restart = nil
        lock.lock()
        task?.finish(); request?.endAudio()
        task = nil; request = nil
        lock.unlock()
    }
}

// MARK: - Estado del teleprompter

struct PrompterTake: Identifiable {
    let id = UUID()
    let url: URL
    let date: Date
    var sent = false
}

@MainActor
final class Prompter: ObservableObject {
    static let shared = Prompter()

    enum State: Equatable { case idle, countdown(Int), running, paused }

    @Published var script: String = UserDefaults.standard.string(forKey: "prompterScript") ?? "" {
        didSet { UserDefaults.standard.set(script, forKey: "prompterScript"); parsed = PrompterScript(script) }
    }
    @Published private(set) var parsed = PrompterScript(UserDefaults.standard.string(forKey: "prompterScript") ?? "")
    @Published var fontSize: Double = UserDefaults.standard.object(forKey: "prompterFont") as? Double ?? 46 {
        didSet { UserDefaults.standard.set(fontSize, forKey: "prompterFont") }
    }
    @Published var wpm: Double = UserDefaults.standard.object(forKey: "prompterWPM") as? Double ?? 140 {
        didSet { UserDefaults.standard.set(wpm, forKey: "prompterWPM") }
    }
    @Published var columnWidth: Double = 0.5
    @Published var stripHeight: Double = UserDefaults.standard.object(forKey: "prompterStrip") as? Double ?? 240 {
        didSet { UserDefaults.standard.set(stripHeight, forKey: "prompterStrip") }
    }
    // Formato de la toma (se encuadra al exportar, a la resolución completa)
    @Published var aspect: PrompterAspect = .vertical
    @Published var rotation = 0              // 0 · 90 (derecha) · -90 (izquierda)
    @Published var framing = 0.0             // -1 izquierda … 1 derecha (o arriba/abajo)
    @Published var sourceSize = CGSize.zero
    @Published var mirror = false
    @Published var followVoice = true
    @Published var gazeMode = false
    @Published var countdownSeconds = 3
    @Published var quality: PrompterQuality = .max
    @Published var fps = 30
    @Published var codec: PrompterCodec = .hevc
    @Published var formatInfo = ""
    @Published var mirrorPreview = true
    // Filtro (recetas de Color Studio): se ve en directo y se aplica al exportar; la toma se graba limpia
    @Published var filterName = "Neutro"
    @Published var filterStrength = 1.0
    let preview = PreviewFrames()
    @Published var exportTake: PrompterTake?
    // Arco de luz alrededor de la pantalla
    @Published var lightOn = false { didSet { LightRing.shared.update(self) } }
    @Published var lightRound = false { didSet { LightRing.shared.update(self) } }
    @Published var lightIntensity = 0.85 { didSet { LightRing.shared.update(self) } }
    @Published var lightWidth = 110.0 { didSet { LightRing.shared.update(self) } }
    @Published var lightWarmth = 0.5 { didSet { LightRing.shared.update(self) } }
    @Published var showPanel = true

    @Published var state: State = .idle
    @Published var recording = false
    @Published var position: Double = 0           // palabra actual (con decimales)
    @Published var elapsed: TimeInterval = 0
    @Published var message: String?
    @Published var videoDevices: [AVCaptureDevice] = []
    @Published var audioDevices: [AVCaptureDevice] = []
    @Published var videoID: String? { didSet { if oldValue != videoID { reconfigure() } } }
    @Published var audioID: String? { didSet { if oldValue != audioID { reconfigure() } } }
    @Published var takes: [PrompterTake] = []
    @Published var cameraReady = false
    @Published var searching = false
    private var devicesKVO: NSKeyValueObservation?
    private var searchTimer: Timer?

    let capture = PrompterCapture()
    private let voice = VoiceFollower()
    private var voiceTarget: Double?
    private var tick: Timer?
    private var lastTick = Date()
    private var startDate = Date()
    private var keyMonitor: Any?
    private var observers: [Any] = []
    private var started = false

    static var takesFolder: URL {
        let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("CreAnk-Te/Teleprompter", isDirectory: true)
    }

    nonisolated static func takeName(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Toma " + f.string(from: d)
    }

    var currentWord: Int { min(max(0, Int(position)), max(0, parsed.words.count - 1)) }
    var progress: Double { parsed.words.isEmpty ? 0 : min(1, position / Double(parsed.words.count)) }
    var deviceName: String { videoDevices.first { $0.uniqueID == videoID }?.localizedName ?? "Sin cámara" }
    var usingIPhone: Bool { videoDevices.first { $0.uniqueID == videoID }?.deviceType == .continuityCamera }

    // MARK: Entrar y salir de la pestaña

    func appear() {
        if !started {
            started = true
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDevices(autoPick: true) }
            })
            observers.append(nc.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDevices(autoPick: true) }
            })
            // Avisa en cuanto el iPhone aparece o desaparece
            devicesKVO = PrompterCapture.discovery.observe(\.devices, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.devicesChanged() } }
            }
            capture.onFinish = { [weak self] url, err in MainActor.assumeIsolated { self?.finished(url, err) } }
            let v = voice
            capture.onAudio = { sb in v.append(sb) }
            let busy = PreviewGate()
            capture.onFrame = { [weak self] img in
                guard busy.enter() else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        defer { busy.leave() }
                        guard let self else { return }
                        var out = PrompterFrame.rotate(img, self.rotation)
                        let ext = out.extent
                        if self.sourceSize != ext.size { self.sourceSize = ext.size }
                        if self.filterName != "Neutro" {
                            let (cfg, _) = ColorStudioConfig.recipe(self.filterName)
                            out = ColorStudio.render(out, ext: ext, config: cfg, t: 0, strength: self.filterStrength, creative: 1)
                        }
                        if self.mirrorPreview { out = out.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -ext.width, y: 0)) }
                        self.preview.image = ANKCompositor.ciContext.createCGImage(out, from: ext)
                    }
                }
            }
            voice.onWords = { [weak self] w in MainActor.assumeIsolated { self?.heard(w) } }
            loadTakes()
        }
        AVCaptureDevice.requestAccess(for: .video) { ok in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if !ok { self.message = "Da permiso de cámara a CreAnk-Te en Ajustes del Sistema › Privacidad › Cámara." }
                        self.refreshDevices(autoPick: true)
                        self.reconfigure()
                    }
                }
            }
        }
    }

    func disappear() {
        if recording { stop() }
        if lightOn { lightOn = false }
        capture.stopSession()
        cameraReady = false
        preview.image = nil
    }

    func refreshDevices(autoPick: Bool) {
        let prefs = AppPrefs.shared
        // Las cámaras desactivadas en Ajustes no se usan
        videoDevices = PrompterCapture.videoDevices().filter { prefs.isEnabled($0) }
        audioDevices = PrompterCapture.audioDevices()
        prefs.refresh()
        guard autoPick, !recording else { return }
        let want: String?
        if let pc = prefs.preferredCamera, videoDevices.contains(where: { $0.uniqueID == pc }) {
            want = pc
        } else if let iphone = videoDevices.first(where: { $0.deviceType == .continuityCamera }) {
            want = iphone.uniqueID                                  // el iPhone tiene preferencia
        } else {
            want = videoDevices.first?.uniqueID
        }
        if want != videoID {
            videoID = want
            if let d = videoDevices.first(where: { $0.uniqueID == want }) { message = "Cámara: \(d.localizedName)" }
            else { message = "No hay ninguna cámara activada. Revísalo en Ajustes (⌘,)." }
        }
        let wantMic: String?
        if let pm = prefs.preferredMic, audioDevices.contains(where: { $0.uniqueID == pm }) { wantMic = pm }
        else if let cur = audioID, audioDevices.contains(where: { $0.uniqueID == cur }), prefs.preferredMic == nil { wantMic = cur }
        else { wantMic = (audioDevices.first { $0.localizedName.lowercased().contains("iphone") } ?? audioDevices.first)?.uniqueID }
        if wantMic != audioID { audioID = wantMic }
    }

    private func devicesChanged() {
        let before = videoID
        refreshDevices(autoPick: true)
        if videoID != before || !cameraReady { reconfigure() }
        if searching, videoDevices.contains(where: { $0.deviceType == .continuityCamera }) {
            searching = false
            searchTimer?.invalidate()
        }
    }

    /// Busca el iPhone durante un rato (tarda unos segundos en anunciarse sin cables).
    func searchIPhone() {
        searching = true
        searchTimer?.invalidate()
        var n = 0
        searchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                n += 1
                self.devicesChanged()
                if n >= 15 || !self.searching {
                    t.invalidate()
                    if self.searching {
                        self.searching = false
                        self.message = "No aparece el iPhone. Bloquéalo, déjalo quieto en horizontal cerca del Mac y vuelve a buscar (o conéctalo por cable)."
                    }
                }
            }
        }
    }

    /// Los Ajustes han cambiado (cámara activada/desactivada, preferida, micrófono).
    func prefsChanged() {
        guard started else { return }
        refreshDevices(autoPick: true)
        if videoID == nil { capture.configure(video: nil, audio: nil, quality: quality, fps: fps, codec: codec) { _, _ in }; cameraReady = false }
    }

    /// Reconectar a mano: suelta la cámara y la vuelve a abrir.
    func reconnect() {
        guard started else { AppPrefs.shared.refresh(); return }
        guard !recording else { message = "Para la grabación antes de reconectar."; return }
        cameraReady = false
        capture.stopSession()
        videoID = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            MainActor.assumeIsolated {
                self.refreshDevices(autoPick: true)
                self.reconfigure()
                if !self.videoDevices.contains(where: { $0.deviceType == .continuityCamera }) { self.searchIPhone() }
            }
        }
    }

    private func reconfigure() {
        guard started, !recording else { return }
        let v = videoDevices.first { $0.uniqueID == videoID }, a = audioDevices.first { $0.uniqueID == audioID }
        capture.configure(video: v, audio: a, quality: quality, fps: fps, codec: codec) { [weak self] err, info in
            MainActor.assumeIsolated {
                self?.cameraReady = v != nil
                self?.formatInfo = info
                if let err { self?.message = err }
            }
        }
    }

    func applyQuality() { reconfigure() }

    // MARK: Grabar, ensayar, parar

    func record() { begin(recording: true) }
    func rehearse() { begin(recording: false) }

    private func begin(recording rec: Bool) {
        guard state == .idle || state == .paused else { return }
        if rec && !cameraReady { message = "No hay cámara lista. Conecta el iPhone o elige la del Mac."; NSSound.beep(); return }
        if parsed.words.isEmpty { message = "Escribe o pega primero el guion." }
        if state == .idle { position = 0 }
        var n = countdownSeconds
        if n <= 0 { go(rec); return }
        state = .countdown(n)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                guard case .countdown = self.state else { t.invalidate(); return }
                n -= 1
                if n <= 0 { t.invalidate(); self.go(rec) } else { self.state = .countdown(n); NSSound(named: "Tink")?.play() }
            }
        }
    }

    private func go(_ rec: Bool) {
        state = .running
        startDate = Date()
        elapsed = 0
        if rec {
            try? FileManager.default.createDirectory(at: Self.takesFolder, withIntermediateDirectories: true)
            let url = Self.takesFolder.appendingPathComponent(Self.takeName(Date()) + ".mov")
            capture.startRecording(to: url)
            recording = true
        }
        if followVoice {
            VoiceFollower.authorize { [weak self] ok in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if ok && self.voice.available { self.voice.start() }
                    else { self.message = "Sin permiso de reconocimiento de voz: el texto avanza a la velocidad fijada." }
                }
            }
        }
        lastTick = Date()
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
    }

    func togglePause() {
        switch state {
        case .running: state = .paused
        case .paused: state = .running; lastTick = Date()
        case .idle: record()
        case .countdown: state = .idle
        }
    }

    func stop() {
        tick?.invalidate(); tick = nil
        voice.stop()
        voiceTarget = nil
        state = .idle
        if recording { capture.stopRecording(); recording = false }
    }

    private func step() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        if recording { elapsed = now.timeIntervalSince(startDate) }
        guard state == .running else { return }
        let total = Double(parsed.words.count)
        if followVoice && voice.running {
            // Avanza suave hasta donde va la voz; si no se oye nada, se queda quieto
            if let t = voiceTarget { position += (t - position) * min(1, dt * 6) }
        } else {
            position += wpm / 60 * dt
        }
        position = min(total, max(0, position))
    }

    private func heard(_ words: [String]) {
        guard state == .running else { return }
        if let i = parsed.align(recognized: words, cursor: Int(voiceTarget ?? position)) {
            voiceTarget = Double(i)
        }
    }

    func nudgeSpeed(_ d: Double) { wpm = max(40, min(400, wpm + d)) }
    func nudgeFont(_ f: Double) { fontSize = max(18, min(160, fontSize * f)) }
    func jump(_ dir: Int) {
        // Salta a la frase anterior o siguiente
        let w = parsed.words
        guard !w.isEmpty else { return }
        var i = currentWord + dir
        while i > 0 && i < w.count - 1 && !(w[i - 1].last.map { ".!?…".contains($0) } ?? false) { i += dir }
        position = Double(max(0, min(w.count - 1, i)))
        voiceTarget = position
    }

    // MARK: Tomas

    private func finished(_ url: URL, _ err: Error?) {
        if let err, (err as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
            message = "La grabación falló: \(err.localizedDescription)"
            return
        }
        takes.insert(PrompterTake(url: url, date: Date()), at: 0)
        message = "Toma guardada: \(url.lastPathComponent). Pulsa «Exportar» para sacarla con el filtro y la calidad que quieras."
    }

    func loadTakes() {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: Self.takesFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        takes = items.filter { $0.pathExtension.lowercased() == "mov" }
            .map { PrompterTake(url: $0, date: (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()) }
            .sorted { $0.date > $1.date }
    }

    func reveal(_ t: PrompterTake) { NSWorkspace.shared.activateFileViewerSelecting([t.url]) }

    // MARK: Teclado

    func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.handle(e) ? nil : e }
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        guard Project.shared.workspace == .prompter, NSApp.keyWindow?.attachedSheet == nil else { return false }
        if NSApp.keyWindow?.firstResponder is NSText {
            if e.keyCode == 53 && state != .idle { stop(); return true }
            return false
        }
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 49: togglePause(); return true
        case 53: if state != .idle { stop(); return true }
        case 126: if cmd { nudgeFont(1.1) } else { nudgeSpeed(10) }; return true
        case 125: if cmd { nudgeFont(1 / 1.1) } else { nudgeSpeed(-10) }; return true
        case 123: jump(-1); return true
        case 124: jump(1); return true
        default: break
        }
        if cmd, let c = e.charactersIgnoringModifiers {
            if c == "+" || c == "=" { nudgeFont(1.1); return true }
            if c == "-" { nudgeFont(1 / 1.1); return true }
        }
        if !cmd, e.charactersIgnoringModifiers?.lowercased() == "r", state == .idle { record(); return true }
        return false
    }
}

// MARK: - Vista del texto (se desplaza sola)

/// Texto del guion que se desplaza: la palabra actual queda en la línea de lectura (arriba, cerca del objetivo).
final class PrompterTextNSView: NSView {
    private let scroll = NSScrollView()
    private let tv = NSTextView()
    var readingLine: CGFloat = 0.22
    private var lastText = ""
    private var lastFont: CGFloat = 0
    private var lastWidth: CGFloat = 0
    private var lastColored = -1
    private var current: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.autoresizingMask = [.width, .height]
        tv.isEditable = false
        tv.isSelectable = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 24, height: 0)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        scroll.documentView = tv
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("no usado") }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        tv.frame.size.width = bounds.width
        // Hueco arriba y abajo para que la primera y la última palabra lleguen a la línea de lectura
        tv.textContainerInset = NSSize(width: 24, height: bounds.height)
        tv.sizeToFit()
    }

    func update(script: PrompterScript, fontSize: CGFloat, position: Double, mirror: Bool, follow: Bool) {
        if script.text != lastText || fontSize != lastFont || bounds.width != lastWidth {
            lastText = script.text; lastFont = fontSize; lastWidth = bounds.width; lastColored = -1
            let ps = NSMutableParagraphStyle()
            ps.lineSpacing = fontSize * 0.25
            ps.alignment = .center
            tv.textStorage?.setAttributedString(NSAttributedString(string: script.text, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: NSColor.white,
                .paragraphStyle: ps
            ]))
            tv.sizeToFit()
            tv.layoutManager?.ensureLayout(for: tv.textContainer!)
        }
        layer?.sublayerTransform = mirror ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        if mirror { layer?.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(-1, 1, 1), CATransform3DMakeTranslation(bounds.width, 0, 0)) }
        guard !script.ranges.isEmpty, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let i = min(script.ranges.count - 1, max(0, Int(position)))
        // Lo ya leído, en gris
        if i != lastColored, let ts = tv.textStorage {
            lastColored = i
            ts.beginEditing()
            let start = script.ranges[i].location
            ts.addAttribute(.foregroundColor, value: NSColor(white: 0.42, alpha: 1), range: NSRange(location: 0, length: start))
            ts.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: start, length: ts.length - start))
            ts.endEditing()
        }
        func y(_ k: Int) -> CGFloat {
            let gr = lm.glyphRange(forCharacterRange: script.ranges[k], actualCharacterRange: nil)
            return lm.boundingRect(forGlyphRange: gr, in: tc).midY + tv.textContainerInset.height
        }
        let frac = CGFloat(position - Double(Int(position)))
        let y0 = y(i), y1 = i + 1 < script.ranges.count ? y(i + 1) : y0
        let target = y0 + (y1 - y0) * frac - bounds.height * readingLine
        current += (target - current) * 0.25
        if abs(target - current) < 0.5 { current = target }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, current)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

struct PrompterTextView: NSViewRepresentable {
    @ObservedObject var p: Prompter
    func makeNSView(context: Context) -> PrompterTextNSView { PrompterTextNSView(frame: .zero) }
    func updateNSView(_ v: PrompterTextNSView, context: Context) {
        v.update(script: p.parsed, fontSize: CGFloat(p.fontSize), position: p.position, mirror: p.mirror, follow: p.followVoice)
    }
}

/// Lo que se ve bajo la cámara.
struct PrompterPanelView: View {
    @ObservedObject var p: Prompter
    var body: some View {
        ZStack(alignment: .top) {
            Color.black
            if p.gazeMode {
                let r = p.parsed.chunk(at: p.currentWord)
                Text(p.parsed.words[r].joined(separator: " "))
                    .font(.system(size: p.fontSize * 1.3, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.top, 18)
                    .padding(.horizontal, 20)
                    .scaleEffect(x: p.mirror ? -1 : 1, y: 1)
                    .animation(.easeOut(duration: 0.12), value: r)
            } else {
                PrompterTextView(p: p)
                // Línea de lectura
                GeometryReader { g in
                    HStack {
                        Image(systemName: "arrowtriangle.right.fill").foregroundStyle(Color.red.opacity(0.9))
                        Spacer()
                        Image(systemName: "arrowtriangle.left.fill").foregroundStyle(Color.red.opacity(0.9))
                    }
                    .font(.system(size: 14))
                    .padding(.horizontal, 4)
                    .position(x: g.size.width / 2, y: g.size.height * 0.22)
                }
            }
            if case .countdown(let n) = p.state {
                Text("\(n)").font(.system(size: 120, weight: .heavy)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.6))
            }
            HStack(spacing: 8) {
                if p.recording { Circle().fill(Color.red).frame(width: 10, height: 10); Text(timeString(p.elapsed)).monospacedDigit() }
                if p.state == .paused { Text("PAUSA").bold() }
                Spacer()
                if p.followVoice && p.state == .running { Image(systemName: "waveform").foregroundStyle(.green) }
            }
            .font(.caption)
            .foregroundStyle(.white)
            .padding(6)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

func timeString(_ t: TimeInterval) -> String {
    let s = Int(t)
    return String(format: "%02d:%02d", s / 60, s % 60)
}

// MARK: - Vista previa de la cámara (con filtro en directo)

final class PreviewGate: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false
    func enter() -> Bool { lock.lock(); defer { lock.unlock() }; if busy { return false }; busy = true; return true }
    func leave() { lock.lock(); busy = false; lock.unlock() }
}

@MainActor
final class PreviewFrames: ObservableObject {
    @Published var image: CGImage?
}

struct CameraPreview: View {
    @ObservedObject var frames: PreviewFrames
    var aspect: PrompterAspect = .original
    var framing: Double = 0
    var body: some View {
        if let img = frames.image {
            GeometryReader { g in
                let iw = CGFloat(img.width), ih = CGFloat(img.height)
                let k = min(g.size.width / iw, g.size.height / ih)
                let shown = CGRect(x: (g.size.width - iw * k) / 2, y: (g.size.height - ih * k) / 2, width: iw * k, height: ih * k)
                // El recorte se calcula en coordenadas de imagen (y hacia arriba) y se pasa a la vista
                let c = PrompterFrame.crop(CGRect(x: 0, y: 0, width: iw, height: ih), aspect: aspect, framing: framing)
                let cv = CGRect(x: shown.minX + c.minX * k, y: shown.minY + (ih - c.maxY) * k, width: c.width * k, height: c.height * k)
                ZStack {
                    Image(decorative: img, scale: 1).resizable().interpolation(.high).frame(width: shown.width, height: shown.height)
                        .position(x: shown.midX, y: shown.midY)
                    if aspect != .original {
                        Path { p in p.addRect(shown); p.addRect(cv) }
                            .fill(Color.black, style: FillStyle(eoFill: true))
                        Rectangle().stroke(Color.white.opacity(0.8), lineWidth: 1).frame(width: cv.width, height: cv.height).position(x: cv.midX, y: cv.midY)
                    }
                }
            }
        } else {
            Color.black
        }
    }
}

// MARK: - Formato: horizontal, vertical, cuadrado… (encuadre sobre la imagen completa)

enum PrompterAspect: String, CaseIterable, Identifiable {
    case original, wide, vertical, square, portrait, classic
    var id: String { rawValue }
    var name: String {
        switch self {
        case .original: return "Original (toda la imagen)"
        case .wide: return "Horizontal 16:9 (YouTube)"
        case .vertical: return "Vertical 9:16 (Reels, TikTok, historias)"
        case .square: return "Cuadrado 1:1"
        case .portrait: return "Retrato 4:5 (publicación de Instagram)"
        case .classic: return "Horizontal 4:3"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .original: return nil
        case .wide: return 16.0 / 9
        case .vertical: return 9.0 / 16
        case .square: return 1
        case .portrait: return 4.0 / 5
        case .classic: return 4.0 / 3
        }
    }
}

enum PrompterFrame {
    static func rotate(_ img: CIImage, _ deg: Int) -> CIImage {
        guard deg != 0 else { return img }
        let r = img.oriented(deg > 0 ? .right : .left)
        return r.transformed(by: CGAffineTransform(translationX: -r.extent.minX, y: -r.extent.minY))
    }

    /// Zona que se queda (lo más grande posible con esa proporción), desplazada según el encuadre. Medidas pares.
    static func crop(_ ext: CGRect, aspect: PrompterAspect, framing: Double) -> CGRect {
        guard let ratio = aspect.ratio, ext.width > 0, ext.height > 0 else {
            return CGRect(x: ext.minX, y: ext.minY, width: floor(ext.width / 2) * 2, height: floor(ext.height / 2) * 2)
        }
        var w = ext.width, h = ext.height
        if w / h > ratio { w = h * ratio } else { h = w / ratio }
        w = floor(w / 2) * 2; h = floor(h / 2) * 2
        let f = CGFloat(max(-1, min(1, framing)))
        let x = ext.minX + (ext.width - w) / 2 * (1 + f)
        let y = ext.minY + (ext.height - h) / 2 * (1 - f)
        return CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
    }
}

// MARK: - Exportar una toma (mismo motor y calidades que la pestaña Vídeo)

enum PrompterExporter {
    static func export(take url: URL, to out: URL, format: ExportFormat, filter: String, strength: Double,
                       aspect: PrompterAspect = .original, rotation: Int = 0, framing: Double = 0,
                       progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) {
        let asset = AVURLAsset(url: url)
        guard let s = AVAssetExportSession(asset: asset, presetName: format.preset) else {
            done("Este Mac no admite ese formato de exportación."); return
        }
        try? FileManager.default.removeItem(at: out)
        s.outputURL = out
        s.outputFileType = format.fileType
        s.shouldOptimizeForNetworkUse = format != .prores
        if filter != "Neutro" || aspect != .original || rotation != 0 {
            let cfg: ColorStudioConfig? = filter != "Neutro" ? ColorStudioConfig.recipe(filter).0 : nil
            let comp = AVMutableVideoComposition(asset: asset) { req in
                // Girar → encuadrar → llevar al origen → filtro
                let rot = PrompterFrame.rotate(req.sourceImage, rotation)
                let crop = PrompterFrame.crop(rot.extent, aspect: aspect, framing: framing)
                var img = rot.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                let ext = CGRect(origin: .zero, size: crop.size)
                if let cfg {
                    img = ColorStudio.render(img.clampedToExtent(), ext: ext, config: cfg, t: req.compositionTime.seconds,
                                             strength: strength, creative: 1).cropped(to: ext)
                }
                req.finish(with: img, context: ANKCompositor.ciContext)
            }
            let natural = comp.renderSize
            let rotated = rotation != 0 ? CGSize(width: natural.height, height: natural.width) : natural
            comp.renderSize = PrompterFrame.crop(CGRect(origin: .zero, size: rotated), aspect: aspect, framing: framing).size
            s.videoComposition = comp
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in progress(Double(s.progress)) }
        s.exportAsynchronously {
            DispatchQueue.main.async {
                timer.invalidate()
                switch s.status {
                case .completed: done(nil)
                case .cancelled: done("Exportación cancelada.")
                default: done(s.error?.localizedDescription ?? "error desconocido")
                }
            }
        }
    }
}

struct PrompterExportSheet: View {
    @ObservedObject var p: Prompter
    let take: PrompterTake
    @State private var fmt: ExportFormat = .h264
    @State private var filter = "Neutro"
    @State private var strength = 1.0
    @State private var aspect: PrompterAspect = .original
    @State private var rotation = 0
    @State private var framing = 0.0
    @State private var size = CGSize.zero
    @State private var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Exportar toma").font(.title2.bold())
            Text(take.url.deletingPathExtension().lastPathComponent).foregroundStyle(.secondary)
            Picker("Formato", selection: $fmt) { ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.radioGroup)
            Picker("Formato de imagen", selection: $aspect) { ForEach(PrompterAspect.allCases) { Text($0.name).tag($0) } }
            Picker("Giro", selection: $rotation) { Text("Sin girar").tag(0); Text("90° derecha").tag(90); Text("90° izquierda").tag(-90) }
            if size != .zero {
                let r = PrompterFrame.crop(CGRect(origin: .zero, size: rotation != 0 ? CGSize(width: size.height, height: size.width) : size),
                                           aspect: aspect, framing: framing)
                Text("Salida: \(Int(r.width)) × \(Int(r.height)) px").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Filtro", selection: $filter) { ForEach(ColorStudioConfig.recipeNames, id: \.self) { Text($0).tag($0) } }
            if filter != "Neutro" {
                HStack { Text("Intensidad"); Slider(value: $strength, in: 0...1); Text("\(Int(strength * 100)) %").monospacedDigit().frame(width: 44) }
            }
            Text("Mismo motor y calidad que «Exportar vídeo»: codificador por hardware del Mac, a la resolución completa de la toma.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let progress { ProgressView(value: progress) }
            HStack {
                Spacer()
                Button("Cancelar") { p.exportTake = nil }.disabled(progress != nil)
                Button("Exportar…") { run() }.keyboardShortcut(.defaultAction).disabled(progress != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            filter = p.filterName; strength = p.filterStrength
            aspect = p.aspect; rotation = p.rotation; framing = 0
            Task {
                let a = AVURLAsset(url: take.url)
                if let t = try? await a.loadTracks(withMediaType: .video).first, let n = try? await t.load(.naturalSize) {
                    size = CGSize(width: abs(n.width), height: abs(n.height))
                }
            }
        }
    }

    private func run() {
        let sp = NSSavePanel()
        sp.nameFieldStringValue = take.url.deletingPathExtension().lastPathComponent + "." + fmt.ext
        sp.allowedContentTypes = [fmt == .prores ? .quickTimeMovie : .mpeg4Movie]
        guard sp.runModal() == .OK, let out = sp.url else { return }
        progress = 0
        PrompterExporter.export(take: take.url, to: out, format: fmt, filter: filter, strength: strength,
                                aspect: aspect, rotation: rotation, framing: framing,
                                progress: { v in DispatchQueue.main.async { progress = v } }) { err in
            progress = nil
            if let err { p.message = "No se pudo exportar: \(err)" } else {
                p.message = "Exportado: \(out.lastPathComponent). Ya puedes importarlo en Vídeo."
                NSWorkspace.shared.activateFileViewerSelecting([out])
                p.exportTake = nil
            }
        }
    }
}

// MARK: - Arco de luz alrededor de la pantalla (ilumina la cara)

@MainActor
final class LightRing {
    static let shared = LightRing()
    private var window: NSWindow?
    private var savedFrame: NSRect?
    private let model = LightModel()

    func update(_ p: Prompter) {
        model.round = p.lightRound
        model.intensity = p.lightIntensity
        model.width = p.lightWidth
        model.warmth = p.lightWarmth
        guard let main = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }),
              let screen = main.screen ?? NSScreen.main else { return }
        if p.lightOn {
            if window == nil {
                let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.isOpaque = false
                w.backgroundColor = .clear
                w.ignoresMouseEvents = true
                w.level = .floating
                w.hasShadow = false
                w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                w.contentView = NSHostingView(rootView: LightRingView(m: model))
                window = w
            }
            window?.setFrame(screen.frame, display: true)
            window?.orderFrontRegardless()
            // El programa se hace más pequeño para quedar dentro del arco
            if !main.styleMask.contains(.fullScreen) {
                if savedFrame == nil { savedFrame = main.frame }
                let vf = screen.visibleFrame, sf = screen.frame
                let b = CGFloat(p.lightWidth)
                let topInset = max(0, b - (sf.maxY - vf.maxY))
                let r = NSRect(x: max(vf.minX, sf.minX + b), y: max(vf.minY, sf.minY + b),
                               width: min(vf.maxX, sf.maxX - b) - max(vf.minX, sf.minX + b),
                               height: (vf.maxY - topInset) - max(vf.minY, sf.minY + b))
                if r.width > 600 && r.height > 400 && main.frame != r { main.setFrame(r, display: true, animate: false) }
            }
        } else {
            window?.orderOut(nil)
            if let f = savedFrame { main.setFrame(f, display: true, animate: true); savedFrame = nil }
        }
    }
}

@MainActor
final class LightModel: ObservableObject {
    @Published var round = false
    @Published var intensity = 0.85
    @Published var width = 110.0
    @Published var warmth = 0.5
}

struct LightRingView: View {
    @ObservedObject var m: LightModel
    var body: some View {
        GeometryReader { g in
            let w = CGFloat(m.width)
            // Cálida (vela) ← neutra → fría (luz de día)
            let k = m.warmth
            let tint = k < 0.5
                ? Color(red: 1, green: 1 - 0.12 * (0.5 - k) * 2, blue: 1 - 0.3 * (0.5 - k) * 2)
                : Color(red: 1 - 0.15 * (k - 0.5) * 2, green: 1 - 0.06 * (k - 0.5) * 2, blue: 1)
            let shape = RoundedRectangle(cornerRadius: m.round ? min(g.size.width, g.size.height) / 2 : 8, style: .continuous)
            shape
                .strokeBorder(tint, lineWidth: w)
                .blur(radius: w * 0.08)
                .opacity(m.intensity)
                .overlay(shape.strokeBorder(Color.white.opacity(0.9 * m.intensity), lineWidth: w * 0.45).blur(radius: w * 0.05))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Pestaña Teleprompter

struct PrompterWorkspace: View {
    @ObservedObject var p: Prompter
    private let panelColor = Color(red: 0.157, green: 0.165, blue: 0.18)

    @State private var dragStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            if p.showPanel {
                // Texto arriba, justo debajo de la cámara (dentro del programa)
                GeometryReader { g in
                    PrompterPanelView(p: p)
                        .frame(width: g.size.width * p.columnWidth)
                        .frame(maxWidth: .infinity)
                }
                .frame(height: p.stripHeight)
                .background(Color.black)
                ZStack {
                    Rectangle().fill(Color(white: 0.22))
                    Capsule().fill(Color.white.opacity(0.5)).frame(width: 40, height: 4)
                }
                .frame(height: 8)
                .onHover { h in if h { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    if dragStart == nil { dragStart = p.stripHeight }
                    p.stripHeight = max(100, min(800, (dragStart ?? 240) + v.translation.height))
                }.onEnded { _ in dragStart = nil })
                .help("Arrastra para hacer el texto más alto o más bajo")
            }
            mainArea
        }
        .onAppear { p.appear() }
        .onDisappear { p.disappear() }
        .sheet(item: $p.exportTake) { t in PrompterExportSheet(p: p, take: t) }
    }

    private var mainArea: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    CameraPreview(frames: p.preview, aspect: p.aspect, framing: 0)
                    if !p.cameraReady {
                        VStack(spacing: 10) {
                            Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.system(size: 44, weight: .light))
                            Text(p.searching ? "Buscando el iPhone…" : "Buscando cámara…").font(.title3.bold())
                            if p.searching { ProgressView().controlSize(.small) }
                            Text("Acerca el iPhone, bloquéalo y ponlo de lado sobre la pantalla (o conéctalo por cable).\nMac e iPhone con la misma cuenta de Apple, wifi y Bluetooth activados.")
                                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                            HStack {
                                Button("Buscar de nuevo") { p.reconnect() }
                                if #available(macOS 14.0, *) {
                                    SettingsLink { Text("Ajustes de cámara…") }
                                }
                            }
                            if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                                Button("La cámara está bloqueada: abrir Ajustes del Sistema") { AppPrefs.shared.openPrivacy("Privacy_Camera") }
                            }
                        }
                        .padding(30)
                    }
                    if case .countdown(let n) = p.state {
                        Text("\(n)").font(.system(size: 160, weight: .heavy)).foregroundStyle(.white).shadow(radius: 10)
                    }
                    VStack {
                        HStack {
                            if p.recording {
                                HStack(spacing: 6) { Circle().fill(.red).frame(width: 12, height: 12); Text("REC " + timeString(p.elapsed)).monospacedDigit().bold() }
                                    .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.black.opacity(0.6)))
                            }
                            Spacer()
                            Label(p.deviceName + (p.formatInfo.isEmpty ? "" : " · " + p.formatInfo), systemImage: p.usingIPhone ? "iphone" : "web.camera")
                                .font(.caption).padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.black.opacity(0.6)))
                        }
                        Spacer()
                        ProgressView(value: p.progress).tint(.red)
                    }
                    .padding(12)
                }
                .background(Color.black)
                controls
            }
            Divider()
            sidebar.frame(width: 340).background(panelColor)
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            if p.state == .idle {
                Button { p.record() } label: { Label("Grabar", systemImage: "record.circle.fill").font(.title3.bold()) }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).help("Grabar (R)")
                Button { p.rehearse() } label: { Label("Ensayar", systemImage: "text.viewfinder") }
                    .controlSize(.large).help("Pasa el texto sin grabar")
            } else {
                Button { p.togglePause() } label: { Label(p.state == .paused ? "Seguir" : "Pausa", systemImage: p.state == .paused ? "play.fill" : "pause.fill") }
                    .controlSize(.large).help("Espacio")
                Button { p.stop() } label: { Label(p.recording ? "Parar y guardar" : "Parar", systemImage: "stop.fill").font(.title3.bold()) }
                    .buttonStyle(.borderedProminent).tint(p.recording ? .red : .gray).controlSize(.large).help("Esc")
            }
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "hare")
                Slider(value: $p.wpm, in: 40...300).frame(width: 120)
                Text("\(Int(p.wpm)) ppm").font(.caption.monospacedDigit()).frame(width: 56)
            }
            .help("Velocidad (palabras por minuto) · ↑ ↓")
            .opacity(p.followVoice ? 0.5 : 1)
            HStack(spacing: 4) {
                Image(systemName: "textformat.size")
                Slider(value: $p.fontSize, in: 18...140).frame(width: 110)
                Text("\(Int(p.fontSize))").font(.caption.monospacedDigit()).frame(width: 30)
            }
            .help("Tamaño de letra · ⌘+ ⌘−")
            if let m = p.message { Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: 260, alignment: .trailing) }
        }
        .padding(12)
        .background(panelColor)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("GUION").font(.caption.bold()).foregroundStyle(.secondary)
                TextEditor(text: $p.script)
                    .font(.system(size: 14))
                    .frame(height: 220)
                    .scrollContentBackground(.hidden)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .disabled(p.state != .idle)
                Text("\(p.parsed.words.count) palabras · unos \(timeString(Double(p.parsed.words.count) / max(1, p.wpm) * 60)) a \(Int(p.wpm)) ppm")
                    .font(.caption).foregroundStyle(.secondary)

                Text("CÓMO SE MUEVE EL TEXTO").font(.caption.bold()).foregroundStyle(.secondary)
                Toggle("Sigue mi voz", isOn: $p.followVoice)
                    .help("El texto avanza mientras hablas y se para si te paras (reconocimiento en el propio Mac)")
                Toggle("Modo mirada (3-4 palabras pegadas a la cámara)", isOn: $p.gazeMode)
                Toggle("Espejo (para cristal de teleprompter)", isOn: $p.mirror)
                Stepper("Cuenta atrás: \(p.countdownSeconds) s", value: $p.countdownSeconds, in: 0...10)

                Text("TEXTO DEL TELEPROMPTER").font(.caption.bold()).foregroundStyle(.secondary)
                Toggle("Mostrar", isOn: $p.showPanel)
                HStack { Text("Ancho").font(.caption); Slider(value: $p.columnWidth, in: 0.2...1) }
                HStack { Text("Alto").font(.caption); Slider(value: $p.stripHeight, in: 120...700) }
                Text("También puedes cambiar el alto arrastrando la barra de debajo del texto.").font(.caption2).foregroundStyle(.secondary)

                Text("FORMATO DE LA TOMA").font(.caption.bold()).foregroundStyle(.secondary)
                Picker("", selection: $p.aspect) { ForEach(PrompterAspect.allCases) { Text($0.name).tag($0) } }.labelsHidden()
                Picker("Giro", selection: $p.rotation) { Text("Sin girar").tag(0); Text("90° derecha").tag(90); Text("90° izquierda").tag(-90) }
                Text("Colócate en la zona central iluminada: es exactamente lo que saldrá. La cámara graba la imagen completa y el formato se aplica al exportar, siempre centrado. Si pones el iPhone en vertical, usa «Giro».")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                Text("CÁMARA Y SONIDO").font(.caption.bold()).foregroundStyle(.secondary)
                Picker("Cámara", selection: Binding(get: { p.videoID ?? "" }, set: { p.videoID = $0 })) {
                    ForEach(p.videoDevices, id: \.uniqueID) { d in
                        Text((d.deviceType == .continuityCamera ? "📱 " : "") + d.localizedName).tag(d.uniqueID)
                    }
                }
                .disabled(p.recording)
                Picker("Micrófono", selection: Binding(get: { p.audioID ?? "" }, set: { p.audioID = $0 })) {
                    ForEach(p.audioDevices, id: \.uniqueID) { d in Text(d.localizedName).tag(d.uniqueID) }
                }
                .disabled(p.recording)
                Picker("Calidad", selection: $p.quality) { ForEach(PrompterQuality.allCases) { Text($0.name).tag($0) } }
                    .onChange(of: p.quality) { _, _ in p.applyQuality() }
                    .disabled(p.recording)
                Picker("Fotogramas", selection: $p.fps) {
                    Text("24 (cine)").tag(24); Text("25").tag(25); Text("30").tag(30); Text("60 (cámara lenta suave)").tag(60)
                }
                .onChange(of: p.fps) { _, _ in p.applyQuality() }
                .disabled(p.recording)
                Picker("Códec", selection: $p.codec) { ForEach(PrompterCodec.allCases) { Text($0.name).tag($0) } }
                    .onChange(of: p.codec) { _, _ in p.applyQuality() }
                    .disabled(p.recording)
                if !p.formatInfo.isEmpty { Text("Grabando a: " + p.formatInfo).font(.caption).foregroundStyle(.secondary) }
                Toggle("Ver la imagen como espejo", isOn: $p.mirrorPreview)
                    .help("Solo la vista previa: la toma se graba sin invertir")
                Button("Efectos de vídeo del sistema (luz de estudio, retrato…)") {
                    AVCaptureDevice.showSystemUserInterface(.videoEffects)
                }
                .font(.caption)

                Text("FILTRO").font(.caption.bold()).foregroundStyle(.secondary)
                Picker("", selection: $p.filterName) { ForEach(ColorStudioConfig.recipeNames, id: \.self) { Text($0).tag($0) } }
                    .labelsHidden()
                if p.filterName != "Neutro" {
                    HStack { Text("Intensidad").font(.caption); Slider(value: $p.filterStrength, in: 0...1) }
                }
                Text("Se ve en directo. La toma se graba limpia y el filtro se aplica al exportar, así puedes cambiarlo después.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                Text("ARCO DE LUZ").font(.caption.bold()).foregroundStyle(.secondary)
                Toggle("Encender luz alrededor de la pantalla", isOn: $p.lightOn)
                Picker("", selection: $p.lightRound) { Text("Cuadrado").tag(false); Text("Circular").tag(true) }
                    .pickerStyle(.segmented).labelsHidden()
                HStack { Text("Intensidad").font(.caption); Slider(value: $p.lightIntensity, in: 0.2...1) }
                HStack { Text("Grosor").font(.caption); Slider(value: $p.lightWidth, in: 40...260) }
                HStack { Text("Cálida").font(.caption2); Slider(value: $p.lightWarmth, in: 0...1); Text("Fría").font(.caption2) }
                Text("Sube el brillo de la pantalla al máximo para que ilumine más. El programa se encoge para quedar dentro del arco.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                Text("TOMAS").font(.caption.bold()).foregroundStyle(.secondary)
                if p.takes.isEmpty { Text("Todavía no hay tomas.").font(.caption).foregroundStyle(.secondary) }
                ForEach(p.takes) { t in
                    HStack {
                        Image(systemName: "film").foregroundStyle(.secondary)
                        Text(t.url.deletingPathExtension().lastPathComponent).font(.caption).lineLimit(1)
                        Spacer()
                        Button("Exportar…") { p.exportTake = t }.font(.caption).disabled(p.state != .idle)
                        Button { p.reveal(t) } label: { Image(systemName: "folder") }.buttonStyle(.plain).help("Mostrar en el Finder")
                    }
                }
                Text("Atajos: R grabar · espacio pausa · Esc parar · ↑↓ velocidad · ⌘+ ⌘− letra · ←→ frase anterior/siguiente")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(14)
        }
    }
}
