import Foundation
import IOKit
import Darwin

// MARK: - XPC Fan Daemon Engine

final class FanDaemonEngine: NSObject, FanXPCProtocol {
    private enum Mode {
        case auto
        case manual([Int: Int])
        case curve(FanCurvePayload)
    }

    private let smc: SMC
    private let fanCount: Int
    private let hwLimits: [(min: Int, max: Int)]
    private let tempReader: SMCSensorMap
    private let queue = DispatchQueue(label: "nanostats.fan.engine", qos: .userInitiated)

    private var timer: DispatchSourceTimer?
    private var mode: Mode = .auto
    private var tempHist: [Double] = []
    private var curveEngaged = false
    private var lastWrittenTargets: [Int: Int] = [:]
    private var lastManualSig = ""

    init(smc: SMC, fanCount: Int) {
        self.smc = smc
        self.fanCount = fanCount
        var limits: [(Int, Int)] = []
        for i in 0..<fanCount {
            let mn = max(800, Int((smc.read("F\(i)Mn") ?? 1000).rounded()))
            let mx = max(mn, Int((smc.read("F\(i)Mx") ?? 6500).rounded()))
            limits.append((mn, mx))
        }
        self.hwLimits = limits
        self.tempReader = SMCSensorMap(smc: smc)
        super.init()
    }

    func startLoop() {
        queue.async {
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 1.4, repeating: 1.4, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            self.timer = t
        }
    }

    func restoreAutoSync() {
        queue.sync {
            self.mode = .auto
            self.curveEngaged = false
            self.lastWrittenTargets = [:]
            self.lastManualSig = ""
            self.tempHist.removeAll()
            _ = FanControlCLI.restoreAuto(smc: self.smc, fanCount: self.fanCount)
        }
    }

    // MARK: FanXPCProtocol

    func getStatus(reply: @escaping (NSDictionary?, String?) -> Void) {
        queue.async {
            var dict: [String: Any] = [
                "ftst": Int((self.smc.read("Ftst") ?? 0).rounded()),
                "fans": self.fanCount,
            ]
            if let cpu = self.tempReader.readCPU(smc: self.smc) { dict["cpu"] = cpu }
            if let gpu = self.tempReader.readGPU(smc: self.smc) { dict["gpu"] = gpu }
            switch self.mode {
            case .auto:   dict["mode"] = "auto"
            case .manual: dict["mode"] = "manual"
            case .curve:  dict["mode"] = "curve"
            }
            reply(dict as NSDictionary, nil)
        }
    }

    func setAuto(reply: @escaping (Bool, String?) -> Void) {
        queue.async {
            self.mode = .auto
            self.curveEngaged = false
            self.lastWrittenTargets = [:]
            self.lastManualSig = ""
            self.tempHist.removeAll()
            let res = FanControlCLI.restoreAuto(smc: self.smc, fanCount: self.fanCount)
            reply(res.ok, res.error)
        }
    }

    func setManual(targets: NSDictionary, reply: @escaping (Bool, String?) -> Void) {
        queue.async {
            var parsed: [Int: Int] = [:]
            for (k, v) in targets {
                let idx: Int?
                if let ks = k as? String { idx = Int(ks) }
                else if let kn = k as? NSNumber { idx = kn.intValue }
                else { idx = nil }
                if let i = idx, i >= 0, i < self.fanCount, let rpm = (v as? NSNumber)?.intValue {
                    parsed[i] = rpm
                }
            }
            guard !parsed.isEmpty else {
                reply(false, "No valid fan targets")
                return
            }
            let res = FanControlCLI.applyManualTargets(
                smc: self.smc, fanCount: self.fanCount, targets: parsed, restoreOnFailure: true
            )
            if res.ok {
                self.mode = .manual(res.clamped)
                self.lastWrittenTargets = res.clamped
                self.lastManualSig = res.clamped.keys.sorted().map { "\($0):\(res.clamped[$0]!)" }.joined(separator: ",")
                self.curveEngaged = true
            } else {
                self.mode = .auto
                self.lastWrittenTargets = [:]
                self.lastManualSig = ""
                self.curveEngaged = false
            }
            reply(res.ok, res.error)
        }
    }

    func applyCurve(configData: Data, reply: @escaping (Bool, String?) -> Void) {
        queue.async {
            guard let cfg = try? JSONDecoder().decode(FanCurvePayload.self, from: configData) else {
                reply(false, "Invalid curve configuration payload")
                return
            }
            self.mode = .curve(cfg)
            self.lastManualSig = ""
            self.applyCurveStep(cfg, forceWrite: true)
            reply(true, nil)
        }
    }

    func stopAndRestore(reply: @escaping (Bool, String?) -> Void) {
        setAuto(reply: reply)
    }

