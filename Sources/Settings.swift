import Cocoa

// MARK: - Settings

final class Settings {
    private let d = UserDefaults.standard

    static let defaults: [String: Any] = [
        // Ping
        "host": "1.1.1.1",
        "interval": 1.0,
        "pingBars": 8,
        "menuPingGraph": true,
        "showPingText": true,
        "detailPing": true,
        "detailPingGraph": true,
        "detailPingStats": true,

        // CPU
        "menuCPUGraph": true,
        "menuCPUPercent": true,
        "menuCPUPE": false,
        "detailCPU": true,
        "detailCPUGraph": true,
        "detailCPUPEGraph": true,
        "detailCPUInfo": true,

        // GPU
        "menuGPUGraph": true,
        "menuGPUPercent": true,
        "menuGPUMem": false,
        "menuGPUBadge": false,
        "detailGPU": true,
        "detailGPUGraph": true,
        "detailGPURenderTiler": true,
        "detailGPUMem": true,
        "detailGPUApp": true,

        // Power
        "menuPowerGraph": false,
        "menuPowerUse": true,
        "menuPowerIn": true,
        "menuPowerBatteryPct": false,
        "detailPower": true,
        "detailPowerGraph": true,
        "detailPowerInGraph": true,
        "detailPowerDetails": true,

        // Temp & Fan
        "menuTempGraph": false,
        "menuTempCPU": true,
        "menuTempGPU": false,
        "menuFanRPM": true,
        "menuFanHideZero": false,
        "detailThermal": true,
        "detailThermalGraph": true,
        "detailThermalDetails": true,
        "detailFans": true,
        "fanCurveSensor": "cpu",
        "fanCurveStartTemp": 55.0,
        "fanCurveMaxTemp": 85.0,
        "fanCurveMinRpm": 0,
        "fanCurveMaxRpm": 0,
        "fanCurveSilentBelow": true,

        // RAM
        "menuRAMGraph": false,
        "menuRAMPercent": true,
        "menuRAMGB": false,
        "menuRAMLabel": true,
        "detailRAM": true,
        "detailRAMPercent": true,

        // Network
        "menuNetGraph": false,
        "menuNetDown": false,
        "menuNetUp": false,
        "detailNet": true,
        "netUnit": NetworkUnit.autoBytes.rawValue,

        // Disk
        "menuDiskGraph": false,
        "menuDiskRead": false,
        "menuDiskWrite": false,

        // Display & General
        "showSparkLabels": true,
        "showSparkValues": true,
        "showMenuDividers": true,
        "useColors": true,
        "menuSpacing": 3,
        "detailSlots": 60,
        "sysInterval": 1.0,

        // Updates
        "autoCheckUpdates": true,
        "lastUpdateCheck": 0.0,
    ]

    init() {
        d.register(defaults: Self.defaults)
        migrateLegacyKeysIfNeeded()
    }

    /// One-time migration from v1.0 single-toggle keys to granular keys.
    private func migrateLegacyKeysIfNeeded() {
        guard !d.bool(forKey: "_migratedV2") else { return }
        d.set(true, forKey: "_migratedV2")
        if d.object(forKey: "showCPU") != nil {
            let v = d.bool(forKey: "showCPU")
            d.set(v, forKey: "menuCPUGraph"); d.set(v, forKey: "menuCPUPercent")
        }
        if d.object(forKey: "showGPU") != nil {
            let v = d.bool(forKey: "showGPU")
            d.set(v, forKey: "menuGPUGraph"); d.set(v, forKey: "menuGPUPercent")
        }
        if d.object(forKey: "showPower") != nil {
            let v = d.bool(forKey: "showPower")
            d.set(v, forKey: "menuPowerUse"); d.set(v, forKey: "menuPowerIn")
        }
        if d.object(forKey: "showRAM") != nil {
            d.set(d.bool(forKey: "showRAM"), forKey: "menuRAMPercent")
        }
        if d.object(forKey: "showNet") != nil {
            let v = d.bool(forKey: "showNet")
            d.set(v, forKey: "menuNetDown"); d.set(v, forKey: "menuNetUp")
        }
    }

    func bool(_ key: String) -> Bool { d.bool(forKey: key) }
    func setBool(_ key: String, _ value: Bool) { d.set(value, forKey: key) }
    func toggle(_ key: String) { d.set(!d.bool(forKey: key), forKey: key) }

    // Ping
    var host: String { get { d.string(forKey: "host") ?? "1.1.1.1" } set { d.set(newValue, forKey: "host") } }
    var interval: Double { get { max(0.25, d.double(forKey: "interval")) } set { d.set(newValue, forKey: "interval") } }
    var barCount: Int { get { max(1, d.integer(forKey: "pingBars")) } set { d.set(newValue, forKey: "pingBars") } }
    var menuPingGraph: Bool { get { d.bool(forKey: "menuPingGraph") } set { d.set(newValue, forKey: "menuPingGraph") } }
    var menuPingText: Bool { get { d.bool(forKey: "showPingText") } set { d.set(newValue, forKey: "showPingText") } }
    var detailPing: Bool { get { d.bool(forKey: "detailPing") } set { d.set(newValue, forKey: "detailPing") } }
    var detailPingGraph: Bool { get { d.bool(forKey: "detailPingGraph") } set { d.set(newValue, forKey: "detailPingGraph") } }
    var detailPingStats: Bool { get { d.bool(forKey: "detailPingStats") } set { d.set(newValue, forKey: "detailPingStats") } }

