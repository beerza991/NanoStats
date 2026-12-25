import Cocoa

// MARK: - Colors & Shared Drawing Helpers

func pingColor(_ s: PingSample) -> NSColor {
    switch s {
    case .timeout: return .systemRed
    case .ok(let ms):
        if ms < 50 { return .systemGreen }
        if ms < 100 { return .systemYellow }
        if ms < 200 { return .systemOrange }
        return .systemRed
    }
}

func loadColor(_ v: Double) -> NSColor {
    if v < 0.5 { return .systemGreen }
    if v < 0.8 { return .systemYellow }
    return .systemRed
}

func tempColor(_ c: Double) -> NSColor {
    if c < 55 { return .systemGreen }
    if c < 75 { return .systemYellow }
    if c < 90 { return .systemOrange }
    return .systemRed
}

func fanColor(_ rpm: Int, maxRpm: Int) -> NSColor {
    guard rpm > 0 else { return .secondaryLabelColor }
    let frac = maxRpm > 0 ? Double(rpm) / Double(maxRpm) : 0.3
    if frac < 0.5 { return .systemCyan }
    if frac < 0.8 { return .systemOrange }
    return .systemRed
}

func gpuColor(_ g: GPUInfo) -> NSColor {
    switch g.kind {
    case .appleSilicon: return .systemTeal
    case .integrated:   return .systemTeal
    case .discrete:     return .systemPink
    }
}

let cpuColor = NSColor.systemBlue
let eCoreColor = NSColor.systemCyan
let ramColor = NSColor.systemPurple
let netColor = NSColor.systemIndigo
let netDownColor = NSColor.systemCyan
let netUpColor = NSColor.systemIndigo
let powerUseColor = NSColor.systemOrange
let powerInColor = NSColor.systemGreen

extension PingSample {
    var isTimeout: Bool { if case .timeout = self { return true }; return false }
}

/// Smooth gradient-filled sparkline, values 0...1, newest on the right.
func drawSparkline(_ values: [Double], in r: NSRect, color: NSColor, slots: Int, fill: Bool = true, lineWidth: CGFloat = 1.25, showEndDot: Bool = false) {
    guard !values.isEmpty else { return }
    let shown = Array(values.suffix(slots))
    let step = r.width / CGFloat(max(1, slots - 1))
    let startX = r.maxX - CGFloat(shown.count - 1) * step
    let line = NSBezierPath()
    var lastPoint = NSPoint(x: r.maxX, y: r.minY)
    for (i, v) in shown.enumerated() {
        let p = NSPoint(x: startX + CGFloat(i) * step, y: r.minY + r.height * CGFloat(min(1, max(0, v))))
        i == 0 ? line.move(to: p) : line.line(to: p)
        lastPoint = p
    }
    if fill, shown.count > 1 {
        let area = line.copy() as! NSBezierPath
        area.line(to: NSPoint(x: r.maxX, y: r.minY))
        area.line(to: NSPoint(x: startX, y: r.minY))
        area.close()
        if let grad = NSGradient(starting: color.withAlphaComponent(0.36), ending: color.withAlphaComponent(0.02)) {
            NSGraphicsContext.saveGraphicsState()
            area.addClip()
            grad.draw(in: r, angle: -90)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            color.withAlphaComponent(0.24).setFill()
            area.fill()
        }
    }
    color.setStroke()
    line.lineWidth = lineWidth
    line.lineJoinStyle = .round
    line.lineCapStyle = .round
    line.stroke()

    if showEndDot {
        color.withAlphaComponent(0.25).setFill()
        NSBezierPath(ovalIn: NSRect(x: lastPoint.x - 3, y: lastPoint.y - 3, width: 6, height: 6)).fill()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: lastPoint.x - 1.5, y: lastPoint.y - 1.5, width: 3, height: 3)).fill()
    }
}

func drawPingBars(_ samples: [PingSample], in r: NSRect, slots: Int, scaleMax: Double, gap: CGFloat, monochrome: Bool = false) {
    let slotW = r.width / CGFloat(slots)
    let shown = samples.suffix(slots)
    let offset = slots - shown.count
    for (i, s) in shown.enumerated() {
        let h: CGFloat
        switch s {
        case .ok(let ms): h = max(1.5, r.height * CGFloat(min(ms, scaleMax) / scaleMax))
        case .timeout: h = r.height
        }
        let c = monochrome ? NSColor.labelColor : pingColor(s)
        (s.isTimeout ? c.withAlphaComponent(0.35) : c).setFill()
        let w = max(0.8, slotW - gap)
        NSBezierPath(roundedRect: NSRect(x: r.minX + CGFloat(offset + i) * slotW, y: r.minY, width: w, height: h),
                     xRadius: min(1.2, w / 2), yRadius: min(1.2, w / 2)).fill()
    }
}

func drawCard(_ r: NSRect) {
    let path = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
    NSColor.controlBackgroundColor.withAlphaComponent(0.48).setFill()
    path.fill()
    NSColor.labelColor.withAlphaComponent(0.10).setStroke()
    path.lineWidth = 0.5
    path.stroke()
}

func drawChartWell(_ r: NSRect) {
    let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
    NSColor.labelColor.withAlphaComponent(0.045).setFill()
    path.fill()
    NSColor.labelColor.withAlphaComponent(0.07).setStroke()
    path.lineWidth = 0.5
    path.stroke()

    NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
    for frac in [0.25, 0.5, 0.75] {
        let y = r.minY + r.height * CGFloat(frac)
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX + 2, y: y))
        p.line(to: NSPoint(x: r.maxX - 2, y: y))
        p.setLineDash([2, 2], count: 2, phase: 0)
        p.lineWidth = 0.5
        p.stroke()
    }
}

func drawProgressBar(_ r: NSRect, fraction: Double, color: NSColor) {
    let radius = r.height / 2
    NSColor.labelColor.withAlphaComponent(0.10).setFill()
    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()

    let clamped = min(1, max(0, fraction))
    guard clamped > 0.005 else { return }
    let fillRect = NSRect(x: r.minX, y: r.minY, width: max(r.height, r.width * CGFloat(clamped)), height: r.height)
    let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
    if let grad = NSGradient(starting: color.withAlphaComponent(0.82), ending: color) {
        NSGraphicsContext.saveGraphicsState()
        fillPath.addClip()
        grad.draw(in: fillRect, angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    } else {
        color.setFill()
        fillPath.fill()
    }
}

func drawSymbol(_ name: String, at origin: NSPoint, pointSize: CGFloat, weight: NSFont.Weight = .semibold, color: NSColor) {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight).applying(.init(paletteColors: [color]))
    guard let img = base.withSymbolConfiguration(cfg) else { return }
    let sz = img.size
    img.draw(in: NSRect(x: origin.x, y: origin.y, width: sz.width, height: sz.height))
}

@discardableResult
func drawPill(_ text: String, rightX: CGFloat, y: CGFloat, font: NSFont, fg: NSColor, bg: NSColor) -> CGFloat {
    let a = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: fg])
    let sz = a.size()
    let hPad: CGFloat = 6, vPad: CGFloat = 1.5
    let pillW = ceil(sz.width) + hPad * 2
    let pillH = ceil(sz.height) + vPad * 2
    let r = NSRect(x: rightX - pillW, y: y - vPad, width: pillW, height: pillH)
    bg.setFill()
    NSBezierPath(roundedRect: r, xRadius: 4.5, yRadius: 4.5).fill()
    a.draw(at: NSPoint(x: r.minX + hPad, y: y))
    return pillW
}

// MARK: - Snapshot passed to Dashboard

struct DashboardSnapshot {
    var hostDisplay = "1.1.1.1"
    var resolvedHost = "1.1.1.1"
    var chipName = "Apple Silicon"
    var pCoreCount = 0
    var eCoreCount = 0
    var uptime = "—"
    var loadAvg: (Double, Double, Double) = (0, 0, 0)

    var samples: [PingSample] = []
    var cpuHist: [Double] = []
    var pCoreHist: [Double] = []
    var eCoreHist: [Double] = []
    var gpus: [GPUInfo] = []
    var gpuHist: [UInt64: [Double]] = [:]
    var power = PowerInfo()
    var powerUseHist: [Double] = []
    var powerInHist: [Double] = []
    var thermal = ThermalInfo()
    var cpuTempHist: [Double] = []
    var gpuTempHist: [Double] = []
    var isCurveActive = false
    var activeCurveSensor: String?

    var memory = MemorySnapshot()
    var down = 0.0, up = 0.0
    var sessionDown = 0.0, sessionUp = 0.0
    var netInterface: (name: String, ip: String)?
    var gatewayIP: String?

    var disk = DiskSnapshot()
    var diskReadHist: [Double] = []
    var diskWriteHist: [Double] = []
    var processes = ProcessSnapshot()
    var bluetooth: [BluetoothDeviceInfo] = []
}

// MARK: - Scrollable Dashboard Canvas

final class DashboardCanvasView: NSView {
    var settings: Settings!
    var snap = DashboardSnapshot()
    var activeTab = 0   // 0 = Monitor, 1 = Apps, 2 = Devices

    static let width: CGFloat = 420

    private let pad: CGFloat = 12
    private let cardGap: CGFloat = 8
    private let cardPadX: CGFloat = 10
    private let cardPadY: CGFloat = 8

