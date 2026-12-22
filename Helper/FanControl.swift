import Foundation
import IOKit
import Darwin

@_silgen_name("proc_pidpath")
private func proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer, _ buffersize: UInt32) -> Int32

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

    static func restoreAuto(smc: SMC, fanCount: Int) -> (ok: Bool, error: String?) {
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

    static func applyManualTargets(smc: SMC, fanCount: Int, targets: [Int: Int]) -> (ok: Bool, clamped: [Int: Int], error: String?) {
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
        guard let smc = SMC() else {
            fail("AppleSMC service unavailable")
        }
        let fanCount = max(0, min(8, Int((smc.read("FNum") ?? 0).rounded())))

        switch cmd {
        case "status":
            let ftst = Int((smc.read("Ftst") ?? 0).rounded())
            let temps = SMCSensorMap(smc: smc)
            let cpuStr = temps.readCPU(smc: smc).map { String(format: "%.1f", $0) } ?? "nil"
            let gpuStr = temps.readGPU(smc: smc).map { String(format: "%.1f", $0) } ?? "nil"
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

    private static func runDaemon(smc: SMC, fanCount: Int, configPath: String, pidPath: String, parentPid: Int32) {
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
        let tempReader = SMCSensorMap(smc: smc)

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
                let cpu = tempReader.readCPU(smc: smc)
                let gpu = tempReader.readGPU(smc: smc)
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
