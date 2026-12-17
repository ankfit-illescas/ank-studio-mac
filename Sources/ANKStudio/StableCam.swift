import Foundation
import AVFoundation
import CoreImage
import CryptoKit

// MARK: - Stable Cam · modelo
//
// Convenciones (documentadas y probadas):
// • Coordenadas de análisis: píxeles de la imagen reducida ya orientada como se ve, origen arriba-izquierda, y hacia abajo.
// • M(t) lleva puntos del fotograma anterior al actual (movimiento del contenido).
// • P(0) = identidad, P(t) = M(t) · P(t−1): lleva el fotograma de referencia al actual.
// • S(t) = trayectoria deseada. Corrección C(t) = S(t) · P(t)⁻¹ (lleva la imagen actual a su destino).
//   Si el contenido se desplaza 10 px a la derecha y el objetivo está quieto, C lo mueve 10 px a la izquierda.

enum StabResult: String, Codable, CaseIterable, Identifiable {
    case smooth, fixed
    var id: String { rawValue }
    var name: String { self == .smooth ? "Movimiento suave" : "Cámara fija" }
}

enum StabMethod: String, Codable, CaseIterable, Identifiable {
    case auto, position, similarity
    var id: String { rawValue }
    var name: String {
        switch self {
        case .auto: return "Automático (conservador)"
        case .position: return "Solo posición"
        case .similarity: return "Similitud (posición, giro y escala)"
        }
    }
}

enum StabFraming: String, Codable, CaseIterable, Identifiable {
    case stabilizeOnly, crop, cropZoom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .stabilizeOnly: return "Solo estabilizar"
        case .crop: return "Recortar"
        case .cropZoom: return "Recortar y ampliar"
        }
    }
}

struct StabConfig: Codable, Equatable {
    var version = 1
    var presetName = "ANKFIT Acción"
    var result: StabResult = .smooth
    var smoothness = 20.0
    var maxZoom = 1.08
    var method: StabMethod = .similarity
    var framing: StabFraming = .cropZoom
    var preserveScale = true
    var detailed = false
    var excludeOn = false
    var exX = 0.35, exY = 0.15, exW = 0.3, exH = 0.75
    /// Clave del análisis guardado (nil = sin analizar o hay que analizar de nuevo).
    var analysisKey: String?

    static let presetNames = ["ANKFIT Acción", "Caminando con móvil", "Paneo lateral", "Entrevista fija", "Arquitectura y máquinas"]

    static func preset(_ name: String, keeping base: StabConfig) -> StabConfig {
        var c = base
        c.presetName = name
        switch name {
        case "ANKFIT Acción": c.result = .smooth; c.method = .similarity; c.smoothness = 20; c.maxZoom = 1.08; c.preserveScale = true
        case "Caminando con móvil": c.result = .smooth; c.method = .similarity; c.smoothness = 35; c.maxZoom = 1.12; c.preserveScale = true
        case "Paneo lateral": c.result = .smooth; c.method = .position; c.smoothness = 15; c.maxZoom = 1.05
        case "Entrevista fija": c.result = .fixed; c.method = .similarity; c.maxZoom = 1.10
        case "Arquitectura y máquinas": c.result = .smooth; c.method = .similarity; c.smoothness = 20; c.maxZoom = 1.06
        default: break
        }
        return c
    }

    /// Lo que obliga a analizar de nuevo (el resto reutiliza el seguimiento).
    func analysisSignature() -> String {
        "m\(method.rawValue)|d\(detailed)|x\(excludeOn ? "\(exX),\(exY),\(exW),\(exH)" : "no")"
    }
}

/// Movimiento de similitud: x' = a·x − b·y + tx ; y' = b·x + a·y + ty
struct Sim: Codable, Equatable {
    var a = 1.0, b = 0.0, tx = 0.0, ty = 0.0
    static let identity = Sim()

    func apply(_ x: Double, _ y: Double) -> (Double, Double) { (a * x - b * y + tx, b * x + a * y + ty) }

