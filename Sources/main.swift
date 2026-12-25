import Cocoa
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate {
    let settings = Settings()
    var statusItem: NSStatusItem!
    var quickMenu: NSMenu!
    lazy var dashboard = PopoverDashboardController(settings: settings)
    var customizeWC: CustomizeWindowController?

    let cpuMon = CPUMonitor()
    let memMon = MemoryMonitor()
    let netMon = NetworkMonitor()
    let pingMon = PingMonitor()
    let gpuMon = GPUMonitor()
    let powerMon = PowerMonitor()
    let thermalMon = ThermalMonitor()
    let fanCtrl = FanController()
    lazy var updater: Updater = {
        let u = Updater(settings: settings) { [weak self] in
            self?.fanCtrl.stopDaemonOnExit()
        }
        u.onStateChanged = { [weak self] st in
            self?.customizeWC?.setUpdateState(st)
            if case .updateAvailable(let v, _) = st {
                self?.updateMenuItem?.title = "Update Available (v\(v))…"
            } else {
                self?.updateMenuItem?.title = "Check for Updates…"
            }
        }
        return u
    }()
    var fanModeMenuItem: NSMenuItem?
    var updateMenuItem: NSMenuItem?

    // Dropdown-only monitors (0% CPU when Popover is closed)
    let processMon = ProcessMonitor()
    let diskMon = DiskMonitor()
    let btMon = BluetoothMonitor()

    var samples: [PingSample] = []
    var cpuHist: [Double] = []
    var pCoreHist: [Double] = []
    var eCoreHist: [Double] = []
    var gpuHist: [UInt64: [Double]] = [:]
    var gpus: [GPUInfo] = []
    var power = PowerInfo()
    var powerUseHist: [Double] = []
    var powerInHist: [Double] = []
    var thermal = ThermalInfo()
    var cpuTempHist: [Double] = []
    var gpuTempHist: [Double] = []
    var ramHist: [Double] = []
    var netHist: [Double] = []
    var ram = 0.0, down = 0.0, up = 0.0

    var memDetailed = MemorySnapshot()
    var diskSnap = DiskSnapshot()
    var diskReadHist: [Double] = []
    var diskWriteHist: [Double] = []
    var procSnap = ProcessSnapshot()
    var btDevices: [BluetoothDeviceInfo] = []
    var netIface: (name: String, ip: String)?

    var pingTimer: Timer?, sysTimer: Timer?, extrasTimer: Timer?
    var popoverOpen = false
    var redrawScheduled = false
    private var lastRedrawAt: TimeInterval = 0
    private var lastStatusFingerprint: Int?
    var wakeWorkItem: DispatchWorkItem?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    let historyMax = 300

    private let fanSymbolBase = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: nil)
    private var fanSymbolCache: [NSColor: NSImage] = [:]
    private let sparkShadow: NSShadow = {
        let s = NSShadow()
        s.shadowBlurRadius = 1.5
        s.shadowOffset = .zero
        s.shadowColor = NSColor.windowBackgroundColor.withAlphaComponent(0.85)
        return s
    }()
    private let statusFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    private let statusPingFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private let statusSmallFont = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .medium)
    private let statusNetSmallFont = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium)
    private let sparkLabelFont = NSFont.systemFont(ofSize: 6.0, weight: .bold)
    private let sparkLabelCompactFont = NSFont.systemFont(ofSize: 5.8, weight: .bold)
    private let sparkValueFont = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .semibold)
    private let gpuBadgeFont = NSFont.systemFont(ofSize: 8.5, weight: .bold)

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.imagePosition = .imageOnly
            btn.target = self
            btn.action = #selector(statusBarClicked(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        dashboard.popover.delegate = self
        dashboard.onTabChanged = { [weak self] tab in
            guard let self = self else { return }
            if tab == 1 {
                self.processMon.sampleAsync { snap in
                    self.procSnap = snap
                    self.pushDashboardUpdate()
                }
            } else if tab == 2 {
                self.diskSnap = self.diskMon.sample()
                self.refreshGatewayAsync()
                self.btMon.sampleAsync(force: false) { devs in
                    self.btDevices = devs
                    self.pushDashboardUpdate()
                }
            }
            self.pushDashboardUpdate()
        }
        dashboard.onCustomize = { [weak self] in self?.openCustomize() }
        dashboard.onClear = { [weak self] in self?.clearHistory() }
        dashboard.onActivityMonitor = { [weak self] in self?.openActivityMonitor() }
        dashboard.onQuit = { NSApp.terminate(nil) }
        dashboard.onFanSetAuto = { [weak self] in self?.applyFanAuto() }
        dashboard.onFanSetManual = { [weak self] targets in self?.applyFanManual(targets) }
        dashboard.onFanApplyCurve = { [weak self] cfg in self?.applyFanCurve(cfg) }

        quickMenu = buildQuickMenu()
        registerSleepWakeObservers()
        _ = cpuMon.sample()
        _ = netMon.sample()
        startTimers()
        sampleSystem(forceDetailed: false)
        doPing()
        updater.checkOnLaunchIfNeeded()
    }

    func applicationWillTerminate(_ n: Notification) {
        wakeWorkItem?.cancel()
        pingTimer?.invalidate(); sysTimer?.invalidate(); extrasTimer?.invalidate()
        let nc = NSWorkspace.shared.notificationCenter
        if let o = sleepObserver { nc.removeObserver(o) }
        if let o = wakeObserver { nc.removeObserver(o) }
        fanCtrl.stopDaemonOnExit()
    }

    private func registerSleepWakeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        sleepObserver = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.wakeWorkItem?.cancel()
            self.pingTimer?.invalidate(); self.pingTimer = nil
            self.sysTimer?.invalidate(); self.sysTimer = nil
            self.extrasTimer?.invalidate(); self.extrasTimer = nil
        }
        wakeObserver = nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.wakeWorkItem?.cancel()
            self.netMon.resetDelta()
            self.diskMon.resetDelta()
            self.gatewayCache = nil
            self.pingMon.invalidateCache()

            // Give network & SMC a moment to settle after wake before resuming polling.
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                _ = self.cpuMon.sample()
                _ = self.netMon.sample()
                self.startTimers()
                if self.popoverOpen {
                    self.extrasTimer?.invalidate()
                    self.extrasTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                        self?.refreshExtras(forceBluetooth: false)
                    }
                    RunLoop.main.add(self.extrasTimer!, forMode: .common)
                }
                self.sampleSystem(forceDetailed: self.popoverOpen)
                self.doPing()
            }
            self.wakeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
        }
    }

    // MARK: Timers & Polling

    func startTimers() {
        pingTimer?.invalidate(); sysTimer?.invalidate()
        pingTimer = Timer(timeInterval: settings.interval, repeats: true) { [weak self] _ in self?.doPing() }
        sysTimer = Timer(timeInterval: settings.sysInterval, repeats: true) { [weak self] _ in self?.sampleSystem() }
        RunLoop.main.add(pingTimer!, forMode: .common)
        RunLoop.main.add(sysTimer!, forMode: .common)
    }

    func doPing() {
        pingMon.ping(host: resolvedHost(), timeoutSeconds: 2) { [weak self] ms in
            guard let self = self else { return }
            self.samples.append(ms.map { .ok($0) } ?? .timeout)
            if self.samples.count > self.historyMax { self.samples.removeFirst() }
            self.scheduleRedraw()
            if self.popoverOpen { self.pushDashboardUpdate() }
        }
    }

    func sampleSystem(forceDetailed: Bool = false) {
        popoverOpen = dashboard.popover.isShown
        let detailed = popoverOpen || forceDetailed

        // CPU, RAM, Network are microsecond Mach/BSD syscalls; keep histories warm.
        let cpu = cpuMon.sample()
        cpuHist.append(cpu.total)
        if cpuHist.count > historyMax { cpuHist.removeFirst() }
        if let p = cpu.pCore {
            pCoreHist.append(p)
            if pCoreHist.count > historyMax { pCoreHist.removeFirst() }
        }
        if let e = cpu.eCore {
            eCoreHist.append(e)
            if eCoreHist.count > historyMax { eCoreHist.removeFirst() }
        }

        if detailed {
            memDetailed = memMon.sampleDetailed()
            ram = memDetailed.used
        } else {
            ram = memMon.sample()
        }
        ramHist.append(memMon.total > 0 ? min(1, max(0, ram / memMon.total)) : 0)
        if ramHist.count > historyMax { ramHist.removeFirst() }

        (down, up) = netMon.sample()
        netHist.append(down + up)
        if netHist.count > historyMax { netHist.removeFirst() }

        // GPU: targeted property read; skip completely when idle if neither Bar nor Detail GPU is enabled.
        let needMenuGPU = settings.menuGPUGraph || settings.menuGPUPercent || settings.menuGPUMem || settings.menuGPUBadge
        if detailed || needMenuGPU || settings.detailGPU {
            gpus = gpuMon.sample(detailed: detailed)
            for g in gpus {
                var h = gpuHist[g.id] ?? []
                h.append(g.utilization)
                if h.count > historyMax { h.removeFirst() }
                gpuHist[g.id] = h
            }
        }

        // Power: targeted IOKit read; skip when idle if Power isn't shown on Bar and Popover is closed.
        let needMenuPower = settings.menuPowerGraph || settings.menuPowerUse || settings.menuPowerIn || settings.menuPowerBatteryPct
        if detailed || needMenuPower || settings.detailPower {
            power = powerMon.sample(detailed: detailed)
            powerUseHist.append(power.systemW ?? 0)
            if powerUseHist.count > historyMax { powerUseHist.removeFirst() }
            powerInHist.append(power.adapterInW ?? 0)
            if powerInHist.count > historyMax { powerInHist.removeFirst() }
        }

        // Thermal: only read SMC keys actually displayed when idle!
        let needTCPU = settings.menuTempCPU || settings.menuTempGraph
        let needTGPU = settings.menuTempGPU
        let needFan = settings.menuFanRPM
        if detailed || needTCPU || needTGPU || needFan || settings.detailThermal {
            thermal = thermalMon.sample(
                detailed: detailed,
                readCPU: detailed || needTCPU || settings.detailThermal,
                readGPU: detailed || needTGPU || settings.detailThermal,
                readFans: detailed || needFan || settings.detailThermal
            )
            if let c = thermal.cpuC {
                cpuTempHist.append(c)
                if cpuTempHist.count > historyMax { cpuTempHist.removeFirst() }
            }
            if let g = thermal.gpuC {
                gpuTempHist.append(g)
                if gpuTempHist.count > historyMax { gpuTempHist.removeFirst() }
            }
        }

        let needMenuDisk = settings.menuDiskGraph || settings.menuDiskRead || settings.menuDiskWrite
        if detailed {
            netIface = NetworkMonitor.activeInterfaceInfo()
            if forceDetailed || dashboard.activeTab == 2 {
                diskSnap = diskMon.sample()
                diskReadHist.append(diskSnap.readBytesPerSec)
                if diskReadHist.count > historyMax { diskReadHist.removeFirst() }
                diskWriteHist.append(diskSnap.writeBytesPerSec)
                if diskWriteHist.count > historyMax { diskWriteHist.removeFirst() }
            } else if needMenuDisk {
                let (r, w) = diskMon.sampleRates()
                diskSnap.readBytesPerSec = r
                diskSnap.writeBytesPerSec = w
                diskReadHist.append(r)
                if diskReadHist.count > historyMax { diskReadHist.removeFirst() }
                diskWriteHist.append(w)
                if diskWriteHist.count > historyMax { diskWriteHist.removeFirst() }
            }
            pushDashboardUpdate()
        } else if needMenuDisk {
            let (r, w) = diskMon.sampleRates()
            diskSnap.readBytesPerSec = r
            diskSnap.writeBytesPerSec = w
            diskReadHist.append(r)
            if diskReadHist.count > historyMax { diskReadHist.removeFirst() }
            diskWriteHist.append(w)
            if diskWriteHist.count > historyMax { diskWriteHist.removeFirst() }
        }

        scheduleRedraw()
    }

    private func refreshExtras(forceBluetooth: Bool) {
        processMon.sampleAsync { [weak self] snap in
            guard let self = self, self.popoverOpen else { return }
            self.procSnap = snap
            self.pushDashboardUpdate()
        }
        btMon.sampleAsync(force: forceBluetooth) { [weak self] devs in
            guard let self = self, self.popoverOpen else { return }
            self.btDevices = devs
            self.pushDashboardUpdate()
        }
    }

    var gatewayCache: (ip: String, at: Date)?
    private var gatewayInFlight = false
    private let gatewayQueue = DispatchQueue(label: "nanostats.gateway", qos: .utility)

    func resolvedHost() -> String {
        guard settings.host == "gateway" else { return settings.host }
        if let c = gatewayCache, Date().timeIntervalSince(c.at) < 30 { return c.ip }
        refreshGatewayAsync()
        return gatewayCache?.ip ?? "1.1.1.1"
    }

    private func refreshGatewayAsync() {
        guard !gatewayInFlight else { return }
        gatewayInFlight = true
        gatewayQueue.async { [weak self] in
            let ip = PingMonitor.defaultGateway() ?? "1.1.1.1"
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.gatewayCache = (ip, Date())
                self.gatewayInFlight = false
            }
        }
    }

    var activeGPU: GPUInfo? {
        let on = gpus.filter { $0.poweredOn }
        return on.first { !$0.isIntegrated } ?? on.first
    }

    // MARK: Rendering & Popover Updates

    func renderNow() {
        redrawScheduled = false
        lastStatusFingerprint = nil
        lastRedrawAt = ProcessInfo.processInfo.systemUptime
        statusItem.button?.image = makeStatusImage()
        if popoverOpen { pushDashboardUpdate() }
    }

    func scheduleRedraw() {
        guard !redrawScheduled else { return }
        redrawScheduled = true
        let now = ProcessInfo.processInfo.systemUptime
        let minInterval: TimeInterval = popoverOpen ? 0.08 : 0.95
        let elapsed = now - lastRedrawAt
        let delay = max(0.08, minInterval - elapsed)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.redrawScheduled else { return }
            self.redrawScheduled = false
            self.lastRedrawAt = ProcessInfo.processInfo.systemUptime
            let fp = self.statusFingerprint()
            if self.lastStatusFingerprint == fp { return }
            self.lastStatusFingerprint = fp
            self.statusItem.button?.image = self.makeStatusImage()
        }
    }

    private func cachedFanSymbol(color: NSColor) -> NSImage? {
        if let cached = fanSymbolCache[color] { return cached }
        guard let base = fanSymbolBase else { return nil }
        let cfg = NSImage.SymbolConfiguration(pointSize: 7.5, weight: .medium).applying(.init(paletteColors: [color]))
        guard let img = base.withSymbolConfiguration(cfg) else { return nil }
        if fanSymbolCache.count > 16 { fanSymbolCache.removeAll() }
        fanSymbolCache[color] = img
        return img
    }

    private func statusFingerprint() -> Int {
        var h = Hasher()
        h.combine(NSApp.effectiveAppearance.name.rawValue)
        h.combine(settings.useColors)
        h.combine(settings.showMenuDividers)
        h.combine(settings.showSparkLabels)
        h.combine(settings.showSparkValues)
        h.combine(settings.menuSpacing)
        h.combine(settings.barCount)
        h.combine(settings.netUnit.rawValue)

        h.combine(settings.menuPingGraph)
        h.combine(settings.menuPingText)
        if settings.menuPingGraph || settings.menuPingText {
            for s in samples.suffix(settings.barCount) {
                switch s {
                case .ok(let ms): h.combine(Int(ms.rounded()))
                case .timeout: h.combine(-1)
                }
            }
        }
        h.combine(settings.menuCPUGraph); h.combine(settings.menuCPUPercent); h.combine(settings.menuCPUPE)
        if settings.menuCPUGraph { for v in cpuHist.suffix(20) { h.combine(Int((v * 100).rounded())) } }
        if settings.menuCPUPercent { h.combine(Int(((cpuHist.last ?? 0) * 100).rounded())) }
        if settings.menuCPUPE {
            h.combine(pCoreHist.last.map { Int(($0 * 100).rounded()) } ?? -1)
            h.combine(eCoreHist.last.map { Int(($0 * 100).rounded()) } ?? -1)
        }
        h.combine(settings.menuGPUGraph); h.combine(settings.menuGPUPercent); h.combine(settings.menuGPUMem); h.combine(settings.menuGPUBadge)
        if let g = activeGPU {
            h.combine(g.id)
            if settings.menuGPUGraph { for v in (gpuHist[g.id] ?? []).suffix(20) { h.combine(Int((v * 100).rounded())) } }
            if settings.menuGPUPercent { h.combine(Int((g.utilization * 100).rounded())) }
            if settings.menuGPUMem { h.combine(g.inUseMemoryBytes.map { Fmt.memShort($0) } ?? "") }
        }
        h.combine(settings.menuPowerGraph); h.combine(settings.menuPowerUse); h.combine(settings.menuPowerIn); h.combine(settings.menuPowerBatteryPct)
        if settings.menuPowerGraph { for v in powerUseHist.suffix(20) { h.combine(Int(v.rounded())) } }
        if settings.menuPowerUse { h.combine(power.systemW.map { Int(($0 * 10).rounded()) } ?? -1) }
        if settings.menuPowerIn { h.combine(power.adapterInW.map { Int(($0 * 10).rounded()) } ?? -1) }
        if settings.menuPowerBatteryPct { h.combine(power.percent ?? -1); h.combine(power.charging) }
        h.combine(settings.menuTempGraph); h.combine(settings.menuTempCPU); h.combine(settings.menuTempGPU)
        h.combine(settings.menuFanRPM); h.combine(settings.menuFanHideZero)
        if settings.menuTempGraph { for v in cpuTempHist.suffix(20) { h.combine(Int(v.rounded())) } }
        if settings.menuTempCPU { h.combine(thermal.cpuC.map { Int($0.rounded()) } ?? -1) }
        if settings.menuTempGPU { h.combine(thermal.gpuC.map { Int($0.rounded()) } ?? -1) }
        if settings.menuFanRPM { h.combine(thermal.maxFanRPM ?? -1) }
        h.combine(settings.menuRAMGraph); h.combine(settings.menuRAMPercent); h.combine(settings.menuRAMGB); h.combine(settings.menuRAMLabel)
        if settings.menuRAMGraph { for v in ramHist.suffix(20) { h.combine(Int((v * 100).rounded())) } }
        if settings.menuRAMPercent { h.combine(memMon.total > 0 ? Int((ram / memMon.total * 100).rounded()) : 0) }
        if settings.menuRAMGB { h.combine(Int((ram / 1_073_741_824 * 10).rounded())) }
        h.combine(settings.menuNetGraph); h.combine(settings.menuNetDown); h.combine(settings.menuNetUp)
        if settings.menuNetGraph { for v in netHist.suffix(20) { h.combine(Int((v / 1024).rounded())) } }
        if settings.menuNetDown { h.combine(Fmt.rateShort(down, unit: settings.netUnit)) }
        if settings.menuNetUp { h.combine(Fmt.rateShort(up, unit: settings.netUnit)) }
        h.combine(settings.menuDiskGraph); h.combine(settings.menuDiskRead); h.combine(settings.menuDiskWrite)
        if settings.menuDiskGraph {
            let rS = diskReadHist.suffix(20); let wS = diskWriteHist.suffix(20)
            for (r, w) in zip(rS, wS) { h.combine(Int(((r + w) / 1024).rounded())) }
        }
        if settings.menuDiskRead { h.combine(Fmt.rateShort(diskSnap.readBytesPerSec, unit: .autoBytes)) }
        if settings.menuDiskWrite { h.combine(Fmt.rateShort(diskSnap.writeBytesPerSec, unit: .autoBytes)) }
        return h.finalize()
    }

    func pushDashboardUpdate(scrollToTop: Bool = false) {
        var snap = DashboardSnapshot()
        let rHost = resolvedHost()
        snap.hostDisplay = settings.host == "gateway" ? "Router (\(rHost))" : settings.host
        snap.resolvedHost = rHost
        snap.chipName = cpuMon.chipName
        snap.pCoreCount = cpuMon.pCoreCount
        snap.eCoreCount = cpuMon.eCoreCount
        snap.uptime = SysInfo.uptimeString()
        snap.loadAvg = SysInfo.loadAverage()

        snap.samples = samples
        snap.cpuHist = cpuHist
        snap.pCoreHist = pCoreHist
        snap.eCoreHist = eCoreHist
        snap.gpus = gpus
        snap.gpuHist = gpuHist
        snap.power = power
        snap.powerUseHist = powerUseHist
        snap.powerInHist = powerInHist
        snap.thermal = thermal
        snap.cpuTempHist = cpuTempHist
        snap.gpuTempHist = gpuTempHist
        snap.isCurveActive = fanCtrl.isCurveActive
        snap.activeCurveSensor = fanCtrl.activeCurve?.sensor

        snap.memory = memDetailed
        snap.down = down
        snap.up = up
        snap.sessionDown = netMon.sessionDown
        snap.sessionUp = netMon.sessionUp
        snap.netInterface = netIface
        snap.gatewayIP = gatewayCache?.ip
        if gatewayCache == nil { refreshGatewayAsync() }

        snap.disk = diskSnap
        snap.diskReadHist = diskReadHist
        snap.diskWriteHist = diskWriteHist
        snap.processes = procSnap
        snap.bluetooth = btDevices

        dashboard.update(snap, scrollToTop: scrollToTop)
    }

    // MARK: Status Item Click Handling (Left = Popover, Right = Quick Menu)

    @objc func statusBarClicked(_ sender: NSStatusBarButton) {
        let ev = NSApp.currentEvent
        let isRightClick = (ev?.type == .rightMouseUp) || (ev?.modifierFlags.contains(.control) ?? false)

        if isRightClick {
            if dashboard.popover.isShown { dashboard.popover.performClose(nil) }
            thermal = thermalMon.sample(detailed: true)
            refreshChecks(quickMenu)
            quickMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
            return
        }

        if dashboard.popover.isShown {
            dashboard.popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popoverOpen = true
            diskMon.resetDelta()
            sampleSystem(forceDetailed: true)
            pushDashboardUpdate(scrollToTop: true)
            dashboard.popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            refreshExtras(forceBluetooth: true)
        }
    }

    func popoverWillShow(_ notification: Notification) {
        popoverOpen = true
        extrasTimer?.invalidate()
        extrasTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshExtras(forceBluetooth: false)
        }
        RunLoop.main.add(extrasTimer!, forMode: .common)
    }

    func popoverDidClose(_ notification: Notification) {
        popoverOpen = false
        extrasTimer?.invalidate()
        extrasTimer = nil
    }

    // MARK: Menu Bar Renderer

    private enum Part {
        case pingBars
        case text(NSAttributedString, NSColor, Bool) // rightAlign
        case iconText(NSImage?, NSColor, NSAttributedString, NSColor)
        case twoLine(String, NSColor, String, NSColor, NSFont)
        case fanTempTwoLine(NSColor, String, String, NSColor, NSFont)
        case spark([Double], NSColor, String, String?)
    }

    func makeStatusImage() -> NSImage {
        let height: CGFloat = 22
        let font = statusFont
        let pingFont = statusPingFont
        let small = statusSmallFont
        let netSmall = statusNetSmallFont
        let showSparkLabels = settings.showSparkLabels
        let showSparkValues = settings.showSparkValues
        let sparkW: CGFloat = showSparkValues ? 30 : 24
        let sparkH: CGFloat = 16
        let colorize = settings.useColors
        func col(_ c: NSColor) -> NSColor { colorize ? c : .labelColor }

        let pingSlots = settings.barCount
        let pingW = ceil(CGFloat(pingSlots) * 2.0)
        let pingH: CGFloat = 15

        func measure(_ s: String, _ f: NSFont) -> CGFloat {
            ceil(NSAttributedString(string: s, attributes: [.font: f]).size().width)
        }
        func makeText(_ s: String, _ c: NSColor = .labelColor, f: NSFont? = nil, template: String? = nil, rightAlign: Bool = true) -> (Part, CGFloat) {
            let useFont = f ?? font
            let a = NSAttributedString(string: s, attributes: [.font: useFont])
            let w = max(ceil(a.size().width), template.map { measure($0, useFont) } ?? 0)
            return (.text(a, c, rightAlign), w)
        }
        func makeTwoLine(_ top: String, _ tc: NSColor, _ bot: String, _ bc: NSColor, template: String, f: NSFont? = nil) -> (Part, CGFloat) {
            let useFont = f ?? small
            let w = max(measure(template, useFont), max(measure(top, useFont), measure(bot, useFont)))
            return (.twoLine(top, tc, bot, bc, useFont), w)
        }

        var groups: [[(Part, CGFloat)]] = []

        // ---- Ping
        var pingGroup: [(Part, CGFloat)] = []
        if settings.menuPingGraph {
            pingGroup.append((.pingBars, pingW))
        }
        if settings.menuPingText {
            let c: NSColor = (samples.last?.isTimeout == true) ? col(.systemRed) : .labelColor
            pingGroup.append(makeText(Fmt.ping(samples.last), c, f: pingFont, template: "99ms"))
        }
        if !pingGroup.isEmpty { groups.append(pingGroup) }

        // ---- CPU
        var cpuGroup: [(Part, CGFloat)] = []
        if settings.menuCPUGraph {
            let vStr = String(format: "%.0f%%", (cpuHist.last ?? 0) * 100)
            cpuGroup.append((.spark(cpuHist, col(cpuColor), "CPU", vStr), sparkW))
        }
        if settings.menuCPUPercent {
            cpuGroup.append(makeText(String(format: "%.0f%%", (cpuHist.last ?? 0) * 100), template: "100%"))
        }
        if settings.menuCPUPE, let p = pCoreHist.last, let e = eCoreHist.last {
            cpuGroup.append(makeTwoLine(String(format: "P%.0f%%", p * 100), col(cpuColor),
                                        String(format: "E%.0f%%", e * 100), col(eCoreColor),
                                        template: "P100%"))
        }
        if !cpuGroup.isEmpty { groups.append(cpuGroup) }

        // ---- GPU
        var gpuGroup: [(Part, CGFloat)] = []
        if let g = activeGPU {
            let gc = col(gpuColor(g))
            if settings.menuGPUGraph {
                let vStr = String(format: "%.0f%%", g.utilization * 100)
                gpuGroup.append((.spark(gpuHist[g.id] ?? [], gc, "GPU", vStr), sparkW))
            }
            if settings.menuGPUPercent {
                gpuGroup.append(makeText(String(format: "%.0f%%", g.utilization * 100), template: "100%"))
            }
            if settings.menuGPUMem, let mem = g.inUseMemoryBytes {
                gpuGroup.append(makeText(Fmt.memShort(mem), .secondaryLabelColor, f: small, template: "99.9G"))
            }
            if settings.menuGPUBadge {
                gpuGroup.append(makeText(g.shortName, gc, f: gpuBadgeFont, rightAlign: false))
            }
        }
        if !gpuGroup.isEmpty { groups.append(gpuGroup) }

        // ---- Power
        var powerGroup: [(Part, CGFloat)] = []
        if settings.menuPowerGraph {
            let pMax = max(15, powerUseHist.suffix(20).max() ?? 15)
            let vStr = power.systemW.map { String(format: "%.0fW", $0) }
            powerGroup.append((.spark(powerUseHist.map { $0 / pMax }, col(powerUseColor), "PWR", vStr), sparkW))
        }
        let fmtW: (Double) -> String = { $0 >= 100 ? String(format: "%.0fW", $0) : String(format: "%.1fW", $0) }
        let showIn = settings.menuPowerIn && power.hasBattery && power.pluggedIn && power.adapterInW != nil
        let showUse = settings.menuPowerUse && power.systemW != nil
        if showIn && showUse, let inW = power.adapterInW, let sysW = power.systemW {
            powerGroup.append(makeTwoLine("⚡\(fmtW(inW))", col(powerInColor), fmtW(sysW), col(powerUseColor), template: "⚡99.9W", f: netSmall))
        } else if showIn, let inW = power.adapterInW {
            powerGroup.append(makeText("⚡\(fmtW(inW))", col(powerInColor), f: small, template: "⚡99.9W"))
        } else if showUse, let sysW = power.systemW {
            powerGroup.append(makeText(fmtW(sysW), col(powerUseColor), f: small, template: "99.9W"))
        }
        if settings.menuPowerBatteryPct, let pct = power.percent {
            powerGroup.append(makeText("\(pct)%", power.charging ? col(powerInColor) : .labelColor, template: "100%"))
        }
        if !powerGroup.isEmpty { groups.append(powerGroup) }

        // ---- Temp & Fan
        var thermalGroup: [(Part, CGFloat)] = []
        if settings.menuTempGraph {
            let norm: (Double) -> Double = { min(1, max(0, ($0 - 20) / 85)) }
            let tc = thermal.cpuC.map { col(tempColor($0)) } ?? col(.systemOrange)
            let vStr = thermal.cpuC.map { String(format: "%.0f°", $0) }
            thermalGroup.append((.spark(cpuTempHist.map(norm), tc, "TMP", vStr), sparkW))
        }
        let showFanOnBar: Int? = {
            guard settings.menuFanRPM, let rpm = thermal.maxFanRPM, (!settings.menuFanHideZero || rpm > 0) else { return nil }
            return rpm
        }()
        let hasTempOnBar = settings.menuTempCPU || settings.menuTempGPU
        if let rpm = showFanOnBar, hasTempOnBar {
            let maxR = thermal.fans.map(\.maxRpm).max() ?? 6000
            let fc = col(fanColor(rpm, maxRpm: maxR))
            let rpmStr = Fmt.rpmShort(rpm)
            let tempStr: String
            let tc: NSColor
            if settings.menuTempCPU && settings.menuTempGPU {
                let cPart = thermal.cpuC.map { String(format: "%.0f", $0) } ?? "—"
                let gPart = thermal.gpuC.map { String(format: "%.0f°", $0) } ?? "—"
                tempStr = "\(cPart)/\(gPart)"
                tc = thermal.cpuC.map { col(tempColor($0)) } ?? .labelColor
            } else if settings.menuTempCPU {
                tempStr = thermal.cpuC.map { String(format: "%.0f°", $0) } ?? "—"
                tc = thermal.cpuC.map { col(tempColor($0)) } ?? .labelColor
            } else {
                tempStr = thermal.gpuC.map { String(format: "G%.0f°", $0) } ?? "G—"
                tc = thermal.gpuC.map { col(tempColor($0)) } ?? .labelColor
            }
            let topW = 8.5 + max(measure(rpmStr, small), measure("9.9", small))
            let botTmpl = (settings.menuTempCPU && settings.menuTempGPU) ? "99/99°" : "100°"
            let botW = max(measure(tempStr, small), measure(botTmpl, small))
            thermalGroup.append((.fanTempTwoLine(fc, rpmStr, tempStr, tc, small), max(topW, botW)))
        } else {
            if settings.menuTempCPU && settings.menuTempGPU {
                let cStr = thermal.cpuC.map { String(format: "C%.0f°", $0) } ?? "C—"
                let gStr = thermal.gpuC.map { String(format: "G%.0f°", $0) } ?? "G—"
                let cc = thermal.cpuC.map { col(tempColor($0)) } ?? .labelColor
                let gc = thermal.gpuC.map { col(tempColor($0)) } ?? .labelColor
                thermalGroup.append(makeTwoLine(cStr, cc, gStr, gc, template: "C100°"))
            } else if settings.menuTempCPU {
                let cStr = thermal.cpuC.map { String(format: "%.0f°", $0) } ?? "—"
                let cc = thermal.cpuC.map { col(tempColor($0)) } ?? .labelColor
                thermalGroup.append(makeText(cStr, cc, template: "100°"))
            } else if settings.menuTempGPU {
                let gStr = thermal.gpuC.map { String(format: "G%.0f°", $0) } ?? "G—"
                let gc = thermal.gpuC.map { col(tempColor($0)) } ?? .labelColor
                thermalGroup.append(makeText(gStr, gc, template: "G100°"))
            }
            if let rpm = showFanOnBar {
                let maxR = thermal.fans.map(\.maxRpm).max() ?? 6000
                let fc = col(fanColor(rpm, maxRpm: maxR))
                let rpmStr = Fmt.rpmShort(rpm)
                let a = NSAttributedString(string: rpmStr, attributes: [.font: font])
                let w = 9 + max(ceil(a.size().width), measure("9.9", font))
                thermalGroup.append((.iconText(fanSymbolBase, fc, a, rpm > 0 ? fc : .labelColor), w))
            }
        }
        if !thermalGroup.isEmpty { groups.append(thermalGroup) }

        // ---- RAM
        var ramGroup: [(Part, CGFloat)] = []
        if settings.menuRAMGraph {
            let pct = memMon.total > 0 ? ram / memMon.total * 100 : 0
            ramGroup.append((.spark(ramHist, col(ramColor), "RAM", String(format: "%.0f%%", pct)), sparkW))
        }
        if settings.menuRAMPercent || settings.menuRAMGB {
            var pieces: [String] = []
            var tmpl: [String] = []
            if settings.menuRAMLabel { pieces.append("RAM"); tmpl.append("RAM") }
            if settings.menuRAMPercent {
                let pct = memMon.total > 0 ? ram / memMon.total * 100 : 0
                pieces.append(String(format: "%.0f%%", pct))
                tmpl.append("100%")
            }
            if settings.menuRAMGB {
                pieces.append(String(format: "%.1fG", ram / 1_073_741_824))
                tmpl.append("99.9G")
            }
            ramGroup.append(makeText(pieces.joined(separator: " "), template: tmpl.joined(separator: " ")))
        }
        if !ramGroup.isEmpty { groups.append(ramGroup) }

        // ---- Network
        var netGroup: [(Part, CGFloat)] = []
        let netUnit = settings.netUnit
        if settings.menuNetGraph {
            let nMax = max(1024 * 64, netHist.suffix(20).max() ?? 1)
            netGroup.append((.spark(netHist.map { $0 / nMax }, col(netColor), "NET", Fmt.rateTiny(down + up)), sparkW))
        }
        if settings.menuNetUp && settings.menuNetDown {
            netGroup.append(makeTwoLine("↑\(Fmt.rateShort(up, unit: netUnit))", col(netUpColor),
                                        "↓\(Fmt.rateShort(down, unit: netUnit))", col(netDownColor),
                                        template: netUnit.menuTemplate, f: netSmall))
        } else if settings.menuNetDown {
            netGroup.append(makeText("↓\(Fmt.rateShort(down, unit: netUnit))", col(netDownColor), f: netSmall, template: netUnit.menuTemplate))
        } else if settings.menuNetUp {
            netGroup.append(makeText("↑\(Fmt.rateShort(up, unit: netUnit))", col(netUpColor), f: netSmall, template: netUnit.menuTemplate))
        }
        if !netGroup.isEmpty { groups.append(netGroup) }

        // ---- Disk
        var diskGroup: [(Part, CGFloat)] = []
        let dRead = diskSnap.readBytesPerSec
        let dWrite = diskSnap.writeBytesPerSec
        if settings.menuDiskGraph {
            let rTail = Array(diskReadHist.suffix(20))
            let wTail = Array(diskWriteHist.suffix(20))
            let count = min(rTail.count, wTail.count)
            let totalTail = (0..<count).map { rTail[$0] + wTail[$0] }
            let dMax = max(1024 * 1024, totalTail.max() ?? 1)
            diskGroup.append((.spark(totalTail.map { $0 / dMax }, col(.systemYellow), "DSK", Fmt.rateTiny(dRead + dWrite)), sparkW))
        }
        let diskTmpl = "R999M/s"
        if settings.menuDiskRead && settings.menuDiskWrite {
            diskGroup.append(makeTwoLine("R\(Fmt.rateShort(dRead, unit: .autoBytes))", col(.systemMint),
                                         "W\(Fmt.rateShort(dWrite, unit: .autoBytes))", col(.systemOrange),
                                         template: diskTmpl, f: netSmall))
        } else if settings.menuDiskRead {
            diskGroup.append(makeText("R\(Fmt.rateShort(dRead, unit: .autoBytes))", col(.systemMint), f: netSmall, template: diskTmpl))
        } else if settings.menuDiskWrite {
            diskGroup.append(makeText("W\(Fmt.rateShort(dWrite, unit: .autoBytes))", col(.systemOrange), f: netSmall, template: diskTmpl))
        }
        if !diskGroup.isEmpty { groups.append(diskGroup) }

        if groups.isEmpty {
            groups.append([makeText("PS", .labelColor, rightAlign: false)])
        }

        let showDividers = settings.showMenuDividers
        let innerGap = max(2, CGFloat(settings.menuSpacing) - 1)
        let groupGap = CGFloat(settings.menuSpacing) + (showDividers ? 5 : 3)
        let contentWidth = groups.reduce(0) { sum, grp in
            let grpW = grp.reduce(0) { $0 + $1.1 } + innerGap * CGFloat(max(0, grp.count - 1))
            return sum + grpW
        } + groupGap * CGFloat(max(0, groups.count - 1))

        let pingSnapshot = Array(samples.suffix(pingSlots))
        let oks = pingSnapshot.compactMap { s -> Double? in if case .ok(let v) = s { return v }; return nil }
        let pingScale = max(100, oks.max() ?? 0)

        let shadow = sparkShadow
        shadow.shadowColor = NSColor.windowBackgroundColor.withAlphaComponent(0.85)
        let sLabelFont = showSparkValues ? sparkLabelCompactFont : sparkLabelFont
        let sValueFont = sparkValueFont

        let img = NSImage(size: NSSize(width: max(1, contentWidth), height: height), flipped: false) { [weak self] _ in
            guard let self = self else { return false }
            var x: CGFloat = 0
            for (gIdx, grp) in groups.enumerated() {
                if gIdx > 0 {
                    if showDividers {
                        let divX = x + (groupGap - 0.5) / 2
                        NSColor.labelColor.withAlphaComponent(0.18).setFill()
                        NSRect(x: divX, y: (height - 11) / 2, width: 0.5, height: 11).fill()
                    }
                    x += groupGap
                }

                for (pIdx, (part, w)) in grp.enumerated() {
                    if pIdx > 0 { x += innerGap }
                    switch part {
                    case .pingBars:
                        let r = NSRect(x: x, y: (height - pingH) / 2, width: w, height: pingH)
                        NSColor.labelColor.withAlphaComponent(0.15).setFill()
                        NSRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill()
                        drawPingBars(pingSnapshot, in: r, slots: pingSlots, scaleMax: pingScale, gap: 0.5, monochrome: !colorize)
                    case .spark(let vals, let c, let label, let valStr):
                        let r = NSRect(x: x, y: (height - sparkH) / 2, width: w, height: sparkH)
                        let capsule = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
                        NSColor.labelColor.withAlphaComponent(0.09).setFill()
                        capsule.fill()
                        NSColor.labelColor.withAlphaComponent(0.18).setStroke()
                        capsule.lineWidth = 0.5
                        capsule.stroke()

                        drawSparkline(vals, in: r.insetBy(dx: 0.8, dy: 0.8), color: c, slots: 20, fill: true, lineWidth: 1.0)
                        if showSparkLabels {
                            NSAttributedString(string: label, attributes: [
                                .font: sLabelFont,
                                .foregroundColor: NSColor.labelColor.withAlphaComponent(0.75),
                                .shadow: shadow,
                            ]).draw(at: NSPoint(x: r.minX + 2, y: r.maxY - 7.5))
                        }
                        if showSparkValues, let v = valStr {
                            let va = NSAttributedString(string: v, attributes: [
                                .font: sValueFont,
                                .foregroundColor: NSColor.labelColor.withAlphaComponent(0.95),
                                .shadow: shadow,
                            ])
                            let vsz = va.size()
                            va.draw(at: NSPoint(x: r.maxX - vsz.width - 2, y: r.minY + 0.5))
                        }
                    case .text(let a, let c, let rightAlign):
                        let m = NSMutableAttributedString(attributedString: a)
                        m.addAttribute(.foregroundColor, value: c, range: NSRange(location: 0, length: m.length))
                        let sz = m.size()
                        let drawX = rightAlign ? (x + w - sz.width) : x
                        m.draw(at: NSPoint(x: drawX, y: (height - sz.height) / 2))
                    case .iconText(_, let ic, let a, let tc):
                        if let img = self.cachedFanSymbol(color: ic) {
                            let isz = img.size
                            img.draw(in: NSRect(x: x, y: (height - isz.height) / 2, width: isz.width, height: isz.height))
                        }
                        let m = NSMutableAttributedString(attributedString: a)
                        m.addAttribute(.foregroundColor, value: tc, range: NSRange(location: 0, length: m.length))
                        let sz = m.size()
                        m.draw(at: NSPoint(x: x + w - sz.width, y: (height - sz.height) / 2))
                    case .twoLine(let top, let tc, let bot, let bc, let f):
                        let a1 = NSAttributedString(string: top, attributes: [.font: f, .foregroundColor: tc])
                        let a2 = NSAttributedString(string: bot, attributes: [.font: f, .foregroundColor: bc])
                        a1.draw(at: NSPoint(x: x + w - a1.size().width, y: height / 2))
                        a2.draw(at: NSPoint(x: x + w - a2.size().width, y: height / 2 - a2.size().height + 1))
                    case .fanTempTwoLine(let fc, let rpmStr, let tempStr, let tc, let f):
                        let a1 = NSAttributedString(string: rpmStr, attributes: [.font: f, .foregroundColor: fc])
                        let a2 = NSAttributedString(string: tempStr, attributes: [.font: f, .foregroundColor: tc])
                        let s1 = a1.size()
                        let iconSz = self.cachedFanSymbol(color: fc)?.size ?? NSSize(width: 7.5, height: 7.5)
                        let topTotalW = iconSz.width + 1 + s1.width
                        let topStartX = x + w - topTotalW
                        let topY = height / 2
                        if let img = self.cachedFanSymbol(color: fc) {
                            img.draw(in: NSRect(x: topStartX, y: topY + (s1.height - iconSz.height) / 2, width: iconSz.width, height: iconSz.height))
                        }
                        a1.draw(at: NSPoint(x: topStartX + iconSz.width + 1, y: topY))
                        a2.draw(at: NSPoint(x: x + w - a2.size().width, y: height / 2 - a2.size().height + 1))
                    }
                    x += w
                }
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    // MARK: Right-Click Quick Menu

    func buildQuickMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        func item(_ t: String, _ a: Selector?, _ obj: Any? = nil, key: String = "") -> NSMenuItem {
            let it = NSMenuItem(title: t, action: a, keyEquivalent: key)
            it.representedObject = obj; it.target = self
            return it
        }
        func headerItem(_ t: String) -> NSMenuItem {
            let it = NSMenuItem(title: t, action: nil, keyEquivalent: "")
            it.isEnabled = false
            return it
        }
        func toggle(_ t: String, _ key: String) -> NSMenuItem {
            item(t, #selector(toggleSetting(_:)), key)
        }
        func makeSubmenu(_ t: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let m = NSMenu(); items.forEach { m.addItem($0) }
            let it = NSMenuItem(title: t, action: nil, keyEquivalent: ""); it.submenu = m
            return it
        }

        menu.addItem(item("Open Dashboard…", #selector(openDashboardFromMenu)))
        menu.addItem(item("Customize…", #selector(openCustomize), key: ","))
        menu.addItem(.separator())

        menu.addItem(makeSubmenu("Ping", [
            headerItem("Menu Bar"),
            toggle("Show Bar Graph", "menuPingGraph"),
            toggle("Show Latency (ms)", "showPingText"),
            makeSubmenu("Bar Count", ([5, 8, 12, 20, 40] as [Int]).map { item("\($0) bars", #selector(pickBars(_:)), $0) }),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show Ping Card", "detailPing"),
            toggle("Show History Graph", "detailPingGraph"),
            toggle("Show Stats (min/avg/max/jitter/loss)", "detailPingStats"),
            .separator(),
            makeSubmenu("Target", [
                item("Cloudflare (1.1.1.1)", #selector(pickHost(_:)), "1.1.1.1"),
                item("Google DNS (8.8.8.8)", #selector(pickHost(_:)), "8.8.8.8"),
                item("google.com", #selector(pickHost(_:)), "google.com"),
                item("Router / Gateway", #selector(pickHost(_:)), "gateway"),
                .separator(),
                item("Custom…", #selector(customHost)),
            ]),
            makeSubmenu("Interval", ([0.5, 1.0, 2.0, 5.0] as [Double]).map { item($0 < 1 ? "0.5 s" : "\(Int($0)) s", #selector(pickInterval(_:)), $0) }),
        ]))

        menu.addItem(makeSubmenu("CPU", [
            headerItem("Menu Bar"),
            toggle("Show Sparkline Graph", "menuCPUGraph"),
            toggle("Show Percentage (%)", "menuCPUPercent"),
            toggle("Show P/E Core Split", "menuCPUPE"),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show CPU Card", "detailCPU"),
            toggle("Show History Graph", "detailCPUGraph"),
            toggle("Show E-Core Overlay Line", "detailCPUPEGraph"),
            toggle("Show Chip & Core Info Row", "detailCPUInfo"),
        ]))

        menu.addItem(makeSubmenu("GPU", [
            headerItem("Menu Bar"),
            toggle("Show Sparkline Graph", "menuGPUGraph"),
            toggle("Show Percentage (%)", "menuGPUPercent"),
            toggle("Show Memory (VRAM)", "menuGPUMem"),
            toggle("Show GPU Name / Badge", "menuGPUBadge"),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show GPU Card", "detailGPU"),
            toggle("Show History Graph", "detailGPUGraph"),
            toggle("Show Renderer / Tiler %", "detailGPURenderTiler"),
            toggle("Show Memory (VRAM)", "detailGPUMem"),
            toggle("Show Active App", "detailGPUApp"),
        ]))

        menu.addItem(makeSubmenu("Power", [
            headerItem("Menu Bar"),
            toggle("Show Sparkline Graph", "menuPowerGraph"),
            toggle("Show System Usage (W)", "menuPowerUse"),
            toggle("Show Charger Input (⚡W)", "menuPowerIn"),
            toggle("Show Battery %", "menuPowerBatteryPct"),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show Power Card", "detailPower"),
            toggle("Show History Graph", "detailPowerGraph"),
            toggle("Show Charger In Line", "detailPowerInGraph"),
            toggle("Show Power Breakdown Row", "detailPowerDetails"),
        ]))

        menu.addItem(makeSubmenu("Temp & Fan", [
            headerItem("Menu Bar"),
            toggle("Show Temp Sparkline Graph", "menuTempGraph"),
            toggle("Show CPU Temp (°C)", "menuTempCPU"),
            toggle("Show GPU Temp (°C)", "menuTempGPU"),
            toggle("Show Fan Speed (RPM)", "menuFanRPM"),
            toggle("Hide Fan When 0 RPM", "menuFanHideZero"),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show Temp & Fan Card", "detailThermal"),
            toggle("Show Temp History Graph", "detailThermalGraph"),
            toggle("Show Sensor Temps Row", "detailThermalDetails"),
            toggle("Show Fan Speeds Row", "detailFans"),
        ]))

        let modeItem = headerItem("Mode: Auto (System)")
        fanModeMenuItem = modeItem
        menu.addItem(makeSubmenu("Fan Control", [
            modeItem,
            .separator(),
            item("Auto (System)", #selector(fanPresetAuto)),
            .separator(),
            headerItem("Temperature Curve"),
            item("Curve: Quiet (65–92°C)", #selector(fanPresetCurve(_:)), "quiet"),
            item("Curve: Balanced (55–85°C)", #selector(fanPresetCurve(_:)), "balanced"),
            item("Curve: Cool (48–78°C)", #selector(fanPresetCurve(_:)), "cool"),
            item("Curve: Gaming (45–75°C)", #selector(fanPresetCurve(_:)), "gaming"),
            .separator(),
            headerItem("Fixed Speed"),
            item("Min Speed", #selector(fanPresetFraction(_:)), 0.0),
            item("50% Speed", #selector(fanPresetFraction(_:)), 0.5),
            item("75% Speed", #selector(fanPresetFraction(_:)), 0.75),
            item("Max Speed", #selector(fanPresetFraction(_:)), 1.0),
            .separator(),
            item("Custom Fan & Curve…", #selector(openFanTab)),
        ]))

        menu.addItem(makeSubmenu("RAM", [
            headerItem("Menu Bar"),
            toggle("Show Sparkline Graph", "menuRAMGraph"),
            toggle("Show Percentage (%)", "menuRAMPercent"),
            toggle("Show Used (GB)", "menuRAMGB"),
            toggle("Show \"RAM\" Label", "menuRAMLabel"),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show Memory Card", "detailRAM"),
            toggle("Show RAM Percentage (%)", "detailRAMPercent"),
        ]))

        menu.addItem(makeSubmenu("Network", [
            headerItem("Menu Bar"),
            toggle("Show Sparkline Graph", "menuNetGraph"),
            toggle("Show Download (↓)", "menuNetDown"),
            toggle("Show Upload (↑)", "menuNetUp"),
            makeSubmenu("Speed Unit", NetworkUnit.allCases.map { item($0.title, #selector(pickNetUnit(_:)), $0.rawValue) }),
            .separator(),
            headerItem("Dropdown"),
            toggle("Show Network Card", "detailNet"),
        ]))

        menu.addItem(makeSubmenu("Disk", [
            headerItem("Menu Bar"),
            toggle("Show Sparkline Graph", "menuDiskGraph"),
            toggle("Show Read Speed (R)", "menuDiskRead"),
            toggle("Show Write Speed (W)", "menuDiskWrite"),
        ]))

        menu.addItem(makeSubmenu("Display & Presets", [
            toggle("Use Color Indicators", "useColors"),
            toggle("Show Module Dividers", "showMenuDividers"),
            toggle("Show Mini Labels on Graphs", "showSparkLabels"),
            toggle("Show Values Inside Graphs (%)", "showSparkValues"),
            makeSubmenu("Menu Bar Spacing", [
                item("Compact (2 pt)", #selector(pickSpacing(_:)), 2),
                item("Normal (3 pt)", #selector(pickSpacing(_:)), 3),
                item("Relaxed (5 pt)", #selector(pickSpacing(_:)), 5),
            ]),
            makeSubmenu("Dropdown Graph History", ([30, 60, 120, 300] as [Int]).map { item("\($0) samples", #selector(pickSlots(_:)), $0) }),
            makeSubmenu("System Refresh Rate", ([0.5, 1.0, 2.0, 5.0] as [Double]).map { item($0 < 1 ? "0.5 s" : "\(Int($0)) s", #selector(pickSysInterval(_:)), $0) }),
            .separator(),
            headerItem("Presets"),
            item("Balanced (Default)", #selector(applyPreset(_:)), Settings.Preset.balanced.rawValue),
            item("Minimal (Text Only)", #selector(applyPreset(_:)), Settings.Preset.minimal.rawValue),
            item("Graphs Only", #selector(applyPreset(_:)), Settings.Preset.graphsOnly.rawValue),
            item("Full (Everything)", #selector(applyPreset(_:)), Settings.Preset.full.rawValue),
            .separator(),
            item("Reset All to Defaults", #selector(applyPreset(_:)), Settings.Preset.reset.rawValue),
        ]))

        menu.addItem(.separator())
        menu.addItem(item("Clear History", #selector(clearHistory)))
        let updItem = item("Check for Updates…", #selector(checkForUpdates))
        updateMenuItem = updItem
        menu.addItem(updItem)
        menu.addItem(item("Open at Login", #selector(toggleLogin(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Activity Monitor…", #selector(openActivityMonitor)))
        menu.addItem(NSMenuItem(title: "Quit NanoStats", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshChecks(menu)
    }

    func refreshChecks(_ menu: NSMenu) {
        let known = ["1.1.1.1", "8.8.8.8", "google.com", "gateway"]
        let curveActive = fanCtrl.isCurveActive
        if thermal.fans.isEmpty {
            fanModeMenuItem?.title = "No Fans Detected"
        } else if curveActive {
            let rpm = thermal.maxFanRPM ?? 0
            let sn = (fanCtrl.activeCurve?.sensor ?? "cpu").uppercased()
            fanModeMenuItem?.title = "Mode: Curve \(sn) (\(rpm) RPM)"
        } else if thermal.isManualFanMode {
            let rpm = thermal.maxFanRPM ?? 0
            fanModeMenuItem?.title = "Mode: Manual (\(rpm) RPM)"
        } else {
            let rpm = thermal.maxFanRPM ?? 0
            fanModeMenuItem?.title = "Mode: Auto (\(rpm) RPM)"
        }
        for item in menu.items {
            if let sub = item.submenu { refreshChecks(sub) }
            switch item.action {
            case #selector(pickHost(_:))?: item.state = (item.representedObject as? String) == settings.host ? .on : .off
            case #selector(customHost)?:
                let k = known.contains(settings.host)
                item.state = k ? .off : .on
                item.title = k ? "Custom…" : "Custom: \(settings.host)…"
            case #selector(pickInterval(_:))?: item.state = (item.representedObject as? Double) == settings.interval ? .on : .off
            case #selector(pickSysInterval(_:))?: item.state = (item.representedObject as? Double) == settings.sysInterval ? .on : .off
            case #selector(pickBars(_:))?: item.state = (item.representedObject as? Int) == settings.barCount ? .on : .off
            case #selector(pickNetUnit(_:))?: item.state = (item.representedObject as? String) == settings.netUnit.rawValue ? .on : .off
            case #selector(pickSpacing(_:))?: item.state = (item.representedObject as? Int) == settings.menuSpacing ? .on : .off
            case #selector(pickSlots(_:))?: item.state = (item.representedObject as? Int) == settings.detailSlots ? .on : .off
            case #selector(fanPresetAuto)?:
                item.isEnabled = !thermal.fans.isEmpty
                item.state = (!thermal.fans.isEmpty && !curveActive && !thermal.isManualFanMode) ? .on : .off
            case #selector(fanPresetCurve(_:))?:
                item.isEnabled = !thermal.fans.isEmpty
                if let tag = item.representedObject as? String, curveActive, let cur = fanCtrl.activeCurve {
                    let target: FanCurveConfig
                    switch tag {
                    case "quiet":  target = .quiet
                    case "cool":   target = .cool
                    case "gaming": target = .gaming
                    default:       target = .balanced
                    }
                    item.state = (cur.sensor == target.sensor && cur.startTemp == target.startTemp && cur.maxTemp == target.maxTemp && cur.silentBelowStart == target.silentBelowStart) ? .on : .off
                } else {
                    item.state = .off
                }
            case #selector(fanPresetFraction(_:))?:
                item.isEnabled = !thermal.fans.isEmpty
            case #selector(toggleSetting(_:))?:
                if let key = item.representedObject as? String { item.state = settings.bool(key) ? .on : .off }
            case #selector(toggleLogin(_:))?: item.state = LoginItem.isEnabled ? .on : .off
            default: break
            }
        }
    }

    // MARK: Actions

    @objc func openDashboardFromMenu() {
        openPopover(tab: nil)
    }

    @objc func openFanTab() {
        openPopover(tab: 3)
    }

    private func openPopover(tab: Int?) {
        guard let btn = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popoverOpen = true
        diskMon.resetDelta()
        sampleSystem(forceDetailed: true)
        if let tab = tab { dashboard.selectTab(tab) }
        pushDashboardUpdate(scrollToTop: true)
        dashboard.popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
        refreshExtras(forceBluetooth: true)
    }

    @objc func fanPresetAuto() {
        applyFanAuto()
    }

    @objc func fanPresetCurve(_ s: NSMenuItem) {
        guard let tag = s.representedObject as? String else { return }
        let preset: FanCurveConfig
        switch tag {
        case "quiet":  preset = .quiet
        case "cool":   preset = .cool
        case "gaming": preset = .gaming
        default:       preset = .balanced
        }
        dashboard.applyFanCurvePreset(preset)
        applyFanCurve(preset)
    }

    @objc func fanPresetFraction(_ s: NSMenuItem) {
        guard let frac = s.representedObject as? Double else { return }
        if thermal.fans.isEmpty { thermal = thermalMon.sample(detailed: true) }
        guard !thermal.fans.isEmpty else { return }
        let targets = thermal.fans.map { fan -> (index: Int, rpm: Int) in
            let mn = max(800, fan.minRpm > 0 ? fan.minRpm : 1200)
            let mx = max(mn + 500, fan.maxRpm > 0 ? fan.maxRpm : 6500)
            let raw = Double(mn) + Double(mx - mn) * frac
            let snapped = min(mx, max(mn, Int((raw / 50.0).rounded() * 50.0)))
            return (fan.index, snapped)
        }
        applyFanManual(targets)
    }

    private func applyFanCurve(_ cfg: FanCurveConfig) {
        settings.fanCurveSensor = cfg.sensor
        settings.fanCurveStartTemp = cfg.startTemp
        settings.fanCurveMaxTemp = cfg.maxTemp
        settings.fanCurveMinRpm = cfg.minRpm
        settings.fanCurveMaxRpm = cfg.maxRpm
        settings.fanCurveSilentBelow = cfg.silentBelowStart

        let liveUpdate = fanCtrl.isDaemonAlive()
        if !liveUpdate {
            dashboard.setFanStatus("Authenticating & starting Temp Curve daemon…", isError: false, busy: true)
        }
        fanCtrl.applyCurve(cfg) { [weak self] res in
            guard let self = self else { return }
            switch res {
            case .success:
                let note = "\(cfg.sensor.uppercased()) \(Int(cfg.startTemp))–\(Int(cfg.maxTemp))°C"
                self.dashboard.setFanStatus("Temp Curve active (\(note)).", isError: false, busy: false)
            case .failure(let err):
                self.dashboard.setFanStatus(err.localizedDescription, isError: true, busy: false)
            }
            self.sampleSystem(forceDetailed: true)
        }
    }

    private func applyFanAuto() {
        let liveUpdate = fanCtrl.isDaemonAlive()
        if !liveUpdate {
            dashboard.setFanStatus("Starting Fan Helper & restoring Auto mode…", isError: false, busy: true)
        }
        fanCtrl.setAuto { [weak self] res in
            guard let self = self else { return }
            switch res {
            case .success:
                self.dashboard.setFanStatus("Auto (System) mode restored.", isError: false, busy: false)
            case .failure(let err):
                self.dashboard.setFanStatus(err.localizedDescription, isError: true, busy: false)
            }
            self.sampleSystem(forceDetailed: true)
        }
    }

    private func applyFanManual(_ targets: [(index: Int, rpm: Int)]) {
        let desc = targets.map { "F\($0.index + 1)=\($0.rpm)" }.joined(separator: " ")
        if !fanCtrl.isDaemonAlive() {
            dashboard.setFanStatus("Starting Fan Helper & setting \(desc) RPM…", isError: false, busy: true)
        }
        fanCtrl.setManual(targets: targets) { [weak self] res in
            guard let self = self else { return }
            switch res {
            case .success:
                self.dashboard.setFanStatus("Manual fan speed active (\(desc) RPM).", isError: false, busy: false)
            case .failure(let err):
                self.dashboard.setFanStatus(err.localizedDescription, isError: true, busy: false)
            }
            self.sampleSystem(forceDetailed: true)
        }
    }

    @objc func openCustomize() {
        if customizeWC == nil {
            customizeWC = CustomizeWindowController(
                settings: settings,
                onCheckUpdates: { [weak self] in self?.updater.checkForUpdates(interactive: true) }
            ) { [weak self] restartTimers, hostChanged in
                guard let self = self else { return }
                if hostChanged {
                    self.gatewayCache = nil
                    self.pingMon.invalidateCache()
                    self.samples.removeAll()
                    self.doPing()
                }
                if restartTimers { self.startTimers() }
                self.renderNow()
            }
            customizeWC?.setUpdateState(updater.state)
        }
        customizeWC?.show()
    }

    @objc func checkForUpdates() {
        updater.checkForUpdates(interactive: true)
    }

    @objc func toggleSetting(_ s: NSMenuItem) {
        guard let key = s.representedObject as? String else { return }
        settings.toggle(key)
        customizeWC?.refresh()
        renderNow()
    }

    @objc func pickHost(_ s: NSMenuItem) {
        guard let h = s.representedObject as? String else { return }
        settings.host = h; gatewayCache = nil; pingMon.invalidateCache(); samples.removeAll()
        customizeWC?.refresh(); doPing(); renderNow()
    }

    @objc func customHost() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Custom Ping Target"
        alert.informativeText = "Enter a hostname or IP address (e.g. a game server)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = settings.host == "gateway" ? "" : settings.host
        alert.accessoryView = field
        alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let h = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard PingMonitor.isValidHost(h) else {
            let e = NSAlert(); e.messageText = "Invalid host"; e.informativeText = h; e.runModal(); return
        }
        settings.host = h; pingMon.invalidateCache(); samples.removeAll(); customizeWC?.refresh(); doPing(); renderNow()
    }

    @objc func pickInterval(_ s: NSMenuItem) {
        guard let v = s.representedObject as? Double else { return }
        settings.interval = v; customizeWC?.refresh(); startTimers()
    }

    @objc func pickSysInterval(_ s: NSMenuItem) {
        guard let v = s.representedObject as? Double else { return }
        settings.sysInterval = v; customizeWC?.refresh(); startTimers()
    }

    @objc func pickBars(_ s: NSMenuItem) {
        guard let v = s.representedObject as? Int else { return }
        settings.barCount = v; customizeWC?.refresh(); renderNow()
    }

    @objc func pickNetUnit(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let u = NetworkUnit(rawValue: raw) else { return }
        settings.netUnit = u; customizeWC?.refresh(); renderNow()
    }

    @objc func pickSpacing(_ s: NSMenuItem) {
        guard let v = s.representedObject as? Int else { return }
        settings.menuSpacing = v; customizeWC?.refresh(); renderNow()
    }

    @objc func pickSlots(_ s: NSMenuItem) {
        guard let v = s.representedObject as? Int else { return }
        settings.detailSlots = v; customizeWC?.refresh(); renderNow()
    }

    @objc func applyPreset(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let preset = Settings.Preset(rawValue: raw) else { return }
        settings.apply(preset)
        if preset == .reset { startTimers() }
        customizeWC?.refresh()
        renderNow()
    }

    @objc func clearHistory() {
        samples.removeAll()
        cpuHist.removeAll(); pCoreHist.removeAll(); eCoreHist.removeAll()
        gpuHist.removeAll()
        powerUseHist.removeAll(); powerInHist.removeAll()
        cpuTempHist.removeAll(); gpuTempHist.removeAll()
        ramHist.removeAll(); netHist.removeAll()
        diskReadHist.removeAll(); diskWriteHist.removeAll()
        renderNow()
    }

    @objc func toggleLogin(_ s: NSMenuItem) { LoginItem.set(!LoginItem.isEnabled) }

    @objc func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Launch at login (SMAppService native Login Item with LaunchAgent fallback)

enum LoginItem {
    static let label = "com.local.nanostats"
    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled || FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func set(_ on: Bool) {
        if on {
            do {
                try SMAppService.mainApp.register()
                try? FileManager.default.removeItem(atPath: plistURL.path)
            } catch {
                let plist: [String: Any] = [
                    "Label": label,
                    "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
                    "RunAtLoad": true,
                ]
                try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                    try? data.write(to: plistURL)
                }
            }
        } else {
            try? SMAppService.mainApp.unregister()
            try? FileManager.default.removeItem(atPath: plistURL.path)
        }
    }
}

// MARK: - Entry

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
app.run()
