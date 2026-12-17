import AppKit
import SwiftUI
import Combine

/// Línea de tiempo dibujada a mano (rápida) con pistas V1–V3 y A1–A3, al estilo Premiere.
final class TimelineNSView: NSView {
    let project: Project
    private var bag = Set<AnyCancellable>()

    static let header: CGFloat = 64
    static let ruler: CGFloat = 26
    static let vH: CGFloat = 58
    static let aH: CGFloat = 58
    static let gap: CGFloat = 8
    static var totalHeight: CGFloat { ruler + CGFloat(Project.vCount) * vH + gap + CGFloat(Project.aCount) * aH }

    private enum Drag { case none, scrub, move, trimStart, trimEnd, band }
    private var drag: Drag = .none
    private var downPoint = NSPoint.zero
    private var origClips: [Clip] = []
    private var grabbed: Clip?
    private var changed = false
    private var band: NSRect?
    private var ghost: (start: Double, length: Double, lane: Int, audio: Bool)?

    private let videoColor = NSColor(calibratedRed: 0.32, green: 0.37, blue: 0.78, alpha: 1)
    private let adjustColor = NSColor(calibratedRed: 0.42, green: 0.45, blue: 0.5, alpha: 1)
    private let titleColor = NSColor(calibratedRed: 0.62, green: 0.2, blue: 0.55, alpha: 1)
    private let nestColor = NSColor(calibratedRed: 0.16, green: 0.56, blue: 0.52, alpha: 1)
    private let audioColor = NSColor(calibratedRed: 0.20, green: 0.55, blue: 0.38, alpha: 1)
    private let selColor = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.15, alpha: 1)

    init(project: Project) {
        self.project = project
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.string, .fileURL])
        project.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &bag)
        project.transport.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.followPlayhead()
                self?.needsDisplay = true
            }
            .store(in: &bag)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no usado") }

    // MARK: Cursores

    private var hoverX: CGFloat?
    private var tracking: NSTrackingArea?

    private static func symbolCursor(_ name: String, size: CGFloat, hot: NSPoint) -> NSCursor {
        let dim = NSSize(width: size + 6, height: size + 6)
        let img = NSImage(size: dim, flipped: false) { _ in
            guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return true }
            let black = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .heavy)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))) ?? base
            let white = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))) ?? base
            let r = NSRect(x: 3, y: 3, width: size, height: size)
            for (dx, dy) in [(-1.2, 0.0), (1.2, 0.0), (0.0, -1.2), (0.0, 1.2)] {
                black.draw(in: r.offsetBy(dx: dx, dy: dy))
            }
            white.draw(in: r)
            return true
        }
        return NSCursor(image: img, hotSpot: hot)
    }

    static let moveCursor = symbolCursor("arrow.up.and.down.and.arrow.left.and.right", size: 20, hot: NSPoint(x: 13, y: 13))
    static let trimCursor = symbolCursor("arrow.left.and.right", size: 22, hot: NSPoint(x: 14, y: 14))
    static let razorCursor = symbolCursor("scissors", size: 18, hot: NSPoint(x: 12, y: 12))

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    private func cursorFor(_ p: NSPoint) -> NSCursor {
        if p.x < Self.header || p.y < Self.ruler { return .arrow }
        if project.tool == .razor { return Self.razorCursor }
        guard let h = hit(p), let r = (h.video ? videoRect(h.clip) : audioRect(h.clip)) else { return .arrow }
        let zone = min(8, r.width / 4)
        if p.x - r.minX <= zone || r.maxX - p.x <= zone { return Self.trimCursor }
        return Self.moveCursor
    }

    override func cursorUpdate(with event: NSEvent) {
        cursorFor(convert(event.locationInWindow, from: nil)).set()
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        cursorFor(p).set()
        let newHover: CGFloat? = (project.tool == .razor && p.x >= Self.header) ? p.x : nil
        if newHover != hoverX {
            hoverX = newHover
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        if hoverX != nil { hoverX = nil; needsDisplay = true }
    }

    /// Posición de corte de la cuchilla (se pega al cabezal si está cerca).
    private func razorX(_ x: CGFloat) -> CGFloat {
        let ph = self.x(project.transport.time)
        return (project.snapping && abs(ph - x) < 8) ? ph : x
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        project.timelineWidth = Double(max(100, bounds.width - Self.header))
    }

    // MARK: Geometría

    private func x(_ t: Double) -> CGFloat { Self.header + CGFloat(t * project.pps - project.scrollX) }
    private func time(_ x: CGFloat) -> Double { (Double(x - Self.header) + project.scrollX) / project.pps }
    private func vLaneY(_ i: Int) -> CGFloat { Self.ruler + CGFloat(Project.vCount - 1 - i) * Self.vH }
    private func aLaneY(_ i: Int) -> CGFloat { Self.ruler + CGFloat(Project.vCount) * Self.vH + Self.gap + CGFloat(i) * Self.aH }

    private func laneAt(_ y: CGFloat) -> (audio: Bool, index: Int)? {
        let audioTop = aLaneY(0)
        if y >= Self.ruler && y < audioTop - Self.gap / 2 {
            let i = Project.vCount - 1 - Int((y - Self.ruler) / Self.vH)
            return (false, max(0, min(Project.vCount - 1, i)))
        }
        if y >= audioTop - Self.gap / 2 {
            let i = Int(max(0, y - audioTop) / Self.aH)
            return (true, max(0, min(Project.aCount - 1, i)))
        }
        return nil
    }

    private func videoRect(_ c: Clip) -> NSRect? {
        guard let l = c.videoLane else { return nil }
        return NSRect(x: x(c.start), y: vLaneY(l) + 2, width: CGFloat(c.length * project.pps), height: Self.vH - 4)
    }

    private func audioRect(_ c: Clip) -> NSRect? {
        guard let l = c.audioLane else { return nil }
        return NSRect(x: x(c.start), y: aLaneY(l) + 2, width: CGFloat(c.length * project.pps), height: Self.aH - 4)
    }

    private func hitRect(_ r: NSRect) -> NSRect { r.width < 8 ? r.insetBy(dx: (r.width - 8) / 2, dy: 0) : r }

    private func hit(_ p: NSPoint) -> (clip: Clip, video: Bool)? {
        for c in project.clips.reversed() {
            if let r = videoRect(c), hitRect(r).contains(p) { return (c, true) }
            if let r = audioRect(c), hitRect(r).contains(p) { return (c, false) }
        }
        return nil
    }

    // MARK: Dibujo

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.11, alpha: 1).setFill()
        bounds.fill()

        for i in 0..<Project.vCount {
            (i % 2 == 0 ? NSColor(white: 0.145, alpha: 1) : NSColor(white: 0.13, alpha: 1)).setFill()
            NSRect(x: Self.header, y: vLaneY(i), width: bounds.width, height: Self.vH).fill()
        }
        for i in 0..<Project.aCount {
            (i % 2 == 0 ? NSColor(white: 0.145, alpha: 1) : NSColor(white: 0.13, alpha: 1)).setFill()
            NSRect(x: Self.header, y: aLaneY(i), width: bounds.width, height: Self.aH).fill()
        }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: Self.header, y: Self.ruler, width: bounds.width - Self.header, height: bounds.height)).addClip()
        // Fin de la secuencia
        let endX = x(project.duration)
        NSColor(white: 1, alpha: 0.05).setFill()
        if endX < bounds.width { NSRect(x: max(Self.header, endX), y: Self.ruler, width: bounds.width - endX, height: bounds.height).fill() }

        let names = Dictionary(uniqueKeysWithValues: project.media.map { ($0.id, $0.name) })
        for c in project.clips {
            let sel = project.selection.contains(c.id)
            let label = c.isAdjustment ? "◐ Capa de ajuste" : c.isTitle ? "T  " + (c.title?.text.replacingOccurrences(of: "\n", with: " ") ?? "")
                : (c.isNest ? "⧉ " + (c.nestName ?? "Anidado") : (names[c.mediaId] ?? "")) + (abs(c.speed - 1) > 1e-3 ? "  ·  \(Int((c.speed * 100).rounded())) %" : "")
            if let r = videoRect(c), r.maxX >= Self.header, r.minX <= bounds.width { drawVideoClip(c, r, sel, label) }
            if let r = audioRect(c), r.maxX >= Self.header, r.minX <= bounds.width { drawAudioClip(c, r, sel, c.isAudioOnly ? label : "") }
        }
        if let g = ghost {
            let w = CGFloat(g.length * project.pps)
            let r = g.audio
                ? NSRect(x: x(g.start), y: aLaneY(g.lane) + 2, width: w, height: Self.aH - 4)
                : NSRect(x: x(g.start), y: vLaneY(g.lane) + 2, width: w, height: Self.vH - 4)
            NSColor(white: 1, alpha: 0.25).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        drawRuler()
        drawHeaders()
        drawPlayhead()

        if project.tool == .razor, let hx = hoverX {
            let cx = razorX(hx)
            NSColor.systemRed.withAlphaComponent(0.9).setFill()
            NSRect(x: cx - 0.5, y: Self.ruler, width: 1, height: bounds.height).fill()
            let label = tc(time(cx), fps: project.settings.fps) as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
                                                         .foregroundColor: NSColor.white,
                                                         .backgroundColor: NSColor.systemRed]
            label.draw(at: NSPoint(x: cx + 4, y: Self.ruler + 2), withAttributes: attrs)
        }

        if let b = band {
            NSColor(white: 1, alpha: 0.08).setFill()
            b.fill()
            NSColor(white: 1, alpha: 0.5).setStroke()
            NSBezierPath(rect: b).stroke()
        }
    }

    private func drawLabel(_ s: String, in r: NSRect) {
        guard !s.isEmpty, r.width > 24 else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                                                     .foregroundColor: NSColor.white]
        let lx = max(r.minX, Self.header) + 5
        (s as NSString).draw(with: NSRect(x: lx, y: r.minY + 2, width: max(0, r.maxX - lx - 4), height: 14),
                             options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    private func drawVideoClip(_ c: Clip, _ r: NSRect, _ sel: Bool, _ name: String) {
        let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        (c.isAdjustment ? adjustColor : c.isTitle ? titleColor : c.isNest ? nestColor : videoColor).setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        if let imgs = project.cache.thumbs[c.mediaId], !imgs.isEmpty,
           let step = project.cache.thumbStep[c.mediaId], step > 0 {
            let th = r.height - 16
            let tw = max(20, th * 16 / 9)
            let visMin = max(r.minX, Self.header - tw)
            let visMax = min(r.maxX, bounds.width)
            var xx = r.minX + floor((visMin - r.minX) / tw) * tw
            while xx < visMax {
                let mt = c.inPoint + Double(xx - r.minX) / project.pps * c.speed
                let idx = max(0, min(imgs.count - 1, Int(mt / step)))
                imgs[idx].draw(in: NSRect(x: xx, y: r.minY + 16, width: tw, height: th), from: .zero,
                               operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                xx += tw
            }
        }
        drawLabel(name, in: r)
        // Transiciones (franjas blancas) y marca «fx»
        let pps = CGFloat(project.pps)
        if let tr = c.transIn {
            let w = min(r.width, CGFloat(tr.duration) * pps)
            NSColor(white: 1, alpha: 0.35).setFill()
            let tri = NSBezierPath()
            tri.move(to: NSPoint(x: r.minX, y: r.minY))
            tri.line(to: NSPoint(x: r.minX + w, y: r.minY))
            tri.line(to: NSPoint(x: r.minX, y: r.maxY))
            tri.close()
            tri.fill()
        }
        if let tr = c.transOut {
            let w = min(r.width, CGFloat(tr.duration) * pps)
            NSColor(white: 1, alpha: 0.35).setFill()
            let tri = NSBezierPath()
            tri.move(to: NSPoint(x: r.maxX, y: r.minY))
            tri.line(to: NSPoint(x: r.maxX - w, y: r.minY))
            tri.line(to: NSPoint(x: r.maxX, y: r.maxY))
            tri.close()
            tri.fill()
        }
        if !c.effects.isEmpty || c.motion != Motion(), r.width > 30 {
            let badge = NSRect(x: r.maxX - 24, y: r.maxY - 16, width: 20, height: 13)
            NSColor.systemPurple.setFill()
            NSBezierPath(roundedRect: badge, xRadius: 3, yRadius: 3).fill()
            ("fx" as NSString).draw(at: NSPoint(x: badge.minX + 4, y: badge.minY), withAttributes: [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.white
            ])
        }
        NSGraphicsContext.restoreGraphicsState()
        (sel ? selColor : NSColor(white: 1, alpha: 0.22)).setStroke()
        path.lineWidth = sel ? 2 : 1
        path.stroke()
    }

    private func drawAudioClip(_ c: Clip, _ r: NSRect, _ sel: Bool, _ name: String) {
        let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        audioColor.setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        if let w = project.cache.waves[c.mediaId], !w.isEmpty {
            let mid = r.midY + (name.isEmpty ? 0 : 5)
            let amp = (r.height - (name.isEmpty ? 6 : 16)) / 2
            let wave = NSBezierPath()
            var xx = max(r.minX, Self.header)
            let end = min(r.maxX, bounds.width)
            let span = max(1, Int(ceil(1.5 / project.pps * c.speed * Double(Waveform.perSecond))))
            while xx < end {
                let mt = c.inPoint + Double(xx - r.minX) / project.pps * c.speed
                let i0 = max(0, Int(mt * Double(Waveform.perSecond)))
                var m: Float = 0
                if i0 < w.count {
                    for i in i0..<min(w.count, i0 + span) where w[i] > m { m = w[i] }
                }
                let h = max(0.5, CGFloat(sqrt(m) * Float(c.volume)) * amp)
                wave.move(to: NSPoint(x: xx, y: mid - h))
                wave.line(to: NSPoint(x: xx, y: mid + h))
                xx += 1.5
            }
            NSColor(white: 1, alpha: 0.85).setStroke()
            wave.lineWidth = 1.2
            wave.stroke()
        }
        // Fundidos de audio
        let fades = NSBezierPath()
        if c.fadeIn > 0.01 {
            fades.move(to: NSPoint(x: r.minX, y: r.maxY))
            fades.line(to: NSPoint(x: r.minX + CGFloat(min(c.fadeIn, c.length / 2) * project.pps), y: r.minY))
        }
        if c.fadeOut > 0.01 {
            fades.move(to: NSPoint(x: r.maxX - CGFloat(min(c.fadeOut, c.length / 2) * project.pps), y: r.minY))
            fades.line(to: NSPoint(x: r.maxX, y: r.maxY))
        }
        NSColor.systemYellow.setStroke()
        fades.lineWidth = 1.5
        fades.stroke()
        drawLabel(name, in: r)
        NSGraphicsContext.restoreGraphicsState()
        (sel ? selColor : NSColor(white: 1, alpha: 0.22)).setStroke()
        path.lineWidth = sel ? 2 : 1
        path.stroke()
    }

    private func drawRuler() {
        NSColor(white: 0.08, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: Self.ruler).fill()
        let fps = project.settings.fps
        let steps: [Double] = [1.0 / Double(fps), 5.0 / Double(fps), 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]
        let major = steps.first { $0 * project.pps >= 90 } ?? 1800
        let minor = major / 5
        let t0 = max(0, time(Self.header))
        let t1 = time(bounds.width)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                                     .foregroundColor: NSColor(white: 0.72, alpha: 1)]
        let path = NSBezierPath()
        var n = Int(floor(t0 / minor))
        while true {
            let tt = Double(n) * minor
            if tt > t1 { break }
            let xx = x(tt)
            let isMajor = n % 5 == 0
            if xx >= Self.header {
                path.move(to: NSPoint(x: xx, y: Self.ruler))
                path.line(to: NSPoint(x: xx, y: Self.ruler - (isMajor ? 11 : 5)))
                if isMajor {
                    let label = major < 1 ? tc(tt, fps: fps) : tc(tt, fps: fps, short: true)
                    (label as NSString).draw(at: NSPoint(x: xx + 3, y: 2), withAttributes: attrs)
                }
            }
            n += 1
        }
        NSColor(white: 0.5, alpha: 1).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func symbol(_ name: String, _ r: NSRect, on: Bool) {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let conf = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [on ? NSColor(white: 0.85, alpha: 1) : NSColor.systemRed]))
        (img.withSymbolConfiguration(conf) ?? img).draw(in: r, from: .zero, operation: .sourceOver,
                                                        fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawHeaders() {
        NSColor(white: 0.09, alpha: 1).setFill()
        NSRect(x: 0, y: Self.ruler, width: Self.header, height: bounds.height).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .bold),
                                                     .foregroundColor: NSColor(white: 0.85, alpha: 1)]
        for i in 0..<Project.vCount {
            let y = vLaneY(i)
            if project.targetV == i {
                videoColor.withAlphaComponent(0.6).setFill()
                NSBezierPath(roundedRect: NSRect(x: 3, y: y + 4, width: 26, height: Self.vH - 8), xRadius: 3, yRadius: 3).fill()
            }
            ("V\(i + 1)" as NSString).draw(at: NSPoint(x: 8, y: y + Self.vH / 2 - 7), withAttributes: attrs)
            symbol(project.hiddenV.contains(i) ? "eye.slash" : "eye", NSRect(x: 38, y: y + Self.vH / 2 - 8, width: 16, height: 16),
                   on: !project.hiddenV.contains(i))
        }
        for i in 0..<Project.aCount {
            let y = aLaneY(i)
            ("A\(i + 1)" as NSString).draw(at: NSPoint(x: 8, y: y + Self.aH / 2 - 7), withAttributes: attrs)
            symbol(project.mutedA.contains(i) ? "speaker.slash" : "speaker.wave.2", NSRect(x: 38, y: y + Self.aH / 2 - 8, width: 16, height: 16),
                   on: !project.mutedA.contains(i))
        }
        NSColor(white: 0.08, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: Self.header, height: Self.ruler).fill()
    }

    private func drawPlayhead() {
        let px = x(project.transport.time)
        guard px >= Self.header - 1, px <= bounds.width + 1 else { return }
        NSColor.systemRed.setFill()
        NSRect(x: px - 0.5, y: Self.ruler - 2, width: 1.5, height: bounds.height).fill()
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: px - 6, y: Self.ruler - 12))
        tri.line(to: NSPoint(x: px + 6, y: Self.ruler - 12))
        tri.line(to: NSPoint(x: px, y: Self.ruler - 2))
        tri.close()
        tri.fill()
    }

    // MARK: Ratón

    private func snapDelta(edges: [Double], exclude: Set<UUID>) -> Double? {
        guard project.snapping else { return nil }
        let thr = 8.0 / project.pps
        var pts = [project.transport.time, 0]
        for c in origClips where !exclude.contains(c.id) {
            pts.append(c.start)
            pts.append(c.end)
        }
        var best: Double?
        for e in edges {
            for q in pts {
                let d = q - e
                if abs(d) < thr, best.map({ abs(d) < abs($0) }) ?? true { best = d }
            }
        }
        return best
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        downPoint = p
        changed = false
        origClips = project.clips
        grabbed = nil

        if p.x < Self.header {
            headerClick(p)
            return
        }
        if p.y < Self.ruler {
            drag = .scrub
            project.player.pause()
            project.seek(max(0, time(p.x)))
            return
        }
        if let h = hit(p) {
            let c = h.clip
            if e.clickCount == 2 {
                if c.isNest {
                    project.enterNest(c.id)
                } else if let m = project.media.first(where: { $0.id == c.mediaId }) {
                    project.openSource(m)
                }
                drag = .none
                return
            }
            if project.tool == .razor {
                let cx = razorX(p.x)
                let cutT = abs(cx - x(project.transport.time)) < 0.5 ? project.transport.time : time(cx)
                project.razor(c.id, at: cutT)
                drag = .none
                return
            }
            if e.modifierFlags.contains(.shift) || e.modifierFlags.contains(.command) {
                if project.selection.contains(c.id) { project.selection.remove(c.id) } else { project.selection.insert(c.id) }
                drag = project.selection.contains(c.id) ? .move : .none
                if drag == .move { grabbed = c; project.interacting = true }
                return
            }
            if !project.selection.contains(c.id) { project.selection = [c.id] }
            grabbed = c
            let r = (h.video ? videoRect(c) : audioRect(c)) ?? .zero
            let zone = min(8, r.width / 4)
            if p.x - r.minX <= zone {
                drag = .trimStart
                project.selection = [c.id]
            } else if r.maxX - p.x <= zone {
                drag = .trimEnd
                project.selection = [c.id]
            } else {
                drag = .move
            }
            project.interacting = true
            return
        }
        if !e.modifierFlags.contains(.shift) { project.selection = [] }
        drag = .band
        band = NSRect(origin: p, size: .zero)
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        switch drag {
        case .move: NSCursor.closedHand.set()
        case .trimStart, .trimEnd: Self.trimCursor.set()
        default: break
        }
        switch drag {
        case .scrub:
            project.seek(max(0, time(p.x)))
        case .move:
            doMove(p)
        case .trimStart, .trimEnd:
            doTrim(p)
        case .band:
            band = NSRect(x: min(p.x, downPoint.x), y: min(p.y, downPoint.y),
                          width: abs(p.x - downPoint.x), height: abs(p.y - downPoint.y))
            selectBand()
            needsDisplay = true
        case .none:
            break
        }
        if drag != .none && drag != .band { autoscroll(p) }
    }

    private func autoscroll(_ p: NSPoint) {
        if p.x > bounds.width - 20 { project.scrollX += 12 }
        else if p.x < Self.header + 10 && project.scrollX > 0 { project.scrollX = max(0, project.scrollX - 12) }
    }

    private func doMove(_ p: NSPoint) {
        guard grabbed != nil else { return }
        if !changed && abs(p.x - downPoint.x) < 3 && abs(p.y - downPoint.y) < 4 { return }
        changed = true
        let sel = project.selection
        let moving = origClips.filter { sel.contains($0.id) }
        let minStart = moving.map(\.start).min() ?? 0
        var dt = Double(p.x - downPoint.x) / project.pps
        dt = max(dt, -minStart)
        if let d = snapDelta(edges: moving.flatMap { [$0.start + dt, $0.end + dt] }, exclude: sel) {
            dt = max(dt + d, -minStart)
        }
        var delta = 0
        if let from = laneAt(downPoint.y), let to = laneAt(p.y), from.audio == to.audio {
            delta = to.index - from.index
        }
        var nc = origClips
        for i in nc.indices where sel.contains(nc[i].id) {
            nc[i].start = origClips[i].start + dt
            let maxT = (nc[i].isAudioOnly ? Project.aCount : Project.vCount) - 1
            nc[i].track = max(0, min(maxT, origClips[i].track + delta))
        }
        project.clips = nc
    }

    private func doTrim(_ p: NSPoint) {
        guard let g = grabbed, let idx = origClips.firstIndex(where: { $0.id == g.id }) else { return }
        let mediaDur = (g.isTitle || g.isAdjustment) ? 3600 : g.isNest ? g.nestDuration : (project.media.first(where: { $0.id == g.mediaId })?.duration ?? g.outPoint)
        changed = true
        let o = origClips[idx]
        let minLen = 1.0 / Double(project.settings.fps)
        var dt = Double(p.x - downPoint.x) / project.pps
        let edge = drag == .trimStart ? o.start + dt : o.end + dt
        if let d = snapDelta(edges: [edge], exclude: [o.id]) { dt += d }
        var c = o
        let sp = o.speed
        if drag == .trimStart {
            dt = max(dt, -o.inPoint / sp)
            dt = max(dt, -o.start)
            dt = min(dt, o.length - minLen)
            c.start = o.start + dt
            c.inPoint = o.inPoint + dt * sp
        } else {
            dt = min(dt, (mediaDur - o.outPoint) / sp)
            dt = max(dt, -(o.length - minLen))
            c.outPoint = o.outPoint + dt * sp
        }
        var nc = origClips
        nc[idx] = c
        project.clips = nc
    }

    override func mouseUp(with e: NSEvent) {
        let editing = drag == .move || drag == .trimStart || drag == .trimEnd
        if editing && changed {
            var c = project.clips
            let pri: Set<UUID> = drag == .move ? project.selection : Set([grabbed?.id].compactMap { $0 })
            ClipOps.resolveOverlaps(&c, priority: pri)
            project.clips = c
            project.pushUndo(origClips)
        }
        if editing { project.interacting = false }
        drag = .none
        band = nil
        grabbed = nil
        needsDisplay = true
    }

    private func selectBand() {
        guard let b = band else { return }
        var s = Set<UUID>()
        for c in project.clips {
            if let r = videoRect(c), r.intersects(b) { s.insert(c.id) }
            if let r = audioRect(c), r.intersects(b) { s.insert(c.id) }
        }
        project.selection = s
    }

    private func headerClick(_ p: NSPoint) {
        guard let l = laneAt(p.y) else { return }
        if l.audio {
            if project.mutedA.contains(l.index) { project.mutedA.remove(l.index) } else { project.mutedA.insert(l.index) }
        } else if p.x > 32 {
            if project.hiddenV.contains(l.index) { project.hiddenV.remove(l.index) } else { project.hiddenV.insert(l.index) }
        } else {
            project.targetV = l.index
        }
    }

    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let h = hit(p) else { return }
        if !project.selection.contains(h.clip.id) { project.selection = [h.clip.id] }
        let menu = NSMenu()
        menu.addItem(withTitle: "Cortar en el cabezal", action: #selector(menuCut), keyEquivalent: "")
        menu.addItem(withTitle: "Eliminar", action: #selector(menuDelete), keyEquivalent: "")
        menu.addItem(withTitle: "Eliminar y cerrar hueco", action: #selector(menuRipple), keyEquivalent: "")
        menu.addItem(withTitle: "Separar / vincular audio", action: #selector(menuLink), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Anidar selección", action: #selector(menuNest), keyEquivalent: "")
        if h.clip.isNest {
            menu.addItem(withTitle: "Abrir anidado", action: #selector(menuOpenNest), keyEquivalent: "")
            menu.addItem(withTitle: "Desanidar", action: #selector(menuUnnest), keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Abrir en el visor de origen", action: #selector(menuSource), keyEquivalent: "")
        for item in menu.items { item.target = self }
        NSMenu.popUpContextMenu(menu, with: e, for: self)
    }

    @objc private func menuCut() { project.cutAtPlayhead() }
    @objc private func menuDelete() { project.deleteSelected(ripple: false) }
    @objc private func menuRipple() { project.deleteSelected(ripple: true) }
    @objc private func menuLink() { project.toggleLink() }
    @objc private func menuNest() { project.nestSelection() }
    @objc private func menuUnnest() { project.unnestSelection() }
    @objc private func menuOpenNest() {
        if let n = project.selectedClips.first(where: \.isNest) { project.enterNest(n.id) }
    }
    @objc private func menuSource() {
        guard let id = project.selection.first, let c = project.clips.first(where: { $0.id == id }),
              let m = project.media.first(where: { $0.id == c.mediaId }) else { return }
        project.openSource(m)
    }

    // MARK: Desplazamiento y zoom

    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.option) || e.modifierFlags.contains(.command) {
            let f = exp(Double(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1))
            zoom(f, at: p.x)
            return
        }
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        project.scrollX = max(0, project.scrollX - Double(d) * (e.hasPreciseScrollingDeltas ? 1 : 14))
    }

    override func magnify(with e: NSEvent) {
        zoom(1 + Double(e.magnification), at: convert(e.locationInWindow, from: nil).x)
    }

    private func zoom(_ f: Double, at px: CGFloat) {
        let ax = max(Self.header, px)
        project.zoom(by: f, anchorTime: time(ax), anchorX: Double(ax - Self.header))
    }

    private func followPlayhead() {
        guard project.transport.playing, drag == .none else { return }
        let px = x(project.transport.time)
        if px > bounds.width - 30 || px < Self.header {
            project.scrollX = max(0, project.transport.time * project.pps - project.timelineWidth * 0.1)
        }
    }

    // MARK: Arrastrar desde la biblioteca o el Finder

    private func draggedMedia(_ s: NSDraggingInfo) -> MediaItem? {
        guard let str = s.draggingPasteboard.string(forType: .string), str.hasPrefix("ankmedia:"),
              let id = UUID(uuidString: String(str.dropFirst(9))) else { return nil }
        return project.media.first { $0.id == id }
    }

    private func updateGhost(_ s: NSDraggingInfo) {
        guard let m = draggedMedia(s) else { ghost = nil; return }
        let p = convert(s.draggingLocation, from: nil)
        origClips = project.clips
        var start = max(0, time(p.x))
        if let d = snapDelta(edges: [start, start + m.duration], exclude: []) { start = max(0, start + d) }
        let audio = !m.hasVideo
        var lane = audio ? 0 : project.targetV
        if let l = laneAt(p.y) { lane = (l.audio == audio || !audio) ? l.index : lane }
        lane = max(0, min((audio ? Project.aCount : Project.vCount) - 1, lane))
        ghost = (start, m.isStill ? 5 : m.duration, lane, audio)
        needsDisplay = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateGhost(sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateGhost(sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        ghost = nil
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let m = draggedMedia(sender), let g = ghost {
            ghost = nil
            project.place(m, at: g.start, track: g.lane)
            return true
        }
        ghost = nil
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        let startT = max(0, time(p.x))
        let project = self.project
        Task { @MainActor in
            var cursor = startT
            for u in urls {
                if let m = await project.importOne(u) {
                    project.place(m, at: cursor, track: m.hasVideo ? project.targetV : 0)
                    cursor += m.isStill ? 5 : m.duration
                }
            }
        }
        return true
    }
}

struct TimelineRep: NSViewRepresentable {
    let project: Project
    func makeNSView(context: Context) -> TimelineNSView { TimelineNSView(project: project) }
    func updateNSView(_ nsView: TimelineNSView, context: Context) {}
}