    private var font: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .regular) }
    private var smallFont: NSFont { .monospacedDigitSystemFont(ofSize: 10, weight: .regular) }
    private var bold: NSFont { .systemFont(ofSize: 12, weight: .semibold) }
    private var pillFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .bold) }

    // MARK: Exact Height Calculators

    private func pingCardHeight(_ s: Settings) -> CGFloat {
        var h: CGFloat = cardPadY + 18 + cardPadY
        if s.detailPingGraph { h += 6 + 50 }
        if s.detailPingStats { h += 6 + 15 }
        return h
    }

    private func cpuCardHeight(_ s: Settings) -> CGFloat {
        var h: CGFloat = cardPadY + 18 + cardPadY
        if s.detailCPUGraph { h += 6 + 44 }
        if s.detailCPUInfo { h += 6 + 15 }
        return h
    }

    private func gpuCardHeight(_ s: Settings) -> CGFloat {
        var h: CGFloat = cardPadY + 18 + cardPadY
        if s.detailGPUGraph { h += 6 + 44 }
        h += 6 + CGFloat(max(1, snap.gpus.count)) * 16
        return h
    }

    private func powerCardHeight(_ s: Settings) -> CGFloat {
        var h: CGFloat = cardPadY + 18 + cardPadY
        if s.detailPowerGraph { h += 6 + 44 }
        if s.detailPowerDetails { h += 6 + 15 }
        return h
    }

    private func thermalCardHeight(_ s: Settings) -> CGFloat {
        var h: CGFloat = cardPadY + 18 + cardPadY
        if s.detailThermalGraph { h += 6 + 44 }
        if s.detailThermalDetails { h += 6 + 15 }
        if s.detailFans && !snap.thermal.fans.isEmpty { h += 6 + CGFloat(snap.thermal.fans.count) * 17 }
        return h
    }

    private func memCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + 6 + 6 + 14 + cardPadY
    }

    private func netCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + 15 + cardPadY
    }

    private func topAppCardHeight(count: Int) -> CGFloat {
        cardPadY + 18 + 6 + CGFloat(max(1, count)) * 22 + cardPadY
    }

    private func memBreakdownCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + 4 * 22 + cardPadY
    }

    private func diskCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + 44 + 6 + CGFloat(max(1, snap.disk.volumes.count)) * 30 + cardPadY
    }

    private func batteryCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + 4 * 17 + cardPadY
    }

    private func bluetoothCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + CGFloat(max(1, snap.bluetooth.count)) * 22 + cardPadY
    }

    private func sysInfoCardHeight() -> CGFloat {
        cardPadY + 18 + 6 + 6 * 17 + cardPadY
    }

    func requiredHeight() -> CGFloat {
        guard let s = settings else { return 520 }
        var cardHeights: [CGFloat] = []
        switch activeTab {
        case 0:
            if s.detailPing { cardHeights.append(pingCardHeight(s)) }
            if s.detailCPU { cardHeights.append(cpuCardHeight(s)) }
            if s.detailGPU { cardHeights.append(gpuCardHeight(s)) }
            if s.detailPower { cardHeights.append(powerCardHeight(s)) }
            if s.detailThermal { cardHeights.append(thermalCardHeight(s)) }
            if s.detailRAM { cardHeights.append(memCardHeight()) }
            if s.detailNet { cardHeights.append(netCardHeight()) }
        case 1:
            cardHeights.append(topAppCardHeight(count: snap.processes.topCPU.count))
            cardHeights.append(topAppCardHeight(count: snap.processes.topRAM.count))
            cardHeights.append(memBreakdownCardHeight())
        default:
            cardHeights.append(diskCardHeight())
            if snap.power.hasBattery { cardHeights.append(batteryCardHeight()) }
            cardHeights.append(bluetoothCardHeight())
            cardHeights.append(sysInfoCardHeight())
        }
        guard !cardHeights.isEmpty else { return 60 }
        return pad * 2 + cardHeights.reduce(0, +) + cardGap * CGFloat(cardHeights.count - 1)
    }

    private func text(_ s: String, _ f: NSFont, _ c: NSColor = .labelColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
    }

    private func cardHeader(icon: String, accent: NSColor, title: String, subtitle: String? = nil, in card: NSRect) -> CGFloat {
        let topY = card.maxY - cardPadY - 15
        drawSymbol(icon, at: NSPoint(x: card.minX + cardPadX, y: topY + 1), pointSize: 11.5, weight: .semibold, color: accent)
        let titleAttr = text(title, bold)
        let titleX = card.minX + cardPadX + 18
        titleAttr.draw(at: NSPoint(x: titleX, y: topY))
        if let sub = subtitle, !sub.isEmpty {
            let subX = titleX + ceil(titleAttr.size().width) + 7
            let a = text(sub, smallFont, .secondaryLabelColor)
            let sz = a.size()
            let r = NSRect(x: subX, y: topY - 0.5, width: ceil(sz.width) + 10, height: ceil(sz.height) + 2)
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            a.draw(at: NSPoint(x: r.minX + 5, y: topY + 0.5))
        }
        return topY
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let s = settings else { return }
        let w = bounds.width - pad * 2
        let cw = w - cardPadX * 2
        var y = bounds.height - pad
        var anyCard = false
        func nextCardRect(_ cardH: CGFloat) -> NSRect {
            if anyCard { y -= cardGap }
            anyCard = true
            y -= cardH
            let r = NSRect(x: pad, y: y, width: w, height: cardH)
            drawCard(r)
            return r
        }

        switch activeTab {
        case 0:
            drawMonitorTab(s: s, cw: cw, nextCardRect: nextCardRect)
        case 1:
            drawAppsTab(cw: cw, nextCardRect: nextCardRect)
        default:
            drawDevicesTab(s: s, cw: cw, nextCardRect: nextCardRect)
        }

        if !anyCard {
            text("All Monitor sections hidden — open Customize…", font, .secondaryLabelColor)
                .draw(at: NSPoint(x: pad, y: bounds.height - 34))
        }
    }

    // MARK: Tab 0 — Monitor

    private func drawMonitorTab(s: Settings, cw: CGFloat, nextCardRect: (CGFloat) -> NSRect) {
        let slots = s.detailSlots

        // 1. Ping
        if s.detailPing {
            let card = nextCardRect(pingCardHeight(s))
            let pColor = snap.samples.last.map(pingColor) ?? .systemGreen
            let headY = cardHeader(icon: "network", accent: pColor, title: "Ping", subtitle: snap.hostDisplay, in: card)
            drawPill(Fmt.ping(snap.samples.last), rightX: card.maxX - cardPadX, y: headY, font: pillFont, fg: pColor, bg: pColor.withAlphaComponent(0.14))

            var cy = headY - 3
            if s.detailPingGraph {
                cy -= 6 + 50
                let pg = NSRect(x: card.minX + cardPadX, y: cy, width: cw, height: 50)
                drawChartWell(pg)
                let oks = snap.samples.suffix(slots).compactMap { sample -> Double? in if case .ok(let v) = sample { return v }; return nil }
                let scaleMax = max(100, (oks.max() ?? 0) * 1.15)
                drawPingBars(snap.samples, in: pg.insetBy(dx: 3, dy: 3), slots: slots, scaleMax: scaleMax, gap: 1)
                text("\(Int(scaleMax))ms", .systemFont(ofSize: 8.5, weight: .medium), .tertiaryLabelColor).draw(at: NSPoint(x: pg.minX + 5, y: pg.maxY - 12))
            }
            if s.detailPingStats {
                cy -= 6 + 15
                let st = PingStats(Array(snap.samples.suffix(slots)))
                let cols: [(String, String)] = [
                    ("min", st.count > 0 ? String(format: "%.0f", st.min) : "—"),
                    ("avg", st.count > 0 ? String(format: "%.0f", st.avg) : "—"),
                    ("max", st.count > 0 ? String(format: "%.0f", st.max) : "—"),
                    ("jitter", st.count > 0 ? String(format: "%.1f", st.jitter) : "—"),
                    ("loss", st.count > 0 ? String(format: "%.0f%%", st.loss * 100) : "—"),
                ]
                let colW = cw / CGFloat(cols.count)
                for (i, c) in cols.enumerated() {
                    let ms = NSMutableAttributedString(attributedString: text(c.0 + " ", smallFont, .secondaryLabelColor))
                    ms.append(text(c.1, smallFont))
                    ms.draw(at: NSPoint(x: card.minX + cardPadX + CGFloat(i) * colW, y: cy))
                }
            }
        }

        // 2. CPU
        if s.detailCPU {
            let card = nextCardRect(cpuCardHeight(s))
            let cpuNow = snap.cpuHist.last ?? 0
            let lc = loadColor(cpuNow)
            let headY = cardHeader(icon: "cpu", accent: cpuColor, title: "CPU", in: card)

            let pillW = drawPill(String(format: "%.0f%%", cpuNow * 100), rightX: card.maxX - cardPadX, y: headY, font: pillFont, fg: lc, bg: lc.withAlphaComponent(0.14))
            if let pNow = snap.pCoreHist.last, let eNow = snap.eCoreHist.last, (snap.pCoreCount > 0 || snap.eCoreCount > 0) {
                let pe = text(String(format: "P %.0f%% · E %.0f%%", pNow * 100, eNow * 100), smallFont, .secondaryLabelColor)
                pe.draw(at: NSPoint(x: card.maxX - cardPadX - pillW - 8 - ceil(pe.size().width), y: headY + 1))
            }

            var cy = headY - 3
            if s.detailCPUGraph {
                cy -= 6 + 44
                let cg = NSRect(x: card.minX + cardPadX, y: cy, width: cw, height: 44)
                drawChartWell(cg)
                let plot = cg.insetBy(dx: 2, dy: 2)
                if s.detailCPUPEGraph, !snap.eCoreHist.isEmpty {
                    drawSparkline(snap.eCoreHist, in: plot, color: eCoreColor.withAlphaComponent(0.8), slots: slots, fill: false, lineWidth: 1.0)
                }
                drawSparkline(snap.cpuHist, in: plot, color: cpuColor, slots: slots, fill: true, lineWidth: 1.35, showEndDot: true)
                text("100%", .systemFont(ofSize: 8.5, weight: .medium), .tertiaryLabelColor).draw(at: NSPoint(x: cg.minX + 5, y: cg.maxY - 12))
            }
            if s.detailCPUInfo {
                cy -= 6 + 15
                let cpuLine = NSMutableAttributedString()
                if snap.pCoreCount > 0 || snap.eCoreCount > 0 {
                    let pNow = snap.pCoreHist.last ?? 0
                    let eNow = snap.eCoreHist.last ?? 0
                    cpuLine.append(text("\(snap.pCoreCount)P ", smallFont, .secondaryLabelColor))
                    cpuLine.append(text(String(format: "%.0f%%", pNow * 100), smallFont, cpuColor))
                    cpuLine.append(text("   \(snap.eCoreCount)E ", smallFont, .secondaryLabelColor))
                    cpuLine.append(text(String(format: "%.0f%%", eNow * 100), smallFont, eCoreColor))
                } else {
                    cpuLine.append(text(snap.chipName, smallFont))
                }
                cpuLine.draw(at: NSPoint(x: card.minX + cardPadX, y: cy))

                let loadStr = String(format: "Load %.2f / %.2f / %.2f", snap.loadAvg.0, snap.loadAvg.1, snap.loadAvg.2)
                let loadAttr = text(loadStr, smallFont, .secondaryLabelColor)
                loadAttr.draw(at: NSPoint(x: card.maxX - cardPadX - ceil(loadAttr.size().width), y: cy))
            }
        }

        // 3. GPU
        if s.detailGPU {
            let card = nextCardRect(gpuCardHeight(s))
            let active = snap.gpus.filter { $0.poweredOn }
            let gpuNow = active.map(\.utilization).max() ?? 0
            let gc = loadColor(gpuNow)
            let headAccent = active.first.map(gpuColor) ?? .systemTeal
            let headY = cardHeader(icon: "display", accent: headAccent, title: "GPU", in: card)

            let pillW = drawPill(String(format: "%.0f%%", gpuNow * 100), rightX: card.maxX - cardPadX, y: headY, font: pillFont, fg: gc, bg: gc.withAlphaComponent(0.14))
            var gpuSub = ""
            if snap.gpus.count == 1, let g = snap.gpus.first, g.isAppleSilicon {
                if s.detailGPURenderTiler, let rU = g.rendererUtilization, let tU = g.tilerUtilization {
                    gpuSub = String(format: "Render %.0f%% · Tiler %.0f%%", rU * 100, tU * 100)
                }
            } else {
                let activeName: String
                if let disc = active.first(where: { !$0.isIntegrated }) {
                    activeName = "\(disc.shortName) (Discrete)"
                } else if let first = active.first {
                    activeName = first.isAppleSilicon ? first.shortName : "\(first.shortName) (Integrated)"
                } else {
                    activeName = "—"
                }
                gpuSub = "Active: \(activeName)"
            }
            if !gpuSub.isEmpty {
                let subAttr = text(gpuSub, smallFont, .secondaryLabelColor)
                subAttr.draw(at: NSPoint(x: card.maxX - cardPadX - pillW - 8 - ceil(subAttr.size().width), y: headY + 1))
            }

            var cy = headY - 3
            if s.detailGPUGraph {
                cy -= 6 + 44
                let gg = NSRect(x: card.minX + cardPadX, y: cy, width: cw, height: 44)
                drawChartWell(gg)
                let plot = gg.insetBy(dx: 2, dy: 2)
                for g in snap.gpus {
                    drawSparkline(snap.gpuHist[g.id] ?? [], in: plot, color: gpuColor(g), slots: slots, fill: g.poweredOn, lineWidth: 1.35, showEndDot: g.poweredOn)
                }
                text("100%", .systemFont(ofSize: 8.5, weight: .medium), .tertiaryLabelColor).draw(at: NSPoint(x: gg.minX + 5, y: gg.maxY - 12))
            }

            cy -= 6
            if snap.gpus.isEmpty {
                cy -= 16
                text("No GPU telemetry available", smallFont, .tertiaryLabelColor).draw(at: NSPoint(x: card.minX + cardPadX, y: cy))
            } else {
                let singleApple = (snap.gpus.count == 1 && snap.gpus[0].isAppleSilicon)
                for g in snap.gpus {
                    cy -= 16
                    gpuColor(g).setFill()
                    NSBezierPath(ovalIn: NSRect(x: card.minX + cardPadX + 1, y: cy + 3, width: 7, height: 7)).fill()

                    let line = NSMutableAttributedString(attributedString: text(g.displayName, smallFont))
                    if singleApple {
                        if s.detailGPUMem, let mem = g.inUseMemoryBytes {
                            line.append(text("   VRAM ", smallFont, .secondaryLabelColor))
                            line.append(text(Fmt.mem(mem), smallFont))
                        }
                    } else {
                        line.append(text("  " + (g.poweredOn ? "● ON" : "○ OFF"), smallFont, g.poweredOn ? .systemGreen : .tertiaryLabelColor))
                        if g.poweredOn { line.append(text(String(format: "  %.0f%%", g.utilization * 100), smallFont)) }
                    }
                    line.draw(at: NSPoint(x: card.minX + cardPadX + 13, y: cy))

                    if s.detailGPUApp, g.poweredOn, let app = g.lastApp {
                        let style = NSMutableParagraphStyle()
                        style.lineBreakMode = .byTruncatingTail
                        style.alignment = .right
                        let a = NSAttributedString(string: app, attributes: [
                            .font: smallFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style,
                        ])
                        let maxW: CGFloat = 120
                        a.draw(in: NSRect(x: card.maxX - cardPadX - maxW, y: cy, width: maxW, height: 14))
                    }
                }
            }
        }

        // 4. Power
        if s.detailPower {
            let card = nextCardRect(powerCardHeight(s))
            let headY = cardHeader(icon: "bolt.fill", accent: powerUseColor, title: "Power", in: card)

            var rightX = card.maxX - cardPadX
            let useStr = snap.power.systemW.map { String(format: "%.1fW", $0) } ?? "—"
            let pw = drawPill("Use \(useStr)", rightX: rightX, y: headY, font: pillFont, fg: powerUseColor, bg: powerUseColor.withAlphaComponent(0.14))
            rightX -= pw + 6
            if snap.power.hasBattery && (snap.power.pluggedIn || (snap.power.adapterInW ?? 0) > 0.1) {
                let inStr = snap.power.adapterInW.map { String(format: "%.1fW", $0) } ?? "—"
                drawPill("In \(inStr)", rightX: rightX, y: headY, font: pillFont, fg: powerInColor, bg: powerInColor.withAlphaComponent(0.14))
            }

            var cy = headY - 3
            if s.detailPowerGraph {
                cy -= 6 + 44
                let pwg = NSRect(x: card.minX + cardPadX, y: cy, width: cw, height: 44)
                drawChartWell(pwg)
                let plot = pwg.insetBy(dx: 2, dy: 2)
                let pMax = max(15, max(snap.powerUseHist.suffix(slots).max() ?? 0, snap.powerInHist.suffix(slots).max() ?? 0) * 1.15)
                if s.detailPowerInGraph, snap.power.hasBattery, snap.powerInHist.suffix(slots).contains(where: { $0 > 0.1 }) {
                    drawSparkline(snap.powerInHist.map { $0 / pMax }, in: plot, color: powerInColor, slots: slots, fill: false, lineWidth: 1.05)
                }
                drawSparkline(snap.powerUseHist.map { $0 / pMax }, in: plot, color: powerUseColor, slots: slots, fill: true, lineWidth: 1.35, showEndDot: true)
                text("\(Int(pMax))W", .systemFont(ofSize: 8.5, weight: .medium), .tertiaryLabelColor).draw(at: NSPoint(x: pwg.minX + 5, y: pwg.maxY - 12))
            }

            if s.detailPowerDetails {
                cy -= 6 + 15
                let pLine = NSMutableAttributedString()
                pLine.append(text("Sys ", smallFont, .secondaryLabelColor))
                pLine.append(text(snap.power.systemW.map { String(format: "%.1fW", $0) } ?? "—", smallFont))
                if let soc = snap.power.socW {
                    pLine.append(text("  SoC ", smallFont, .secondaryLabelColor))
                    pLine.append(text(String(format: "%.1fW", soc), smallFont, .systemYellow))
                }
                if snap.power.hasBattery {
                    pLine.append(text("  Chg ", smallFont, .secondaryLabelColor))
                    let inStr = snap.power.adapterInW.map { String(format: "%.1fW", $0) } ?? "—"
                    let ratedStr = snap.power.adapterRatedW.map { "(\($0)W)" } ?? ""
                    pLine.append(text(snap.power.pluggedIn ? "\(inStr)\(ratedStr)" : "Off", smallFont, snap.power.pluggedIn ? powerInColor : .tertiaryLabelColor))
                    if snap.power.percent != nil || snap.power.batteryW != nil {
                        pLine.append(text("  Bat ", smallFont, .secondaryLabelColor))
                        let pctStr = snap.power.percent.map { "\($0)% " } ?? ""
                        if let bw = snap.power.batteryW {
                            let sign = bw >= 0 ? "+" : "−"
                            pLine.append(text(pctStr + String(format: "%@%.1fW", sign, abs(bw)), smallFont, bw >= 0.05 ? powerInColor : .labelColor))
                        } else {
                            pLine.append(text(pctStr, smallFont))
                        }
                    }
                } else {
                    pLine.append(text("   AC Power", smallFont, .secondaryLabelColor))
                }
                pLine.draw(at: NSPoint(x: card.minX + cardPadX, y: cy))
            }
        }

        // 5. Temp & Fan
        if s.detailThermal {
            let card = nextCardRect(thermalCardHeight(s))
            let tAccent = snap.thermal.cpuC.map(tempColor) ?? .systemOrange
            let headY = cardHeader(icon: "thermometer.medium", accent: tAccent, title: "Temp & Fan", in: card)

            var rightX = card.maxX - cardPadX
            if let c = snap.thermal.cpuC {
                let tc = tempColor(c)
                let pw = drawPill(String(format: "%.0f°C", c), rightX: rightX, y: headY, font: pillFont, fg: tc, bg: tc.withAlphaComponent(0.14))
                rightX -= pw + 6
            }
            if let rpm = snap.thermal.maxFanRPM {
                let maxR = snap.thermal.fans.map(\.maxRpm).max() ?? 6000
                let fc = fanColor(rpm, maxRpm: maxR)
                drawPill("\(rpm) RPM", rightX: rightX, y: headY, font: pillFont, fg: fc, bg: fc.withAlphaComponent(0.12))
            }

            var cy = headY - 3
            if s.detailThermalGraph {
                cy -= 6 + 44
                let tg = NSRect(x: card.minX + cardPadX, y: cy, width: cw, height: 44)
                drawChartWell(tg)
                let plot = tg.insetBy(dx: 2, dy: 2)
                let tMin = 20.0, tMax = 105.0
                let norm: (Double) -> Double = { min(1, max(0, ($0 - tMin) / (tMax - tMin))) }
                if !snap.gpuTempHist.isEmpty {
                    drawSparkline(snap.gpuTempHist.map(norm), in: plot, color: NSColor.systemTeal.withAlphaComponent(0.85), slots: slots, fill: false, lineWidth: 1.05)
                }
                drawSparkline(snap.cpuTempHist.map(norm), in: plot, color: tAccent, slots: slots, fill: true, lineWidth: 1.35, showEndDot: true)
                text("105°C", .systemFont(ofSize: 8.5, weight: .medium), .tertiaryLabelColor).draw(at: NSPoint(x: tg.minX + 5, y: tg.maxY - 12))
            }

            if s.detailThermalDetails {
                cy -= 6 + 15
                let tLine = NSMutableAttributedString()
                let items: [(String, Double?)] = [
                    ("CPU ", snap.thermal.cpuC),
                    ("GPU ", snap.thermal.gpuC),
                    ("SSD ", snap.thermal.ssdC),
                    ("Bat ", snap.thermal.batteryC),
                ]
                var first = true
                for (lbl, val) in items {
                    guard let v = val else { continue }
                    if !first { tLine.append(text("   ", smallFont)) }
                    first = false
                    tLine.append(text(lbl, smallFont, .secondaryLabelColor))
                    tLine.append(text(String(format: "%.1f°", v), smallFont, lbl == "CPU " || lbl == "GPU " ? tempColor(v) : .labelColor))
                }
                if tLine.length == 0 {
                    tLine.append(text("No temperature sensors detected", smallFont, .tertiaryLabelColor))
                }
                tLine.draw(at: NSPoint(x: card.minX + cardPadX, y: cy))
            }

            if s.detailFans && !snap.thermal.fans.isEmpty {
                cy -= 6
                for f in snap.thermal.fans {
                    cy -= 17
                    let fc = fanColor(f.rpm, maxRpm: f.maxRpm)
                    drawSymbol("fan.fill", at: NSPoint(x: card.minX + cardPadX, y: cy + 2), pointSize: 10, weight: .medium, color: fc)
                    text("Fan \(f.index + 1)", smallFont, .secondaryLabelColor).draw(at: NSPoint(x: card.minX + cardPadX + 15, y: cy + 1))

                    let pctStr = f.rpm > 0 && f.maxRpm > 0 ? String(format: " (%.0f%%)", f.fraction * 100) : ""
                    let valStr = text("\(f.rpm) RPM\(pctStr)", smallFont, f.rpm > 0 ? fc : .secondaryLabelColor)
                    let valW = ceil(valStr.size().width)
                    valStr.draw(at: NSPoint(x: card.maxX - cardPadX - valW, y: cy + 1))

                    let barLeft = card.minX + cardPadX + 58
                    let barRight = card.maxX - cardPadX - max(74, valW) - 10
                    if barRight > barLeft + 24 {
                        drawProgressBar(NSRect(x: barLeft, y: cy + 4.5, width: barRight - barLeft, height: 5), fraction: f.fraction, color: fc)
                    }
                }
            }
        }

        // 6. Memory
        if s.detailRAM {
            let card = nextCardRect(memCardHeight())
            let mem = snap.memory
            let frac = mem.total > 0 ? mem.used / mem.total : 0
            let barColor: NSColor = frac >= 0.90 ? .systemRed : (frac >= 0.75 ? .systemYellow : ramColor)
            let headY = cardHeader(icon: "memorychip", accent: ramColor, title: "Memory", in: card)

            var rightX = card.maxX - cardPadX
            if s.detailRAMPercent {
                let pw = drawPill(String(format: "%.0f%%", frac * 100), rightX: rightX, y: headY, font: pillFont, fg: barColor, bg: barColor.withAlphaComponent(0.14))
                rightX -= pw + 8
            }
            let gbAttr = text("\(Fmt.gb(mem.used)) / \(Fmt.gb(mem.total))", smallFont, .secondaryLabelColor)
            gbAttr.draw(at: NSPoint(x: rightX - ceil(gbAttr.size().width), y: headY + 1))

            let barY = headY - 12
            drawProgressBar(NSRect(x: card.minX + cardPadX, y: barY, width: cw, height: 6), fraction: frac, color: barColor)

            let subY = barY - 20
            let mLine = NSMutableAttributedString()
            mLine.append(text("App ", smallFont, .secondaryLabelColor)); mLine.append(text(Fmt.mem(mem.app), smallFont))
            mLine.append(text("   Wired ", smallFont, .secondaryLabelColor)); mLine.append(text(Fmt.mem(mem.wired), smallFont))
            mLine.append(text("   Comp ", smallFont, .secondaryLabelColor)); mLine.append(text(Fmt.mem(mem.compressed), smallFont))
            mLine.append(text("   Swap ", smallFont, .secondaryLabelColor))
            mLine.append(text(Fmt.mem(mem.swapUsed), smallFont, mem.swapUsed > 1_073_741_824 ? .systemOrange : .labelColor))
            mLine.draw(at: NSPoint(x: card.minX + cardPadX, y: subY))
        }

        // 7. Network
        if s.detailNet {
            let card = nextCardRect(netCardHeight())
            let headY = cardHeader(icon: "arrow.up.arrow.down", accent: netColor, title: "Network", subtitle: s.netUnit.title, in: card)

            let netStr = NSMutableAttributedString()
            netStr.append(text("↓ ", smallFont, netDownColor))
            netStr.append(text(Fmt.rate(snap.down, unit: s.netUnit), smallFont, .labelColor))
            netStr.append(text("   ↑ ", smallFont, netUpColor))
            netStr.append(text(Fmt.rate(snap.up, unit: s.netUnit), smallFont, .labelColor))
            netStr.draw(at: NSPoint(x: card.maxX - cardPadX - ceil(netStr.size().width), y: headY + 1))

            let subY = headY - 21
            let ifaceStr = snap.netInterface.map { "\($0.name) · \($0.ip)" } ?? "Disconnected"
            text(ifaceStr, smallFont, .secondaryLabelColor).draw(at: NSPoint(x: card.minX + cardPadX, y: subY))

            let sesStr = NSMutableAttributedString()
            sesStr.append(text("Session  ", smallFont, .tertiaryLabelColor))
            sesStr.append(text("↓\(Fmt.mem(snap.sessionDown))", smallFont, .secondaryLabelColor))
            sesStr.append(text("  ↑\(Fmt.mem(snap.sessionUp))", smallFont, .secondaryLabelColor))
            sesStr.draw(at: NSPoint(x: card.maxX - cardPadX - ceil(sesStr.size().width), y: subY))
        }
    }

    // MARK: Tab 1 — Apps

    private func drawAppsTab(cw: CGFloat, nextCardRect: (CGFloat) -> NSRect) {
        // 1. Top CPU Apps
        let cpuCard = nextCardRect(topAppCardHeight(count: snap.processes.topCPU.count))
        let cpuHeadY = cardHeader(icon: "flame.fill", accent: .systemOrange, title: "Top CPU Apps", in: cpuCard)
        if snap.processes.totalProcesses > 0 {
            drawPill("\(snap.processes.totalProcesses) procs", rightX: cpuCard.maxX - cardPadX, y: cpuHeadY, font: smallFont, fg: .secondaryLabelColor, bg: NSColor.labelColor.withAlphaComponent(0.08))
        }
        var cy = cpuHeadY - 6
        if snap.processes.topCPU.isEmpty {
            cy -= 22
            text("Sampling running processes…", smallFont, .tertiaryLabelColor).draw(at: NSPoint(x: cpuCard.minX + cardPadX, y: cy + 5))
        } else {
            let maxCPU = max(100.0, snap.processes.topCPU.first?.cpu ?? 100.0)
            for app in snap.processes.topCPU {
                cy -= 22
                drawAppBarRow(
                    in: cpuCard, y: cy, cw: cw,
                    name: app.name, count: app.processCount,
                    rightText: String(format: "%.1f%%", app.cpu),
                    fraction: app.cpu / maxCPU,
                    color: loadColor(min(1, app.cpu / 150.0))
                )
            }
        }

        // 2. Top Memory Apps
        let ramCard = nextCardRect(topAppCardHeight(count: snap.processes.topRAM.count))
        let ramHeadY = cardHeader(icon: "memorychip", accent: ramColor, title: "Top Memory Apps", in: ramCard)
        drawPill(Fmt.gb(snap.memory.used), rightX: ramCard.maxX - cardPadX, y: ramHeadY, font: smallFont, fg: ramColor, bg: ramColor.withAlphaComponent(0.14))
        cy = ramHeadY - 6
        if snap.processes.topRAM.isEmpty {
            cy -= 22
            text("Sampling running processes…", smallFont, .tertiaryLabelColor).draw(at: NSPoint(x: ramCard.minX + cardPadX, y: cy + 5))
        } else {
            let memTotal = max(1, snap.memory.total)
            for app in snap.processes.topRAM {
                cy -= 22
                drawAppBarRow(
                    in: ramCard, y: cy, cw: cw,
                    name: app.name, count: app.processCount,
                    rightText: Fmt.mem(app.ramBytes),
                    fraction: app.ramBytes / memTotal,
                    color: ramColor
                )
            }
        }

        // 3. Memory & Swap Breakdown
        let brkCard = nextCardRect(memBreakdownCardHeight())
        let mem = snap.memory
        let brkHeadY = cardHeader(icon: "chart.bar.xaxis", accent: .systemBlue, title: "Memory & Swap Breakdown", in: brkCard)
        drawPill("\(Fmt.gb(mem.used)) / \(Fmt.gb(mem.total))", rightX: brkCard.maxX - cardPadX, y: brkHeadY, font: smallFont, fg: .secondaryLabelColor, bg: NSColor.labelColor.withAlphaComponent(0.08))

        let memRows: [(String, Double, Double, NSColor)] = [
            ("App Memory", mem.app, mem.total, .systemBlue),
            ("Wired", mem.wired, mem.total, .systemOrange),
            ("Compressed", mem.compressed, mem.total, ramColor),
            ("Swap Used", mem.swapUsed, max(mem.swapTotal, max(mem.swapUsed, 1)), mem.swapUsed > 1_073_741_824 ? .systemRed : .systemTeal),
        ]
        cy = brkHeadY - 6
        for (label, used, denom, col) in memRows {
            cy -= 22
            let frac = denom > 0 ? min(1, max(0, used / denom)) : 0
            text(label, smallFont, .secondaryLabelColor).draw(at: NSPoint(x: brkCard.minX + cardPadX, y: cy + 8))
            let valStr = label == "Swap Used" && mem.swapTotal > 0 ? "\(Fmt.mem(used)) / \(Fmt.mem(mem.swapTotal))" : Fmt.mem(used)
            let valAttr = text(valStr, smallFont, .labelColor)
            valAttr.draw(at: NSPoint(x: brkCard.maxX - cardPadX - ceil(valAttr.size().width), y: cy + 8))
            drawProgressBar(NSRect(x: brkCard.minX + cardPadX, y: cy + 1, width: cw, height: 4.5), fraction: frac, color: col)
        }
    }

    private func drawAppBarRow(in card: NSRect, y: CGFloat, cw: CGFloat, name: String, count: Int, rightText: String, fraction: Double, color: NSColor) {
        let title = count > 1 ? "\(name) (\(count))" : name
        let valAttr = text(rightText, smallFont, .labelColor)
        let valW = ceil(valAttr.size().width)
        valAttr.draw(at: NSPoint(x: card.maxX - cardPadX - valW, y: y + 8))

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let nameAttr = NSAttributedString(string: title, attributes: [
            .font: smallFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
        nameAttr.draw(in: NSRect(x: card.minX + cardPadX, y: y + 8, width: cw - valW - 10, height: 14))
        drawProgressBar(NSRect(x: card.minX + cardPadX, y: y + 1, width: cw, height: 4), fraction: fraction, color: color)
    }

    // MARK: Tab 2 — Devices

    private func drawDevicesTab(s: Settings, cw: CGFloat, nextCardRect: (CGFloat) -> NSRect) {
        let slots = s.detailSlots

        // 1. Storage & Disk I/O
        let dCard = nextCardRect(diskCardHeight())
        let dHeadY = cardHeader(icon: "internaldrive", accent: .systemBlue, title: "Storage & Disk I/O", in: dCard)
        var rightX = dCard.maxX - cardPadX
        let wPill = drawPill("W \(Fmt.rate(snap.disk.writeBytesPerSec, unit: .autoBytes))", rightX: rightX, y: dHeadY, font: smallFont, fg: .systemOrange, bg: NSColor.systemOrange.withAlphaComponent(0.14))
        rightX -= wPill + 5
        drawPill("R \(Fmt.rate(snap.disk.readBytesPerSec, unit: .autoBytes))", rightX: rightX, y: dHeadY, font: smallFont, fg: .systemCyan, bg: NSColor.systemCyan.withAlphaComponent(0.14))

        var cy = dHeadY - 6 - 44
        let dg = NSRect(x: dCard.minX + cardPadX, y: cy, width: cw, height: 44)
        drawChartWell(dg)
        let plot = dg.insetBy(dx: 2, dy: 2)
        let dMax = max(1_048_576.0, max(snap.diskReadHist.suffix(slots).max() ?? 0, snap.diskWriteHist.suffix(slots).max() ?? 0) * 1.15)
        drawSparkline(snap.diskWriteHist.map { $0 / dMax }, in: plot, color: .systemOrange, slots: slots, fill: false, lineWidth: 1.1)
        drawSparkline(snap.diskReadHist.map { $0 / dMax }, in: plot, color: .systemCyan, slots: slots, fill: true, lineWidth: 1.3, showEndDot: true)
        text(Fmt.rate(dMax, unit: .autoBytes), .systemFont(ofSize: 8.5, weight: .medium), .tertiaryLabelColor).draw(at: NSPoint(x: dg.minX + 5, y: dg.maxY - 12))

        cy -= 6
        if snap.disk.volumes.isEmpty {
            cy -= 30
            text("No mounted volumes found", smallFont, .tertiaryLabelColor).draw(at: NSPoint(x: dCard.minX + cardPadX, y: cy + 10))
        } else {
            for vol in snap.disk.volumes {
                cy -= 30
                let icon = vol.isInternal ? "internaldrive.fill" : "externaldrive.fill"
                let col: NSColor = vol.usedFraction > 0.90 ? .systemRed : (vol.usedFraction > 0.75 ? .systemYellow : .systemBlue)
                drawSymbol(icon, at: NSPoint(x: dCard.minX + cardPadX, y: cy + 14), pointSize: 10, weight: .medium, color: col)
                text(vol.name, smallFont, .labelColor).draw(at: NSPoint(x: dCard.minX + cardPadX + 16, y: cy + 13))

                let spaceStr = "\(Fmt.gb(vol.usedBytes)) / \(Fmt.gb(vol.totalBytes))  (\(Fmt.gb(vol.freeBytes)) free)"
                let spaceAttr = text(spaceStr, smallFont, .secondaryLabelColor)
                spaceAttr.draw(at: NSPoint(x: dCard.maxX - cardPadX - ceil(spaceAttr.size().width), y: cy + 13))
                drawProgressBar(NSRect(x: dCard.minX + cardPadX, y: cy + 4, width: cw, height: 5), fraction: vol.usedFraction, color: col)
            }
        }

        // 2. Battery Health
        if snap.power.hasBattery {
            let bCard = nextCardRect(batteryCardHeight())
            let p = snap.power
            let bColor: NSColor = p.charging ? .systemGreen : ((p.percent ?? 100) <= 20 ? .systemRed : .systemTeal)
            let bHeadY = cardHeader(icon: p.charging ? "battery.100percent.bolt" : "battery.100percent", accent: bColor, title: "Battery Health", in: bCard)
            let statusStr = p.charging ? "Charging" : (p.pluggedIn ? "Plugged In" : "On Battery")
            var bRight = bCard.maxX - cardPadX
            if let pct = p.percent {
                let pw = drawPill("\(pct)%", rightX: bRight, y: bHeadY, font: pillFont, fg: bColor, bg: bColor.withAlphaComponent(0.14))
                bRight -= pw + 6
            }
            let stAttr = text(statusStr, smallFont, .secondaryLabelColor)
            stAttr.draw(at: NSPoint(x: bRight - ceil(stAttr.size().width), y: bHeadY + 1))

            let healthText: String
            if let hp = p.healthPercent, let nom = p.nominalCapacity, let des = p.designCapacity {
                healthText = "\(hp)% (\(nom) / \(des) mAh)"
            } else if let hp = p.healthPercent {
                healthText = "\(hp)%"
            } else {
                healthText = "—"
            }

            let timeText: String
            if let m = p.timeRemainingMin {
                let hrs = m / 60, rem = m % 60
                let dur = hrs > 0 ? "\(hrs)h \(rem)m" : "\(rem)m"
                timeText = p.charging ? "\(dur) to full" : "\(dur) remaining"
            } else {
                timeText = p.pluggedIn && !p.charging ? "Fully Charged" : "Calculating…"
            }

            let elecText: String
            if let v = p.voltageV, let a = p.amperageA {
                let rated = p.adapterRatedW.map { "  ·  \($0)W Adapter" } ?? ""
                elecText = String(format: "%.2fV  %.2fA%@", v, a, rated)
            } else {
                elecText = p.adapterRatedW.map { "\($0)W Adapter" } ?? "—"
            }

            let bRows: [(String, String)] = [
                ("Health", healthText),
                ("Cycle Count", p.cycleCount.map { "\($0) cycles" } ?? "—"),
                ("Time", timeText),
                ("Electrical", elecText),
            ]
            cy = bHeadY - 6
            for (k, v) in bRows {
                cy -= 17
                drawKVRow(in: bCard, y: cy, key: k, value: v)
            }
        }

        // 3. Bluetooth Devices
        let btCard = nextCardRect(bluetoothCardHeight())
        let btHeadY = cardHeader(icon: "wave.3.right", accent: .systemBlue, title: "Bluetooth Devices", in: btCard)
        drawPill("\(snap.bluetooth.count) connected", rightX: btCard.maxX - cardPadX, y: btHeadY, font: smallFont, fg: .secondaryLabelColor, bg: NSColor.labelColor.withAlphaComponent(0.08))
        cy = btHeadY - 6
        if snap.bluetooth.isEmpty {
            cy -= 22
            text("No connected Bluetooth devices", smallFont, .tertiaryLabelColor).draw(at: NSPoint(x: btCard.minX + cardPadX, y: cy + 4))
        } else {
            for dev in snap.bluetooth {
                cy -= 22
                drawSymbol(dev.symbolName, at: NSPoint(x: btCard.minX + cardPadX, y: cy + 4), pointSize: 10.5, weight: .medium, color: .systemBlue)
                let label = dev.category.isEmpty ? dev.name : "\(dev.name) · \(dev.category)"
                text(label, smallFont, .labelColor).draw(at: NSPoint(x: btCard.minX + cardPadX + 18, y: cy + 4))

                var rx = btCard.maxX - cardPadX
                if let c = dev.batteryCase {
                    let pw = drawPill("C \(c)%", rightX: rx, y: cy + 4, font: smallFont, fg: c <= 20 ? .systemRed : .secondaryLabelColor, bg: NSColor.labelColor.withAlphaComponent(0.08))
                    rx -= pw + 4
                }
                if let r = dev.batteryRight {
                    let pw = drawPill("R \(r)%", rightX: rx, y: cy + 4, font: smallFont, fg: r <= 20 ? .systemRed : .systemGreen, bg: NSColor.systemGreen.withAlphaComponent(0.14))
                    rx -= pw + 4
                }
                if let l = dev.batteryLeft {
                    let pw = drawPill("L \(l)%", rightX: rx, y: cy + 4, font: smallFont, fg: l <= 20 ? .systemRed : .systemGreen, bg: NSColor.systemGreen.withAlphaComponent(0.14))
                    rx -= pw + 4
                }
                if let m = dev.batteryMain {
                    let fc: NSColor = m <= 20 ? .systemRed : .systemGreen
                    drawPill("\(m)%", rightX: rx, y: cy + 4, font: smallFont, fg: fc, bg: fc.withAlphaComponent(0.14))
                }
            }
        }

        // 4. Network & System Info
        let sCard = nextCardRect(sysInfoCardHeight())
        let sHeadY = cardHeader(icon: "info.circle", accent: .systemIndigo, title: "Network & System", in: sCard)
        let ifaceVal = snap.netInterface.map { "\($0.name)  (\($0.ip))" } ?? "Offline"
        let gwVal = snap.gatewayIP ?? "—"
        let sRows: [(String, String)] = [
            ("Interface", ifaceVal),
            ("Gateway", gwVal),
            ("Ping Target", snap.hostDisplay),
            ("Session Traffic", "↓ \(Fmt.mem(snap.sessionDown))   ↑ \(Fmt.mem(snap.sessionUp))"),
            ("Uptime", snap.uptime),
            ("Load Average", String(format: "%.2f  ·  %.2f  ·  %.2f", snap.loadAvg.0, snap.loadAvg.1, snap.loadAvg.2)),
        ]
        cy = sHeadY - 6
        for (k, v) in sRows {
            cy -= 17
            drawKVRow(in: sCard, y: cy, key: k, value: v)
        }
    }

    private func drawKVRow(in card: NSRect, y: CGFloat, key: String, value: String) {
        text(key, smallFont, .secondaryLabelColor).draw(at: NSPoint(x: card.minX + cardPadX, y: y + 1))
        let va = text(value, smallFont, .labelColor)
        va.draw(at: NSPoint(x: card.maxX - cardPadX - ceil(va.size().width), y: y + 1))
    }
}

// MARK: - Interactive Fan Control Pane

private final class PopoverFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class PopoverCardView: NSView {
    override var wantsUpdateLayer: Bool { true }

    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55).cgColor
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
        layer?.borderWidth = 0.5
        layer?.cornerRadius = 10
    }
}

