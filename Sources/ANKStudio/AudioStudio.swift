import Foundation
import AVFoundation
import AudioToolbox
import Accelerate
import CryptoKit
import SwiftUI

// MARK: - Audio Studio · limpieza de voz (quitar ruido, ecualizar, comprimir y dejar el volumen como un podcast)

struct AudioFX: Codable, Equatable {
    enum Engine: String, Codable, CaseIterable, Identifiable {
        case voice, spectral
        var id: String { rawValue }
        var name: String { self == .voice ? "IA de voz (Apple)" : "Clásico (ruido constante)" }
    }

    var preset = "Voz de estudio"
    var engine: Engine = .voice
    var denoise = 0.85          // 0…1 cuánto ruido se quita
    var highpass = true         // quita retumbes y golpes graves (< 80 Hz)
    var bass = 0.0              // dB, 100 Hz
    var body = 0.0              // dB, 250 Hz (negativo = menos «caja»)
    var presence = 0.0          // dB, 3,5 kHz (claridad)
    var air = 0.0               // dB, 10 kHz (brillo)
    var deess = 0.0             // dB de recorte en las eses (6–8 kHz)
    var compress = 0.5          // 0…1
    var loudness = -16.0        // LUFS objetivo (podcast −16, redes −14)
    var bypass = false          // escuchar el original (A/B)

    /// Lo que cambia el sonido (sin el A/B): sirve de clave para la caché.
    var signature: String {
        String(format: "%@|%.2f|%d|%.1f|%.1f|%.1f|%.1f|%.1f|%.2f|%.1f", engine.rawValue, denoise, highpass ? 1 : 0,
               bass, body, presence, air, deess, compress, loudness)
    }

    static let presetNames = ["Voz de estudio", "Podcast cálido", "Gimnasio (mucho eco y ruido)", "Quitar ruido suave",
                              "Solo volumen y claridad", "Personalizado"]

    static func preset(_ n: String) -> AudioFX {
        var f = AudioFX()
        f.preset = n
        switch n {
        case "Voz de estudio":
            f.denoise = 0.9; f.bass = 1.5; f.body = -2.5; f.presence = 3; f.air = 2; f.deess = 3; f.compress = 0.55; f.loudness = -16
        case "Podcast cálido":
            f.denoise = 0.8; f.bass = 3; f.body = -1.5; f.presence = 2; f.air = 1; f.deess = 2; f.compress = 0.6; f.loudness = -16
        case "Gimnasio (mucho eco y ruido)":
            f.denoise = 1; f.bass = 0; f.body = -4; f.presence = 4; f.air = 1.5; f.deess = 3; f.compress = 0.65; f.loudness = -14
        case "Quitar ruido suave":
            f.denoise = 0.55; f.bass = 0; f.body = -1; f.presence = 1; f.air = 0.5; f.deess = 1; f.compress = 0.35; f.loudness = -16
        case "Solo volumen y claridad":
            f.denoise = 0; f.bass = 0; f.body = -1.5; f.presence = 2.5; f.air = 1.5; f.deess = 2; f.compress = 0.5; f.loudness = -14
        default:
            break
        }
        return f
    }
}

enum AudioStudioError: LocalizedError {
    case noAudio, failed(String)
    var errorDescription: String? {
        switch self {
        case .noAudio: return "el clip no tiene sonido"
        case .failed(let s): return s
        }
    }
}

/// Procesador sin conexión: lee el sonido del archivo, lo limpia y escribe un archivo nuevo (mismas medidas y tiempo).
enum AudioStudio {
    static let sampleRate = 48_000.0