    // CPU
    var menuCPUGraph: Bool { get { d.bool(forKey: "menuCPUGraph") } set { d.set(newValue, forKey: "menuCPUGraph") } }
    var menuCPUPercent: Bool { get { d.bool(forKey: "menuCPUPercent") } set { d.set(newValue, forKey: "menuCPUPercent") } }
    var menuCPUPE: Bool { get { d.bool(forKey: "menuCPUPE") } set { d.set(newValue, forKey: "menuCPUPE") } }
    var detailCPU: Bool { get { d.bool(forKey: "detailCPU") } set { d.set(newValue, forKey: "detailCPU") } }
    var detailCPUGraph: Bool { get { d.bool(forKey: "detailCPUGraph") } set { d.set(newValue, forKey: "detailCPUGraph") } }
    var detailCPUPEGraph: Bool { get { d.bool(forKey: "detailCPUPEGraph") } set { d.set(newValue, forKey: "detailCPUPEGraph") } }
    var detailCPUInfo: Bool { get { d.bool(forKey: "detailCPUInfo") } set { d.set(newValue, forKey: "detailCPUInfo") } }

    // GPU
    var menuGPUGraph: Bool { get { d.bool(forKey: "menuGPUGraph") } set { d.set(newValue, forKey: "menuGPUGraph") } }
    var menuGPUPercent: Bool { get { d.bool(forKey: "menuGPUPercent") } set { d.set(newValue, forKey: "menuGPUPercent") } }
    var menuGPUMem: Bool { get { d.bool(forKey: "menuGPUMem") } set { d.set(newValue, forKey: "menuGPUMem") } }
    var menuGPUBadge: Bool { get { d.bool(forKey: "menuGPUBadge") } set { d.set(newValue, forKey: "menuGPUBadge") } }
    var detailGPU: Bool { get { d.bool(forKey: "detailGPU") } set { d.set(newValue, forKey: "detailGPU") } }
    var detailGPUGraph: Bool { get { d.bool(forKey: "detailGPUGraph") } set { d.set(newValue, forKey: "detailGPUGraph") } }
    var detailGPURenderTiler: Bool { get { d.bool(forKey: "detailGPURenderTiler") } set { d.set(newValue, forKey: "detailGPURenderTiler") } }
    var detailGPUMem: Bool { get { d.bool(forKey: "detailGPUMem") } set { d.set(newValue, forKey: "detailGPUMem") } }
    var detailGPUApp: Bool { get { d.bool(forKey: "detailGPUApp") } set { d.set(newValue, forKey: "detailGPUApp") } }

    // Power
    var menuPowerGraph: Bool { get { d.bool(forKey: "menuPowerGraph") } set { d.set(newValue, forKey: "menuPowerGraph") } }
    var menuPowerUse: Bool { get { d.bool(forKey: "menuPowerUse") } set { d.set(newValue, forKey: "menuPowerUse") } }
    var menuPowerIn: Bool { get { d.bool(forKey: "menuPowerIn") } set { d.set(newValue, forKey: "menuPowerIn") } }
    var menuPowerBatteryPct: Bool { get { d.bool(forKey: "menuPowerBatteryPct") } set { d.set(newValue, forKey: "menuPowerBatteryPct") } }
    var detailPower: Bool { get { d.bool(forKey: "detailPower") } set { d.set(newValue, forKey: "detailPower") } }
    var detailPowerGraph: Bool { get { d.bool(forKey: "detailPowerGraph") } set { d.set(newValue, forKey: "detailPowerGraph") } }
    var detailPowerInGraph: Bool { get { d.bool(forKey: "detailPowerInGraph") } set { d.set(newValue, forKey: "detailPowerInGraph") } }
    var detailPowerDetails: Bool { get { d.bool(forKey: "detailPowerDetails") } set { d.set(newValue, forKey: "detailPowerDetails") } }

    // Temp & Fan
    var menuTempGraph: Bool { get { d.bool(forKey: "menuTempGraph") } set { d.set(newValue, forKey: "menuTempGraph") } }
    var menuTempCPU: Bool { get { d.bool(forKey: "menuTempCPU") } set { d.set(newValue, forKey: "menuTempCPU") } }
    var menuTempGPU: Bool { get { d.bool(forKey: "menuTempGPU") } set { d.set(newValue, forKey: "menuTempGPU") } }
    var menuFanRPM: Bool { get { d.bool(forKey: "menuFanRPM") } set { d.set(newValue, forKey: "menuFanRPM") } }
    var menuFanHideZero: Bool { get { d.bool(forKey: "menuFanHideZero") } set { d.set(newValue, forKey: "menuFanHideZero") } }
    var detailThermal: Bool { get { d.bool(forKey: "detailThermal") } set { d.set(newValue, forKey: "detailThermal") } }
    var detailThermalGraph: Bool { get { d.bool(forKey: "detailThermalGraph") } set { d.set(newValue, forKey: "detailThermalGraph") } }
    var detailThermalDetails: Bool { get { d.bool(forKey: "detailThermalDetails") } set { d.set(newValue, forKey: "detailThermalDetails") } }
    var detailFans: Bool { get { d.bool(forKey: "detailFans") } set { d.set(newValue, forKey: "detailFans") } }
    var fanCurveSensor: String { get { d.string(forKey: "fanCurveSensor") ?? "cpu" } set { d.set(newValue, forKey: "fanCurveSensor") } }
    var fanCurveStartTemp: Double { get { max(35, min(85, d.double(forKey: "fanCurveStartTemp"))) } set { d.set(newValue, forKey: "fanCurveStartTemp") } }
    var fanCurveMaxTemp: Double { get { max(45, min(95, d.double(forKey: "fanCurveMaxTemp"))) } set { d.set(newValue, forKey: "fanCurveMaxTemp") } }
    var fanCurveMinRpm: Int { get { max(0, d.integer(forKey: "fanCurveMinRpm")) } set { d.set(newValue, forKey: "fanCurveMinRpm") } }
    var fanCurveMaxRpm: Int { get { max(0, d.integer(forKey: "fanCurveMaxRpm")) } set { d.set(newValue, forKey: "fanCurveMaxRpm") } }
    var fanCurveSilentBelow: Bool { get { d.bool(forKey: "fanCurveSilentBelow") } set { d.set(newValue, forKey: "fanCurveSilentBelow") } }