    /// self · o (primero o, después self)
    func compose(_ o: Sim) -> Sim {
        Sim(a: a * o.a - b * o.b, b: b * o.a + a * o.b,
            tx: a * o.tx - b * o.ty + tx, ty: b * o.tx + a * o.ty + ty)
    }

    var inverse: Sim {
        let d = a * a + b * b
        guard d > 1e-12 else { return .identity }
        let ia = a / d, ib = -b / d
        return Sim(a: ia, b: ib, tx: -(ia * tx - ib * ty), ty: -(ib * tx + ia * ty))
    }

    var scale: Double { hypot(a, b) }
    var angle: Double { atan2(b, a) }

    /// Parámetros alrededor de un centro c: desplazamiento del centro, ángulo y log de escala.
    func params(cx: Double, cy: Double) -> (dx: Double, dy: Double, ang: Double, ls: Double) {
        let (px, py) = apply(cx, cy)
        return (px - cx, py - cy, angle, log(max(1e-6, scale)))
    }

    static func from(dx: Double, dy: Double, ang: Double, ls: Double, cx: Double, cy: Double) -> Sim {
        let s = exp(ls)
        let a = s * cos(ang), b = s * sin(ang)
        // x' = R·s·(x − c) + c + d
        return Sim(a: a, b: b, tx: cx + dx - (a * cx - b * cy), ty: cy + dy - (b * cx + a * cy))
    }
}

struct StabFrame: Codable {
    var t: Double         // tiempo real de la fuente (s)
    var m: Sim            // del fotograma anterior a este
    var conf: Double      // 0…1
    var cut: Bool
    var points: Int       // zonas válidas
}

struct StabTracking: Codable {
    var version = 1
    var key: String
    var width: Int
    var height: Int
    var frames: [StabFrame]
}

struct StabResolved {
    let width: Int
    let height: Int
    let times: [Double]
    let transforms: [Sim]        // transformación final (corrección + ampliación) en px de análisis
    let zoom: Double             // ampliación efectiva máxima
    let requested: Double        // límite pedido
    let reducedFrames: Int       // fotogramas con corrección reducida para respetar el límite
    let lowConfidence: Int
    let cuts: Int
    let cropScale: Double?       // modo Recortar: fracción visible

    /// Transformación para un instante de la fuente (interpolada).
    func transform(at t: Double) -> Sim {
        guard !times.isEmpty else { return .identity }
        if t <= times[0] { return transforms[0] }
        if t >= times[times.count - 1] { return transforms[times.count - 1] }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        let u = (t - times[lo]) / max(1e-9, times[hi] - times[lo])
        let A = transforms[lo], B = transforms[hi]
        return Sim(a: A.a + (B.a - A.a) * u, b: A.b + (B.b - A.b) * u, tx: A.tx + (B.tx - A.tx) * u, ty: A.ty + (B.ty - A.ty) * u)
    }
}

// MARK: - Análisis

enum StabAnalyzer {
    struct Gray {
        let w: Int
        let h: Int
        var p: [Float]
        func half() -> Gray {
            let w2 = w / 2, h2 = h / 2
            var q = [Float](repeating: 0, count: w2 * h2)
            for y in 0..<h2 {
                for x in 0..<w2 {
                    let i = (2 * y) * w + 2 * x
                    q[y * w2 + x] = (p[i] + p[i + 1] + p[i + w] + p[i + w + 1]) * 0.25
                }
            }
            return Gray(w: w2, h: h2, p: q)
        }
    }

