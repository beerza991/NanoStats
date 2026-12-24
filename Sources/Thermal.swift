import Foundation
import ServiceManagement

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

final class FanController {
    enum FanError: LocalizedError {
        case busy
        case requiresApproval
        case notRegistered
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .busy:
                return "Another fan update is in progress"
            case .requiresApproval:
                return "Enable NanoStats Fan Helper in System Settings → General → Login Items, then try again."
            case .notRegistered:
                return "Fan helper daemon is not registered."
            case .failed(let msg):
                return msg
            }
        }
    }

    private let queue = DispatchQueue(label: "nanostats.fanctrl", qos: .userInitiated)
    private let service = SMAppService.daemon(plistName: FanXPCConstants.daemonPlistName)
    private var connection: NSXPCConnection?

    private(set) var isBusy = false
    private(set) var activeCurve: FanCurveConfig?
    var isCurveActive: Bool { activeCurve != nil && isDaemonAlive() }

    func isDaemonAlive() -> Bool {
        service.status == .enabled
    }

    func registerDaemon(completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async {
            do {
                switch self.service.status {
                case .enabled:
                    DispatchQueue.main.async { completion(.success(())) }
                case .requiresApproval:
                    SMAppService.openSystemSettingsLoginItems()
                    DispatchQueue.main.async { completion(.failure(FanError.requiresApproval)) }
                case .notRegistered, .notFound:
                    try self.service.register()
                    if self.service.status == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                        DispatchQueue.main.async { completion(.failure(FanError.requiresApproval)) }
                    } else {
                        DispatchQueue.main.async { completion(.success(())) }
                    }
                @unknown default:
                    try self.service.register()
                    DispatchQueue.main.async { completion(.success(())) }
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(FanError.failed(error.localizedDescription))) }
            }
        }
    }

    func applyCurve(_ cfg: FanCurveConfig, completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else { completion(.failure(FanError.busy)); return }
        let payload = FanCurvePayload(
            sensor: cfg.sensor,
            startTemp: cfg.startTemp,
            maxTemp: cfg.maxTemp,
            minRpm: cfg.minRpm,
            maxRpm: cfg.maxRpm,
            silentBelowStart: cfg.silentBelowStart
        )
        guard let data = try? JSONEncoder().encode(payload) else {
            completion(.failure(FanError.failed("Failed to encode fan curve")))
            return
        }

        performXPC(completion: completion) { proxy, done in
            proxy.applyCurve(configData: data) { [weak self] ok, err in
                if ok { self?.activeCurve = cfg }
                done(ok ? .success("Temperature curve active") : .failure(FanError.failed(err ?? "Failed to apply curve")))
            }
        }
    }

    func setAuto(completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else { completion(.failure(FanError.busy)); return }
        activeCurve = nil
        performXPC(completion: completion) { proxy, done in
            proxy.setAuto { ok, err in
                done(ok ? .success("Auto mode restored") : .failure(FanError.failed(err ?? "Failed to restore Auto")))
            }
        }
    }

    func setManual(targets: [(index: Int, rpm: Int)], completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else { completion(.failure(FanError.busy)); return }
        guard !targets.isEmpty else { completion(.failure(FanError.failed("No fan targets provided"))); return }
        activeCurve = nil

        var dict: [String: Int] = [:]
        for t in targets { dict[String(max(0, t.index))] = max(0, t.rpm) }
        performXPC(completion: completion) { proxy, done in
            proxy.setManual(targets: dict as NSDictionary) { ok, err in
                done(ok ? .success("Manual fan speed updated") : .failure(FanError.failed(err ?? "Failed to set manual speed")))
            }
        }
    }

    func stopDaemonOnExit() {
        activeCurve = nil
        guard let conn = connection else { return }
        let sem = DispatchSemaphore(value: 0)
        let proxy = conn.remoteObjectProxyWithErrorHandler { _ in sem.signal() } as? FanXPCProtocol
        proxy?.stopAndRestore { _, _ in sem.signal() }
        _ = sem.wait(timeout: .now() + 0.8)
        conn.invalidate()
        connection = nil
    }

    // MARK: Internal XPC Helper

    private func getConnection() -> NSXPCConnection {
        if let existing = connection { return existing }
        let conn = NSXPCConnection(machServiceName: FanXPCConstants.machServiceName, options: .privileged)
        conn.remoteObjectInterface = NSXPCInterface(with: FanXPCProtocol.self)
        conn.invalidationHandler = { [weak self] in
            self?.queue.async { self?.connection = nil }
        }
        conn.resume()
        connection = conn
        return conn
    }

    private func performXPC(
        completion: @escaping (Result<String, Error>) -> Void,
        body: @escaping (FanXPCProtocol, @escaping (Result<String, Error>) -> Void) -> Void
    ) {
        isBusy = true
        registerDaemon { [weak self] regRes in
            guard let self = self else { return }
            if case .failure(let err) = regRes {
                self.isBusy = false
                completion(.failure(err))
                return
            }

            self.queue.async {
                var finished = false
                let finish: (Result<String, Error>) -> Void = { res in
                    self.queue.async {
                        guard !finished else { return }
                        finished = true
                        DispatchQueue.main.async {
                            self.isBusy = false
                            completion(res)
                        }
                    }
                }

                let conn = self.getConnection()
                guard let proxy = conn.remoteObjectProxyWithErrorHandler({ err in
                    finish(.failure(FanError.failed("XPC error: \(err.localizedDescription)")))
                }) as? FanXPCProtocol else {
                    finish(.failure(FanError.failed("XPC proxy unavailable")))
                    return
                }
                body(proxy, finish)
            }
        }
    }
}