    // RAM
    var menuRAMGraph: Bool { get { d.bool(forKey: "menuRAMGraph") } set { d.set(newValue, forKey: "menuRAMGraph") } }
    var menuRAMPercent: Bool { get { d.bool(forKey: "menuRAMPercent") } set { d.set(newValue, forKey: "menuRAMPercent") } }
    var menuRAMGB: Bool { get { d.bool(forKey: "menuRAMGB") } set { d.set(newValue, forKey: "menuRAMGB") } }
    var menuRAMLabel: Bool { get { d.bool(forKey: "menuRAMLabel") } set { d.set(newValue, forKey: "menuRAMLabel") } }
    var detailRAM: Bool { get { d.bool(forKey: "detailRAM") } set { d.set(newValue, forKey: "detailRAM") } }
    var detailRAMPercent: Bool { get { d.bool(forKey: "detailRAMPercent") } set { d.set(newValue, forKey: "detailRAMPercent") } }

    // Network
    var menuNetGraph: Bool { get { d.bool(forKey: "menuNetGraph") } set { d.set(newValue, forKey: "menuNetGraph") } }
    var menuNetDown: Bool { get { d.bool(forKey: "menuNetDown") } set { d.set(newValue, forKey: "menuNetDown") } }
    var menuNetUp: Bool { get { d.bool(forKey: "menuNetUp") } set { d.set(newValue, forKey: "menuNetUp") } }
    var detailNet: Bool { get { d.bool(forKey: "detailNet") } set { d.set(newValue, forKey: "detailNet") } }
    var netUnit: NetworkUnit {
        get { NetworkUnit(rawValue: d.string(forKey: "netUnit") ?? "") ?? .autoBytes }
        set { d.set(newValue.rawValue, forKey: "netUnit") }
    }

    // Disk
    var menuDiskGraph: Bool { get { d.bool(forKey: "menuDiskGraph") } set { d.set(newValue, forKey: "menuDiskGraph") } }
    var menuDiskRead: Bool { get { d.bool(forKey: "menuDiskRead") } set { d.set(newValue, forKey: "menuDiskRead") } }
    var menuDiskWrite: Bool { get { d.bool(forKey: "menuDiskWrite") } set { d.set(newValue, forKey: "menuDiskWrite") } }

    // Display & General
    var showSparkLabels: Bool { get { d.bool(forKey: "showSparkLabels") } set { d.set(newValue, forKey: "showSparkLabels") } }
    var showSparkValues: Bool { get { d.bool(forKey: "showSparkValues") } set { d.set(newValue, forKey: "showSparkValues") } }
    var showMenuDividers: Bool { get { d.bool(forKey: "showMenuDividers") } set { d.set(newValue, forKey: "showMenuDividers") } }
    var useColors: Bool { get { d.bool(forKey: "useColors") } set { d.set(newValue, forKey: "useColors") } }
    var menuSpacing: Int { get { max(2, d.integer(forKey: "menuSpacing")) } set { d.set(newValue, forKey: "menuSpacing") } }
    var detailSlots: Int { get { max(10, d.integer(forKey: "detailSlots")) } set { d.set(newValue, forKey: "detailSlots") } }
    var sysInterval: Double { get { max(0.5, d.double(forKey: "sysInterval")) } set { d.set(newValue, forKey: "sysInterval") } }

    // Updates
    var autoCheckUpdates: Bool { get { d.bool(forKey: "autoCheckUpdates") } set { d.set(newValue, forKey: "autoCheckUpdates") } }
    var lastUpdateCheck: Double { get { d.double(forKey: "lastUpdateCheck") } set { d.set(newValue, forKey: "lastUpdateCheck") } }

    // MARK: Presets

    enum Preset: String {
        case balanced, minimal, graphsOnly, full, reset
    }