    /// Busca dónde está en `cur` el parche de `prev` centrado en (cx, cy). Devuelve desplazamiento subpíxel y calidad.
    static func match(_ prev: Gray, _ cur: Gray, cx: Int, cy: Int, half: Int, search: Int, gx: Int, gy: Int,
                      exhaustive: Bool = false)
        -> (dx: Double, dy: Double, best: Float, ratio: Float)? {
        let w = prev.w, h = prev.h
        guard cx - half >= 0, cy - half >= 0, cx + half < w, cy + half < h else { return nil }
        let side = 2 * search + 1
        var sads = [Float](repeating: .infinity, count: side * side)
        var best: Float = .infinity, bi = 0, bj = 0
        prev.p.withUnsafeBufferPointer { P in
            cur.p.withUnsafeBufferPointer { C in
                for j in -search...search {
                    let oy = cy + gy + j
                    guard oy - half >= 0, oy + half < h else { continue }
                    for i in -search...search {
                        let ox = cx + gx + i
                        guard ox - half >= 0, ox + half < w else { continue }
                        var s: Float = 0
                        for yy in -half...half {
                            let rp = (cy + yy) * w + cx
                            let rc = (oy + yy) * w + ox
                            for xx in -half...half { s += abs(P[rp + xx] - C[rc + xx]) }
                            if !exhaustive && s > best { break }   // atajo (la unicidad solo se mide en modo completo)
                        }
                        sads[(j + search) * side + (i + search)] = s
                        if s < best { best = s; bi = i; bj = j }
                    }
                }
            }
        }
        guard best.isFinite else { return nil }
        // Segundo mejor lejos del óptimo (unicidad)
        var second: Float = .infinity
        for j in 0..<side {
            for i in 0..<side where abs(i - (bi + search)) > 1 || abs(j - (bj + search)) > 1 {
                second = min(second, sads[j * side + i])
            }
        }
        // Ajuste subpíxel en V (adecuado para suma de diferencias absolutas; la parábola sesga hacia el píxel entero)
        func sub(_ l: Float, _ c: Float, _ r: Float) -> Double {
            guard l.isFinite, r.isFinite else { return 0 }
            let d = max(l, r) - c
            return d > 1e-6 ? Double(0.5 * (l - r) / d) : 0
        }
        let ci = bi + search, cj = bj + search
        let sx = (ci > 0 && ci < side - 1) ? sub(sads[cj * side + ci - 1], best, sads[cj * side + ci + 1]) : 0
        let sy = (cj > 0 && cj < side - 1) ? sub(sads[(cj - 1) * side + ci], best, sads[(cj + 1) * side + ci]) : 0
        return (Double(gx + bi) + max(-0.5, min(0.5, sx)), Double(gy + bj) + max(-0.5, min(0.5, sy)), best,
                second.isFinite && second > 0 ? best / second : 1)
    }

    static func stdDev(_ g: Gray, cx: Int, cy: Int, half: Int) -> Float {
        var s: Float = 0, s2: Float = 0, n: Float = 0
        for y in (cy - half)...(cy + half) {
            for x in (cx - half)...(cx + half) {
                let v = g.p[y * g.w + x]
                s += v; s2 += v * v; n += 1
            }
        }
        let m = s / n
        return sqrt(max(0, s2 / n - m * m))
    }

