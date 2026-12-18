import Foundation
import AppKit
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// MARK: - PSD con capas (formato publicado por Adobe: «Adobe Photoshop File Formats Specification»)

private struct BEWriter {
    var d = Data()
    mutating func u8(_ v: UInt8) { d.append(v) }
    mutating func u16(_ v: UInt16) { d.append(UInt8(v >> 8)); d.append(UInt8(v & 0xFF)) }
    mutating func i16(_ v: Int) { u16(UInt16(bitPattern: Int16(clamping: v))) }
    mutating func u32(_ v: UInt32) { for s in [24, 16, 8, 0] { d.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
    mutating func i32(_ v: Int) { u32(UInt32(bitPattern: Int32(clamping: v))) }
    mutating func str(_ s: String) { d.append(contentsOf: Array(s.utf8)) }
    mutating func bytes(_ b: Data) { d.append(b) }
    mutating func pad(to m: Int, from start: Int) { while (d.count - start) % m != 0 { d.append(0) } }
}

private struct BEReader {
    let d: [UInt8]
    var p = 0
    init(_ data: Data) { d = [UInt8](data) }
    mutating func need(_ n: Int) throws { if p + n > d.count || n < 0 { throw LoadError(errorDescription: "archivo PSD incompleto o dañado") } }
    mutating func u8() throws -> Int { try need(1); defer { p += 1 }; return Int(d[p]) }
    mutating func u16() throws -> Int { try need(2); defer { p += 2 }; return Int(d[p]) << 8 | Int(d[p + 1]) }
    mutating func i16() throws -> Int { Int(Int16(bitPattern: UInt16(try u16()))) }
    mutating func u32() throws -> Int { try need(4); defer { p += 4 }; return Int(d[p]) << 24 | Int(d[p + 1]) << 16 | Int(d[p + 2]) << 8 | Int(d[p + 3]) }
    mutating func i32() throws -> Int { Int(Int32(bitPattern: UInt32(try u32()))) }
    mutating func str(_ n: Int) throws -> String { try need(n); defer { p += n }; return String(decoding: d[p..<p + n], as: UTF8.self) }
    mutating func skip(_ n: Int) throws { try need(n); p += n }
    mutating func slice(_ n: Int) throws -> ArraySlice<UInt8> { try need(n); defer { p += n }; return d[p..<p + n] }
}

enum PSD {
    static let blendKeys: [ImgBlend: String] = [
        .normal: "norm", .multiply: "mul ", .screen: "scrn", .overlay: "over", .softLight: "sLit", .hardLight: "hLit",
        .darken: "dark", .lighten: "lite", .colorDodge: "div ", .colorBurn: "idiv", .difference: "diff", .exclusion: "smud",
        .hue: "hue ", .saturation: "sat ", .color: "colr", .luminosity: "lum "
    ]

    /// PackBits por filas: devuelve los bytes por fila (2 bytes cada uno) y los datos.
    static func packRows(_ plane: [UInt8], w: Int, h: Int) -> (counts: [Int], data: Data) {
        var counts: [Int] = []
        var out = Data()
        out.reserveCapacity(plane.count / 2)
        for y in 0..<h {
            let start = out.count
            var i = y * w
            let end = i + w
            while i < end {
                // Repetición
                var run = 1
                while i + run < end && run < 128 && plane[i + run] == plane[i] { run += 1 }
                if run >= 3 {
                    out.append(UInt8(bitPattern: Int8(1 - run)))
                    out.append(plane[i])
                    i += run
                    continue
                }
                // Literal
                var lit = 0
                while i + lit < end && lit < 128 {
                    if i + lit + 2 < end && plane[i + lit] == plane[i + lit + 1] && plane[i + lit] == plane[i + lit + 2] { break }
                    lit += 1
                }
                out.append(UInt8(lit - 1))
                out.append(contentsOf: plane[i..<i + lit])
                i += lit
            }
            counts.append(out.count - start)
        }
        return (counts, out)
    }

    static func unpack(_ r: inout BEReader, counts: [Int], w: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: counts.count * w)
        for (row, n) in counts.enumerated() {
            let src = try r.slice(n)
            var i = src.startIndex, o = row * w
            let oe = o + w
            while i < src.endIndex && o < oe {
                let c = Int(Int8(bitPattern: src[i])); i += 1
                if c >= 0 {
                    let k = min(c + 1, oe - o, src.endIndex - i)
                    for j in 0..<k { out[o + j] = src[i + j] }
                    i += c + 1; o += k
                } else if c > -128 {
                    guard i < src.endIndex else { break }
                    let v = src[i]; i += 1
                    let k = min(1 - c, oe - o)
                    for j in 0..<k { out[o + j] = v }
                    o += k
                }
            }
        }
        return out
    }

    /// Planos R, G, B, A sin premultiplicar de una zona de un contexto ImgRGBA premultiplicado.
    static func planes(_ ctx: CGContext, _ r: IRect) -> [[UInt8]] {
        let n = r.w * r.h
        var R = [UInt8](repeating: 0, count: n), G = R, B = R, A = R
        guard n > 0, let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [R, G, B, A] }
        let bpr = ctx.bytesPerRow
        for y in 0..<r.h {
            for x in 0..<r.w {
                let o = (r.y + y) * bpr + (r.x + x) * 4, i = y * r.w + x
                let a = Int(base[o + 3])
                A[i] = UInt8(a)
                if a == 255 { R[i] = base[o]; G[i] = base[o + 1]; B[i] = base[o + 2] }
                else if a > 0 {
                    R[i] = UInt8(min(255, (Int(base[o]) * 255 + a / 2) / a))
                    G[i] = UInt8(min(255, (Int(base[o + 1]) * 255 + a / 2) / a))
                    B[i] = UInt8(min(255, (Int(base[o + 2]) * 255 + a / 2) / a))
                }
            }
        }
        return [R, G, B, A]
    }

