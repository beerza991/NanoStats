import Foundation

struct FanInfo {
    let index: Int
    let rpm: Int
    let minRpm: Int
    let maxRpm: Int
    let mode: Int       // 0 = Auto, 1 = Manual, 3 = System
    let targetRpm: Int

    var isManual: Bool { mode == 1 }

    var fraction: Double {
        maxRpm > 0 ? min(1, max(0, Double(rpm) / Double(maxRpm))) : 0
    }
}

struct ThermalInfo {
    var cpuC: Double?
    var gpuC: Double?
    var ssdC: Double?
    var batteryC: Double?
    var fans: [FanInfo] = []
    var fanTestUnlocked = false

    var maxFanRPM: Int? { fans.map(\.rpm).max() }
    var hottestC: Double? { [cpuC, gpuC].compactMap { $0 }.max() }
    var isManualFanMode: Bool { fanTestUnlocked || fans.contains { $0.isManual } }
}

final class ThermalMonitor {
    private let smc = SMC()
    private let sensors: SMCSensorMap

    init() {
        sensors = SMCSensorMap(smc: smc)
    }

    func sample(detailed: Bool = true, readCPU: Bool = true, readGPU: Bool = true, readFans: Bool = true) -> ThermalInfo {
        guard let smc = smc else { return ThermalInfo() }
        var info = ThermalInfo()

        if detailed || readCPU {
            info.cpuC = sensors.readCPU(smc: smc)
        }

        if detailed || readGPU {
            info.gpuC = sensors.readGPU(smc: smc)
        }

        if detailed {
            info.ssdC = sensors.readSSD(smc: smc)
            info.batteryC = sensors.readBattery(smc: smc)
            if sensors.hasFtst {
                info.fanTestUnlocked = Int((smc.read("Ftst") ?? 0).rounded()) == 1
            }
        }

        if (detailed || readFans), sensors.fanCount > 0 {
            var fans: [FanInfo] = []
            fans.reserveCapacity(sensors.fanCount)
            for i in 0..<sensors.fanCount {
                let rpm = max(0, Int((smc.read("F\(i)Ac") ?? 0).rounded()))
                let mode = detailed ? Int((smc.read("F\(i)Md") ?? 0).rounded()) : 0
                let target = detailed ? max(0, Int((smc.read("F\(i)Tg") ?? 0).rounded())) : 0
                let lim = sensors.fanLimits[i]
                fans.append(FanInfo(index: i, rpm: rpm, minRpm: lim.min, maxRpm: lim.max, mode: mode, targetRpm: target))
            }
            info.fans = fans
        }

        return info
    }
}

// MARK: - Fan Curve Config & Controller

struct FanCurveConfig: Codable, Equatable {
    var sensor: String        // "cpu", "gpu", "max"
    var startTemp: Double
    var maxTemp: Double
    var minRpm: Int           // 0 = hardware min
    var maxRpm: Int           // 0 = hardware max
    var silentBelowStart: Bool

    static let quiet    = FanCurveConfig(sensor: "cpu", startTemp: 65, maxTemp: 92, minRpm: 0, maxRpm: 0, silentBelowStart: true)
    static let balanced = FanCurveConfig(sensor: "cpu", startTemp: 55, maxTemp: 85, minRpm: 0, maxRpm: 0, silentBelowStart: true)
    static let cool     = FanCurveConfig(sensor: "cpu", startTemp: 48, maxTemp: 78, minRpm: 0, maxRpm: 0, silentBelowStart: false)
    static let gaming   = FanCurveConfig(sensor: "max", startTemp: 45, maxTemp: 75, minRpm: 0, maxRpm: 0, silentBelowStart: false)

    func expectedRPM(forTemp temp: Double, hwMin: Int, hwMax: Int) -> Int {
        let minR = minRpm > 0 ? min(hwMax, max(hwMin, minRpm)) : hwMin
        let maxR = maxRpm > 0 ? min(hwMax, max(minR, maxRpm)) : hwMax
        if temp >= 95.0 { return hwMax }
        if silentBelowStart && temp < startTemp { return 0 }
        let frac = min(1.0, max(0.0, (temp - startTemp) / max(5.0, maxTemp - startTemp)))
        let raw = Double(minR) + Double(maxR - minR) * frac
        return min(maxR, max(minR, Int((raw / 50.0).rounded() * 50.0)))
    }
}

private struct DaemonControlFile: Codable {
    var mode: String
    var sensor: String?
    var startTemp: Double?
    var maxTemp: Double?
    var minRpm: Int?
    var maxRpm: Int?
    var silentBelowStart: Bool?
    var manualTargets: [String: Int]?
}