    /// Movimiento global entre dos fotogramas (robusto: una aportación por zona, RANSAC, ida y vuelta).
    static func estimate(_ prev: Gray, _ cur: Gray, cfg: StabConfig, prevHalf: Gray, curHalf: Gray)
        -> (m: Sim, conf: Double, valid: Int, cells: Int, meanDiff: Double, raw: Int) {
        let cols = cfg.detailed ? 12 : 8, rows = cfg.detailed ? 8 : 5
        let w = prev.w, h = prev.h
        let half = max(6, min(w, h) / 30)
        var pts: [(Double, Double, Double, Double)] = []
        var cells = 0
        for r in 0..<rows {
            for c in 0..<cols {
                let cx = Int((0.1 + 0.8 * (Double(c) + 0.5) / Double(cols)) * Double(w))
                let cy = Int((0.1 + 0.8 * (Double(r) + 0.5) / Double(rows)) * Double(h))
                if cfg.excludeOn {
                    let u = Double(cx) / Double(w), v = Double(cy) / Double(h)
                    if u >= cfg.exX && u <= cfg.exX + cfg.exW && v >= cfg.exY && v <= cfg.exY + cfg.exH { continue }
                }
                cells += 1
                guard stdDev(prev, cx: cx, cy: cy, half: half) > 4 else { continue }   // poca textura
                // Grueso (mitad de resolución) y fino
                guard let coarse = match(prevHalf, curHalf, cx: cx / 2, cy: cy / 2, half: max(5, half / 2), search: 12, gx: 0, gy: 0,
                                         exhaustive: true),
                      coarse.ratio < 0.85 else { continue }
                guard let fine = match(prev, cur, cx: cx, cy: cy, half: half, search: 2,
                                       gx: Int((coarse.dx * 2).rounded()), gy: Int((coarse.dy * 2).rounded())) else { continue }
                // Comprobación de vuelta
                let bx = cx + Int(fine.dx.rounded()), by = cy + Int(fine.dy.rounded())
                guard let back = match(cur, prev, cx: bx, cy: by, half: half, search: 2,
                                       gx: -Int(fine.dx.rounded()), gy: -Int(fine.dy.rounded())) else { continue }
                let fbx = Double(bx - cx) + back.dx
                let fby = Double(by - cy) + back.dy
                guard hypot(fbx, fby) < 1.2 else { continue }
                pts.append((Double(cx), Double(cy), Double(cx) + fine.dx, Double(cy) + fine.dy))
            }
        }
        // Diferencia media de apariencia (para detectar cortes)
        var diff: Double = 0
        let step = 4
        var nd = 0
        for i in stride(from: 0, to: prevHalf.p.count, by: step) { diff += Double(abs(prevHalf.p[i] - curHalf.p[i])); nd += 1 }
        diff /= Double(max(1, nd))
        guard pts.count >= 3 else { return (.identity, 0, pts.count, cells, diff, pts.count) }

        // Solo posición: mediana robusta
        func positionModel(_ p: [(Double, Double, Double, Double)]) -> (Sim, Int) {
            let dxs = p.map { $0.2 - $0.0 }.sorted(), dys = p.map { $0.3 - $0.1 }.sorted()
            let mx = dxs[dxs.count / 2], my = dys[dys.count / 2]
            let inl = p.filter { abs($0.2 - $0.0 - mx) < 1.5 && abs($0.3 - $0.1 - my) < 1.5 }
            guard !inl.isEmpty else { return (Sim(tx: mx, ty: my), 0) }
            let ax = inl.map { $0.2 - $0.0 }.reduce(0, +) / Double(inl.count)
            let ay = inl.map { $0.3 - $0.1 }.reduce(0, +) / Double(inl.count)
            return (Sim(tx: ax, ty: ay), inl.count)
        }
        func lsq(_ p: [(Double, Double, Double, Double)]) -> Sim {
            let n = Double(p.count)
            let px = p.map(\.0).reduce(0, +) / n, py = p.map(\.1).reduce(0, +) / n
            let qx = p.map(\.2).reduce(0, +) / n, qy = p.map(\.3).reduce(0, +) / n
            var num1 = 0.0, num2 = 0.0, den = 0.0
            for (x, y, u, v) in p {
                let a1 = x - px, b1 = y - py, a2 = u - qx, b2 = v - qy
                num1 += a1 * a2 + b1 * b2
                num2 += a1 * b2 - b1 * a2
                den += a1 * a1 + b1 * b1
            }
            guard den > 1e-6 else { return Sim(tx: qx - px, ty: qy - py) }
            let a = num1 / den, b = num2 / den
            return Sim(a: a, b: b, tx: qx - (a * px - b * py), ty: qy - (b * px + a * py))
        }
        func err(_ s: Sim, _ q: (Double, Double, Double, Double)) -> Double {
            let (x, y) = s.apply(q.0, q.1)
            return hypot(x - q.2, y - q.3)
        }

        let (pos, posInl) = positionModel(pts)
        var model = pos
        var inliers = posInl
        if cfg.method != .position && pts.count >= 6 {
            var seed: UInt64 = 0x2545F4914F6CDD1D
            func rand(_ n: Int) -> Int {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Int((seed >> 33) % UInt64(n))
            }
            var bestS = pos, bestN = 0
            for _ in 0..<80 {
                let i = rand(pts.count)
                var j = rand(pts.count)
                if j == i { j = (i + 1) % pts.count }
                let s = lsq([pts[i], pts[j]])
                let n = pts.filter { err(s, $0) < 1.2 }.count
                if n > bestN { bestN = n; bestS = s }
            }
            let inl = pts.filter { err(bestS, $0) < 1.2 }
            if inl.count >= 4 {
                let s = lsq(inl)
                let okScale = s.scale > 0.85 && s.scale < 1.18
                let okRot = abs(s.angle) < 12 * .pi / 180
                // Automático: solo usa similitud si mejora claramente a la posición
                let better = cfg.method == .similarity ? inl.count >= posInl : inl.count >= posInl + max(2, pts.count / 10)
                if okScale && okRot && better {
                    model = s
                    inliers = inl.count
                }
            }
        }
        let frac = Double(inliers) / Double(max(1, cells))
        let conf = min(1, frac * 1.6) * (inliers >= 4 ? 1 : 0.3)
        return (model, conf, inliers, cells, diff, pts.count)
    }