    static var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("CreAnk-Te/AudioStudio", isDirectory: true)
    }

    static func cacheURL(source: URL, fx: AudioFX) -> URL {
        let mod = (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "\(source.path)|\(mod)|\(fx.signature)"
        let h = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        return cacheDir.appendingPathComponent("\(h).caf")
    }

    /// ¿Está disponible la limpieza de voz con IA de Apple en este Mac?
    static var voiceIsolationAvailable: Bool { makeIsolation() != nil }

    static func isolationDescription() -> AudioComponentDescription {
        AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x766F_6973, // 'vois' (AUSoundIsolation)
                                  componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    }

    static func makeIsolation() -> AVAudioUnitEffect? {
        var d = isolationDescription()
        guard AudioComponentFindNext(nil, &d) != nil else { return nil }
        return AVAudioUnitEffect(audioComponentDescription: d)
    }

    // MARK: Leer y escribir

    /// Sonido del archivo como canales de muestras (48 kHz, estéreo).
    static func decode(_ url: URL) throws -> [[Float]] {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else { throw AudioStudioError.noAudio }
        let r = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false
        ])
        r.add(out)
        guard r.startReading() else { throw AudioStudioError.failed(r.error?.localizedDescription ?? "no se pudo leer el sonido") }
        var L: [Float] = [], R: [Float] = []
        while let sb = out.copyNextSampleBuffer(), let bb = CMSampleBufferGetDataBuffer(sb) {
            var len = 0
            var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
            guard let ptr else { continue }
            let f = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            let n = len / 8
            L.reserveCapacity(L.count + n); R.reserveCapacity(R.count + n)
            for i in 0..<n { L.append(f[2 * i]); R.append(f[2 * i + 1]) }
        }
        if r.status == .failed { throw AudioStudioError.failed(r.error?.localizedDescription ?? "error al leer") }
        guard !L.isEmpty else { throw AudioStudioError.noAudio }
        return [L, R]
    }

    static func buffer(_ ch: [[Float]]) -> AVAudioPCMBuffer {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(ch.count))!
        let n = ch[0].count
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(max(1, n)))!
        b.frameLength = AVAudioFrameCount(n)
        for (c, data) in ch.enumerated() { data.withUnsafeBufferPointer { memcpy(b.floatChannelData![c], $0.baseAddress!, n * 4) } }
        return b
    }

    static func write(_ ch: [[Float]], to url: URL) throws {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: ch.count,
                                       AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 1 << 18
        var pos = 0
        let n = ch[0].count
        while pos < n {
            let k = min(chunk, n - pos)
            let part = ch.map { Array($0[pos..<pos + k]) }
            try f.write(from: buffer(part))
            pos += k
        }
    }

    // MARK: Proceso completo

    static func process(source: URL, fx: AudioFX, progress: @escaping (Double) -> Void = { _ in }) throws -> URL {
        let out = cacheURL(source: source, fx: fx)
        if FileManager.default.fileExists(atPath: out.path) { return out }
        var ch = try decode(source)
        progress(0.15)
        // 1) Quitar ruido
        if fx.denoise > 0.01 {
            if fx.engine == .voice, let iso = makeIsolation() {
                let mixParam = AudioUnitParameterID(0)          // mezcla limpio/original en %
                AudioUnitSetParameter(iso.audioUnit, mixParam, kAudioUnitScope_Global, 0, AudioUnitParameterValue(fx.denoise * 100), 0)
                ch = try render(ch, through: [iso])
            } else {
                ch = ch.map { spectralGate($0, amount: fx.denoise) }
            }
        }
        progress(0.55)
        // 2) Ecualizar y comprimir
        ch = try render(ch, through: chain(fx))
        progress(0.8)
        // 3) Volumen como un podcast (sonoridad integrada) y techo de −1 dB
        let lufs = integratedLoudness(ch)
        if lufs > -70 {
            let gain = Float(pow(10, (fx.loudness - lufs) / 20))
            ch = ch.map { vDSP.multiply(gain, $0) }
        }
        ch = limit(ch, ceiling: pow(10, -1.0 / 20))
        progress(0.95)
        try write(ch, to: out)
        progress(1)
        return out
    }

    /// Ecualizador (paso alto, graves, cuerpo, presencia, aire, eses) y compresor.
    static func chain(_ fx: AudioFX) -> [AVAudioNode] {
        let eq = AVAudioUnitEQ(numberOfBands: 6)
        func band(_ i: Int, _ t: AVAudioUnitEQFilterType, _ f: Float, _ g: Double, _ bw: Float = 1) {
            let b = eq.bands[i]
            b.filterType = t; b.frequency = f; b.gain = Float(g); b.bandwidth = bw; b.bypass = false
        }
        band(0, .highPass, 80, 0, 0.5)
        eq.bands[0].bypass = !fx.highpass
        band(1, .lowShelf, 100, fx.bass)
        band(2, .parametric, 250, fx.body, 1.2)
        band(3, .parametric, 3500, fx.presence, 1.4)
        band(4, .highShelf, 10_000, fx.air)
        band(5, .parametric, 7000, -fx.deess, 0.6)
        var nodes: [AVAudioNode] = [eq]
        if fx.compress > 0.01 {
            let d = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_DynamicsProcessor,
                                              componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
            let comp = AVAudioUnitEffect(audioComponentDescription: d)
            let u = comp.audioUnit
            let c = Float(fx.compress)
            AudioUnitSetParameter(u, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -12 - 18 * c, 0)
            AudioUnitSetParameter(u, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, 12 - 7 * c, 0)
            AudioUnitSetParameter(u, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, 0.005, 0)
            AudioUnitSetParameter(u, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, 0.12, 0)
            AudioUnitSetParameter(u, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, 0, 0)
            nodes.append(comp)
        }
        return nodes
    }

    /// Pasa el sonido por efectos de Apple sin reproducirlo (más rápido que tiempo real) y compensa su retraso.
    static func render(_ ch: [[Float]], through nodes: [AVAudioNode]) throws -> [[Float]] {
        let n = ch[0].count
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        engine.attach(player)
        var prev: AVAudioNode = player
        for node in nodes {
            engine.attach(node)
            engine.connect(prev, to: node, format: fmt)
            prev = node
        }
        engine.connect(prev, to: engine.mainMixerNode, format: fmt)
        try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        try engine.start()
        let latency = nodes.compactMap { ($0 as? AVAudioUnit)?.auAudioUnit.latency }.reduce(0, +)
        let skip = Int((latency * sampleRate).rounded())
        player.scheduleBuffer(buffer(ch), at: nil)
        player.play()
        var out: [[Float]] = [[], []]
        out[0].reserveCapacity(n + skip); out[1].reserveCapacity(n + skip)
        let buf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
        let total = n + skip
        var done = 0
        while done < total {
            let k = AVAudioFrameCount(min(4096, total - done))
            let st = try engine.renderOffline(k, to: buf)
            guard st == .success else {
                if st == .error { throw AudioStudioError.failed("fallo al procesar el sonido") }
                continue
            }
            let got = Int(buf.frameLength)
            for c in 0..<2 { out[c].append(contentsOf: UnsafeBufferPointer(start: buf.floatChannelData![c], count: got)) }
            done += got
        }
        engine.stop()
        return out.map { Array($0.dropFirst(skip).prefix(n)) + [Float](repeating: 0, count: max(0, n - ($0.count - skip))) }
    }

    // MARK: Reducción espectral (para ruido constante: aire acondicionado, zumbido, ventilador)

    static func spectralGate(_ x: [Float], amount: Double) -> [Float] {
        let N = 2048, hop = 512, half = N / 2
        guard x.count > N else { return x }
        let log2n = vDSP_Length(11)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return x }
        defer { vDSP_destroy_fftsetup(setup) }
        // Ventana de raíz de Hann (análisis y síntesis): con solapamiento del 75 % suma constante
        var win = [Float](repeating: 0, count: N)
        for i in 0..<N { win[i] = sqrt(0.5 - 0.5 * cos(2 * .pi * Float(i) / Float(N))) }
        let frames = (x.count - N) / hop + 1
        let padded = x + [Float](repeating: 0, count: N)

        func spectrum(_ f: Int, _ re: inout [Float], _ im: inout [Float]) {
            var frame = [Float](repeating: 0, count: N)
            let s = f * hop
            for i in 0..<N { frame[i] = padded[s + i] * win[i] }
            frame.withUnsafeBufferPointer { fp in
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { ip in
                        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    }
                }
            }
        }
        // 1) Perfil de ruido: media de los tramos más silenciosos
        var energy = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            var e: Float = 0
            padded.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + f * hop, 1, &e, vDSP_Length(N)) }
            energy[f] = e
        }
        let quiet = energy.enumerated().sorted { $0.element < $1.element }.prefix(max(1, frames / 10)).map(\.offset)
        var noise = [Float](repeating: 0, count: half)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        for f in quiet {
            spectrum(f, &re, &im)
            for k in 0..<half { noise[k] += sqrt(re[k] * re[k] + im[k] * im[k]) }
        }
        noise = noise.map { $0 / Float(quiet.count) }
        // 2) Atenuar cada banda según lo que asoma por encima del ruido
        let floorGain = Float(pow(10, -(6 + 24 * amount) / 20))
        let over: Float = 1.2 + Float(amount)
        var gains = [Float](repeating: 1, count: half)
        var out = [Float](repeating: 0, count: padded.count)
        var frame = [Float](repeating: 0, count: N)
        let scale = 1 / Float(4 * N)        // vDSP: ida y vuelta escala ×2N; 4 ventanas solapadas
        for f in 0..<frames {
            spectrum(f, &re, &im)
            var target = [Float](repeating: 1, count: half)
            for k in 0..<half {
                let m = sqrt(re[k] * re[k] + im[k] * im[k]) + 1e-9
                target[k] = max(floorGain, min(1, (m - over * noise[k]) / m))
            }
            // Suavizado en frecuencia y en el tiempo (evita el sonido «de robot»)
            for k in 0..<half {
                let a = target[max(0, k - 1)], b = target[k], c = target[min(half - 1, k + 1)]
                let t = (a + 2 * b + c) / 4
                gains[k] = t > gains[k] ? gains[k] + (t - gains[k]) * 0.6 : gains[k] + (t - gains[k]) * 0.25
            }
            gains[0] = floorGain
            for k in 0..<half { re[k] *= gains[k]; im[k] *= gains[k] }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                    frame.withUnsafeMutableBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half)) }
                    }
                }
            }
            let s = f * hop
            for i in 0..<N { out[s + i] += frame[i] * win[i] * scale * 2 }
        }
        return Array(out.prefix(x.count))
    }

    // MARK: Sonoridad (ITU-R BS.1770, como los medidores de podcast) y limitador

    static func integratedLoudness(_ ch: [[Float]]) -> Double {
        // Filtro K: estante alto (+4 dB) y paso alto (38 Hz), coeficientes para 48 kHz
        func biquad(_ x: [Float], _ b: [Double], _ a: [Double]) -> [Float] {
            var y = [Float](repeating: 0, count: x.count)
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for i in 0..<x.count {
                let xi = Double(x[i])
                let yi = b[0] * xi + b[1] * x1 + b[2] * x2 - a[1] * y1 - a[2] * y2
                x2 = x1; x1 = xi; y2 = y1; y1 = yi
                y[i] = Float(yi)
            }
            return y
        }
        let shelfB = [1.53512485958697, -2.69169618940638, 1.19839281085285], shelfA = [1, -1.69065929318241, 0.73248077421585]
        let hpB = [1.0, -2.0, 1.0], hpA = [1, -1.99004745483398, 0.99007225036621]
        let k = ch.map { biquad(biquad($0, shelfB, shelfA), hpB, hpA) }
        let block = Int(0.4 * sampleRate), step = Int(0.1 * sampleRate)
        guard k[0].count >= block else {
            let ms = k.map { Double(vDSP.meanSquare($0)) }.reduce(0, +)
            return ms > 0 ? -0.691 + 10 * log10(ms) : -100
        }
        var powers: [Double] = []
        var s = 0
        while s + block <= k[0].count {
            var p = 0.0
            for c in k { c.withUnsafeBufferPointer { var m: Float = 0; vDSP_measqv($0.baseAddress! + s, 1, &m, vDSP_Length(block)); p += Double(m) } }
            powers.append(p)
            s += step
        }
        let abs = powers.filter { -0.691 + 10 * log10(max($0, 1e-12)) > -70 }
        guard !abs.isEmpty else { return -100 }
        let rel = -0.691 + 10 * log10(abs.reduce(0, +) / Double(abs.count)) - 10
        let gated = abs.filter { -0.691 + 10 * log10($0) > rel }
        guard !gated.isEmpty else { return -100 }
        return -0.691 + 10 * log10(gated.reduce(0, +) / Double(gated.count))
    }

    /// Limitador con anticipación: nada pasa del techo y sin chasquidos.
    static func limit(_ ch: [[Float]], ceiling: Double) -> [[Float]] {
        let n = ch[0].count
        let look = Int(0.005 * sampleRate)
        let release = Float(1 - exp(-1 / (0.08 * sampleRate)))
        let ceil = Float(ceiling)
        // Pico de los dos canales y ganancia necesaria
        var need = [Float](repeating: 1, count: n)
        for i in 0..<n {
            var p: Float = 0
            for c in ch { p = max(p, abs(c[i])) }
            need[i] = p > ceil ? ceil / p : 1
        }
        // Mínimo en la ventana de anticipación (para bajar antes del pico)
        var g = [Float](repeating: 1, count: n)
        var cur: Float = 1
        var i = n - 1
        var minAhead = [Float](repeating: 1, count: n)
        var m: Float = 1
        var q: [(Int, Float)] = []
        var head = 0
        while i >= 0 {
            while q.count > head, q.last!.1 >= need[i] { q.removeLast() }
            q.append((i, need[i]))
            while q[head].0 > i + look { head += 1 }
            m = q[head].1
            minAhead[i] = m
            i -= 1
        }
        for j in 0..<n {
            let t = minAhead[j]
            cur = t < cur ? t : cur + (t - cur) * release
            g[j] = cur
        }
        return ch.map { vDSP.multiply($0, g) }
    }
}