    static func grayPlane(_ ctx: CGContext, _ r: IRect) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: r.w * r.h)
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return out }
        for y in 0..<r.h { for x in 0..<r.w { out[y * r.w + x] = base[(r.y + y) * ctx.bytesPerRow + r.x + x] } }
        return out
    }
}

extension ImageDoc {
    // MARK: Guardar PSD

    func psdData() throws -> Data {
        var w = BEWriter()
        let W = width, H = height
        w.str("8BPS"); w.u16(1); w.bytes(Data(count: 6))
        w.u16(4); w.u32(UInt32(H)); w.u32(UInt32(W)); w.u16(8); w.u16(3)
        w.u32(0)                                           // datos de modo de color
        // Recursos: resolución
        var res = BEWriter()
        res.str("8BIM"); res.u16(0x03ED); res.u16(0); res.u32(16)
        let fixed = UInt32(dpi * 65536)
        res.u32(fixed); res.u16(1); res.u16(1); res.u32(fixed); res.u16(1); res.u16(1)
        w.u32(UInt32(res.d.count)); w.bytes(res.d)

        // Capas
        var info = BEWriter()
        info.i16(-layers.count)                            // negativo: el canal alfa del combinado es la transparencia
        var channelData = BEWriter()
        for l in layers {
            let lb = alphaBounds(l.pixels)
            let r = IRect(x: Int(lb.minX), y: Int(lb.minY), w: Int(lb.width), h: Int(lb.height))
            let top = r.y + Int(l.offset.y), left = r.x + Int(l.offset.x)
            info.i32(top); info.i32(left); info.i32(top + r.h); info.i32(left + r.w)
            var chans: [(Int, Data)] = []
            let pl = PSD.planes(l.pixels, r)
            for (id, plane) in [(-1, pl[3]), (0, pl[0]), (1, pl[1]), (2, pl[2])] {
                var cw = BEWriter()
                cw.u16(1)
                if r.w > 0 && r.h > 0 {
                    let (counts, data) = PSD.packRows(plane, w: r.w, h: r.h)
                    for c in counts { cw.u16(UInt16(c)) }
                    cw.bytes(data)
                }
                chans.append((id, cw.d))
            }
            var maskRect: IRect?
            if let m = l.mask {
                let mr = IRect(x: 0, y: 0, w: W, h: H)
                maskRect = mr
                var cw = BEWriter()
                cw.u16(1)
                let (counts, data) = PSD.packRows(PSD.grayPlane(m, mr), w: W, h: H)
                for c in counts { cw.u16(UInt16(c)) }
                cw.bytes(data)
                chans.append((-2, cw.d))
            }
            info.u16(UInt16(chans.count))
            for (id, d) in chans { info.i16(id); info.u32(UInt32(d.count)) }
            info.str("8BIM"); info.str(PSD.blendKeys[l.blend] ?? "norm")
            info.u8(UInt8((l.opacity * 255).rounded())); info.u8(0)
            info.u8((l.visible ? 0 : 2) | (l.locked ? 0 : 0)); info.u8(0)
            var extra = BEWriter()
            if let mr = maskRect {
                extra.u32(20)
                extra.i32(mr.y + Int(l.offset.y)); extra.i32(mr.x + Int(l.offset.x))
                extra.i32(mr.y + mr.h + Int(l.offset.y)); extra.i32(mr.x + mr.w + Int(l.offset.x))
                extra.u8(0); extra.u8(l.maskEnabled ? 0 : 2); extra.u16(0)
            } else { extra.u32(0) }
            extra.u32(0)                                   // rangos de fusión
            let nameStart = extra.d.count
            let ascii = Array(l.name.unicodeScalars.map { $0.isASCII ? UInt8($0.value) : UInt8(ascii: "_") }.prefix(255))
            extra.u8(UInt8(ascii.count)); extra.d.append(contentsOf: ascii)
            extra.pad(to: 4, from: nameStart)
            // Nombre Unicode (acentos, ñ…)
            let u16 = Array(l.name.utf16)
            extra.str("8BIM"); extra.str("luni"); extra.u32(UInt32(4 + 2 * u16.count + (u16.count % 2 == 1 ? 2 : 0)))
            extra.u32(UInt32(u16.count)); for c in u16 { extra.u16(c) }
            if u16.count % 2 == 1 { extra.u16(0) }
            info.u32(UInt32(extra.d.count)); info.bytes(extra.d)
            for (_, d) in chans { channelData.bytes(d) }
        }
        info.bytes(channelData.d)
        if info.d.count % 2 == 1 { info.u8(0) }
        var lm = BEWriter()
        lm.u32(UInt32(info.d.count)); lm.bytes(info.d)
        lm.u32(0)                                          // máscara global
        w.u32(UInt32(lm.d.count)); w.bytes(lm.d)

        // Imagen combinada (para vistas previas y programas sin capas)
        let full = Img.rgba(W, H)
        if let c = composite() { full.draw(c, in: fullRect) }
        let pl = PSD.planes(full, IRect(x: 0, y: 0, w: W, h: H))
        w.u16(1)
        var allCounts: [Int] = [], allData = Data()
        for plane in [pl[0], pl[1], pl[2], pl[3]] {
            let (c, d) = PSD.packRows(plane, w: W, h: H)
            allCounts += c; allData.append(d)
        }
        for c in allCounts { w.u16(UInt16(c)) }
        w.bytes(allData)
        return w.d
    }