private final class FanBarView: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    var barColor: NSColor = .systemCyan { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        drawProgressBar(bounds, fraction: fraction, color: barColor)
    }
}

private final class FanCurveGraphView: NSView {
    var config = FanCurveConfig.balanced { didSet { needsDisplay = true } }
    var hwMinRpm = 2300 { didSet { needsDisplay = true } }
    var hwMaxRpm = 6800 { didSet { needsDisplay = true } }
    var currentTemp: Double? { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        drawChartWell(r)

        let padL: CGFloat = 6, padR: CGFloat = 6, padT: CGFloat = 12, padB: CGFloat = 14
        let plot = NSRect(x: r.minX + padL, y: r.minY + padB, width: max(20, r.width - padL - padR), height: max(20, r.height - padT - padB))

        let tMin = 30.0, tMax = 100.0
        let maxY = Double(max(hwMaxRpm, 1000))
        let minR = config.minRpm > 0 ? min(hwMaxRpm, max(hwMinRpm, config.minRpm)) : hwMinRpm
        let maxR = config.maxRpm > 0 ? min(hwMaxRpm, max(minR, config.maxRpm)) : hwMaxRpm

        func xFor(_ t: Double) -> CGFloat {
            let f = min(1, max(0, (t - tMin) / (tMax - tMin)))
            return plot.minX + plot.width * CGFloat(f)
        }
        func yFor(_ rpm: Double) -> CGFloat {
            let f = min(1, max(0, rpm / maxY))
            return plot.minY + plot.height * CGFloat(f)
        }

        let smallLbl = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .medium)
        for t in [40, 60, 80] {
            let gx = xFor(Double(t))
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            let p = NSBezierPath()
            p.move(to: NSPoint(x: gx, y: plot.minY))
            p.line(to: NSPoint(x: gx, y: plot.maxY))
            p.lineWidth = 0.5
            p.stroke()

            let a = NSAttributedString(string: "\(t)°", attributes: [.font: smallLbl, .foregroundColor: NSColor.tertiaryLabelColor])
            a.draw(at: NSPoint(x: gx - a.size().width / 2, y: r.minY + 2))
        }