    func apply(_ preset: Preset) {
        switch preset {
        case .reset:
            for (k, v) in Self.defaults { d.set(v, forKey: k) }

        case .balanced:
            menuPingGraph = true; menuPingText = true
            menuCPUGraph = true; menuCPUPercent = true; menuCPUPE = false
            menuGPUGraph = true; menuGPUPercent = true; menuGPUMem = false; menuGPUBadge = false
            menuPowerGraph = false; menuPowerUse = true; menuPowerIn = true; menuPowerBatteryPct = false
            menuTempGraph = false; menuTempCPU = true; menuTempGPU = false; menuFanRPM = true; menuFanHideZero = false
            menuRAMGraph = false; menuRAMPercent = true; menuRAMGB = false; menuRAMLabel = true
            menuNetGraph = false; menuNetDown = false; menuNetUp = false
            menuDiskGraph = false; menuDiskRead = false; menuDiskWrite = false

        case .minimal:
            menuPingGraph = false; menuPingText = true
            menuCPUGraph = false; menuCPUPercent = true; menuCPUPE = false
            menuGPUGraph = false; menuGPUPercent = true; menuGPUMem = false; menuGPUBadge = false
            menuPowerGraph = false; menuPowerUse = true; menuPowerIn = false; menuPowerBatteryPct = false
            menuTempGraph = false; menuTempCPU = true; menuTempGPU = false; menuFanRPM = false; menuFanHideZero = false
            menuRAMGraph = false; menuRAMPercent = true; menuRAMGB = false; menuRAMLabel = false
            menuNetGraph = false; menuNetDown = false; menuNetUp = false
            menuDiskGraph = false; menuDiskRead = false; menuDiskWrite = false

        case .graphsOnly:
            menuPingGraph = true; menuPingText = false
            menuCPUGraph = true; menuCPUPercent = false; menuCPUPE = false
            menuGPUGraph = true; menuGPUPercent = false; menuGPUMem = false; menuGPUBadge = false
            menuPowerGraph = true; menuPowerUse = false; menuPowerIn = false; menuPowerBatteryPct = false
            menuTempGraph = true; menuTempCPU = false; menuTempGPU = false; menuFanRPM = false; menuFanHideZero = false
            menuRAMGraph = true; menuRAMPercent = false; menuRAMGB = false; menuRAMLabel = false
            menuNetGraph = true; menuNetDown = false; menuNetUp = false
            menuDiskGraph = true; menuDiskRead = false; menuDiskWrite = false

        case .full:
            menuPingGraph = true; menuPingText = true
            menuCPUGraph = true; menuCPUPercent = true; menuCPUPE = true
            menuGPUGraph = true; menuGPUPercent = true; menuGPUMem = true; menuGPUBadge = false
            menuPowerGraph = true; menuPowerUse = true; menuPowerIn = true; menuPowerBatteryPct = true
            menuTempGraph = true; menuTempCPU = true; menuTempGPU = true; menuFanRPM = true; menuFanHideZero = false
            menuRAMGraph = true; menuRAMPercent = true; menuRAMGB = true; menuRAMLabel = true
            menuNetGraph = true; menuNetDown = true; menuNetUp = true
            menuDiskGraph = true; menuDiskRead = true; menuDiskWrite = true
            detailPing = true; detailPingGraph = true; detailPingStats = true
            detailCPU = true; detailCPUGraph = true; detailCPUPEGraph = true; detailCPUInfo = true
            detailGPU = true; detailGPUGraph = true; detailGPURenderTiler = true; detailGPUMem = true; detailGPUApp = true
            detailPower = true; detailPowerGraph = true; detailPowerInGraph = true; detailPowerDetails = true
            detailThermal = true; detailThermalGraph = true; detailThermalDetails = true; detailFans = true
            detailRAM = true; detailRAMPercent = true; detailNet = true
        }
    }
}

// MARK: - Settings UI Helpers

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class HairlineView: NSView {
    override var wantsUpdateLayer: Bool { true }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.65).cgColor
    }
}

private final class SettingsCard: NSView {
    override var wantsUpdateLayer: Bool { true }

    init(rows: [NSView]) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (i, row) in rows.enumerated() {
            if i > 0 {
                let div = HairlineView()
                div.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                let wrap = NSView()
                wrap.translatesAutoresizingMaskIntoConstraints = false
                wrap.addSubview(div)
                NSLayoutConstraint.activate([
                    div.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 12),
                    div.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -12),
                    div.topAnchor.constraint(equalTo: wrap.topAnchor),
                    div.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                ])
                stack.addArrangedSubview(wrap)
            }
            stack.addArrangedSubview(row)
        }

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65).cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 0.5
        layer?.cornerRadius = 10
    }
}

private final class SidebarRowButton: NSButton {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")

    var isSelectedRow: Bool = false {
        didSet { needsLayout = true; updateStyle() }
    }

    override var wantsUpdateLayer: Bool { true }

    init(title: String, symbol: String, tag: Int, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.tag = tag
        self.target = target
        self.action = action
        self.title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        if let base = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            iconView.image = base.withSymbolConfiguration(cfg)
        }
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = title
        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        updateStyle()
    }

    private func updateStyle() {
        layer?.cornerRadius = 6
        if isSelectedRow {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
            iconView.contentTintColor = .controlAccentColor
            nameLabel.textColor = .labelColor
            nameLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            iconView.contentTintColor = .secondaryLabelColor
            nameLabel.textColor = .labelColor.withAlphaComponent(0.85)
            nameLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        }
    }
}

// MARK: - Live Customize Window

final class CustomizeWindowController: NSWindowController {
    private struct PageMeta {
        let title: String
        let subtitle: String
        let symbol: String
    }

    private let settings: Settings
    private let onChange: (_ restartTimers: Bool, _ hostChanged: Bool) -> Void
    private let onCheckUpdates: (() -> Void)?

    private var switches: [(key: String, toggle: NSSwitch)] = []
    private var sidebarButtons: [SidebarRowButton] = []
    private var pages: [NSView] = []
    private var pageMetas: [PageMeta] = []
    private var activePageBottomConstraint: NSLayoutConstraint?
    private var selectedIndex = 0

    private let scrollView = NSScrollView()
    private let docView = FlippedView()
    private let pageTitleLabel = NSTextField(labelWithString: "")
    private let pageSubtitleLabel = NSTextField(labelWithString: "")

    private var hostField: NSTextField?
    private var pingIntervalPopup: NSPopUpButton?
    private var pingBarsPopup: NSPopUpButton?
    private var netUnitPopup: NSPopUpButton?
    private var sysIntervalPopup: NSPopUpButton?
    private var detailSlotsPopup: NSPopUpButton?
    private var spacingPopup: NSPopUpButton?
    private var updateStatusLabel: NSTextField?
    private var updateCheckBtn: NSButton?
    private var lastUpdateCheckLabel: NSTextField?

    init(settings: Settings, onCheckUpdates: (() -> Void)? = nil, onChange: @escaping (_ restartTimers: Bool, _ hostChanged: Bool) -> Void) {
        self.settings = settings
        self.onCheckUpdates = onCheckUpdates
        self.onChange = onChange

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 610, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "NanoStats Settings"
        win.titlebarAppearsTransparent = false
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        buildUI()
        selectPage(0)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        refresh()
        if let win = window {
            if !win.isVisible { win.center() }
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            win.orderFrontRegardless()
        }
    }

