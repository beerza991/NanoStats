import Foundation
import IOKit

/// Minimal read-only client for AppleSMC (works on both Apple Silicon and Intel Macs).
final class SMC {
    private var conn: io_connect_t = 0
    private var infoCache: [UInt32: (size: UInt32, type: UInt32)] = [:]

    // Matches the kernel's SMCParamStruct layout (80 bytes).
    private struct KeyData {
        struct Vers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
        struct PLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
        struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0, _pad: (UInt8, UInt8, UInt8) = (0, 0, 0) }
        var key: UInt32 = 0
        var vers = Vers()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
    }

    deinit { if conn != 0 { IOServiceClose(conn) } }

    private static func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func fromFourCC(_ k: UInt32) -> String {
        let b = [UInt8((k >> 24) & 0xff), UInt8((k >> 16) & 0xff), UInt8((k >> 8) & 0xff), UInt8(k & 0xff)]
        return String(bytes: b, encoding: .ascii) ?? ""
    }

    /// Enumerates all available SMC key names once (used for automatic sensor discovery).
    func allKeys() -> [String] {
        guard let countD = read("#KEY"), countD > 0, countD < 20_000 else { return [] }
        let total = Int(countD)
        var keys: [String] = []
        keys.reserveCapacity(total)
        for i in 0..<total {
            var input = KeyData(); input.data8 = 8; input.data32 = UInt32(i)   // kSMCGetKeyFromIndex
            if let out = call(&input) {
                keys.append(SMC.fromFourCC(out.key))
            }
        }
        return keys
    }

    private func call(_ input: inout KeyData) -> KeyData? {
        var output = KeyData()
        var outSize = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.stride, &output, &outSize)
        guard r == KERN_SUCCESS, output.result == 0 else { return nil }
        return output
    }

    /// Reads a numeric SMC key, decoding common types safely without unaligned pointer loads.
    func read(_ key: String) -> Double? {
        let k = SMC.fourCC(key)
        var info = infoCache[k]
        if info == nil {
            var input = KeyData(); input.key = k; input.data8 = 9   // kSMCGetKeyInfo
            guard let out = call(&input) else { return nil }
            info = (out.keyInfo.dataSize, out.keyInfo.dataType)
            infoCache[k] = info
        }
        guard let ki = info, ki.size > 0 else { return nil }

        var input = KeyData(); input.key = k; input.keyInfo.dataSize = ki.size; input.data8 = 5   // kSMCReadKey
        guard let out = call(&input) else { return nil }
        let b = withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(ki.size))) }

        switch ki.type {
        case SMC.fourCC("flt "):
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
            let v = Double(Float32(bitPattern: bits))
            return v.isFinite ? v : nil
        case SMC.fourCC("sp78"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        case SMC.fourCC("sp87"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 128
        case SMC.fourCC("sp96"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 64
        case SMC.fourCC("sp5a"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 1024
        case SMC.fourCC("fpe2"):
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        case SMC.fourCC("ui8 "):
            return b.isEmpty ? nil : Double(b[0])
        case SMC.fourCC("ui16"):
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case SMC.fourCC("ui32"):
            guard b.count >= 4 else { return nil }
            return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        default:
            return nil
        }
    }
}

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