final class FanController {
    enum FanError: LocalizedError {
        case busy
        case helperMissing
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .busy: return "Another fan update is in progress"
            case .helperMissing: return "NanoStatsFan helper binary not found in app bundle"
            case .cancelled: return "Administrator authentication cancelled"
            case .failed(let msg): return msg
            }
        }
    }

    private let queue = DispatchQueue(label: "nanostats.fanctrl", qos: .userInitiated)
    private(set) var isBusy = false
    private(set) var activeCurve: FanCurveConfig?
    var isCurveActive: Bool { activeCurve != nil && isDaemonAlive() }

    private var supportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/NanoStats", isDirectory: true)
    }
    private var configURL: URL { supportDir.appendingPathComponent("fan_curve.json") }
    private var pidURL: URL { supportDir.appendingPathComponent("fan_daemon.pid") }

    private func helperPath() -> String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/NanoStatsFan").path
    }

    func isDaemonAlive() -> Bool {
        guard let str = try? String(contentsOf: pidURL, encoding: .utf8),
              let pid = Int32(str.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1 else {
            return false
        }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    func applyCurve(_ cfg: FanCurveConfig, completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else {
            completion(.failure(FanError.busy))
            return
        }
        let payload = DaemonControlFile(
            mode: "curve",
            sensor: cfg.sensor,
            startTemp: cfg.startTemp,
            maxTemp: cfg.maxTemp,
            minRpm: cfg.minRpm,
            maxRpm: cfg.maxRpm,
            silentBelowStart: cfg.silentBelowStart,
            manualTargets: nil
        )
        guard writeConfig(payload) else {
            completion(.failure(FanError.failed("Could not write fan curve configuration")))
            return
        }

        if isDaemonAlive() {
            activeCurve = cfg
            completion(.success("Curve updated live"))
            return
        }

        launchDaemon { [weak self] res in
            if case .success = res { self?.activeCurve = cfg }
            completion(res)
        }
    }

    func setAuto(completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else {
            completion(.failure(FanError.busy))
            return
        }
        activeCurve = nil
        if isDaemonAlive() {
            _ = writeConfig(DaemonControlFile(mode: "auto"))
            // Give daemon one slice to restore Auto cleanly; return immediately if alive.
            completion(.success("Auto mode restored"))
            return
        }
        runOneShot(arguments: "auto", completion: completion)
    }

    func setManual(targets: [(index: Int, rpm: Int)], completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else {
            completion(.failure(FanError.busy))
            return
        }
        guard !targets.isEmpty else {
            completion(.failure(FanError.failed("No fan targets provided")))
            return
        }
        activeCurve = nil
        if isDaemonAlive() {
            var dict: [String: Int] = [:]
            for t in targets { dict[String(max(0, t.index))] = max(0, t.rpm) }
            if writeConfig(DaemonControlFile(mode: "manual", manualTargets: dict)) {
                completion(.success("Manual fan speed updated"))
                return
            }
        }
        let argPairs = targets.map { "\(max(0, $0.index)) \(max(0, $0.rpm))" }.joined(separator: " ")
        runOneShot(arguments: "set \(argPairs)", completion: completion)
    }

    func stopDaemonOnExit() {
        activeCurve = nil
        guard isDaemonAlive() else { return }
        _ = writeConfig(DaemonControlFile(mode: "stop"))
    }

    private func writeConfig(_ cfg: DaemonControlFile) -> Bool {
        do {
            try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(cfg)
            try data.write(to: configURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func posixQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func launchDaemon(completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else { completion(.failure(FanError.busy)); return }
        let path = helperPath()
        guard FileManager.default.isExecutableFile(atPath: path) else {
            completion(.failure(FanError.helperMissing)); return
        }

        let parentPid = ProcessInfo.processInfo.processIdentifier
        let shellCmd = "\(Self.posixQuote(path)) daemon \(Self.posixQuote(configURL.path)) \(Self.posixQuote(pidURL.path)) \(parentPid) </dev/null >/dev/null 2>&1 &"
        let script = "do shell script \"\(Self.escapeAppleScript(shellCmd))\" with administrator privileges"

        isBusy = true
        queue.async {
            try? FileManager.default.removeItem(at: self.pidURL)
            let res = Self.runOsaScript(script)
            var finalRes = res
            if case .success = res {
                // Wait up to 2.0s for the background root daemon to write its PID file.
                var alive = false
                for _ in 0..<20 {
                    if self.isDaemonAlive() { alive = true; break }
                    usleep(100_000)
                }
                finalRes = alive ? .success("Temperature curve active") : .failure(FanError.failed("Fan curve daemon failed to start"))
            }
            DispatchQueue.main.async {
                self.isBusy = false
                completion(finalRes)
            }
        }
    }

    private func runOneShot(arguments: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else { completion(.failure(FanError.busy)); return }
        let path = helperPath()
        guard FileManager.default.isExecutableFile(atPath: path) else {
            completion(.failure(FanError.helperMissing)); return
        }

        let shellCmd = "\(Self.posixQuote(path)) \(arguments)"
        let script = "do shell script \"\(Self.escapeAppleScript(shellCmd))\" with administrator privileges"

        isBusy = true
        queue.async {
            let res = Self.runOsaScript(script)
            DispatchQueue.main.async {
                self.isBusy = false
                completion(res)
            }
        }
    }

    private static func runOsaScript(_ script: String) -> Result<String, Error> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            var outData = Data()
            var errData = Data()
            let group = DispatchGroup()
            let readQ = DispatchQueue.global(qos: .userInitiated)
            group.enter()
            readQ.async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
            group.enter()
            readQ.async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
            group.wait()
            proc.waitUntilExit()

            let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if proc.terminationStatus == 0 {
                return .success(outStr.isEmpty ? "OK" : outStr)
            } else if errStr.contains("-128") || errStr.lowercased().contains("user canceled") {
                return .failure(FanError.cancelled)
            } else {
                return .failure(FanError.failed(errStr.isEmpty ? "Helper exited with status \(proc.terminationStatus)" : errStr))
            }
        } catch {
            return .failure(error)
        }
    }
}