    func refresh() {
        for (key, toggle) in switches {
            toggle.state = settings.bool(key) ? .on : .off
        }
        hostField?.stringValue = settings.host
        selectPopup(pingIntervalPopup, doubleValue: settings.interval)
        selectPopup(pingBarsPopup, intValue: settings.barCount)
        selectPopup(netUnitPopup, stringValue: settings.netUnit.rawValue)
        selectPopup(sysIntervalPopup, doubleValue: settings.sysInterval)
        selectPopup(detailSlotsPopup, intValue: settings.detailSlots)
        selectPopup(spacingPopup, intValue: settings.menuSpacing)
        refreshLastCheckedLabel()
    }

    func setUpdateState(_ state: Updater.State) {
        updateStatusLabel?.stringValue = state.statusText
        if case .checking = state {
            updateCheckBtn?.isEnabled = false
            updateCheckBtn?.title = "Checking…"
        } else if case .downloading = state {
            updateCheckBtn?.isEnabled = false
            updateCheckBtn?.title = "Downloading…"
        } else {
            updateCheckBtn?.isEnabled = true
            updateCheckBtn?.title = "Check Now"
        }
        refreshLastCheckedLabel()
    }

    private func refreshLastCheckedLabel() {
        let ts = settings.lastUpdateCheck
        if ts <= 0 {
            lastUpdateCheckLabel?.stringValue = "Never"
        } else {
            let fmt = RelativeDateTimeFormatter()
            fmt.unitsStyle = .full
            lastUpdateCheckLabel?.stringValue = fmt.localizedString(for: Date(timeIntervalSince1970: ts), relativeTo: Date())
        }
    }