// MARK: - Caché de pistas procesadas (la línea de tiempo usa la versión limpia)

final class AudioFXStore: ObservableObject, @unchecked Sendable {
    static let shared = AudioFXStore()
    struct Ready { let asset: AVURLAsset; let track: AVAssetTrack; let range: CMTimeRange }
    private let lock = NSLock()
    private var ready: [URL: Ready] = [:]
    /// Progreso de lo que se está limpiando (solo se toca en el hilo principal).
    @Published private(set) var working: [String: Double] = [:]
    private var pending: [String: (URL, AudioFX)] = [:]     // por archivo de origen: lo último pedido
    private var timers: [String: Timer] = [:]

    func key(_ source: URL, _ fx: AudioFX) -> URL { AudioStudio.cacheURL(source: source, fx: fx) }

    /// Pista limpia si ya está hecha; si no, pide prepararla (la línea de tiempo usa el original mientras tanto).
    func track(source: URL, fx: AudioFX) -> Ready? {
        if fx.bypass { return nil }
        let k = key(source, fx)
        lock.lock()
        if let r = ready[k] { lock.unlock(); return r }
        lock.unlock()
        if FileManager.default.fileExists(atPath: k.path) {
            let a = AVURLAsset(url: k)
            if let t = a.tracks(withMediaType: .audio).first {
                let r = Ready(asset: a, track: t, range: t.timeRange)
                lock.lock(); ready[k] = r; lock.unlock()
                return r
            }
        }
        DispatchQueue.main.async { self.request(source: source, fx: fx) }
        return nil
    }