    static func key(path: String, range: ClosedRange<Double>, cfg: StabConfig) -> String {
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
        let raw = "v1|\(path)|\(mtime)|\(String(format: "%.3f-%.3f", range.lowerBound, range.upperBound))|\(cfg.analysisSignature())"
        return Insecure.MD5.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CreAnk-Te/Estabilizador", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Analiza el tramo [range] (tiempo de la fuente). Lanza CancellationError si se cancela (no guarda nada parcial).
    static func analyze(_ lm: LoadedMedia, range: ClosedRange<Double>, cfg: StabConfig, key: String,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> StabTracking {
        guard let track = lm.video else { throw LoadError(errorDescription: "el clip no tiene vídeo") }
        let r = CGRect(origin: .zero, size: lm.naturalSize).applying(lm.transform)
        let dw = abs(r.width), dh = abs(r.height)
        let sc = min(1, 480 / max(dw, dh))
        let W = max(32, Int(dw * sc) & ~1), H = max(32, Int(dh * sc) & ~1)
        let fit = CompositionBuilder.fit(lm, CGFloat(W), CGFloat(H))

        let reader = try AVAssetReader(asset: lm.asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        reader.timeRange = CMTimeRange(start: cm(max(0, range.lowerBound)), end: cm(range.upperBound))
        guard reader.startReading() else { throw reader.error ?? LoadError(errorDescription: "no se pudo leer el vídeo") }

        let ctx = ANKCompositor.ciContext
        var bgra = [UInt8](repeating: 0, count: W * H * 4)
        var frames: [StabFrame] = []
        var prev: StabAnalyzer.Gray?
        var prevHalf: StabAnalyzer.Gray?
        let span = max(0.001, range.upperBound - range.lowerBound)
        while let sb = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            let ph = CGFloat(CVPixelBufferGetHeight(pb))
            let flipSrc = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: ph)
            let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))
            let img = CIImage(cvPixelBuffer: pb).transformed(by: flipSrc.concatenating(fit).concatenating(flipOut))
            bgra.withUnsafeMutableBytes { raw in
                ctx.render(img, toBitmap: raw.baseAddress!, rowBytes: W * 4, bounds: CGRect(x: 0, y: 0, width: W, height: H),
                           format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            }
            var g = [Float](repeating: 0, count: W * H)
            for i in 0..<(W * H) {
                let o = i * 4
                g[i] = 0.0722 * Float(bgra[o]) + 0.7152 * Float(bgra[o + 1]) + 0.2126 * Float(bgra[o + 2])
            }
            let gray = StabAnalyzer.Gray(w: W, h: H, p: g)
            let gh = gray.half()
            if let p = prev, let ph2 = prevHalf {
                let e = estimate(p, gray, cfg: cfg, prevHalf: ph2, curHalf: gh)
                // Corte: cambia mucho la apariencia y se pierden las correspondencias (un flash conserva las zonas)
                let cut = e.meanDiff > 28 && Double(e.valid) < Double(max(1, e.cells)) * 0.25
                frames.append(StabFrame(t: t, m: cut ? .identity : e.m, conf: cut ? 0 : e.conf, cut: cut, points: e.valid))
                if ProcessInfo.processInfo.environment["ANK_STAB_DEBUG"] != nil, frames.count < 14 {
                    print(String(format: "  f%d zonas %d/%d válidas %d inliers %d → tx %.2f ty %.2f a %.4f b %.4f dif %.1f",
                                 frames.count - 1, e.raw, e.cells, e.raw, e.valid, e.m.tx, e.m.ty, e.m.a, e.m.b, e.meanDiff))
                }
            } else {
                frames.append(StabFrame(t: t, m: .identity, conf: 1, cut: true, points: 0))
            }
            prev = gray
            prevHalf = gh
            progress(min(1, (t - range.lowerBound) / span))
        }
        if reader.status == .failed { throw reader.error ?? LoadError(errorDescription: "error al leer el vídeo") }
        try Task.checkCancellation()
        return StabTracking(key: key, width: W, height: H, frames: frames)
    }
}