    func savePSD(to url: URL) throws {
        let data = try psdData()
        try data.write(to: url, options: .atomic)
        fileURL = url
        name = url.deletingPathExtension().lastPathComponent
        dirty = false
    }

    // MARK: Abrir PSD

    static func openPSD(_ url: URL) throws -> ImageDoc {
        let data = try Data(contentsOf: url)
        var r = BEReader(data)
        guard try r.str(4) == "8BPS", try r.u16() == 1 else { throw LoadError(errorDescription: "no es un PSD válido") }
        try r.skip(6)
        let nch = try r.u16(), H = try r.u32(), W = try r.u32(), depth = try r.u16(), mode = try r.u16()
        _ = nch
        let name = url.deletingPathExtension().lastPathComponent
        func flattened(_ note: String) throws -> ImageDoc {
            guard let d = ImageDoc.fromImage(url) else { throw LoadError(errorDescription: "PSD no compatible (\(note))") }
            d.fileURL = nil
            return d
        }
        guard depth == 8, mode == 3, W > 0, H > 0, W * H <= 400_000_000 else { return try flattened("solo RGB de 8 bits mantiene capas") }
        try r.skip(try r.u32())                                     // modo de color
        var dpi = 72.0
        let resLen = try r.u32(), resEnd = r.p + resLen
        while r.p + 12 <= resEnd {
            guard try r.str(4) == "8BIM" else { break }
            let id = try r.u16()
            let nl = try r.u8(); try r.skip(nl + ((nl + 1) % 2))
            let sz = try r.u32()
            if id == 0x03ED, sz >= 4 { dpi = Double(try r.u32()) / 65536; try r.skip(sz - 4) } else { try r.skip(sz) }
            if sz % 2 == 1 { try r.skip(1) }
        }
        r.p = resEnd
        let lmLen = try r.u32()
        guard lmLen > 0 else { return try flattened("sin capas") }
        let liLen = try r.u32()
        guard liLen > 0 else { return try flattened("sin capas") }
        let count = abs(try r.i16())
        struct Rec { var top = 0, left = 0, bottom = 0, right = 0; var chans: [(Int, Int)] = []; var blend = "norm"
            var opacity = 255; var flags = 0; var name = ""; var mask: (Int, Int, Int, Int, Int, Int)?; var divider = false }
        var recs: [Rec] = []
        for _ in 0..<count {
            var rec = Rec()
            rec.top = try r.i32(); rec.left = try r.i32(); rec.bottom = try r.i32(); rec.right = try r.i32()
            let n = try r.u16()
            for _ in 0..<n { rec.chans.append((try r.i16(), try r.u32())) }
            _ = try r.str(4); rec.blend = try r.str(4)
            rec.opacity = try r.u8(); _ = try r.u8(); rec.flags = try r.u8(); _ = try r.u8()
            let exLen = try r.u32(), exEnd = r.p + exLen
            let mLen = try r.u32()
            if mLen >= 18 {
                let t = try r.i32(), l = try r.i32(), b = try r.i32(), rr = try r.i32()
                let def = try r.u8(), fl = try r.u8()
                rec.mask = (t, l, b, rr, def, fl)
                try r.skip(mLen - 18)
            } else { try r.skip(mLen) }
            try r.skip(try r.u32())                                 // rangos de fusión
            let nl = try r.u8()
            rec.name = String(decoding: try r.slice(nl), as: UTF8.self)
            try r.skip((4 - (nl + 1) % 4) % 4)
            while r.p + 12 <= exEnd {
                guard try r.str(4) == "8BIM" || true else { break }
                let key = try r.str(4), len = try r.u32()
                let st = r.p
                if key == "luni", len >= 4 {
                    let c = try r.u32()
                    var u: [UInt16] = []
                    for _ in 0..<min(c, (len - 4) / 2) { u.append(UInt16(try r.u16())) }
                    rec.name = String(decoding: u, as: UTF16.self)
                } else if (key == "lsct" || key == "lsdk"), len >= 4 {
                    let t = try r.u32()
                    rec.divider = t >= 1 && t <= 3
                }
                r.p = st + len
            }
            r.p = exEnd
            recs.append(rec)
        }
        let doc = ImageDoc(name: name, width: W, height: H, background: nil)
        doc.dpi = dpi
        var ls: [ImgLayer] = []
        for rec in recs {
            let lw = rec.right - rec.left, lh = rec.bottom - rec.top
            var planes: [Int: [UInt8]] = [:]
            for (id, len) in rec.chans {
                let st = r.p
                let comp = try r.u16()
                let (cw, chh): (Int, Int) = {
                    if id == -2 || id == -3, let m = rec.mask { return (m.3 - m.1, m.2 - m.0) }
                    return (lw, lh)
                }()
                if cw > 0 && chh > 0 {
                    if comp == 0 { planes[id] = Array(try r.slice(cw * chh)) }
                    else if comp == 1 {
                        var counts: [Int] = []
                        for _ in 0..<chh { counts.append(try r.u16()) }
                        planes[id] = try PSD.unpack(&r, counts: counts, w: cw)
                    } else { return try flattened("capas comprimidas en ZIP") }
                }
                r.p = st + len
            }
            if rec.divider { continue }
            let l = ImgLayer(name: rec.name.isEmpty ? "Capa" : rec.name, width: W, height: H)
            l.opacity = Double(rec.opacity) / 255
            l.visible = rec.flags & 2 == 0
            l.blend = PSD.blendKeys.first { $0.value == rec.blend }?.key ?? .normal
            if lw > 0, lh > 0, let R = planes[0], let G = planes[1], let B = planes[2] {
                let A = planes[-1] ?? [UInt8](repeating: 255, count: lw * lh)
                var rgba = [UInt8](repeating: 0, count: lw * lh * 4)
                for i in 0..<(lw * lh) { rgba[i * 4] = R[i]; rgba[i * 4 + 1] = G[i]; rgba[i * 4 + 2] = B[i]; rgba[i * 4 + 3] = A[i] }
                if let prov = CGDataProvider(data: Data(rgba) as CFData),
                   let img = CGImage(width: lw, height: lh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: lw * 4, space: Img.srgb,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: prov, decode: nil,
                                     shouldInterpolate: false, intent: .defaultIntent) {
                    l.pixels.setBlendMode(.copy)
                    l.pixels.draw(img, in: CGRect(x: rec.left, y: H - rec.top - lh, width: lw, height: lh))
                    l.pixels.setBlendMode(.normal)
                }
            }
            if let m = rec.mask, let mp = planes[-2] {
                let mw = m.3 - m.1, mh = m.2 - m.0
                let ctx = Img.grayCtx(W, H, fill: CGFloat(m.4) / 255)
                if let prov = CGDataProvider(data: Data(mp) as CFData),
                   let img = CGImage(width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: mw, space: Img.gray,
                                     bitmapInfo: CGBitmapInfo(rawValue: 0), provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) {
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: m.1, y: H - m.0 - mh, width: mw, height: mh))
                }
                l.mask = ctx
                l.maskEnabled = m.5 & 2 == 0
            }
            ls.append(l)
        }
        guard !ls.isEmpty else { return try flattened("sin capas de imagen") }
        doc.layers = ls
        doc.activeID = ls.last?.id
        doc.setHistorySource()
        doc.fileURL = url
        doc.dirty = false
        return doc
    }
}

