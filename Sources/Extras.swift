import Foundation
import IOKit

// MARK: - Process Monitor (grouped apps, runs only while Popover is open)

struct AppUsage {
    let name: String
    let cpu: Double       // percentage (can exceed 100% across multiple cores)
    let ramBytes: Double
    let processCount: Int
}

struct ProcessSnapshot {
    var topCPU: [AppUsage] = []
    var topRAM: [AppUsage] = []
    var totalProcesses: Int = 0
}

final class ProcessMonitor {
    private let queue = DispatchQueue(label: "nanostats.procs", qos: .utility)
    private var inFlight = false

    func sampleAsync(completion: @escaping (ProcessSnapshot) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !inFlight else { return }
        inFlight = true
        queue.async {
            let snap = Self.collect()
            DispatchQueue.main.async {
                self.inFlight = false
                completion(snap)
            }
        }
    }

    private static func collect() -> ProcessSnapshot {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "%cpu,rss,comm"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return ProcessSnapshot() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        guard let text = String(data: data, encoding: .utf8) else { return ProcessSnapshot() }

        var grouped: [String: (cpu: Double, ram: Double, count: Int)] = [:]
        var totalProcs = 0

        for line in text.split(separator: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Parse "<cpu> <rss_kb> <command path...>"
            guard let sp1 = trimmed.firstIndex(where: { $0.isWhitespace }) else { continue }
            let cpuStr = trimmed[..<sp1]
            let rest1 = trimmed[sp1...].drop(while: { $0.isWhitespace })
            guard let sp2 = rest1.firstIndex(where: { $0.isWhitespace }) else { continue }
            let rssStr = rest1[..<sp2]
            let cmd = String(rest1[sp2...].drop(while: { $0.isWhitespace }))

            guard let cpuVal = Double(cpuStr), let rssKB = Double(rssStr), !cmd.isEmpty else { continue }
            totalProcs += 1

            let appName = normalizeAppName(cmd)
            var cur = grouped[appName] ?? (0, 0, 0)
            cur.cpu += cpuVal
            cur.ram += rssKB * 1024.0
            cur.count += 1
            grouped[appName] = cur
        }

        let all = grouped.map { AppUsage(name: $0.key, cpu: $0.value.cpu, ramBytes: $0.value.ram, processCount: $0.value.count) }
        let topCPU = Array(all.sorted { $0.cpu > $1.cpu }.prefix(6))
        let topRAM = Array(all.sorted { $0.ramBytes > $1.ramBytes }.prefix(6))
        return ProcessSnapshot(topCPU: topCPU, topRAM: topRAM, totalProcesses: totalProcs)
    }

    private static func normalizeAppName(_ path: String) -> String {
        // Prefer the outermost ".app" bundle name so helpers (Brave/Chrome/Electron/Xcode) group under the parent app.
        let parts = path.split(separator: "/")
        for part in parts {
            if part.hasSuffix(".app") {
                var base = String(part.dropLast(4))
                if let range = base.range(of: " Helper") {
                    base = String(base[..<range.lowerBound])
                }
                if !base.isEmpty { return base }
            }
        }
        var name = (path as NSString).lastPathComponent
        for suffix in [" Helper", " Networking", " Web Content", " Graphics and Media"] {
            if let r = name.range(of: suffix) {
                name = String(name[..<r.lowerBound])
            }
        }
        return name.isEmpty ? path : name
    }
}

// MARK: - Disk & Volumes Monitor

struct VolumeInfo {
    let name: String
    let path: String
    let totalBytes: Double
    let usedBytes: Double
    let freeBytes: Double
    let isInternal: Bool

    var usedFraction: Double {
        totalBytes > 0 ? min(1, max(0, usedBytes / totalBytes)) : 0
    }
}

struct DiskSnapshot {
    var readBytesPerSec: Double = 0
    var writeBytesPerSec: Double = 0
    var volumes: [VolumeInfo] = []
}

final class DiskMonitor {
    private var prevRead: UInt64 = 0
    private var prevWrite: UInt64 = 0
    private var prevTime: TimeInterval = 0
    private var cachedVolumes: [VolumeInfo] = []
    private var lastVolumesAt: Date = .distantPast

    func resetDelta() {
        prevTime = 0
        lastVolumesAt = .distantPast
    }

    /// Lightweight read/write throughput poll for menu bar (skips mountedVolumes scan).
    func sampleRates() -> (read: Double, write: Double) {
        let (rTotal, wTotal) = readBlockTotals()
        let now = ProcessInfo.processInfo.systemUptime
        var rRate = 0.0, wRate = 0.0
        if prevTime > 0 {
            let dt = now - prevTime
            if dt > 0 {
                if rTotal >= prevRead { rRate = Double(rTotal - prevRead) / dt }
                if wTotal >= prevWrite { wRate = Double(wTotal - prevWrite) / dt }
            }
        }
        prevRead = rTotal
        prevWrite = wTotal
        prevTime = now
        return (rRate, wRate)
    }

    func sample() -> DiskSnapshot {
        let (rRate, wRate) = sampleRates()

        if cachedVolumes.isEmpty || Date().timeIntervalSince(lastVolumesAt) >= 10 {
            cachedVolumes = mountedVolumes()
            lastVolumesAt = Date()
        }

        return DiskSnapshot(readBytesPerSec: rRate, writeBytesPerSec: wRate, volumes: cachedVolumes)
    }