    // MARK: Periodic Control Loop

    private func tick() {
        switch mode {
        case .auto:
            break
        case .manual(let targets):
            let sig = targets.keys.sorted().map { "\($0):\(targets[$0]!)" }.joined(separator: ",")
            let drifted = targets.keys.contains { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
            if sig != lastManualSig || drifted {
                let res = FanControlCLI.applyManualTargets(smc: smc, fanCount: fanCount, targets: targets, restoreOnFailure: false)
                if res.ok {
                    lastManualSig = sig
                    lastWrittenTargets = res.clamped
                    curveEngaged = true
                }
            }
        case .curve(let cfg):
            applyCurveStep(cfg, forceWrite: false)
        }
    }

    private func applyCurveStep(_ cfg: FanCurvePayload, forceWrite: Bool) {
        let cpu = tempReader.readCPU(smc: smc)
        let gpu = tempReader.readGPU(smc: smc)
        let rawTemp: Double?
        switch cfg.sensor {
        case "gpu": rawTemp = gpu ?? cpu
        case "max": rawTemp = [cpu, gpu].compactMap { $0 }.max()
        default:    rawTemp = cpu ?? gpu
        }
        guard let rt = rawTemp else { return }

        tempHist.append(rt)
        if tempHist.count > 3 { tempHist.removeFirst() }
        let smoothTemp = tempHist.reduce(0, +) / Double(tempHist.count)

        let startT = min(85, max(35, cfg.startTemp))
        let maxT = min(95, max(startT + 5, cfg.maxTemp))

        // Emergency thermal override at >= 95°C
        if smoothTemp >= 95.0 {
            var emergency: [Int: Int] = [:]
            for i in 0..<fanCount { emergency[i] = hwLimits[i].max }
            let drifted = (0..<fanCount).contains { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
            let needsWrite = forceWrite || !curveEngaged || emergency.contains { abs($0.value - (lastWrittenTargets[$0.key] ?? -1)) >= 50 } || drifted
            if needsWrite {
                let res = FanControlCLI.applyManualTargets(smc: smc, fanCount: fanCount, targets: emergency, restoreOnFailure: false)
                if res.ok { curveEngaged = true; lastWrittenTargets = res.clamped }
            }
            return
        }

        // Hysteresis below Start Temp
        if cfg.silentBelowStart && ((!curveEngaged && smoothTemp < startT) || (curveEngaged && smoothTemp <= startT - 4.0)) {
            if curveEngaged || Int((smc.read("Ftst") ?? 0).rounded()) == 1 {
                _ = FanControlCLI.restoreAuto(smc: smc, fanCount: fanCount)
                curveEngaged = false
                lastWrittenTargets = [:]
            }
            return
        }

        let frac = min(1.0, max(0.0, (smoothTemp - startT) / max(5.0, maxT - startT)))
        var desired: [Int: Int] = [:]
        for i in 0..<fanCount {
            let hw = hwLimits[i]
            let minR = cfg.minRpm > 0 ? min(hw.max, max(hw.min, cfg.minRpm)) : hw.min
            let maxR = cfg.maxRpm > 0 ? min(hw.max, max(minR, cfg.maxRpm)) : hw.max
            let raw = Double(minR) + Double(maxR - minR) * frac
            desired[i] = min(maxR, max(minR, Int((raw / 50.0).rounded() * 50.0)))
        }

        let drifted = (0..<fanCount).contains { Int((smc.read("F\($0)Md") ?? -1).rounded()) != 1 }
        let changedEnough = desired.contains { abs($0.value - (lastWrittenTargets[$0.key] ?? -9999)) >= 75 }
        if forceWrite || !curveEngaged || drifted || changedEnough {
            let res = FanControlCLI.applyManualTargets(smc: smc, fanCount: fanCount, targets: desired, restoreOnFailure: false)
            if res.ok {
                curveEngaged = true
                lastWrittenTargets = res.clamped
            }
        }
    }
}

final class FanXPCDelegate: NSObject, NSXPCListenerDelegate {
    private let engine: FanDaemonEngine
    private let clientLock = NSLock()
    private var activeClients = 0

    init(engine: FanDaemonEngine) {
        self.engine = engine
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        // Validate peer code signing requirement against audit token (macOS 13+).
        // Note: For Developer ID builds, tighten to:
        // "identifier \"\(FanXPCConstants.clientBundleID)\" and anchor apple generic and certificate leaf[subject.OU] = \"<TEAM_ID>\""
        newConnection.setCodeSigningRequirement("identifier \"\(FanXPCConstants.clientBundleID)\"")

        newConnection.exportedInterface = NSXPCInterface(with: FanXPCProtocol.self)
        newConnection.exportedObject = engine

        clientLock.lock()
        activeClients += 1
        clientLock.unlock()

        newConnection.invalidationHandler = { [weak self] in
            guard let self = self else { return }
            self.clientLock.lock()
            self.activeClients = max(0, self.activeClients - 1)
            let remaining = self.activeClients
            self.clientLock.unlock()
            if remaining == 0 {
                self.engine.restoreAutoSync()
            }
        }

        newConnection.resume()
        return true
    }
}

// MARK: - CLI & XPC Entry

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

    static func applyManualTargets(
        smc: SMC,
        fanCount: Int,
        targets: [Int: Int],
        restoreOnFailure: Bool = true
    ) -> (ok: Bool, clamped: [Int: Int], error: String?) {
        var clamped: [Int: Int] = [:]
        for (i, rpm) in targets where i >= 0 && i < fanCount {
            let mn = max(800, Int((smc.read("F\(i)Mn") ?? 1000).rounded()))
            let mx = max(mn, Int((smc.read("F\(i)Mx") ?? 6500).rounded()))
            clamped[i] = min(mx, max(mn, rpm))
        }
        guard !clamped.isEmpty else { return (false, [:], "No valid fan targets") }

        let orderedFans = clamped.keys.sorted()
        let hasFtst = smc.exists("Ftst")

        if hasFtst && Int((smc.read("Ftst") ?? 0).rounded()) != 1 {
            let unlock = smc.write("Ftst", value: 1)
            if !unlock.ok {
                return (false, clamped, unlock.error ?? "Failed to unlock SMC thermal override (Ftst)")
            }
            // Give thermalmonitord time to yield control on Apple Silicon
            usleep(250_000)
        }

        func isFanSettled(_ i: Int, rpm: Int) -> Bool {
            let curMode = Int((smc.read("F\(i)Md") ?? -1).rounded())
            let curTarget = Int((smc.read("F\(i)Tg") ?? -1).rounded())
            return curMode == 1 && abs(curTarget - rpm) <= 120
        }

        var lastErr: String?
        let maxAttempts = 40
        for attempt in 0..<maxAttempts {
            if hasFtst && Int((smc.read("Ftst") ?? 0).rounded()) != 1 {
                _ = smc.write("Ftst", value: 1)
                usleep(50_000)
            }

            var writesOk = true
            for i in orderedFans {
                let rpm = clamped[i]!
                if isFanSettled(i, rpm: rpm) { continue }

                let curMode = Int((smc.read("F\(i)Md") ?? -1).rounded())
                if curMode != 1 {
                    let rm = smc.write("F\(i)Md", value: 1)
                    if !rm.ok {
                        writesOk = false
                        lastErr = rm.error
                        usleep(15_000)
                        continue // Don't write target while mode is rejected
                    }
                    usleep(15_000)
                }

                let rt = smc.write("F\(i)Tg", value: Double(rpm))
                if !rt.ok {
                    writesOk = false
                    lastErr = rt.error
                }
                usleep(15_000)
            }

            if writesOk && orderedFans.allSatisfy({ isFanSettled($0, rpm: clamped[$0]!) }) {
                return (true, clamped, nil)
            }

            if attempt < maxAttempts - 1 { usleep(120_000) }
        }

        if restoreOnFailure {
            _ = restoreAuto(smc: smc, fanCount: fanCount)
        }
        return (false, clamped, lastErr ?? "SMC did not retain manual fan target")
    }

    private static func runXPCServer(smc: SMC, fanCount: Int) -> Never {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let engine = FanDaemonEngine(smc: smc, fanCount: fanCount)
        engine.startLoop()

        let sigQueue = DispatchQueue(label: "nanostats.fan.signals", qos: .userInitiated)
        let shutdown: () -> Never = {
            engine.restoreAutoSync()
            exit(0)
        }
        let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
        sigTerm.setEventHandler { shutdown() }
        sigTerm.resume()
        let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
        sigInt.setEventHandler { shutdown() }
        sigInt.resume()

        let delegate = FanXPCDelegate(engine: engine)
        let listener = NSXPCListener(machServiceName: FanXPCConstants.machServiceName)
        listener.delegate = delegate
        listener.resume()

        dispatchMain()
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let smc = SMC() else { fail("AppleSMC service unavailable") }
        let fanCount = max(0, min(8, Int((smc.read("FNum") ?? 0).rounded())))

        // Launchd with BundleProgram invokes with no args (or --xpc if ProgramArguments is used)
        if args.isEmpty || args.first == "--xpc" {
            guard fanCount > 0 else { fail("No fans found on this Mac") }
            runXPCServer(smc: smc, fanCount: fanCount)
        }

        switch args[0] {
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

        default:
            fail("Unknown command '\(args[0])'. Usage: NanoStatsFan [--xpc | status | auto | set ...]")
        }
    }
}