// MARK: - Exportar como (mismos formatos que Photoshop)

enum ImgExportFormat: String, CaseIterable, Identifiable {
    case png, jpeg, gif, tiff, bmp, heic, webp, pdf, psd
    var id: String { rawValue }
    var name: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .gif: return "GIF"
        case .tiff: return "TIFF"
        case .bmp: return "BMP"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        case .pdf: return "PDF"
        case .psd: return "Photoshop (PSD, con capas)"
        }
    }
    var ext: String { self == .jpeg ? "jpg" : (self == .tiff ? "tif" : rawValue) }
    var uti: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .gif: return UTType.gif.identifier
        case .tiff: return UTType.tiff.identifier
        case .bmp: return UTType.bmp.identifier
        case .heic: return "public.heic"
        case .webp: return "org.webmproject.webp"
        case .pdf: return UTType.pdf.identifier
        case .psd: return "com.adobe.photoshop-image"
        }
    }
    var type: UTType { UTType(uti) ?? UTType(filenameExtension: ext) ?? .data }
    var hasQuality: Bool { self == .jpeg || self == .heic || self == .webp }
    var supportsAlpha: Bool { [.png, .gif, .tiff, .heic, .webp, .pdf, .psd].contains(self) }
    var scalable: Bool { self != .psd }

    /// Formatos que este Mac sabe escribir.
    static var available: [ImgExportFormat] {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return allCases.filter { $0 == .pdf || $0 == .psd || ids.contains($0.uti) }
    }
}

