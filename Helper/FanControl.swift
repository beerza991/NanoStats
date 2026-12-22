import Foundation
import IOKit
import Darwin

@_silgen_name("proc_pidpath")
private func proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer, _ buffersize: UInt32) -> Int32

/// Standalone privileged helper for reading and writing AppleSMC fan mode/target keys,
/// plus an optional lightweight background temperature-curve daemon.
final class SMCFanClient {
    private var conn: io_connect_t = 0
    private var infoCache: [UInt32: (size: UInt32, type: UInt32)] = [:]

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

// MARK: - Thermal Sensor Discovery

final class SMCTempReader {
    private let smc: SMCFanClient
    private let cpuKey: String?
    private let cpuFallbackKeys: [String]
    private let gpuKeys: [String]

    init(smc: SMCFanClient) {
        self.smc = smc
        let keys = smc.allKeys()
        let keySet = Set(keys)

        if keySet.contains("TCMb"), let v = smc.read("TCMb"), v > 15, v < 125 {
            cpuKey = "TCMb"
            cpuFallbackKeys = []
        } else {
            cpuKey = nil
            let appleCPU = keys.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
                .filter { if let v = smc.read($0) { return v > 15 && v < 125 }; return false }
            if !appleCPU.isEmpty {
                cpuFallbackKeys = Array(appleCPU.prefix(16))
            } else {
                cpuFallbackKeys = ["TC0P", "TC0D", "TC0E", "TC0F", "TCXC"].filter { keySet.contains($0) }
            }
        }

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
    }

    func readCPU() -> Double? {
        if let k = cpuKey, let v = smc.read(k), v > 10, v < 130 { return v }
        let vals = cpuFallbackKeys.compactMap { smc.read($0) }.filter { $0 > 10 && $0 < 130 }
        return vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
    }

    func readGPU() -> Double? {
        let vals = gpuKeys.compactMap { smc.read($0) }.filter { $0 > 10 && $0 < 130 }
        return vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
    }
}

// MARK: - Curve Config JSON

struct DaemonConfig: Codable {
    var mode: String             // "curve", "manual", "auto", "stop"
    var sensor: String?          // "cpu", "gpu", "max"
    var startTemp: Double?
    var maxTemp: Double?
    var minRpm: Int?
    var maxRpm: Int?
    var silentBelowStart: Bool?
    var manualTargets: [String: Int]?
}

// MARK: - CLI & Daemon

@main
enum FanControlCLI {
    static func fail(_ msg: String) -> Never {
        FileHandle.standardError.write(Data((msg + "\n").utf8))
        exit(1)
    }

