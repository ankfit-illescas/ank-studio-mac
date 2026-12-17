import Foundation
import AVFoundation
import AppKit
import CoreMedia
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Utilidades de tiempo

func cm(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 60000) }

/// Código de tiempo HH:MM:SS:FF (o mm:ss en formato corto).
func tc(_ value: Double, fps: Int, short: Bool = false) -> String {
    let s = max(0, value.isFinite ? value : 0)
    let f = max(1, fps)
    let total = Int((s * Double(f) + 1e-6).rounded(.down))
    let fr = total % f
    let secs = total / f
    let h = secs / 3600, m = (secs / 60) % 60, sec = secs % 60
    if short {
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
    return String(format: "%02d:%02d:%02d:%02d", h, m, sec, fr)
}

// MARK: - Medios

struct MediaItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var path: String
    var name: String
    var duration: Double = 0
    var hasVideo = false
    var hasAudio = false
    var width: Double = 0
    var height: Double = 0
    var fps: Double = 0
    var isStill = false
    var url: URL { URL(fileURLWithPath: path) }
}

extension MediaItem {
    enum CodingKeys: String, CodingKey {
        case id, path, name, duration, hasVideo, hasAudio, width, height, fps, isStill
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        name = try c.decode(String.self, forKey: .name)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        hasVideo = try c.decodeIfPresent(Bool.self, forKey: .hasVideo) ?? false
        hasAudio = try c.decodeIfPresent(Bool.self, forKey: .hasAudio) ?? false
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? 0
        isStill = try c.decodeIfPresent(Bool.self, forKey: .isStill) ?? false
    }
}

/// Pistas ya cargadas de un archivo, listas para montar en la composición.
struct LoadedMedia {
    let asset: AVURLAsset
    var video: AVAssetTrack?
    var audio: AVAssetTrack?
    var transform: CGAffineTransform = .identity
    var naturalSize: CGSize = .zero
    var videoRange: CMTimeRange = .zero
    var audioRange: CMTimeRange = .zero
    init(asset: AVURLAsset) { self.asset = asset }
}

struct LoadError: LocalizedError {
    var errorDescription: String?
}

enum MediaLoader {
    static func isImage(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .image)
    }

    static func load(_ url: URL, id: UUID? = nil, name: String? = nil) async throws -> (MediaItem, LoadedMedia) {
        if isImage(url) {
            let mov = try await StillMaker.make(url)
            var (item, lm) = try await loadAV(mov, id: id, name: name ?? url.deletingPathExtension().lastPathComponent)
            item.path = url.path
            item.isStill = true
            item.fps = 30
            return (item, lm)
        }
        return try await loadAV(url, id: id, name: name)
    }

    private static func loadAV(_ url: URL, id: UUID?, name: String?) async throws -> (MediaItem, LoadedMedia) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let dur = try await asset.load(.duration).seconds
        let vts = try await asset.loadTracks(withMediaType: .video)
        let ats = try await asset.loadTracks(withMediaType: .audio)
        var item = MediaItem(path: url.path, name: name ?? url.deletingPathExtension().lastPathComponent)
        if let id { item.id = id }
        item.duration = dur.isFinite ? dur : 0
        var lm = LoadedMedia(asset: asset)
        if let v = vts.first {
            let (ns, pt, fr, tr) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
            let r = CGRect(origin: .zero, size: ns).applying(pt)
            item.hasVideo = true
            item.width = Double(abs(r.width))
            item.height = Double(abs(r.height))
            item.fps = Double(fr)
            lm.video = v
            lm.transform = pt
            lm.naturalSize = ns
            lm.videoRange = tr
        }
        if let a = ats.first {
            item.hasAudio = true
            lm.audio = a
            lm.audioRange = try await a.load(.timeRange)
        }
        guard item.hasVideo || item.hasAudio, item.duration > 0 else {
            throw LoadError(errorDescription: "no tiene vídeo ni audio que se pueda usar")
        }
        return (item, lm)
    }
}

// MARK: - Fotos

/// Convierte una foto en un vídeo fijo (ligerísimo) para poder montarla en la línea de tiempo.
enum StillMaker {
    static let seconds = 300