struct ImgExportOptions {
    var format: ImgExportFormat = .png
    var quality: Double = 90        // 0…100, como «Exportar como» de Photoshop
    var scale: Double = 1
    var transparency = true
    var matte = CGColor(gray: 1, alpha: 1)
}

extension ImageDoc {
    /// Imagen combinada escalada (Lanczos, como el remuestreo de calidad de Photoshop).
    func exportImage(_ o: ImgExportOptions) -> CGImage? {
        let keepAlpha = o.transparency && o.format.supportsAlpha
        guard let img = composite(flattenOn: keepAlpha ? nil : o.matte) else { return nil }
        guard abs(o.scale - 1) > 0.0001 else { return img }
        let ci = CIImage(cgImage: img).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: o.scale, kCIInputAspectRatioKey: 1])
        let w = max(1, Int((Double(width) * o.scale).rounded())), h = max(1, Int((Double(height) * o.scale).rounded()))
        return ANKCompositor.ciContext.createCGImage(ci, from: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: Img.srgb)
    }

    func exportData(_ o: ImgExportOptions) throws -> Data {
        if o.format == .psd { return try psdData() }
        guard let img = exportImage(o) else { throw LoadError(errorDescription: "imagen vacía") }
        if o.format == .pdf {
            let out = NSMutableData()
            let scale = 72 / max(1, dpi)
            var box = CGRect(x: 0, y: 0, width: Double(img.width) * scale, height: Double(img.height) * scale)
            guard let cons = CGDataConsumer(data: out as CFMutableData), let pdf = CGContext(consumer: cons, mediaBox: &box, nil) else {
                throw LoadError(errorDescription: "no se pudo crear el PDF")
            }
            pdf.beginPDFPage(nil)
            pdf.interpolationQuality = .high
            pdf.draw(img, in: box)
            pdf.endPDFPage()
            pdf.closePDF()
            return out as Data
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, o.format.uti as CFString, 1, nil) else {
            throw LoadError(errorDescription: "este Mac no puede escribir \(o.format.name)")
        }
        let d = dpi * 1
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: d, kCGImagePropertyDPIHeight: d]
        if o.format.hasQuality { props[kCGImageDestinationLossyCompressionQuality] = max(0.01, min(1, o.quality / 100)) }
        if o.format == .tiff { props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }   // LZW
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw LoadError(errorDescription: "no se pudo escribir \(o.format.name)") }
        return out as Data
    }
}