        // 95°C safety marker
        let safetyX = xFor(95.0)
        NSColor.systemRed.withAlphaComponent(0.45).setStroke()
        let sp = NSBezierPath()
        sp.move(to: NSPoint(x: safetyX, y: plot.minY))
        sp.line(to: NSPoint(x: safetyX, y: plot.maxY))
        sp.setLineDash([2, 2], count: 2, phase: 0)
        sp.lineWidth = 0.8
        sp.stroke()

        // Curve path points
        let startX = xFor(config.startTemp)
        let endX = xFor(config.maxTemp)
        let yZero = yFor(0)
        let yMin = yFor(Double(minR))
        let yMax = yFor(Double(maxR))
        let yHwMax = yFor(Double(hwMaxRpm))

        let line = NSBezierPath()
        if config.silentBelowStart {
            line.move(to: NSPoint(x: plot.minX, y: yZero))
            line.line(to: NSPoint(x: startX, y: yZero))
            line.line(to: NSPoint(x: startX, y: yMin))
        } else {
            line.move(to: NSPoint(x: plot.minX, y: yMin))
            line.line(to: NSPoint(x: startX, y: yMin))
        }
        line.line(to: NSPoint(x: endX, y: yMax))
        line.line(to: NSPoint(x: safetyX, y: yMax))
        if yHwMax > yMax {
            line.line(to: NSPoint(x: safetyX, y: yHwMax))
        }
        line.line(to: NSPoint(x: plot.maxX, y: yHwMax))