    static func restoreAuto(smc: SMCFanClient, fanCount: Int) -> (ok: Bool, error: String?) {
        var lastErr: String?
        for attempt in 0..<6 {
            var allOk = true
            for i in 0..<fanCount {
                let r = smc.write("F\(i)Md", value: 0)
                if !r.ok { allOk = false; lastErr = r.error }
            }
            if smc.exists("Ftst") {
                let r = smc.write("Ftst", value: 0)
                if !r.ok { allOk = false; lastErr = r.error }
            }
            if allOk {
                let modesOk = (0..<fanCount).allSatisfy { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
                if modesOk { return (true, nil) }
            }
            if attempt < 5 { usleep(80_000) }
        }
        return (false, lastErr ?? "Failed to restore automatic fan mode")
    }

    static func applyManualTargets(smc: SMCFanClient, fanCount: Int, targets: [Int: Int]) -> (ok: Bool, clamped: [Int: Int], error: String?) {
        var clamped: [Int: Int] = [:]
        for (i, rpm) in targets where i >= 0 && i < fanCount {
            let mn = max(800, Int((smc.read("F\(i)Mn") ?? 1000).rounded()))
            let mx = max(mn, Int((smc.read("F\(i)Mx") ?? 6500).rounded()))
            clamped[i] = min(mx, max(mn, rpm))
        }
        guard !clamped.isEmpty else { return (false, [:], "No valid fan targets") }

        if smc.exists("Ftst") {
            let curFtst = Int((smc.read("Ftst") ?? 0).rounded())
            if curFtst != 1 {
                let unlock = smc.write("Ftst", value: 1)
                if !unlock.ok {
                    return (false, clamped, unlock.error ?? "Failed to unlock SMC thermal override (Ftst)")
                }
                usleep(50_000)
            }
        }

        var lastErr: String?
        for attempt in 0..<30 {
            if smc.exists("Ftst") && Int((smc.read("Ftst") ?? 0).rounded()) != 1 {
                _ = smc.write("Ftst", value: 1)
            }

            var writesOk = true
            for (i, rpm) in clamped {
                let rm = smc.write("F\(i)Md", value: 1)
                if !rm.ok { writesOk = false; lastErr = rm.error }
                let rt = smc.write("F\(i)Tg", value: Double(rpm))
                if !rt.ok { writesOk = false; lastErr = rt.error }
            }

            if writesOk {
                let settled = clamped.allSatisfy { (i, rpm) in
                    let curMode = Int((smc.read("F\(i)Md") ?? -1).rounded())
                    let curTarget = Int((smc.read("F\(i)Tg") ?? -1).rounded())
                    return curMode == 1 && abs(curTarget - rpm) <= 120
                }
                if settled {
                    return (true, clamped, nil)
                }
            }
            if attempt < 29 { usleep(100_000) }
        }
        return (false, clamped, lastErr ?? "SMC did not retain manual fan target")
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            fail("Usage: NanoStatsFan <status | auto | set ... | daemon ...>")
        }
        guard let smc = SMCFanClient() else {
            fail("AppleSMC service unavailable")
        }
        let fanCount = max(0, min(8, Int((smc.read("FNum") ?? 0).rounded())))

        switch cmd {
        case "status":
            let ftst = Int((smc.read("Ftst") ?? 0).rounded())
            let temps = SMCTempReader(smc: smc)
            let cpuStr = temps.readCPU().map { String(format: "%.1f", $0) } ?? "nil"
            let gpuStr = temps.readGPU().map { String(format: "%.1f", $0) } ?? "nil"
            print("ftst=\(ftst) fans=\(fanCount) cpu=\(cpuStr) gpu=\(gpuStr)")
            for i in 0..<fanCount {
                let mode = Int((smc.read("F\(i)Md") ?? 0).rounded())
                let rpm = Int((smc.read("F\(i)Ac") ?? 0).rounded())
                let target = Int((smc.read("F\(i)Tg") ?? 0).rounded())
                let mn = Int((smc.read("F\(i)Mn") ?? 0).rounded())
                let mx = Int((smc.read("F\(i)Mx") ?? 0).rounded())
                print("fan\(i) mode=\(mode) rpm=\(rpm) target=\(target) min=\(mn) max=\(mx)")
            }

        case "auto":
            guard fanCount > 0 else { fail("No fans found on this Mac") }
            let res = restoreAuto(smc: smc, fanCount: fanCount)
            if res.ok { print("OK auto") } else { fail(res.error ?? "Failed") }

        case "set":
            guard fanCount > 0 else { fail("No fans found on this Mac") }
            let rest = Array(args.dropFirst())
            guard rest.count >= 2, rest.count % 2 == 0 else {
                fail("Usage: NanoStatsFan set <all|index> <rpm> [<index2> <rpm2> ...]")
            }
            var targets: [Int: Int] = [:]
            var idx = 0
            while idx < rest.count {
                let who = rest[idx]
                guard let rawRPM = Int(rest[idx + 1]) else { fail("Invalid RPM: \(rest[idx + 1])") }
                if who == "all" {
                    for i in 0..<fanCount { targets[i] = rawRPM }
                } else if let fanIdx = Int(who), fanIdx >= 0, fanIdx < fanCount {
                    targets[fanIdx] = rawRPM
                } else {
                    fail("Invalid fan index: \(who)")
                }
                idx += 2
            }
            let res = applyManualTargets(smc: smc, fanCount: fanCount, targets: targets)
            if res.ok {
                let summary = res.clamped.keys.sorted().map { "F\($0)=\(res.clamped[$0]!)" }.joined(separator: " ")
                print("OK set \(summary)")
            } else {
                fail(res.error ?? "Failed")
            }

        case "daemon":
            guard fanCount > 0 else { fail("No fans found on this Mac") }
            guard args.count >= 4 else {
                fail("Usage: NanoStatsFan daemon <configPath> <pidPath> <parentPid>")
            }
            runDaemon(smc: smc, fanCount: fanCount, configPath: args[1], pidPath: args[2], parentPid: Int32(args[3]) ?? 0)

        default:
            fail("Unknown command '\(cmd)'.")
        }
    }