    func selectPage(_ index: Int) {
        guard index >= 0, index < pages.count else { return }
        selectedIndex = index

        for (i, btn) in sidebarButtons.enumerated() {
            btn.isSelectedRow = (i == index)
        }
        for (i, page) in pages.enumerated() {
            page.isHidden = (i != index)
        }

        activePageBottomConstraint?.isActive = false
        let c = docView.bottomAnchor.constraint(equalTo: pages[index].bottomAnchor, constant: 16)
        c.isActive = true
        activePageBottomConstraint = c

        pageTitleLabel.stringValue = pageMetas[index].title
        pageSubtitleLabel.stringValue = pageMetas[index].subtitle

        docView.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func selectPopup(_ popup: NSPopUpButton?, stringValue: String) {
        guard let popup = popup else { return }
        for item in popup.itemArray {
            if let v = item.representedObject as? String, v == stringValue {
                popup.select(item); return
            }
        }
    }

    private func selectPopup(_ popup: NSPopUpButton?, doubleValue: Double) {
        guard let popup = popup else { return }
        for item in popup.itemArray {
            if let v = item.representedObject as? Double, abs(v - doubleValue) < 0.01 {
                popup.select(item); return
            }
        }
    }

    private func selectPopup(_ popup: NSPopUpButton?, intValue: Int) {
        guard let popup = popup else { return }
        for item in popup.itemArray {
            if let v = item.representedObject as? Int, v == intValue {
                popup.select(item); return
            }
        }
    }

    // MARK: UI Construction

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // Left Sidebar
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        sidebar.state = .active
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        let sidebarStack = NSStackView()
        sidebarStack.orientation = .vertical
        sidebarStack.alignment = .width
        sidebarStack.spacing = 3
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(sidebarStack)

        NSLayoutConstraint.activate([
            sidebar.widthAnchor.constraint(equalToConstant: 150),
            sidebarStack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 12),
            sidebarStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 8),
            sidebarStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -8),
        ])

        let vertDiv = HairlineView()
        vertDiv.widthAnchor.constraint(equalToConstant: 0.5).isActive = true

        // Right Pane
        let rightPane = NSView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false

        pageTitleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        pageTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        pageSubtitleLabel.font = .systemFont(ofSize: 11.5)
        pageSubtitleLabel.textColor = .secondaryLabelColor
        pageSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let headerDiv = HairlineView()
        headerDiv.heightAnchor.constraint(equalToConstant: 0.5).isActive = true

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        docView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = docView

        let footerDiv = HairlineView()
        footerDiv.heightAnchor.constraint(equalToConstant: 0.5).isActive = true

        let presetLabel = NSTextField(labelWithString: "Preset:")
        presetLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        presetLabel.textColor = .secondaryLabelColor
        let presetBar = NSStackView(views: [
            presetLabel,
            presetBtn("Balanced", .balanced),
            presetBtn("Minimal", .minimal),
            presetBtn("Graphs", .graphsOnly),
            presetBtn("Full", .full),
            NSView(),
            presetBtn("Reset", .reset),
        ])
        presetBar.orientation = .horizontal
        presetBar.spacing = 5
        presetBar.translatesAutoresizingMaskIntoConstraints = false

        rightPane.addSubview(pageTitleLabel)
        rightPane.addSubview(pageSubtitleLabel)
        rightPane.addSubview(headerDiv)
        rightPane.addSubview(scrollView)
        rightPane.addSubview(footerDiv)
        rightPane.addSubview(presetBar)

        content.addSubview(sidebar)
        content.addSubview(vertDiv)
        content.addSubview(rightPane)

        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            vertDiv.topAnchor.constraint(equalTo: content.topAnchor),
            vertDiv.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            vertDiv.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            rightPane.topAnchor.constraint(equalTo: content.topAnchor),
            rightPane.leadingAnchor.constraint(equalTo: vertDiv.trailingAnchor),
            rightPane.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rightPane.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            pageTitleLabel.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 12),
            pageTitleLabel.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 16),
            pageTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightPane.trailingAnchor, constant: -16),

            pageSubtitleLabel.topAnchor.constraint(equalTo: pageTitleLabel.bottomAnchor, constant: 2),
            pageSubtitleLabel.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 16),
            pageSubtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightPane.trailingAnchor, constant: -16),

            headerDiv.topAnchor.constraint(equalTo: pageSubtitleLabel.bottomAnchor, constant: 10),
            headerDiv.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            headerDiv.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: headerDiv.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDiv.topAnchor),

            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            footerDiv.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            footerDiv.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            footerDiv.bottomAnchor.constraint(equalTo: presetBar.topAnchor, constant: -10),

            presetBar.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 16),
            presetBar.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -16),
            presetBar.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor, constant: -10),
        ])

        // Build all 10 pages
        let specs: [(PageMeta, NSView)] = [
            (PageMeta(title: "Ping", subtitle: "Latency bars, target host, and ping interval", symbol: "network"), buildPingPage()),
            (PageMeta(title: "CPU", subtitle: "CPU utilization and Apple Silicon P/E core clusters", symbol: "cpu"), buildCPUPage()),
            (PageMeta(title: "GPU", subtitle: "Graphics utilization, Render/Tiler load, and VRAM", symbol: "display"), buildGPUPage()),
            (PageMeta(title: "Power", subtitle: "System power draw, charger input, and battery telemetry", symbol: "bolt.fill"), buildPowerPage()),
            (PageMeta(title: "Temp & Fan", subtitle: "Thermal sensors and cooling fan RPM", symbol: "thermometer.medium"), buildThermalPage()),
            (PageMeta(title: "RAM", subtitle: "Unified memory usage and percentage", symbol: "memorychip"), buildRAMPage()),
            (PageMeta(title: "Network", subtitle: "Download/upload speeds and preferred units", symbol: "arrow.up.arrow.down"), buildNetPage()),
            (PageMeta(title: "Disk", subtitle: "Storage read/write throughput and sparkline graph", symbol: "internaldrive"), buildDiskPage()),
            (PageMeta(title: "Display", subtitle: "Menu bar styling, sparkline overlays, and refresh rate", symbol: "slider.horizontal.3"), buildDisplayPage()),
            (PageMeta(title: "Updates", subtitle: "Version info and automatic GitHub Releases updates", symbol: "arrow.triangle.2.circlepath"), buildUpdatesPage()),
        ]

        for (i, (meta, page)) in specs.enumerated() {
            pageMetas.append(meta)
            pages.append(page)
            page.translatesAutoresizingMaskIntoConstraints = false
            page.isHidden = true
            docView.addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: docView.topAnchor, constant: 14),
                page.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 16),
                page.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -16),
            ])

            let btn = SidebarRowButton(title: meta.title, symbol: meta.symbol, tag: i, target: self, action: #selector(sidebarClicked(_:)))
            sidebarButtons.append(btn)
            sidebarStack.addArrangedSubview(btn)
        }
    }

    private func presetBtn(_ title: String, _ preset: Settings.Preset) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(presetClicked(_:)))
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11)
        b.identifier = NSUserInterfaceItemIdentifier(preset.rawValue)
        return b
    }

    private func switchRow(_ title: String, _ key: String) -> NSView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 12.5)
        lbl.lineBreakMode = .byTruncatingTail
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.target = self
        toggle.action = #selector(switchChanged(_:))
        toggle.identifier = NSUserInterfaceItemIdentifier(key)
        switches.append((key, toggle))

        return rowContainer(left: lbl, right: toggle)
    }

    private func popupRow(_ title: String, _ popup: NSPopUpButton) -> NSView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 12.5)
        lbl.lineBreakMode = .byTruncatingTail
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return rowContainer(left: lbl, right: popup)
    }

    private func rowContainer(left: NSView, right: NSView) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        left.translatesAutoresizingMaskIntoConstraints = false
        right.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(left)
        row.addSubview(right)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            left.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            left.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -10),

            right.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            right.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func sectionBlock(_ title: String, rows: [NSView]) -> NSView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        lbl.textColor = .secondaryLabelColor
        lbl.translatesAutoresizingMaskIntoConstraints = false

        let card = SettingsCard(rows: rows)

        let wrap = NSView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(lbl)
        wrap.addSubview(card)

        NSLayoutConstraint.activate([
            lbl.topAnchor.constraint(equalTo: wrap.topAnchor),
            lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 4),
            lbl.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor),

            card.topAnchor.constraint(equalTo: lbl.bottomAnchor, constant: 5),
            card.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
        ])
        return wrap
    }

    private func pageStack(_ blocks: [NSView]) -> NSView {
        let stack = NSStackView(views: blocks)
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func makePopup(_ options: [(String, Any)], action: Selector) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.controlSize = .small
        p.font = .systemFont(ofSize: 12)
        p.target = self
        p.action = action
        for (title, val) in options {
            p.addItem(withTitle: title)
            p.lastItem?.representedObject = val
        }
        return p
    }

    // MARK: Pages

    private func buildPingPage() -> NSView {
        let field = NSTextField(string: settings.host)
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.controlSize = .small
        field.target = self
        field.action = #selector(applyHost)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 140).isActive = true
        hostField = field

        let applyBtn = NSButton(title: "Apply", target: self, action: #selector(applyHost))
        applyBtn.bezelStyle = .rounded
        applyBtn.controlSize = .small

        let rightControls = NSStackView(views: [field, applyBtn])
        rightControls.orientation = .horizontal
        rightControls.spacing = 6
        rightControls.alignment = .centerY

        let hostLbl = NSTextField(labelWithString: "Target Host / IP")
        hostLbl.font = .systemFont(ofSize: 12.5)
        let hostRow = rowContainer(left: hostLbl, right: rightControls)

        let iv = makePopup([("0.5 s", 0.5), ("1 s", 1.0), ("2 s", 2.0), ("5 s", 5.0)], action: #selector(pingIntervalChanged(_:)))
        pingIntervalPopup = iv
        let bars = makePopup([("5 bars", 5), ("8 bars", 8), ("12 bars", 12), ("20 bars", 20), ("40 bars", 40)], action: #selector(pingBarsChanged(_:)))
        pingBarsPopup = bars

        return pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show Ping Bar Graph", "menuPingGraph"),
                switchRow("Show Ping Latency (ms)", "showPingText"),
                popupRow("Menu Bar Bars", bars),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show Ping Card", "detailPing"),
                switchRow("Show Ping History Graph", "detailPingGraph"),
                switchRow("Show Statistics Row (min / avg / max / jitter / loss)", "detailPingStats"),
            ]),
            sectionBlock("CONNECTION", rows: [
                hostRow,
                popupRow("Ping Interval", iv),
            ]),
        ])
    }

    private func buildCPUPage() -> NSView {
        pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show CPU Sparkline Graph", "menuCPUGraph"),
                switchRow("Show CPU Percentage (%)", "menuCPUPercent"),
                switchRow("Show P-Core / E-Core Split (2-line)", "menuCPUPE"),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show CPU Card", "detailCPU"),
                switchRow("Show CPU History Graph", "detailCPUGraph"),
                switchRow("Overlay E-Core Line on Graph", "detailCPUPEGraph"),
                switchRow("Show Chip & P/E Core Breakdown Row", "detailCPUInfo"),
            ]),
        ])
    }

    private func buildGPUPage() -> NSView {
        pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show GPU Sparkline Graph", "menuGPUGraph"),
                switchRow("Show GPU Percentage (%)", "menuGPUPercent"),
                switchRow("Show GPU Memory Usage (VRAM)", "menuGPUMem"),
                switchRow("Show GPU Name / Badge", "menuGPUBadge"),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show GPU Card", "detailGPU"),
                switchRow("Show GPU History Graph", "detailGPUGraph"),
                switchRow("Show Renderer & Tiler Utilization %", "detailGPURenderTiler"),
                switchRow("Show GPU Memory Usage (VRAM)", "detailGPUMem"),
                switchRow("Show Last Active GPU App", "detailGPUApp"),
            ]),
        ])
    }

    private func buildPowerPage() -> NSView {
        pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show Power Sparkline Graph", "menuPowerGraph"),
                switchRow("Show System Power Usage (W)", "menuPowerUse"),
                switchRow("Show Charger Input Power (⚡W)", "menuPowerIn"),
                switchRow("Show Battery Percentage (%)", "menuPowerBatteryPct"),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show Power Card", "detailPower"),
                switchRow("Show Power History Graph", "detailPowerGraph"),
                switchRow("Overlay Charger Input Line on Graph", "detailPowerInGraph"),
                switchRow("Show System / Charger / Battery Detail Row", "detailPowerDetails"),
            ]),
        ])
    }

    private func buildThermalPage() -> NSView {
        pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show Temperature Sparkline Graph", "menuTempGraph"),
                switchRow("Show CPU Temperature (°C)", "menuTempCPU"),
                switchRow("Show GPU Temperature (°C)", "menuTempGPU"),
                switchRow("Show Fan Speed (RPM)", "menuFanRPM"),
                switchRow("Hide Fan Speed When 0 RPM (Silent)", "menuFanHideZero"),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show Temp & Fan Card", "detailThermal"),
                switchRow("Show Temperature History Graph", "detailThermalGraph"),
                switchRow("Show Sensor Temperatures Row (CPU / GPU / SSD / Bat)", "detailThermalDetails"),
                switchRow("Show Fan Speed Progress Rows (RPM)", "detailFans"),
            ]),
        ])
    }

    private func buildRAMPage() -> NSView {
        pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show RAM Sparkline Graph", "menuRAMGraph"),
                switchRow("Show RAM Percentage (%)", "menuRAMPercent"),
                switchRow("Show RAM Used (GB)", "menuRAMGB"),
                switchRow("Show \"RAM\" Text Label", "menuRAMLabel"),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show Memory Card & Progress Bar", "detailRAM"),
                switchRow("Show RAM Percentage (%) Pill", "detailRAMPercent"),
            ]),
        ])
    }

    private func buildNetPage() -> NSView {
        let unitPop = makePopup(NetworkUnit.allCases.map { ($0.title, $0.rawValue) }, action: #selector(netUnitChanged(_:)))
        netUnitPopup = unitPop
        return pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show Network Sparkline Graph", "menuNetGraph"),
                switchRow("Show Download Speed (↓)", "menuNetDown"),
                switchRow("Show Upload Speed (↑)", "menuNetUp"),
                popupRow("Speed Unit", unitPop),
            ]),
            sectionBlock("DROPDOWN PANEL", rows: [
                switchRow("Show Network Speeds (↓ / ↑) in Summary Card", "detailNet"),
            ]),
        ])
    }

    private func buildDiskPage() -> NSView {
        pageStack([
            sectionBlock("MENU BAR", rows: [
                switchRow("Show Disk I/O Sparkline Graph", "menuDiskGraph"),
                switchRow("Show Read Speed (R)", "menuDiskRead"),
                switchRow("Show Write Speed (W)", "menuDiskWrite"),
            ]),
        ])
    }

    private func buildDisplayPage() -> NSView {
        let sysIv = makePopup([("0.5 s", 0.5), ("1 s", 1.0), ("2 s", 2.0), ("5 s", 5.0)], action: #selector(sysIntervalChanged(_:)))
        sysIntervalPopup = sysIv
        let slots = makePopup([("30 samples", 30), ("60 samples", 60), ("120 samples", 120), ("300 samples", 300)], action: #selector(detailSlotsChanged(_:)))
        detailSlotsPopup = slots
        let spacing = makePopup([("Compact (2 pt)", 2), ("Normal (3 pt)", 3), ("Relaxed (5 pt)", 5)], action: #selector(spacingChanged(_:)))
        spacingPopup = spacing

        return pageStack([
            sectionBlock("MENU BAR APPEARANCE", rows: [
                switchRow("Use Color Indicators", "useColors"),
                switchRow("Show Subtle Dividers Between Modules", "showMenuDividers"),
                switchRow("Show Mini Labels Inside Sparklines", "showSparkLabels"),
                switchRow("Show Live Values Inside Sparklines (%)", "showSparkValues"),
                popupRow("Item Spacing", spacing),
            ]),
            sectionBlock("SAMPLING & HISTORY", rows: [
                popupRow("System Refresh Interval", sysIv),
                popupRow("Dropdown Graph History", slots),
            ]),
        ])
    }

    private func buildUpdatesPage() -> NSView {
        let verLabel = NSTextField(labelWithString: "NanoStats v\(Updater.currentVersion) (build \(Updater.currentBuild))")
        verLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        let verRow = rowContainer(
            left: { let l = NSTextField(labelWithString: "Current Version"); l.font = .systemFont(ofSize: 12.5); return l }(),
            right: verLabel
        )

        let lastLbl = NSTextField(labelWithString: "Never")
        lastLbl.font = .systemFont(ofSize: 12)
        lastLbl.textColor = .secondaryLabelColor
        lastUpdateCheckLabel = lastLbl
        let lastRow = rowContainer(
            left: { let l = NSTextField(labelWithString: "Last Checked"); l.font = .systemFont(ofSize: 12.5); return l }(),
            right: lastLbl
        )

        let statusLbl = NSTextField(labelWithString: "Ready to check for updates")
        statusLbl.font = .systemFont(ofSize: 12)
        statusLbl.textColor = .secondaryLabelColor
        statusLbl.lineBreakMode = .byTruncatingTail
        statusLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateStatusLabel = statusLbl

        let checkBtn = NSButton(title: "Check Now", target: self, action: #selector(checkUpdatesClicked))
        checkBtn.bezelStyle = .rounded
        checkBtn.controlSize = .small
        updateCheckBtn = checkBtn

        let statusRow = rowContainer(left: statusLbl, right: checkBtn)

        let ghBtn = NSButton(title: "Open GitHub", target: self, action: #selector(openReleasesPage))
        ghBtn.bezelStyle = .rounded
        ghBtn.controlSize = .small
        let ghRow = rowContainer(
            left: { let l = NSTextField(labelWithString: "Source: github.com/\(Updater.repo)"); l.font = .systemFont(ofSize: 12); l.textColor = .secondaryLabelColor; return l }(),
            right: ghBtn
        )

        return pageStack([
            sectionBlock("SOFTWARE UPDATE", rows: [
                verRow,
                lastRow,
                statusRow,
            ]),
            sectionBlock("PREFERENCES", rows: [
                switchRow("Automatically Check for Updates (Daily)", "autoCheckUpdates"),
                ghRow,
            ]),
        ])
    }

    @objc private func checkUpdatesClicked() {
        onCheckUpdates?()
    }

    @objc private func openReleasesPage() {
        NSWorkspace.shared.open(Updater.releasesPageURL)
    }

    // MARK: Actions

    @objc private func sidebarClicked(_ sender: NSButton) {
        selectPage(sender.tag)
    }

    @objc private func switchChanged(_ sender: NSSwitch) {
        guard let key = sender.identifier?.rawValue else { return }
        settings.setBool(key, sender.state == .on)
        onChange(false, false)
    }

    @objc private func applyHost() {
        guard let h = hostField?.stringValue.trimmingCharacters(in: .whitespaces), PingMonitor.isValidHost(h) else {
            NSSound.beep()
            return
        }
        settings.host = h
        onChange(false, true)
    }

    @objc private func pingIntervalChanged(_ sender: NSPopUpButton) {
        if let v = sender.selectedItem?.representedObject as? Double {
            settings.interval = v
            onChange(true, false)
        }
    }

    @objc private func pingBarsChanged(_ sender: NSPopUpButton) {
        if let v = sender.selectedItem?.representedObject as? Int {
            settings.barCount = v
            onChange(false, false)
        }
    }

    @objc private func netUnitChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String, let u = NetworkUnit(rawValue: raw) {
            settings.netUnit = u
            onChange(false, false)
        }
    }

    @objc private func sysIntervalChanged(_ sender: NSPopUpButton) {
        if let v = sender.selectedItem?.representedObject as? Double {
            settings.sysInterval = v
            onChange(true, false)
        }
    }

    @objc private func detailSlotsChanged(_ sender: NSPopUpButton) {
        if let v = sender.selectedItem?.representedObject as? Int {
            settings.detailSlots = v
            onChange(false, false)
        }
    }

    @objc private func spacingChanged(_ sender: NSPopUpButton) {
        if let v = sender.selectedItem?.representedObject as? Int {
            settings.menuSpacing = v
            onChange(false, false)
        }
    }

    @objc private func presetClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let preset = Settings.Preset(rawValue: raw) else { return }
        settings.apply(preset)
        refresh()
        onChange(preset == .reset, false)
    }
}