        // Gradient fill under active curve
        let area = line.copy() as! NSBezierPath
        area.line(to: NSPoint(x: plot.maxX, y: plot.minY))
        area.line(to: NSPoint(x: plot.minX, y: plot.minY))
        area.close()
        if let grad = NSGradient(starting: NSColor.systemCyan.withAlphaComponent(0.32), ending: NSColor.systemCyan.withAlphaComponent(0.02)) {
            NSGraphicsContext.saveGraphicsState()
            area.addClip()
            grad.draw(in: plot, angle: -90)
            NSGraphicsContext.restoreGraphicsState()
        }

        NSColor.systemCyan.setStroke()
        line.lineWidth = 1.6
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        line.stroke()

        // Knee dots
        NSColor.systemCyan.setFill()
        NSBezierPath(ovalIn: NSRect(x: startX - 2.5, y: yMin - 2.5, width: 5, height: 5)).fill()
        NSBezierPath(ovalIn: NSRect(x: endX - 2.5, y: yMax - 2.5, width: 5, height: 5)).fill()

        // Max RPM label
        let maxLbl = NSAttributedString(string: "\(hwMaxRpm) RPM", attributes: [.font: smallLbl, .foregroundColor: NSColor.tertiaryLabelColor])
        maxLbl.draw(at: NSPoint(x: r.minX + 5, y: r.maxY - 11))

        // Live temperature marker
        if let temp = currentTemp {
            let expected = config.expectedRPM(forTemp: temp, hwMin: hwMinRpm, hwMax: hwMaxRpm)
            let dotX = xFor(temp)
            let dotY = yFor(Double(expected))
            let tc = tempColor(temp)
            tc.withAlphaComponent(0.28).setFill()
            NSBezierPath(ovalIn: NSRect(x: dotX - 5, y: dotY - 5, width: 10, height: 10)).fill()
            tc.setFill()
            NSBezierPath(ovalIn: NSRect(x: dotX - 2.5, y: dotY - 2.5, width: 5, height: 5)).fill()

            let liveStr = String(format: "Now %.0f° → %d", temp, expected)
            let la = NSAttributedString(string: liveStr, attributes: [.font: smallLbl, .foregroundColor: tc])
            la.draw(at: NSPoint(x: r.maxX - la.size().width - 6, y: r.maxY - 11))
        }
    }
}

final class FanControlPane: NSView {
    var onSetAuto: (() -> Void)?
    var onSetManual: (([(index: Int, rpm: Int)]) -> Void)?
    var onApplyCurve: ((FanCurveConfig) -> Void)?

    private let settings: Settings
    private let stack = NSStackView()
    private let modeBadge = NSTextField(labelWithString: "Auto (System)")
    private let tempLabel = NSTextField(labelWithString: "CPU —   GPU —")
    private let liveFansStack = NSStackView()

    private let modeSeg = NSSegmentedControl(labels: ["Auto", "Temp Curve", "Manual"], trackingMode: .selectOne, target: nil, action: nil)
    private let autoCard: NSView
    private let curveCard: NSView
    private let manualCard: NSView

    // Curve controls
    private let curveGraph = FanCurveGraphView(frame: .zero)
    private let sensorSeg = NSSegmentedControl(labels: ["CPU", "GPU", "Hottest"], trackingMode: .selectOne, target: nil, action: nil)
    private let startSlider = NSSlider()
    private let maxTempSlider = NSSlider()
    private let minRpmSlider = NSSlider()
    private let maxRpmSlider = NSSlider()
    private let startValLbl = NSTextField(labelWithString: "55°C")
    private let maxTempValLbl = NSTextField(labelWithString: "85°C")
    private let minRpmValLbl = NSTextField(labelWithString: "2317 RPM")
    private let maxRpmValLbl = NSTextField(labelWithString: "6800 RPM")
    private let silentSwitch = NSSwitch()
    private let applyCurveBtn = NSButton(title: "Enable Curve", target: nil, action: nil)
    private let stopCurveBtn = NSButton(title: "Stop → Auto", target: nil, action: nil)
    private var curvePresetBtns: [NSButton] = []