// MARK: - Trayectoria y encuadre

enum StabSolver {
    static func resolve(_ tr: StabTracking, _ cfg: StabConfig) -> StabResolved {
        let W = Double(tr.width), H = Double(tr.height)
        let cx = W / 2, cy = H / 2
        let n = tr.frames.count
        guard n > 0 else {
            return StabResolved(width: tr.width, height: tr.height, times: [], transforms: [], zoom: 1, requested: cfg.maxZoom,
                                reducedFrames: 0, lowConfidence: 0, cuts: 0, cropScale: nil)
        }
        let times = tr.frames.map(\.t)
        // Trayectoria medida P y segmentos (cortes)
        var P = [Sim](repeating: .identity, count: n)
        var seg = [Int](repeating: 0, count: n)
        var s = 0
        for i in 0..<n {
            let f = tr.frames[i]
            if i == 0 || f.cut { if i > 0 { s += 1 }; P[i] = .identity } else {
                // Confianza baja: se reduce poco a poco el movimiento aplicado (huecos breves)
                var m = f.m
                if f.conf < 0.25 { m = .identity }
                P[i] = m.compose(P[i - 1])
            }
            seg[i] = s
        }
        var pp = P.map { $0.params(cx: cx, cy: cy) }
        // Ángulo continuo
        for i in 1..<max(1, n) where seg[i] == seg[i - 1] {
            var d = pp[i].ang - pp[i - 1].ang
            while d > .pi { pp[i].ang -= 2 * .pi; d -= 2 * .pi }
            while d < -.pi { pp[i].ang += 2 * .pi; d += 2 * .pi }
        }
        // Trayectoria objetivo S
        var S = P
        let radius = cfg.smoothness / 100 * 1.75
        if cfg.result == .fixed {
            var i = 0
            while i < n {
                var j = i
                while j + 1 < n && seg[j + 1] == seg[i] { j += 1 }
                // Referencia: el fotograma de más confianza cerca del centro del tramo
                let mid = (i + j) / 2
                var ref = mid, bestScore = -1.0
                for k in i...j {
                    let score = tr.frames[k].conf - abs(Double(k - mid)) / Double(max(1, j - i)) * 0.5
                    if score > bestScore { bestScore = score; ref = k }
                }
                for k in i...j {
                    var tgt = pp[ref]
                    if cfg.preserveScale { tgt.ls = pp[k].ls }
                    S[k] = Sim.from(dx: tgt.dx, dy: tgt.dy, ang: tgt.ang, ls: tgt.ls, cx: cx, cy: cy)
                }
                i = j + 1
            }
        } else if radius > 1e-4 {
            let sigma = radius / 2
            for i in 0..<n {
                var w = 0.0, dx = 0.0, dy = 0.0, an = 0.0, ls = 0.0
                var k = i
                while k >= 0 && seg[k] == seg[i] && times[i] - times[k] <= radius { k -= 1 }
                var j = k + 1
                while j < n && seg[j] == seg[i] && times[j] - times[i] <= radius {
                    let d = times[j] - times[i]
                    let ww = exp(-d * d / (2 * sigma * sigma)) * max(0.05, tr.frames[j].conf)
                    w += ww; dx += ww * pp[j].dx; dy += ww * pp[j].dy; an += ww * pp[j].ang; ls += ww * pp[j].ls
                    j += 1
                }
                guard w > 0 else { continue }
                let target = (dx / w, dy / w, an / w, cfg.preserveScale ? pp[i].ls : ls / w)
                S[i] = Sim.from(dx: target.0, dy: target.1, ang: target.2, ls: target.3, cx: cx, cy: cy)
            }
        }
        // Corrección C = S · P⁻¹
        var C = (0..<n).map { S[$0].compose(P[$0].inverse) }

        // ¿Qué ampliación hace falta para que no se vean bordes vacíos?
        func needZoom(_ c: Sim) -> Double {
            let inv = c.inverse
            func ok(_ z: Double) -> Bool {
                let hw = W / 2 / z, hh = H / 2 / z
                for (x, y) in [(cx - hw, cy - hh), (cx + hw, cy - hh), (cx + hw, cy + hh), (cx - hw, cy + hh)] {
                    let (u, v) = inv.apply(x, y)
                    if u < -1e-6 || v < -1e-6 || u > W + 1e-6 || v > H + 1e-6 { return false }
                }
                return true
            }
            if ok(1) { return 1 }
            var lo = 1.0, hi = 4.0
            if !ok(hi) { return hi }
            for _ in 0..<20 { let m = (lo + hi) / 2; if ok(m) { hi = m } else { lo = m } }
            return hi
        }
        func scaled(_ c: Sim, _ l: Double) -> Sim {
            let p = c.params(cx: cx, cy: cy)
            return Sim.from(dx: p.dx * l, dy: p.dy * l, ang: p.ang * l, ls: p.ls * l, cx: cx, cy: cy)
        }
        var reduced = 0
        var zoom = 1.0
        var cropScale: Double?
        if cfg.framing != .stabilizeOnly {
            let limit = max(1, cfg.maxZoom)
            var lam = [Double](repeating: 1, count: n)
            for i in 0..<n where needZoom(C[i]) > limit + 1e-6 {
                var lo = 0.0, hi = 1.0
                for _ in 0..<16 { let m = (lo + hi) / 2; if needZoom(scaled(C[i], m)) <= limit { lo = m } else { hi = m } }
                lam[i] = lo
                reduced += 1
            }
            if reduced > 0 {
                // Suaviza la reducción para que no haya saltos (nunca por encima de lo permitido)
                let win = max(1, Int(0.2 * Double(n) / max(0.001, (times.last! - times.first!))))
                var mn = lam
                for i in 0..<n {
                    var m = 1.0
                    for k in max(0, i - win)...min(n - 1, i + win) where seg[k] == seg[i] { m = min(m, lam[k]) }
                    mn[i] = m
                }
                for i in 0..<n { C[i] = scaled(C[i], mn[i]) }
            }
            zoom = min(limit, C.map(needZoom).max() ?? 1)
            if cfg.framing == .crop { cropScale = 1 / zoom; zoom = 1 }
        }
        // Transformación final: corrección y ampliación (alrededor del centro) en un solo remuestreo
        let Z = Sim.from(dx: 0, dy: 0, ang: 0, ls: log(zoom), cx: cx, cy: cy)
        let finalT = C.map { Z.compose($0) }
        let low = tr.frames.filter { $0.conf < 0.25 && !$0.cut }.count
        let cuts = max(0, tr.frames.filter(\.cut).count - 1)
        return StabResolved(width: tr.width, height: tr.height, times: times, transforms: finalT, zoom: zoom, requested: cfg.maxZoom,
                            reducedFrames: reduced, lowConfidence: low, cuts: cuts, cropScale: cropScale)
    }
}