    static func cacheDir() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ANK Studio/Fotos", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func make(_ url: URL) async throws -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = Insecure.MD5.hash(data: Data("\(url.path)|\(mtime)|v1".utf8)).map { String(format: "%02x", $0) }.joined()
        let out = try cacheDir().appendingPathComponent(key + ".mov")
        if FileManager.default.fileExists(atPath: out.path) { return out }

        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3840
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            throw LoadError(errorDescription: "no se pudo leer la imagen")
        }
        let w = max(2, img.width & ~1), h = max(2, img.height & ~1)

        var pbOut: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pbOut)
        guard let pb = pbOut else { throw LoadError(errorDescription: "sin memoria para la imagen") }
        CVPixelBufferLockBaseAddress(pb, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        let tmp = out.deletingPathExtension().appendingPathExtension("tmp.mov")
        try? FileManager.default.removeItem(at: tmp)
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoExpectedSourceFrameRateKey: 1,
                AVVideoAverageBitRateKey: 40_000_000
            ]
        ])
        input.expectsMediaDataInRealTime = false
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? LoadError(errorDescription: "no se pudo preparar la foto") }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<seconds {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            ad.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? LoadError(errorDescription: "no se pudo convertir la foto")
        }
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}

// MARK: - Forma de onda

enum Waveform {
    static let perSecond = 100

    /// Picos de audio (0…1), 100 por segundo.
    static func peaks(url: URL) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let sr = 8000
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: sr
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(out) else { return [] }
        reader.add(out)
        guard reader.startReading() else { return [] }
        let per = sr / perSecond
        var result: [Float] = []
        var curMax: Int32 = 0
        var n = 0
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let len = CMBlockBufferGetDataLength(bb)
            guard len > 1 else { continue }
            var data = [Int16](repeating: 0, count: len / 2)
            let st = data.withUnsafeMutableBytes { raw -> OSStatus in
                CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: (len / 2) * 2, destination: raw.baseAddress!)
            }
            guard st == noErr else { continue }
            for v in data {
                let a = abs(Int32(v))
                if a > curMax { curMax = a }
                n += 1
                if n == per {
                    result.append(Float(curMax) / 32768)
                    curMax = 0
                    n = 0
                }
            }
        }
        if n > 0 { result.append(Float(curMax) / 32768) }
        return result
    }
}

// MARK: - Caché de miniaturas y ondas

@MainActor
final class MediaCache: ObservableObject {
    @Published var thumbs: [UUID: [NSImage]] = [:]
    var thumbStep: [UUID: Double] = [:]
    @Published var waves: [UUID: [Float]] = [:]
    @Published var posters: [UUID: NSImage] = [:]

    func clear() {
        thumbs = [:]; thumbStep = [:]; waves = [:]; posters = [:]
    }

    func generate(item: MediaItem, asset: AVURLAsset) {
        let id = item.id
        let dur = item.duration
        let url = item.url
        if item.hasVideo {
            Task {
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 192, height: 192)
                let tol = CMTime(seconds: 0.4, preferredTimescale: 600)
                gen.requestedTimeToleranceBefore = tol
                gen.requestedTimeToleranceAfter = tol
                let count = max(1, min(300, Int(dur / 0.5)))
                let step = dur / Double(count)
                var imgs: [NSImage] = []
                for i in 0..<count {
                    let t = cm(min(max(0, dur - 0.05), Double(i) * step + step / 2))
                    if let r = try? await gen.image(at: t) {
                        imgs.append(NSImage(cgImage: r.image, size: .zero))
                    } else if let last = imgs.last {
                        imgs.append(last)
                    }
                    if i == 0, let f = imgs.first { self.posters[id] = f }
                    if i % 12 == 11 || i == count - 1 {
                        self.thumbStep[id] = step
                        self.thumbs[id] = imgs
                    }
                }
            }
        }
        if item.hasAudio {
            Task.detached(priority: .utility) {
                var peaks = await Waveform.peaks(url: url)
                // Normaliza: así se ve bien la onda aunque el audio esté bajo
                if let mx = peaks.max(), mx > 0.005 {
                    let k = min(1 / mx, 10)
                    peaks = peaks.map { min(1, $0 * k) }
                }
                let final = peaks
                await MainActor.run { self.waves[id] = final }
            }
        }
    }
}