    // Manual controls
    private let slidersStack = NSStackView()
    private let syncSwitch = NSSwitch()
    private let syncRow = NSStackView()
    private let applyManualBtn = NSButton(title: "Apply RPM", target: nil, action: nil)
    private let autoBtn = NSButton(title: "Reset to Auto", target: nil, action: nil)
    private let restoreAutoBtn = NSButton(title: "Restore System Auto", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private var presetButtons: [NSButton] = []

    private var fanRows: [(index: Int, minRpm: Int, maxRpm: Int, rpmLabel: NSTextField, bar: FanBarView)] = []
    private var sliderRows: [(index: Int, minRpm: Int, maxRpm: Int, slider: NSSlider, valueLabel: NSTextField)] = []
    private var builtFanCount = -1
    private var hwMinRpm = 2317
    private var hwMaxRpm = 6800
    private var isBusy = false
    private var hasFans = false
    private var lastThermal = ThermalInfo()
    private var isCurveRunning = false
    private var curveDebounceWork: DispatchWorkItem?

    init(settings: Settings) {
        self.settings = settings
        self.autoCard = NSView()
        self.curveCard = NSView()
        self.manualCard = NSView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        buildUI()
        loadCurveFromSettings()
        selectMode(1) // Default focus to Temp Curve so user immediately sees the curve controls
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])

        // 1. Live Telemetry Card
        let liveTitle = NSTextField(labelWithString: "Thermals & Fan Status")
        liveTitle.font = .systemFont(ofSize: 12, weight: .semibold)

        modeBadge.font = .systemFont(ofSize: 10.5, weight: .semibold)
        modeBadge.alignment = .right
        modeBadge.textColor = .secondaryLabelColor

        let liveHead = NSStackView(views: [liveTitle, NSView(), modeBadge])
        liveHead.orientation = .horizontal

        tempLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        tempLabel.textColor = .secondaryLabelColor

        liveFansStack.orientation = .vertical
        liveFansStack.alignment = .width
        liveFansStack.spacing = 6

        let liveInner = NSStackView(views: [liveHead, tempLabel, liveFansStack])
        liveInner.orientation = .vertical
        liveInner.alignment = .width
        liveInner.spacing = 6
        stack.addArrangedSubview(PopoverCardView(content: liveInner))

        // 2. Mode Switcher
        modeSeg.segmentStyle = .texturedRounded
        modeSeg.controlSize = .regular
        modeSeg.target = self
        modeSeg.action = #selector(modeChanged(_:))
        stack.addArrangedSubview(modeSeg)

        // 3A. Auto Card
        let autoTitle = NSTextField(labelWithString: "macOS System Fan Control")
        autoTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        let autoDesc = NSTextField(wrappingLabelWithString: "macOS thermalmonitord manages fan curves automatically based on Apple Silicon temperature sensors and acoustic targets.")
        autoDesc.font = .systemFont(ofSize: 11)
        autoDesc.textColor = .secondaryLabelColor

        restoreAutoBtn.bezelStyle = .rounded
        restoreAutoBtn.controlSize = .regular
        restoreAutoBtn.target = self
        restoreAutoBtn.action = #selector(presetAutoClicked)

        let autoInner = NSStackView(views: [autoTitle, autoDesc, restoreAutoBtn])
        autoInner.orientation = .vertical
        autoInner.alignment = .leading
        autoInner.spacing = 8
        let autoBox = PopoverCardView(content: autoInner)
        autoCard.translatesAutoresizingMaskIntoConstraints = false
        autoCard.addSubview(autoBox)
        pinFill(autoBox, to: autoCard)
        stack.addArrangedSubview(autoCard)

        // 3B. Temp Curve Card
        buildCurveCard()
        stack.addArrangedSubview(curveCard)

        // 3C. Manual Card
        buildManualCard()
        stack.addArrangedSubview(manualCard)

        // 4. Shared Status Caption
        statusLabel.font = .systemFont(ofSize: 10.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        statusLabel.stringValue = "Approve NanoStats Fan Helper in System Settings → General → Login Items once."
        stack.addArrangedSubview(statusLabel)
    }

    private func buildCurveCard() {
        let headTitle = NSTextField(labelWithString: "Temperature Fan Curve")
        headTitle.font = .systemFont(ofSize: 12, weight: .semibold)

        sensorSeg.segmentStyle = .texturedRounded
        sensorSeg.controlSize = .mini
        sensorSeg.target = self
        sensorSeg.action = #selector(curveInputChanged)

        let headRow = NSStackView(views: [headTitle, NSView(), sensorSeg])
        headRow.orientation = .horizontal

        curveGraph.heightAnchor.constraint(equalToConstant: 96).isActive = true

        // Presets
        let qBtn = curvePresetButton("Quiet", tag: 0)
        let bBtn = curvePresetButton("Balanced", tag: 1)
        let cBtn = curvePresetButton("Cool", tag: 2)
        let gBtn = curvePresetButton("Gaming", tag: 3)
        curvePresetBtns = [qBtn, bBtn, cBtn, gBtn]
        let presetRow = NSStackView(views: curvePresetBtns)
        presetRow.orientation = .horizontal
        presetRow.distribution = .fillEqually
        presetRow.spacing = 5

        // Sliders
        startSlider.minValue = 40; startSlider.maxValue = 80
        startSlider.isContinuous = true; startSlider.controlSize = .small
        startSlider.target = self; startSlider.action = #selector(curveInputChanged)

        maxTempSlider.minValue = 55; maxTempSlider.maxValue = 95
        maxTempSlider.isContinuous = true; maxTempSlider.controlSize = .small
        maxTempSlider.target = self; maxTempSlider.action = #selector(curveInputChanged)

        minRpmSlider.minValue = Double(hwMinRpm); minRpmSlider.maxValue = Double(hwMaxRpm)
        minRpmSlider.isContinuous = true; minRpmSlider.controlSize = .small
        minRpmSlider.target = self; minRpmSlider.action = #selector(curveInputChanged)

        maxRpmSlider.minValue = Double(hwMinRpm); maxRpmSlider.maxValue = Double(hwMaxRpm)
        maxRpmSlider.isContinuous = true; maxRpmSlider.controlSize = .small
        maxRpmSlider.target = self; maxRpmSlider.action = #selector(curveInputChanged)

        let silentLbl = NSTextField(labelWithString: "Silent (0 RPM) below Start Temp")
        silentLbl.font = .systemFont(ofSize: 11)
        silentSwitch.controlSize = .mini
        silentSwitch.target = self
        silentSwitch.action = #selector(curveInputChanged)
        let silentRow = NSStackView(views: [silentLbl, NSView(), silentSwitch])
        silentRow.orientation = .horizontal

        applyCurveBtn.bezelStyle = .rounded
        applyCurveBtn.controlSize = .regular
        applyCurveBtn.bezelColor = .controlAccentColor
        applyCurveBtn.target = self
        applyCurveBtn.action = #selector(applyCurveClicked)

        stopCurveBtn.bezelStyle = .rounded
        stopCurveBtn.controlSize = .regular
        stopCurveBtn.target = self
        stopCurveBtn.action = #selector(presetAutoClicked)

        let btnRow = NSStackView(views: [applyCurveBtn, stopCurveBtn, NSView()])
        btnRow.orientation = .horizontal
        btnRow.spacing = 8

        let inner = NSStackView(views: [
            headRow,
            curveGraph,
            presetRow,
            sliderBlock(title: "Start Temp", valLbl: startValLbl, slider: startSlider),
            sliderBlock(title: "Full Speed Temp", valLbl: maxTempValLbl, slider: maxTempSlider),
            sliderBlock(title: "Min Fan Speed", valLbl: minRpmValLbl, slider: minRpmSlider),
            sliderBlock(title: "Max Fan Speed", valLbl: maxRpmValLbl, slider: maxRpmSlider),
            silentRow,
            btnRow,
        ])
        inner.orientation = .vertical
        inner.alignment = .width
        inner.spacing = 7

        let box = PopoverCardView(content: inner)
        curveCard.translatesAutoresizingMaskIntoConstraints = false
        curveCard.addSubview(box)
        pinFill(box, to: curveCard)
    }

    private func buildManualCard() {
        let presetTitle = NSTextField(labelWithString: "Quick Presets")
        presetTitle.font = .systemFont(ofSize: 12, weight: .semibold)

        let pMin = presetButton("Min", tag: 0, action: #selector(presetFractionClicked(_:)))
        let p50 = presetButton("50%", tag: 50, action: #selector(presetFractionClicked(_:)))
        let p75 = presetButton("75%", tag: 75, action: #selector(presetFractionClicked(_:)))
        let pMax = presetButton("Max", tag: 100, action: #selector(presetFractionClicked(_:)))
        presetButtons = [pMin, p50, p75, pMax]

        let presetRow = NSStackView(views: presetButtons)
        presetRow.orientation = .horizontal
        presetRow.distribution = .fillEqually
        presetRow.spacing = 6

        let customTitle = NSTextField(labelWithString: "Manual RPM")
        customTitle.font = .systemFont(ofSize: 12, weight: .semibold)

        let syncLabel = NSTextField(labelWithString: "Sync All")
        syncLabel.font = .systemFont(ofSize: 11)
        syncLabel.textColor = .secondaryLabelColor
        syncSwitch.controlSize = .mini
        syncSwitch.state = .on
        syncSwitch.target = self
        syncSwitch.action = #selector(syncChanged)

        syncRow.setViews([syncLabel, syncSwitch], in: .leading)
        syncRow.orientation = .horizontal
        syncRow.spacing = 6
        syncRow.alignment = .centerY

        let customHead = NSStackView(views: [customTitle, NSView(), syncRow])
        customHead.orientation = .horizontal

        slidersStack.orientation = .vertical
        slidersStack.alignment = .width
        slidersStack.spacing = 9

        applyManualBtn.bezelStyle = .rounded
        applyManualBtn.controlSize = .regular
        applyManualBtn.bezelColor = .controlAccentColor
        applyManualBtn.target = self
        applyManualBtn.action = #selector(applyManualClicked)

        autoBtn.bezelStyle = .rounded
        autoBtn.controlSize = .regular
        autoBtn.target = self
        autoBtn.action = #selector(presetAutoClicked)

        let actionRow = NSStackView(views: [applyManualBtn, autoBtn, NSView()])
        actionRow.orientation = .horizontal
        actionRow.spacing = 8

        let inner = NSStackView(views: [presetTitle, presetRow, customHead, slidersStack, actionRow])
        inner.orientation = .vertical
        inner.alignment = .width
        inner.spacing = 8

        let box = PopoverCardView(content: inner)
        manualCard.translatesAutoresizingMaskIntoConstraints = false
        manualCard.addSubview(box)
        pinFill(box, to: manualCard)
    }

    private func pinFill(_ child: NSView, to parent: NSView) {
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    private func sliderBlock(title: String, valLbl: NSTextField, slider: NSSlider) -> NSView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 11)
        lbl.textColor = .secondaryLabelColor
        valLbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        valLbl.alignment = .right
        let top = NSStackView(views: [lbl, NSView(), valLbl])
        top.orientation = .horizontal
        let grp = NSStackView(views: [top, slider])
        grp.orientation = .vertical
        grp.alignment = .width
        grp.spacing = 2
        return grp
    }

    private func curvePresetButton(_ title: String, tag: Int) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(curvePresetClicked(_:)))
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 10.5, weight: .medium)
        b.tag = tag
        return b
    }