// MARK: - Almacén (memoria + disco)

final class StabStore: @unchecked Sendable {
    static let shared = StabStore()
    private let lock = NSLock()
    private var tracking: [String: StabTracking] = [:]
    private var resolved: [String: StabResolved] = [:]

    func put(_ t: StabTracking) {
        lock.lock()
        tracking[t.key] = t
        lock.unlock()
        if let d = try? JSONEncoder().encode(t) {
            try? d.write(to: StabAnalyzer.cacheDir.appendingPathComponent(t.key + ".json"), options: .atomic)
        }
    }

    func hasTracking(_ key: String) -> Bool {
        lock.lock()
        let mem = tracking[key] != nil
        lock.unlock()
        return mem || FileManager.default.fileExists(atPath: StabAnalyzer.cacheDir.appendingPathComponent(key + ".json").path)
    }

    private func loadTracking(_ key: String) -> StabTracking? {
        if let t = tracking[key] { return t }
        guard let d = try? Data(contentsOf: StabAnalyzer.cacheDir.appendingPathComponent(key + ".json")),
              let t = try? JSONDecoder().decode(StabTracking.self, from: d) else { return nil }
        tracking[key] = t
        return t
    }

    func resolve(_ cfg: StabConfig) -> StabResolved? {
        guard let key = cfg.analysisKey else { return nil }
        let rk = "\(key)|\(cfg.result.rawValue)|\(cfg.smoothness)|\(cfg.maxZoom)|\(cfg.framing.rawValue)|\(cfg.preserveScale)"
        lock.lock()
        defer { lock.unlock() }
        if let r = resolved[rk] { return r }
        guard let t = loadTracking(key) else { return nil }
        let r = StabSolver.resolve(t, cfg)
        resolved[rk] = r
        if resolved.count > 64 { resolved.removeAll() }
        return r
    }
}