    func isWorking(_ source: URL, _ fx: AudioFX) -> Double? { working[key(source, fx).lastPathComponent] }

    /// Espera a que dejes de mover los deslizadores y procesa solo lo último.
    private func request(source: URL, fx: AudioFX) {
        let sid = source.path
        pending[sid] = (source, fx)
        timers[sid]?.invalidate()
        timers[sid] = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
            guard let self, let (src, f) = self.pending.removeValue(forKey: sid) else { return }
            self.run(source: src, fx: f)
        }
    }

    private func run(source: URL, fx: AudioFX) {
        let id = key(source, fx).lastPathComponent
        guard working[id] == nil else { return }
        working[id] = 0
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try AudioStudio.process(source: source, fx: fx) { v in
                    DispatchQueue.main.async { if self.working[id] != nil { self.working[id] = v } }
                }
            }
            DispatchQueue.main.async {
                self.working[id] = nil
                MainActor.assumeIsolated {
                    switch result {
                    case .success: Project.shared.scheduleRebuild()
                    case .failure(let e): Project.shared.message = "Audio Studio: \(e.localizedDescription)"
                    }
                }
            }
        }
    }

    /// Para pruebas y exportación: procesa ya y deja la pista lista.
    func prepare(source: URL, fx: AudioFX) throws -> Ready? {
        _ = try AudioStudio.process(source: source, fx: fx)
        return track(source: source, fx: fx)
    }
}