    private func presetButton(_ title: String, tag: Int, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11, weight: .medium)
        b.tag = tag
        return b
    }

    func selectMode(_ idx: Int) {
        let clamped = max(0, min(2, idx))
        modeSeg.selectedSegment = clamped
        autoCard.isHidden = (clamped != 0)
        curveCard.isHidden = (clamped != 1)
        manualCard.isHidden = (clamped != 2)
    }

    private func loadCurveFromSettings() {
        switch settings.fanCurveSensor {
        case "gpu": sensorSeg.selectedSegment = 1
        case "max": sensorSeg.selectedSegment = 2
        default:    sensorSeg.selectedSegment = 0
        }
        startSlider.doubleValue = settings.fanCurveStartTemp
        maxTempSlider.doubleValue = max(settings.fanCurveStartTemp + 10, settings.fanCurveMaxTemp)
        let savedMin = settings.fanCurveMinRpm
        let savedMax = settings.fanCurveMaxRpm
        minRpmSlider.doubleValue = Double(savedMin > 0 ? min(hwMaxRpm, max(hwMinRpm, savedMin)) : hwMinRpm)
        maxRpmSlider.doubleValue = Double(savedMax > 0 ? min(hwMaxRpm, max(hwMinRpm, savedMax)) : hwMaxRpm)
        silentSwitch.state = settings.fanCurveSilentBelow ? .on : .off
        syncCurveUI()
    }

    private func currentCurveConfig() -> FanCurveConfig {
        let sensor: String
        switch sensorSeg.selectedSegment {
        case 1: sensor = "gpu"
        case 2: sensor = "max"
        default: sensor = "cpu"
        }
        let sT = startSlider.doubleValue.rounded()
        let mT = max(sT + 5, maxTempSlider.doubleValue.rounded())
        let minR = snappedRPM(minRpmSlider.doubleValue, minRpm: hwMinRpm, maxRpm: hwMaxRpm)
        let maxR = max(minR, snappedRPM(maxRpmSlider.doubleValue, minRpm: hwMinRpm, maxRpm: hwMaxRpm))
        return FanCurveConfig(
            sensor: sensor,
            startTemp: sT,
            maxTemp: mT,
            minRpm: minR,
            maxRpm: maxR,
            silentBelowStart: silentSwitch.state == .on
        )
    }

    private func syncCurveUI() {
        var sT = startSlider.doubleValue.rounded()
        var mT = maxTempSlider.doubleValue.rounded()
        if mT < sT + 10 {
            mT = min(95, sT + 10)
            if mT < sT + 10 { sT = mT - 10; startSlider.doubleValue = sT }
            maxTempSlider.doubleValue = mT
        }
        startSlider.doubleValue = sT
        maxTempSlider.doubleValue = mT

        let minR = snappedRPM(minRpmSlider.doubleValue, minRpm: hwMinRpm, maxRpm: hwMaxRpm)
        var maxR = snappedRPM(maxRpmSlider.doubleValue, minRpm: hwMinRpm, maxRpm: hwMaxRpm)
        if maxR < minR { maxR = minR; maxRpmSlider.doubleValue = Double(maxR) }
        minRpmSlider.doubleValue = Double(minR)
        maxRpmSlider.doubleValue = Double(maxR)

        startValLbl.stringValue = "\(Int(sT))°C"
        maxTempValLbl.stringValue = "\(Int(mT))°C"
        minRpmValLbl.stringValue = formatTarget(minR, minRpm: hwMinRpm, maxRpm: hwMaxRpm)
        maxRpmValLbl.stringValue = formatTarget(maxR, minRpm: hwMinRpm, maxRpm: hwMaxRpm)

        let cfg = currentCurveConfig()
        curveGraph.hwMinRpm = hwMinRpm
        curveGraph.hwMaxRpm = hwMaxRpm
        curveGraph.config = cfg
        curveGraph.currentTemp = selectedTemp(for: cfg.sensor)
    }

    private func selectedTemp(for sensor: String) -> Double? {
        switch sensor {
        case "gpu": return lastThermal.gpuC ?? lastThermal.cpuC
        case "max": return lastThermal.hottestC
        default:    return lastThermal.cpuC ?? lastThermal.gpuC
        }
    }

    func update(thermal: ThermalInfo, curveActive: Bool, curveSensor: String?) {
        lastThermal = thermal
        isCurveRunning = curveActive
        let cpuStr = thermal.cpuC.map { String(format: "CPU %.1f°C", $0) } ?? "CPU —"
        let gpuStr = thermal.gpuC.map { String(format: "GPU %.1f°C", $0) } ?? "GPU —"
        tempLabel.stringValue = "\(cpuStr)   ·   \(gpuStr)"

        if thermal.fans.isEmpty {
            modeBadge.stringValue = "No Fans"
            modeBadge.textColor = .tertiaryLabelColor
        } else if curveActive {
            let sName = (curveSensor ?? "cpu").uppercased()
            modeBadge.stringValue = "● Curve (\(sName))"
            modeBadge.textColor = .systemCyan
            applyCurveBtn.title = "Update Curve"
        } else if thermal.isManualFanMode {
            modeBadge.stringValue = "● Manual"
            modeBadge.textColor = .systemOrange
            applyCurveBtn.title = "Enable Curve"
        } else {
            modeBadge.stringValue = "Auto (System)"
            modeBadge.textColor = .systemGreen
            applyCurveBtn.title = "Enable Curve"
        }

        if builtFanCount != thermal.fans.count {
            rebuildFanViews(thermal.fans)
        }

        let cfg = currentCurveConfig()
        curveGraph.currentTemp = selectedTemp(for: cfg.sensor)

        for (i, fan) in thermal.fans.enumerated() where i < fanRows.count {
            let row = fanRows[i]
            let pct = fan.maxRpm > 0 ? Int((fan.fraction * 100).rounded()) : 0
            let targetNote = fan.isManual && fan.targetRpm > 0 ? " → \(fan.targetRpm)" : ""
            row.rpmLabel.stringValue = "\(fan.rpm) RPM\(targetNote) (\(pct)%)"
            let col = fanColor(fan.rpm, maxRpm: fan.maxRpm)
            row.rpmLabel.textColor = fan.rpm > 0 ? col : .secondaryLabelColor
            row.bar.fraction = fan.fraction
            row.bar.barColor = col
        }
    }

    func setStatus(_ message: String, isError: Bool = false, busy: Bool = false) {
        isBusy = busy
        statusLabel.stringValue = message
        statusLabel.textColor = isError ? .systemRed : (busy ? .systemOrange : .secondaryLabelColor)
        updateControlsEnabled()
    }

    private func updateControlsEnabled() {
        let enabled = hasFans && !isBusy
        for b in presetButtons { b.isEnabled = enabled }
        for b in curvePresetBtns { b.isEnabled = enabled }
        for sr in sliderRows { sr.slider.isEnabled = enabled }
        syncSwitch.isEnabled = enabled
        applyManualBtn.isEnabled = enabled
        autoBtn.isEnabled = enabled
        restoreAutoBtn.isEnabled = enabled
        sensorSeg.isEnabled = enabled
        startSlider.isEnabled = enabled
        maxTempSlider.isEnabled = enabled
        minRpmSlider.isEnabled = enabled
        maxRpmSlider.isEnabled = enabled
        silentSwitch.isEnabled = enabled
        applyCurveBtn.isEnabled = enabled
        stopCurveBtn.isEnabled = enabled
    }

    private func rebuildFanViews(_ fans: [FanInfo]) {
        builtFanCount = fans.count
        hasFans = !fans.isEmpty
        syncRow.isHidden = fans.count <= 1

        if let first = fans.first {
            hwMinRpm = max(800, first.minRpm > 0 ? first.minRpm : 1200)
            hwMaxRpm = max(hwMinRpm + 500, first.maxRpm > 0 ? first.maxRpm : 6500)
            minRpmSlider.minValue = Double(hwMinRpm)
            minRpmSlider.maxValue = Double(hwMaxRpm)
            maxRpmSlider.minValue = Double(hwMinRpm)
            maxRpmSlider.maxValue = Double(hwMaxRpm)
            loadCurveFromSettings()
        }

        for v in liveFansStack.arrangedSubviews { liveFansStack.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in slidersStack.arrangedSubviews { slidersStack.removeArrangedSubview(v); v.removeFromSuperview() }
        fanRows.removeAll()
        sliderRows.removeAll()

        if fans.isEmpty {
            let empty = NSTextField(labelWithString: "No cooling fans detected on this Mac.")
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .tertiaryLabelColor
            liveFansStack.addArrangedSubview(empty)
            updateControlsEnabled()
            return
        }

        for fan in fans {
            let nameLbl = NSTextField(labelWithString: "Fan \(fan.index + 1)")
            nameLbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            let rpmLbl = NSTextField(labelWithString: "0 RPM")
            rpmLbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            rpmLbl.alignment = .right
            let topRow = NSStackView(views: [nameLbl, NSView(), rpmLbl])
            topRow.orientation = .horizontal

            let bar = FanBarView()
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.heightAnchor.constraint(equalToConstant: 5).isActive = true

            let item = NSStackView(views: [topRow, bar])
            item.orientation = .vertical
            item.alignment = .width
            item.spacing = 3
            liveFansStack.addArrangedSubview(item)
            fanRows.append((fan.index, fan.minRpm, fan.maxRpm, rpmLbl, bar))

            let mn = max(800, fan.minRpm > 0 ? fan.minRpm : 1200)
            let mx = max(mn + 500, fan.maxRpm > 0 ? fan.maxRpm : 6500)
            let initial = fan.isManual && fan.targetRpm >= mn ? fan.targetRpm : max(mn, min(mx, fan.rpm > 0 ? fan.rpm : (mn + mx) / 2))

            let sName = NSTextField(labelWithString: "Fan \(fan.index + 1) Target")
            sName.font = .systemFont(ofSize: 11.5, weight: .medium)
            let sVal = NSTextField(labelWithString: formatTarget(initial, minRpm: mn, maxRpm: mx))
            sVal.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            sVal.alignment = .right

            let sTop = NSStackView(views: [sName, NSView(), sVal])
            sTop.orientation = .horizontal

            let slider = NSSlider(value: Double(initial), minValue: Double(mn), maxValue: Double(mx), target: self, action: #selector(sliderChanged(_:)))
            slider.tag = fan.index
            slider.isContinuous = true
            slider.controlSize = .small

            let sGroup = NSStackView(views: [sTop, slider])
            sGroup.orientation = .vertical
            sGroup.alignment = .width
            sGroup.spacing = 4
            slidersStack.addArrangedSubview(sGroup)
            sliderRows.append((fan.index, mn, mx, slider, sVal))
        }

        updateControlsEnabled()
    }

    private func formatTarget(_ rpm: Int, minRpm: Int, maxRpm: Int) -> String {
        let pct = maxRpm > 0 ? Int((Double(rpm) / Double(maxRpm) * 100).rounded()) : 0
        return "\(rpm) RPM · \(pct)%"
    }

    private func snappedRPM(_ raw: Double, minRpm: Int, maxRpm: Int) -> Int {
        let step = 50.0
        let rounded = Int((raw / step).rounded() * step)
        return min(maxRpm, max(minRpm, rounded))
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        selectMode(sender.selectedSegment)
    }

    @objc private func curveInputChanged() {
        syncCurveUI()
        // If curve daemon is already running, push slider/switch edits live (debounced).
        guard isCurveRunning && !isBusy else { return }
        curveDebounceWork?.cancel()
        let cfg = currentCurveConfig()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isCurveRunning, !self.isBusy else { return }
            self.onApplyCurve?(cfg)
        }
        curveDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    @objc private func curvePresetClicked(_ sender: NSButton) {
        let preset: FanCurveConfig
        switch sender.tag {
        case 0:  preset = .quiet
        case 2:  preset = .cool
        case 3:  preset = .gaming
        default: preset = .balanced
        }
        curveDebounceWork?.cancel()
        applyCurvePresetToUI(preset)
        onApplyCurve?(currentCurveConfig())
    }

    func applyCurvePresetToUI(_ preset: FanCurveConfig) {
        switch preset.sensor {
        case "gpu": sensorSeg.selectedSegment = 1
        case "max": sensorSeg.selectedSegment = 2
        default:    sensorSeg.selectedSegment = 0
        }
        startSlider.doubleValue = preset.startTemp
        maxTempSlider.doubleValue = preset.maxTemp
        minRpmSlider.doubleValue = Double(preset.minRpm > 0 ? preset.minRpm : hwMinRpm)
        maxRpmSlider.doubleValue = Double(preset.maxRpm > 0 ? preset.maxRpm : hwMaxRpm)
        silentSwitch.state = preset.silentBelowStart ? .on : .off
        syncCurveUI()
    }

    @objc private func applyCurveClicked() {
        curveDebounceWork?.cancel()
        let cfg = currentCurveConfig()
        onApplyCurve?(cfg)
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        guard let src = sliderRows.first(where: { $0.index == sender.tag }) else { return }
        let rpm = snappedRPM(sender.doubleValue, minRpm: src.minRpm, maxRpm: src.maxRpm)
        sender.doubleValue = Double(rpm)
        src.valueLabel.stringValue = formatTarget(rpm, minRpm: src.minRpm, maxRpm: src.maxRpm)

        if syncSwitch.state == .on {
            for row in sliderRows where row.index != sender.tag {
                let clamped = min(row.maxRpm, max(row.minRpm, rpm))
                row.slider.doubleValue = Double(clamped)
                row.valueLabel.stringValue = formatTarget(clamped, minRpm: row.minRpm, maxRpm: row.maxRpm)
            }
        }
    }

    @objc private func syncChanged() {
        if syncSwitch.state == .on, let first = sliderRows.first {
            let rpm = snappedRPM(first.slider.doubleValue, minRpm: first.minRpm, maxRpm: first.maxRpm)
            for row in sliderRows {
                let clamped = min(row.maxRpm, max(row.minRpm, rpm))
                row.slider.doubleValue = Double(clamped)
                row.valueLabel.stringValue = formatTarget(clamped, minRpm: row.minRpm, maxRpm: row.maxRpm)
            }
        }
    }

    @objc private func presetAutoClicked() {
        curveDebounceWork?.cancel()
        onSetAuto?()
    }

    @objc private func presetFractionClicked(_ sender: NSButton) {
        guard !sliderRows.isEmpty else { return }
        let frac = Double(sender.tag) / 100.0
        var targets: [(index: Int, rpm: Int)] = []
        for row in sliderRows {
            let raw = Double(row.minRpm) + Double(row.maxRpm - row.minRpm) * frac
            let rpm = snappedRPM(raw, minRpm: row.minRpm, maxRpm: row.maxRpm)
            row.slider.doubleValue = Double(rpm)
            row.valueLabel.stringValue = formatTarget(rpm, minRpm: row.minRpm, maxRpm: row.maxRpm)
            targets.append((row.index, rpm))
        }
        onSetManual?(targets)
    }

    @objc private func applyManualClicked() {
        guard !sliderRows.isEmpty else { return }
        let targets = sliderRows.map { row in
            (index: row.index, rpm: snappedRPM(row.slider.doubleValue, minRpm: row.minRpm, maxRpm: row.maxRpm))
        }
        onSetManual?(targets)
    }
}

// MARK: - Popover Controller

final class PopoverDashboardController: NSViewController {
    let settings: Settings
    let popover = NSPopover()
    private let scrollView = NSScrollView()
    private let canvas = DashboardCanvasView(frame: NSRect(x: 0, y: 0, width: DashboardCanvasView.width, height: 500))
    private let fanScrollView = NSScrollView()
    private let fanDocView = PopoverFlippedView()
    private lazy var fanPane = FanControlPane(settings: settings)
    private let chipLabel = NSTextField(labelWithString: "")
    private let uptimeLabel = NSTextField(labelWithString: "")
    private let segControl = NSSegmentedControl(labels: ["Monitor", "Apps", "Devices", "Fans"], trackingMode: .selectOne, target: nil, action: nil)

    var onTabChanged: ((Int) -> Void)?
    var onCustomize: (() -> Void)?
    var onClear: (() -> Void)?
    var onActivityMonitor: (() -> Void)?
    var onQuit: (() -> Void)?
    var onFanSetAuto: (() -> Void)?
    var onFanSetManual: (([(index: Int, rpm: Int)]) -> Void)?
    var onFanApplyCurve: ((FanCurveConfig) -> Void)?

    var activeTab: Int { segControl.selectedSegment }

    init(settings: Settings) {
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
        popover.contentViewController = self
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: DashboardCanvasView.width, height: 610)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: DashboardCanvasView.width, height: 610))

        // Top header bar
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false

        chipLabel.font = .systemFont(ofSize: 13, weight: .bold)
        chipLabel.lineBreakMode = .byTruncatingTail
        chipLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chipLabel.translatesAutoresizingMaskIntoConstraints = false

        uptimeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        uptimeLabel.textColor = .secondaryLabelColor
        uptimeLabel.lineBreakMode = .byTruncatingTail
        uptimeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        uptimeLabel.translatesAutoresizingMaskIntoConstraints = false

        segControl.segmentStyle = .texturedRounded
        segControl.controlSize = .small
        segControl.selectedSegment = 0
        segControl.target = self
        segControl.action = #selector(segmentChanged(_:))
        segControl.translatesAutoresizingMaskIntoConstraints = false

        let topDiv = NSBox()
        topDiv.boxType = .separator
        topDiv.translatesAutoresizingMaskIntoConstraints = false

        header.addSubview(chipLabel)
        header.addSubview(uptimeLabel)
        header.addSubview(segControl)

        // Scrollable center (Canvas for Tabs 0-2)
        canvas.settings = settings
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = canvas
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Scrollable Interactive Fan Control Pane (Tab 3)
        fanPane.onSetAuto = { [weak self] in self?.onFanSetAuto?() }
        fanPane.onSetManual = { [weak self] targets in self?.onFanSetManual?(targets) }
        fanPane.onApplyCurve = { [weak self] cfg in self?.onFanApplyCurve?(cfg) }
        fanDocView.translatesAutoresizingMaskIntoConstraints = false
        fanDocView.addSubview(fanPane)

        fanScrollView.drawsBackground = false
        fanScrollView.borderType = .noBorder
        fanScrollView.hasVerticalScroller = true
        fanScrollView.autohidesScrollers = true
        fanScrollView.documentView = fanDocView
        fanScrollView.isHidden = true
        fanScrollView.translatesAutoresizingMaskIntoConstraints = false

        let botDiv = NSBox()
        botDiv.boxType = .separator
        botDiv.translatesAutoresizingMaskIntoConstraints = false

        // Bottom footer bar
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false

        let custBtn = footerButton("Customize…", symbol: "slider.horizontal.3", action: #selector(customizeTapped))
        let clearBtn = footerButton("Clear", symbol: "trash", action: #selector(clearTapped))
        let actBtn = footerButton("Activity", symbol: "waveform.path.ecg", action: #selector(activityTapped))
        let quitBtn = footerButton("Quit", symbol: "power", action: #selector(quitTapped))

        let leftStack = NSStackView(views: [custBtn, clearBtn, actBtn])
        leftStack.orientation = .horizontal
        leftStack.spacing = 6
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        footer.addSubview(leftStack)
        footer.addSubview(quitBtn)

        root.addSubview(header)
        root.addSubview(topDiv)
        root.addSubview(scrollView)
        root.addSubview(fanScrollView)
        root.addSubview(botDiv)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 46),

            chipLabel.topAnchor.constraint(equalTo: header.topAnchor, constant: 8),
            chipLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            chipLabel.trailingAnchor.constraint(lessThanOrEqualTo: segControl.leadingAnchor, constant: -8),
            uptimeLabel.topAnchor.constraint(equalTo: chipLabel.bottomAnchor, constant: 1),
            uptimeLabel.leadingAnchor.constraint(equalTo: chipLabel.leadingAnchor),
            uptimeLabel.trailingAnchor.constraint(lessThanOrEqualTo: segControl.leadingAnchor, constant: -8),

            segControl.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -10),
            segControl.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            topDiv.topAnchor.constraint(equalTo: header.bottomAnchor),
            topDiv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topDiv.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topDiv.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: botDiv.topAnchor),

            fanScrollView.topAnchor.constraint(equalTo: topDiv.bottomAnchor),
            fanScrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            fanScrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            fanScrollView.bottomAnchor.constraint(equalTo: botDiv.topAnchor),

            fanDocView.topAnchor.constraint(equalTo: fanScrollView.contentView.topAnchor),
            fanDocView.leadingAnchor.constraint(equalTo: fanScrollView.contentView.leadingAnchor),
            fanDocView.widthAnchor.constraint(equalTo: fanScrollView.contentView.widthAnchor),

            fanPane.topAnchor.constraint(equalTo: fanDocView.topAnchor),
            fanPane.leadingAnchor.constraint(equalTo: fanDocView.leadingAnchor),
            fanPane.trailingAnchor.constraint(equalTo: fanDocView.trailingAnchor),
            fanPane.bottomAnchor.constraint(equalTo: fanDocView.bottomAnchor),

            botDiv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            botDiv.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            botDiv.bottomAnchor.constraint(equalTo: footer.topAnchor),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 36),

            leftStack.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 12),
            leftStack.centerYAnchor.constraint(equalTo: footer.centerYAnchor),

            quitBtn.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -12),
            quitBtn.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ])

        self.view = root
    }

    private func footerButton(_ title: String, symbol: String, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            b.image = img
            b.imagePosition = .imageLeading
        }
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    func selectTab(_ index: Int) {
        _ = self.view
        let clamped = max(0, min(3, index))
        segControl.selectedSegment = clamped
        applyTabVisibility(clamped)
    }

    func setFanStatus(_ message: String, isError: Bool = false, busy: Bool = false) {
        _ = self.view
        fanPane.setStatus(message, isError: isError, busy: busy)
    }

    private func applyTabVisibility(_ tab: Int) {
        let isFans = (tab == 3)
        scrollView.isHidden = isFans
        fanScrollView.isHidden = !isFans
        if !isFans {
            canvas.activeTab = tab
            let viewH = max(400, scrollView.contentView.bounds.height)
            let reqH = max(viewH, canvas.requiredHeight())
            canvas.setFrameSize(NSSize(width: DashboardCanvasView.width, height: reqH))
            scrollTop()
            canvas.needsDisplay = true
        } else {
            fanDocView.layoutSubtreeIfNeeded()
            fanScrollView.contentView.scroll(to: .zero)
            fanScrollView.reflectScrolledClipView(fanScrollView.contentView)
        }
    }

    func selectFanMode(_ mode: Int) {
        _ = self.view
        fanPane.selectMode(mode)
    }

    func applyFanCurvePreset(_ preset: FanCurveConfig) {
        _ = self.view
        fanPane.selectMode(1)
        fanPane.applyCurvePresetToUI(preset)
    }

    func update(_ snap: DashboardSnapshot, scrollToTop: Bool = false) {
        _ = self.view
        chipLabel.stringValue = snap.chipName
        uptimeLabel.stringValue = "up \(snap.uptime)  ·  \(snap.pCoreCount)P + \(snap.eCoreCount)E"

        fanPane.update(thermal: snap.thermal, curveActive: snap.isCurveActive, curveSensor: snap.activeCurveSensor)
        canvas.snap = snap
        canvas.activeTab = min(2, segControl.selectedSegment)

        if segControl.selectedSegment < 3 {
            let viewH = max(400, scrollView.contentView.bounds.height)
            let reqH = max(viewH, canvas.requiredHeight())
            if abs(canvas.frame.height - reqH) > 0.5 || abs(canvas.frame.width - DashboardCanvasView.width) > 0.5 {
                canvas.setFrameSize(NSSize(width: DashboardCanvasView.width, height: reqH))
            }
            if scrollToTop {
                scrollTop()
            }
            canvas.needsDisplay = true
        }
    }

    func scrollTop() {
        let maxY = max(0, canvas.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        applyTabVisibility(sender.selectedSegment)
        onTabChanged?(sender.selectedSegment)
    }

    @objc private func customizeTapped() {
        popover.performClose(nil)
        onCustomize?()
    }

    @objc private func clearTapped() { onClear?() }
    @objc private func activityTapped() { popover.performClose(nil); onActivityMonitor?() }
    @objc private func quitTapped() { onQuit?() }
}
