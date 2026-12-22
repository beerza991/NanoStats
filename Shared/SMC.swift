import Foundation
import IOKit

/// Minimal read/write client for AppleSMC (works on both Apple Silicon and Intel Macs).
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

    private func call(_ input: inout KeyData) -> (kern: kern_return_t, out: KeyData) {
        var output = KeyData()
        var outSize = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.stride, &output, &outSize)
        return (r, output)
    }

    private func keyInfo(_ key: String) -> (size: UInt32, type: UInt32)? {
        let k = Self.fourCC(key)
        if let cached = infoCache[k] { return cached }
        var input = KeyData(); input.key = k; input.data8 = 9 // kSMCGetKeyInfo
        let res = call(&input)
        guard res.kern == KERN_SUCCESS, res.out.result == 0, res.out.keyInfo.dataSize > 0 else { return nil }
        let info = (res.out.keyInfo.dataSize, res.out.keyInfo.dataType)
        infoCache[k] = info
        return info
    }

    func exists(_ key: String) -> Bool {
        keyInfo(key) != nil
    }

    /// Enumerates all available SMC key names once (used for automatic sensor discovery).
    func allKeys() -> [String] {
        guard let countD = read("#KEY"), countD > 0, countD < 20_000 else { return [] }
        let total = Int(countD)
        var keys: [String] = []
        keys.reserveCapacity(total)
        for i in 0..<total {
            var input = KeyData(); input.data8 = 8; input.data32 = UInt32(i) // kSMCGetKeyFromIndex
            let res = call(&input)
            if res.kern == KERN_SUCCESS, res.out.result == 0 {
                keys.append(Self.fromFourCC(res.out.key))
            }
        }
        return keys
    }

    /// Reads a numeric SMC key, decoding common types safely without unaligned pointer loads.
    func read(_ key: String) -> Double? {
        guard let ki = keyInfo(key) else { return nil }
        var input = KeyData()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = ki.size
        input.data8 = 5 // kSMCReadKey
        let res = call(&input)
        guard res.kern == KERN_SUCCESS, res.out.result == 0 else { return nil }
        let b = withUnsafeBytes(of: res.out.bytes) { Array($0.prefix(Int(ki.size))) }

        switch ki.type {
        case Self.fourCC("flt "):
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
            let v = Double(Float32(bitPattern: bits))
            return v.isFinite ? v : nil
        case Self.fourCC("sp78"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: (UInt16(b[0]) << 8) | UInt16(b[1]))) / 256.0
        case Self.fourCC("sp87"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: (UInt16(b[0]) << 8) | UInt16(b[1]))) / 128.0
        case Self.fourCC("sp96"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: (UInt16(b[0]) << 8) | UInt16(b[1]))) / 64.0
        case Self.fourCC("sp5a"):
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: (UInt16(b[0]) << 8) | UInt16(b[1]))) / 1024.0
        case Self.fourCC("fpe2"):
            guard b.count >= 2 else { return nil }
            return Double((UInt16(b[0]) << 8) | UInt16(b[1])) / 4.0
        case Self.fourCC("ui8 "):
            return b.isEmpty ? nil : Double(b[0])
        case Self.fourCC("ui16"):
            guard b.count >= 2 else { return nil }
            return Double((UInt16(b[0]) << 8) | UInt16(b[1]))
        case Self.fourCC("ui32"):
            guard b.count >= 4 else { return nil }
            return Double((UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3]))
        default:
            return nil
        }
    }

    func write(_ key: String, value: Double) -> (ok: Bool, error: String?) {
        guard let ki = keyInfo(key) else {
            return (false, "SMC key '\(key)' not found")
        }
        var payload = [UInt8](repeating: 0, count: 32)
        switch ki.type {
        case Self.fourCC("ui8 "):
            payload[0] = UInt8(max(0, min(255, Int(value.rounded()))))
        case Self.fourCC("flt "):
            let bits = Float32(value).bitPattern
            payload[0] = UInt8(bits & 0xFF)
            payload[1] = UInt8((bits >> 8) & 0xFF)
            payload[2] = UInt8((bits >> 16) & 0xFF)
            payload[3] = UInt8((bits >> 24) & 0xFF)
        case Self.fourCC("fpe2"):
            let raw = UInt16(max(0, min(65535, Int((value * 4.0).rounded()))))
            payload[0] = UInt8((raw >> 8) & 0xFF)
            payload[1] = UInt8(raw & 0xFF)
        default:
            return (false, "Unsupported SMC type for '\(key)'")
        }

        var input = KeyData()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = ki.size
        input.data8 = 6 // kSMCWriteKey
        withUnsafeMutableBytes(of: &input.bytes) { dst in
            for i in 0..<min(32, Int(ki.size)) {
                dst[i] = payload[i]
            }
        }
        let res = call(&input)
        if res.kern != KERN_SUCCESS {
            return (false, String(format: "IOKit error 0x%x writing '%@'", res.kern, key))
        }
        if res.out.result != 0 {
            return (false, String(format: "SMC rejected '%@' (result=0x%02x, status=0x%02x)", key, res.out.result, res.out.status))
        }
        return (true, nil)
    }
}