    // MARK: Curve Daemon

    private static func processPath(pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard n > 0 else { return nil }
        return String(cString: buf)
    }

    private static func isParentAlive(parentPid: Int32, expectedPath: String?) -> Bool {
        guard parentPid > 1 else { return true }
        if kill(parentPid, 0) != 0 && errno == ESRCH {
            return false
        }
        // Guard against PID reuse if the parent crashed and macOS reassigned the PID.
        if let expected = expectedPath, let current = processPath(pid: parentPid), current != expected {
            return false
        }
        return true
    }

    private static func runDaemon(smc: SMCFanClient, fanCount: Int, configPath: String, pidPath: String, parentPid: Int32) {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let expectedParentPath = parentPid > 1 ? processPath(pid: parentPid) : nil

        let fm = FileManager.default
        let pidStr = "\(ProcessInfo.processInfo.processIdentifier)\n"
        try? pidStr.write(toFile: pidPath, atomically: true, encoding: .utf8)
        chmod(pidPath, 0o644)

        let cleanupAndExit: () -> Never = {
            _ = restoreAuto(smc: smc, fanCount: fanCount)
            try? fm.removeItem(atPath: pidPath)
            exit(0)
        }

        // Cache hardware min/max once
        var hwLimits: [(min: Int, max: Int)] = []
        for i in 0..<fanCount {
            let mn = max(800, Int((smc.read("F\(i)Mn") ?? 1000).rounded()))
            let mx = max(mn, Int((smc.read("F\(i)Mx") ?? 6500).rounded()))
            hwLimits.append((mn, mx))
        }
        let tempReader = SMCTempReader(smc: smc)

        var lastMtime: Date?
        var config = DaemonConfig(mode: "auto")
        var tempHist: [Double] = []
        var curveEngaged = false
        var lastWrittenTargets: [Int: Int] = [:]
        var lastManualSig = ""

        func readConfigIfChanged() -> Bool {
            let attrs = try? fm.attributesOfItem(atPath: configPath)
            let mtime = attrs?[.modificationDate] as? Date
            if lastMtime == nil || mtime != lastMtime {
                if let data = fm.contents(atPath: configPath),
                   let parsed = try? JSONDecoder().decode(DaemonConfig.self, from: data) {
                    config = parsed
                    lastMtime = mtime
                    return true
                }
            }
            return false
        }

        _ = readConfigIfChanged()

        while true {
            if !isParentAlive(parentPid: parentPid, expectedPath: expectedParentPath) {
                cleanupAndExit()
            }

            let configChanged = readConfigIfChanged()

            switch config.mode {
            case "stop", "auto":
                cleanupAndExit()

            case "manual":
                var targets: [Int: Int] = [:]
                for (k, v) in config.manualTargets ?? [:] {
                    if let idx = Int(k), idx >= 0, idx < fanCount { targets[idx] = v }
                }
                if !targets.isEmpty {
                    let sig = targets.keys.sorted().map { "\($0):\(targets[$0]!)" }.joined(separator: ",")
                    let drifted = targets.keys.contains { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
                    if configChanged || sig != lastManualSig || drifted {
                        let res = applyManualTargets(smc: smc, fanCount: fanCount, targets: targets)
                        if res.ok {
                            lastManualSig = sig
                            lastWrittenTargets = res.clamped
                            curveEngaged = true
                        }
                    }
                }

            case "curve":
                lastManualSig = ""
                let cpu = tempReader.readCPU()
                let gpu = tempReader.readGPU()
                let rawTemp: Double?
                switch config.sensor ?? "cpu" {
                case "gpu": rawTemp = gpu ?? cpu
                case "max": rawTemp = [cpu, gpu].compactMap { $0 }.max()
                default:    rawTemp = cpu ?? gpu
                }

                if let rt = rawTemp {
                    tempHist.append(rt)
                    if tempHist.count > 3 { tempHist.removeFirst() }
                    let smoothTemp = tempHist.reduce(0, +) / Double(tempHist.count)

                    let startT = min(85, max(35, config.startTemp ?? 55))
                    let maxT = min(95, max(startT + 5, config.maxTemp ?? 85))
                    let silentBelow = config.silentBelowStart ?? true

                    // Emergency thermal override at >= 95°C
                    if smoothTemp >= 95.0 {
                        var emergency: [Int: Int] = [:]
                        for i in 0..<fanCount { emergency[i] = hwLimits[i].max }
                        let drifted = (0..<fanCount).contains { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
                        let needsWrite = configChanged || !curveEngaged || emergency.contains { abs(($0.value) - (lastWrittenTargets[$0.key] ?? -1)) >= 50 } || drifted
                        if needsWrite {
                            let res = applyManualTargets(smc: smc, fanCount: fanCount, targets: emergency)
                            if res.ok { curveEngaged = true; lastWrittenTargets = res.clamped }
                        }
                    } else if silentBelow && ((!curveEngaged && smoothTemp < startT) || (curveEngaged && smoothTemp <= startT - 4.0)) {
                        if curveEngaged || Int((smc.read("Ftst") ?? 0).rounded()) == 1 {
                            _ = restoreAuto(smc: smc, fanCount: fanCount)
                            curveEngaged = false
                            lastWrittenTargets = [:]
                        }
                    } else {
                        let frac = min(1.0, max(0.0, (smoothTemp - startT) / max(5.0, maxT - startT)))
                        var desired: [Int: Int] = [:]
                        for i in 0..<fanCount {
                            let hw = hwLimits[i]
                            let minR = (config.minRpm ?? 0) > 0 ? min(hw.max, max(hw.min, config.minRpm!)) : hw.min
                            let maxR = (config.maxRpm ?? 0) > 0 ? min(hw.max, max(minR, config.maxRpm!)) : hw.max
                            let raw = Double(minR) + Double(maxR - minR) * frac
                            let snapped = min(maxR, max(minR, Int((raw / 50.0).rounded() * 50.0)))
                            desired[i] = snapped
                        }

                        let drifted = (0..<fanCount).contains { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
                        let changedEnough = desired.contains { abs($0.value - (lastWrittenTargets[$0.key] ?? -9999)) >= 75 }
                        if configChanged || !curveEngaged || drifted || changedEnough {
                            let res = applyManualTargets(smc: smc, fanCount: fanCount, targets: desired)
                            if res.ok {
                                curveEngaged = true
                                lastWrittenTargets = res.clamped
                            }
                        }
                    }
                }

            default:
                break
            }

            // Sleep 1.4s in 200ms slices so config changes / parent exit react rapidly.
            for _ in 0..<7 {
                usleep(200_000)
                if !isParentAlive(parentPid: parentPid, expectedPath: expectedParentPath) {
                    cleanupAndExit()
                }
                if readConfigIfChanged() { break }
            }
        }
    }
}