extension FX {
    /// Aplica Stable Cam a la imagen del clip (antes que cualquier otro efecto).
    static func stabilize(_ img: CIImage, ext: CGRect, cfg: StabConfig, mediaTime: Double) -> CIImage {
        guard let r = StabStore.shared.resolve(cfg) else { return img }
        let s = r.transform(at: mediaTime)
        if s == .identity && r.cropScale == nil { return img }
        // De píxeles de análisis (y hacia abajo) a coordenadas de la imagen en el lienzo (y hacia arriba)
        let kx = ext.width / CGFloat(r.width), ky = ext.height / CGFloat(r.height)
        let A = CGAffineTransform(a: kx, b: 0, c: 0, d: -ky, tx: ext.minX, ty: ext.maxY)   // análisis → lienzo
        let M = CGAffineTransform(a: CGFloat(s.a), b: CGFloat(s.b), c: CGFloat(-s.b), d: CGFloat(s.a), tx: CGFloat(s.tx), ty: CGFloat(s.ty))
        let T = A.inverted().concatenating(M).concatenating(A)
        var out = img.transformed(by: T).cropped(to: ext)
        if let cs = r.cropScale, cs < 0.999 {
            let w = ext.width * CGFloat(cs), h = ext.height * CGFloat(cs)
            out = out.cropped(to: CGRect(x: ext.midX - w / 2, y: ext.midY - h / 2, width: w, height: h))
        }
        return out
    }
}
