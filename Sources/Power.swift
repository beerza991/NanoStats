import Foundation
import IOKit

// MARK: - Power

struct PowerInfo {
    var systemW: Double?      // total power the machine is consuming
    var adapterInW: Double?   // power flowing in from the charger
    var batteryW: Double?     // + charging, − discharging
    var socW: Double?         // Apple Silicon SoC package power (SMC PHPC)
    var adapterRatedW: Int?   // charger's rated watts (e.g. 100)
    var adapterDesc: String?
    var hasBattery = false
    var pluggedIn = false
    var charging = false
    var percent: Int?
    var cycleCount: Int?
    var designCapacity: Int?
    var nominalCapacity: Int?
    var healthPercent: Int?
    var timeRemainingMin: Int?
    var voltageV: Double?
    var amperageA: Double?
}

final class PowerMonitor {
    private let smc = SMC()

    /// Decodes an IORegistry integer in milliwatts that may be stored as two's-complement UInt64 when negative.
    private static func signedMilli(_ any: Any?) -> Double? {
        guard let n = any as? NSNumber else { return nil }
        return Double(Int64(bitPattern: n.uint64Value)) / 1000.0
    }

    private static func ioProp(_ service: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    func sample(detailed: Bool = true) -> PowerInfo {
        var p = PowerInfo()

        // Targeted IOKit property reads avoid copying huge PortControllerInfo blobs on idle ticks.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            p.hasBattery = (Self.ioProp(service, "BatteryInstalled") as? Bool) ?? true
            p.pluggedIn = (Self.ioProp(service, "ExternalConnected") as? Bool) ?? false
            p.charging = (Self.ioProp(service, "IsCharging") as? Bool) ?? false

            if let cur = Self.ioProp(service, "CurrentCapacity") as? Int,
               let maxCap = Self.ioProp(service, "MaxCapacity") as? Int, maxCap > 0 {
                p.percent = maxCap <= 100 ? cur : Int((Double(cur) / Double(maxCap) * 100).rounded())
            }

            if let tel = Self.ioProp(service, "PowerTelemetryData") as? [String: Any] {
                if let w = Self.signedMilli(tel["SystemLoad"]), w >= 0, w < 1000 { p.systemW = w }
                if let w = Self.signedMilli(tel["SystemPowerIn"]), w >= 0, w < 1000 { p.adapterInW = w }
                if let w = Self.signedMilli(tel["BatteryPower"]), abs(w) < 1000 { p.batteryW = w }
            }

            if detailed {
                if let ad = Self.ioProp(service, "AdapterDetails") as? [String: Any] {
                    if let w = ad["Watts"] as? Int, w > 0 { p.adapterRatedW = w }
                    if let desc = ad["Description"] as? String, !desc.isEmpty { p.adapterDesc = desc }
                }
                if let cc = Self.ioProp(service, "CycleCount") as? Int { p.cycleCount = cc }

                if let bd = Self.ioProp(service, "BatteryData") as? [String: Any] {
                    if let design = bd["DesignCapacity"] as? Int, design > 0 {
                        p.designCapacity = design
                        let rawMax = (bd["AppleRawMaxCapacity"] as? Int) ?? (bd["NominalChargeCapacity"] as? Int)
                        if let nom = rawMax, nom > 0 {
                            p.nominalCapacity = nom
                            p.healthPercent = min(100, Int((Double(nom) / Double(design) * 100).rounded()))
                        }
                    }
                }

                let timeKey = p.charging ? "AvgTimeToFull" : "AvgTimeToEmpty"
                if let mins = Self.ioProp(service, timeKey) as? Int, mins > 0 && mins < 65535 {
                    p.timeRemainingMin = mins
                }

                if let mv = (Self.ioProp(service, "Voltage") as? NSNumber)?.doubleValue {
                    p.voltageV = mv / 1000.0
                    let raw = (Self.ioProp(service, "InstantAmperage") as? NSNumber) ?? (Self.ioProp(service, "Amperage") as? NSNumber)
                    if let r = raw {
                        let ma = Double(Int64(bitPattern: r.uint64Value))
                        p.amperageA = ma / 1000.0
                        if p.batteryW == nil { p.batteryW = mv * ma / 1_000_000 }
                    }
                }
            } else if p.batteryW == nil,
                      let mv = (Self.ioProp(service, "Voltage") as? NSNumber)?.doubleValue,
                      let raw = (Self.ioProp(service, "InstantAmperage") as? NSNumber) ?? (Self.ioProp(service, "Amperage") as? NSNumber) {
                let ma = Double(Int64(bitPattern: raw.uint64Value))
                p.batteryW = mv * ma / 1_000_000
            }
        }

        if let smc = smc {
            if p.systemW == nil, let v = smc.read("PSTR"), v >= 0, v < 1000 { p.systemW = v }
            if p.adapterInW == nil, let v = smc.read("PDTR"), v >= 0, v < 1000 { p.adapterInW = v }
            if detailed, let v = smc.read("PHPC"), v >= 0, v < 500 { p.socW = v }
        }

        if !p.hasBattery {
            p.pluggedIn = true
        } else if !p.pluggedIn {
            p.adapterInW = 0
        }

        // Balance equations as fallback if one channel wasn't reported
        if p.systemW == nil, let b = p.batteryW {
            if !p.pluggedIn { p.systemW = max(0, -b) }
            else if let a = p.adapterInW { p.systemW = max(0, a - b) }
        }
        if p.adapterInW == nil, p.hasBattery, p.pluggedIn, let s = p.systemW, let b = p.batteryW {
            p.adapterInW = max(0, s + b)
        }
        return p
    }
}