    private func readBlockTotals() -> (read: UInt64, write: UInt64) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iter) }

        var totalR: UInt64 = 0, totalW: UInt64 = 0
        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }
            if let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let r = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value { totalR &+= r }
                if let w = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value { totalW &+= w }
            }
        }
        return (totalR, totalW)
    }

    private func mountedVolumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeIsInternalKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return []
        }

        var list: [VolumeInfo] = []
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  let totalInt = vals.volumeTotalCapacity, totalInt >= 1_000_000_000 else { continue }
            let total = Double(totalInt)
            let free = max(0, Double(vals.volumeAvailableCapacity ?? 0))
            let used = max(0, total - free)
            let name = vals.volumeName ?? url.lastPathComponent
            let isInternal = vals.volumeIsInternal ?? (url.path == "/")
            list.append(VolumeInfo(name: name, path: url.path, totalBytes: total, usedBytes: used, freeBytes: free, isInternal: isInternal))
        }

        return list.sorted { a, b in
            if a.path == "/" { return true }
            if b.path == "/" { return false }
            if a.isInternal != b.isInternal { return a.isInternal }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

// MARK: - Bluetooth Devices Monitor

struct BluetoothDeviceInfo {
    let name: String
    let category: String
    let connected: Bool
    let batteryMain: Int?
    let batteryLeft: Int?
    let batteryRight: Int?
    let batteryCase: Int?

    var symbolName: String {
        let low = category.lowercased() + " " + name.lowercased()
        if low.contains("airpods") { return "airpodspro" }
        if low.contains("headphone") || low.contains("beats") || low.contains("audio") { return "headphones" }
        if low.contains("keyboard") { return "keyboard" }
        if low.contains("mouse") { return "computermouse" }
        if low.contains("trackpad") { return "rectangle.and.hand.point.up.left.filled" }
        if low.contains("gamepad") || low.contains("controller") { return "gamecontroller" }
        return "wave.3.right"
    }
}

final class BluetoothMonitor {
    private let queue = DispatchQueue(label: "nanostats.bluetooth", qos: .utility)
    private var inFlight = false
    private var lastFetch = Date.distantPast
    private var cached: [BluetoothDeviceInfo] = []

    func sampleAsync(force: Bool = false, completion: @escaping ([BluetoothDeviceInfo]) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        let snapshot = cached
        if (!force && Date().timeIntervalSince(lastFetch) < 15) || inFlight {
            queue.async {
                let merged = self.mergeHID(snapshot)
                DispatchQueue.main.async { completion(merged) }
            }
            return
        }
        inFlight = true
        queue.async {
            let devs = Self.fetchBluetoothDevices()
            let merged = self.mergeHID(devs)
            DispatchQueue.main.async {
                self.cached = devs
                self.lastFetch = Date()
                self.inFlight = false
                completion(merged)
            }
        }
    }

    private func mergeHID(_ base: [BluetoothDeviceInfo]) -> [BluetoothDeviceInfo] {
        let hid = Self.readHIDBatteries()
        guard !hid.isEmpty else { return base }
        if base.isEmpty {
            return hid.map { BluetoothDeviceInfo(name: $0.key, category: "HID", connected: true, batteryMain: $0.value, batteryLeft: nil, batteryRight: nil, batteryCase: nil) }
        }
        return base.map { dev in
            if dev.batteryMain == nil, let pct = hid[dev.name] {
                return BluetoothDeviceInfo(name: dev.name, category: dev.category, connected: dev.connected,
                                           batteryMain: pct, batteryLeft: dev.batteryLeft, batteryRight: dev.batteryRight, batteryCase: dev.batteryCase)
            }
            return dev
        }
    }

    private static func readHIDBatteries() -> [String: Int] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iter) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(iter) }

        var out: [String: Int] = [:]
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            guard let name = IORegistryEntryCreateCFProperty(svc, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                  let pct = (IORegistryEntryCreateCFProperty(svc, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue else {
                continue
            }
            if pct >= 0 && pct <= 100 {
                out[name] = pct
            }
        }
        return out
    }

    private static func fetchBluetoothDevices() -> [BluetoothDeviceInfo] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["SPBluetoothDataType"] as? [[String: Any]],
              let first = arr.first else {
            return []
        }

        var devices: [BluetoothDeviceInfo] = []
        if let connected = first["device_connected"] as? [[String: Any]] {
            for entry in connected {
                for (name, rawProps) in entry {
                    guard let props = rawProps as? [String: Any] else { continue }
                    let cat = (props["device_minorType"] as? String) ?? "Device"
                    devices.append(BluetoothDeviceInfo(
                        name: name,
                        category: cat,
                        connected: true,
                        batteryMain: parsePercent(props["device_batteryLevelMain"]),
                        batteryLeft: parsePercent(props["device_batteryLevelLeft"]),
                        batteryRight: parsePercent(props["device_batteryLevelRight"]),
                        batteryCase: parsePercent(props["device_batteryLevelCase"])
                    ))
                }
            }
        }
        return devices.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func parsePercent(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String {
            let digits = s.filter { $0.isNumber }
            return Int(digits)
        }
        return nil
    }
}