/// Discovers and reads CPU/GPU/SSD/Battery thermal keys and fan hardware limits once.
final class SMCSensorMap {
    let cpuKey: String?
    let cpuFallbackKeys: [String]
    let gpuKeys: [String]
    let ssdKeys: [String]
    let batKeys: [String]
    let fanCount: Int
    let fanLimits: [(min: Int, max: Int)]
    let hasFtst: Bool

    init(smc: SMC?) {
        guard let smc = smc else {
            cpuKey = nil; cpuFallbackKeys = []; gpuKeys = []; ssdKeys = []; batKeys = []
            fanCount = 0; fanLimits = []; hasFtst = false
            return
        }

        let keys = smc.allKeys()
        let keySet = Set(keys)
        hasFtst = keySet.contains("Ftst")

        // CPU temperature: prefer composite die sensor TCMb (M3/M4), else valid Tp*/Te* or Intel TC0*
        if keySet.contains("TCMb"), let v = smc.read("TCMb"), v > 15, v < 125 {
            cpuKey = "TCMb"
            cpuFallbackKeys = []
        } else {
            cpuKey = nil
            let appleCPU = keys.filter { ($0.hasPrefix("Tp") || $0.hasPrefix("Te")) }
                .filter { if let v = smc.read($0) { return v > 15 && v < 125 }; return false }
            if !appleCPU.isEmpty {
                cpuFallbackKeys = Array(appleCPU.prefix(16))
            } else {
                cpuFallbackKeys = ["TC0P", "TC0D", "TC0E", "TC0F", "TCXC"].filter { keySet.contains($0) }
            }
        }

        // GPU temperature: pick active Tg* cluster sensors (or Intel TG0*)
        let appleGPU = keys.filter { $0.hasPrefix("Tg") }
            .compactMap { k -> (String, Double)? in
                guard let v = smc.read(k), v > 15, v < 125 else { return nil }
                return (k, v)
            }
        if !appleGPU.isEmpty {
            let sorted = appleGPU.sorted { $0.1 > $1.1 }
            let keep = max(1, min(8, (sorted.count + 1) / 2))
            gpuKeys = sorted.prefix(keep).map(\.0)
        } else {
            gpuKeys = ["TG0D", "TG0P", "TG0M"].filter { keySet.contains($0) }
        }

        ssdKeys = ["TH0x", "TH0b", "TH0a", "TN0P"].filter { keySet.contains($0) }
        batKeys = ["TB0T", "TB1T", "TB2T"].filter { keySet.contains($0) }

        let n = Int((smc.read("FNum") ?? 0).rounded())
        fanCount = max(0, min(8, n))
        var limits: [(Int, Int)] = []
        for i in 0..<fanCount {
            let mn = Int((smc.read("F\(i)Mn") ?? 0).rounded())
            let mx = Int((smc.read("F\(i)Mx") ?? 0).rounded())
            limits.append((mn, mx))
        }
        fanLimits = limits
    }

    func readCPU(smc: SMC) -> Double? {
        if let k = cpuKey, let v = smc.read(k), v > 10, v < 130 { return v }
        guard !cpuFallbackKeys.isEmpty else { return nil }
        let vals = cpuFallbackKeys.compactMap { smc.read($0) }.filter { $0 > 10 && $0 < 130 }
        return vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
    }

    func readGPU(smc: SMC) -> Double? {
        guard !gpuKeys.isEmpty else { return nil }
        let vals = gpuKeys.compactMap { smc.read($0) }.filter { $0 > 10 && $0 < 130 }
        return vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
    }

    func readSSD(smc: SMC) -> Double? {
        for k in ssdKeys {
            if let v = smc.read(k), v > 5, v < 110 { return v }
        }
        return nil
    }

    func readBattery(smc: SMC) -> Double? {
        for k in batKeys {
            if let v = smc.read(k), v > 5, v < 90 { return v }
        }
        return nil
    }
}