// MARK: - Panel Audio Studio (en el inspector del clip)

struct AudioStudioPanel: View {
    @ObservedObject var p: Project
    @ObservedObject var store = AudioFXStore.shared
    let clip: Clip

    private var fx: AudioFX? { clip.audioFX }
    private var source: URL? { p.media.first { $0.id == clip.mediaId }?.url }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { fx != nil }, set: { on in
                p.modifySelected { $0.audioFX = on ? AudioFX.preset("Voz de estudio") : nil }
            })) {
                Label("Audio Studio: voz limpia de estudio", systemImage: "waveform.badge.magnifyingglass").font(.callout.bold())
            }
            if let f = fx {
                Picker("Estilo", selection: Binding(get: { f.preset }, set: { n in
                    p.modifySelected { var x = AudioFX.preset(n); x.engine = $0.audioFX?.engine ?? .voice; $0.audioFX = x }
                })) { ForEach(AudioFX.presetNames, id: \.self) { Text($0).tag($0) } }
                Picker("Quitar ruido con", selection: bind(\.engine)) {
                    ForEach(AudioFX.Engine.allCases) { e in
                        Text(e.name + (e == .voice && !AudioStudio.voiceIsolationAvailable ? " (no disponible)" : "")).tag(e)
                    }
                }
                slider("Quitar ruido", \.denoise, 0...1, pct: true)
                slider("Graves", \.bass, -6...6)
                slider("Cuerpo («caja»)", \.body, -8...4)
                slider("Claridad", \.presence, -4...8)
                slider("Brillo", \.air, -4...6)
                slider("Suavizar eses", \.deess, 0...8)
                slider("Compresión", \.compress, 0...1, pct: true)
                Picker("Volumen final", selection: bind(\.loudness)) {
                    Text("Podcast / YouTube (−16 LUFS)").tag(-16.0)
                    Text("Instagram, TikTok (−14 LUFS)").tag(-14.0)
                    Text("Televisión (−23 LUFS)").tag(-23.0)
                }
                Toggle(isOn: Binding(get: { f.bypass }, set: { v in p.modifySelected { $0.audioFX?.bypass = v } })) {
                    Text("Escuchar el original (comparar A/B)")
                }
                if let src = source {
                    if let prog = store.isWorking(src, f) {
                        HStack { ProgressView(value: prog).frame(width: 120); Text("Limpiando el audio…").font(.caption) }
                    } else if !f.bypass {
                        Text("✓ Listo: se oye la versión limpia").font(.caption).foregroundStyle(.green)
                    }
                }
                Text("El original no se toca: CreAnk-Te crea una versión limpia aparte y la usa al reproducir y al exportar.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<AudioFX, T>) -> Binding<T> {
        Binding(get: { fx![keyPath: kp] }, set: { v in
            p.modifySelected { if $0.audioFX != nil { $0.audioFX![keyPath: kp] = v; $0.audioFX!.preset = "Personalizado" } }
        })
    }

    private func slider(_ name: String, _ kp: WritableKeyPath<AudioFX, Double>, _ r: ClosedRange<Double>, pct: Bool = false) -> some View {
        HStack {
            Text(name).font(.caption).frame(width: 110, alignment: .leading)
            Slider(value: bind(kp), in: r, onEditingChanged: { $0 ? p.beginLive() : p.endLive() })
            Text(pct ? "\(Int((fx![keyPath: kp] * 100).rounded())) %" : String(format: "%+.1f dB", fx![keyPath: kp]))
                .font(.caption.monospacedDigit()).frame(width: 56, alignment: .trailing)
        }
    }
}
