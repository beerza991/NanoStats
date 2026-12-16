import Foundation
import IOKit
import AppKit

// libproc isn't exposed to Swift without a bridging header.
@_silgen_name("proc_name")
private func proc_name(_ pid: Int32, _ buffer: UnsafeMutablePointer<CChar>, _ size: UInt32) -> Int32

enum GPUKind {
    case appleSilicon
    case integrated
    case discrete
}

struct GPUInfo {
    let id: UInt64
    let name: String
    let coreCount: Int?
    let kind: GPUKind
    let poweredOn: Bool
    let utilization: Double          // 0...1 (Device Utilization)
    let rendererUtilization: Double? // 0...1 (Apple Silicon Renderer)
    let tilerUtilization: Double?    // 0...1 (Apple Silicon Tiler)
    let inUseMemoryBytes: Double?    // Unified / VRAM bytes currently in use
    let lastPID: Int32?
    let lastApp: String?

    var isAppleSilicon: Bool { kind == .appleSilicon }
    var isIntegrated: Bool { kind != .discrete }

    var displayName: String {
        if let c = coreCount, c > 0 { return "\(name) (\(c)-core)" }
        return name
    }

    var shortName: String {
        switch kind {
        case .appleSilicon:
            return name.replacingOccurrences(of: "Apple ", with: "")
        case .integrated:
            return "Intel"
        case .discrete:
            return (name.contains("AMD") || name.contains("Radeon")) ? "AMD" : "dGPU"
        }
    }
}

final class GPUMonitor {
    private var metaCache: [UInt64: (name: String, cores: Int?, kind: GPUKind)] = [:]
    private var appCache: [Int32: String] = [:]

    private static func ioProp(_ service: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    func sample(detailed: Bool = true) -> [GPUInfo] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }

        var result: [GPUInfo] = []
        var seen = Set<UInt64>()
        let multiGPU = metaCache.count > 1

        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            guard !seen.contains(entryID) else { continue }
            seen.insert(entryID)

            let meta = metadata(service, id: entryID)
            let stats = Self.ioProp(service, "PerformanceStatistics") as? [String: Any] ?? [:]

            var poweredOff = false
            var pid: Int32?
            if detailed || multiGPU || meta.kind != .appleSilicon {
                let agc = Self.ioProp(service, "AGCInfo") as? [String: Any] ?? [:]
                poweredOff = (agc["poweredOffByAGC"] as? Bool) ?? false
                if detailed, let p = agc["fLastSubmissionPID"] as? NSNumber, p.int32Value > 0 {
                    pid = p.int32Value
                }
            }

            var util = 0.0
            for key in ["Device Utilization %", "GPU Activity(%)", "Device Utilization % at cur p-state"] {
                if let v = stats[key] as? NSNumber { util = v.doubleValue / 100.0; break }
            }
            if poweredOff { util = 0 }

            let rendererUtil = detailed ? (stats["Renderer Utilization %"] as? NSNumber).map { min(1, max(0, $0.doubleValue / 100.0)) } : nil
            let tilerUtil = detailed ? (stats["Tiler Utilization %"] as? NSNumber).map { min(1, max(0, $0.doubleValue / 100.0)) } : nil

            var memBytes: Double?
            for key in ["In use system memory", "vramUsedBytes"] {
                if let v = stats[key] as? NSNumber, v.doubleValue > 0 {
                    memBytes = v.doubleValue
                    break
                }
            }

            result.append(GPUInfo(
                id: entryID,
                name: meta.name,
                coreCount: meta.cores,
                kind: meta.kind,
                poweredOn: !poweredOff,
                utilization: min(1, max(0, util)),
                rendererUtilization: poweredOff ? nil : rendererUtil,
                tilerUtilization: poweredOff ? nil : tilerUtil,
                inUseMemoryBytes: poweredOff ? nil : memBytes,
                lastPID: pid,
                lastApp: pid.map(appName)
            ))
        }

        // Apple Silicon / Integrated first, then discrete
        return result.sorted { $0.isIntegrated && !$1.isIntegrated }
    }

    private func metadata(_ service: io_object_t, id: UInt64) -> (name: String, cores: Int?, kind: GPUKind) {
        if let cached = metaCache[id] { return cached }

        let cls = Self.ioProp(service, "IOClass") as? String ?? ""
        let provider = Self.ioProp(service, "IOProviderClass") as? String ?? ""
        let isAppleGPU = cls.hasPrefix("AGX") || provider == "AppleARMIODevice"
        let isIntelGPU = !isAppleGPU && cls.lowercased().contains("intel")
        let fallback = isAppleGPU ? "Apple GPU" : (isIntelGPU ? "Intel Graphics" : cls)

        var name: String?
        if let s = Self.ioProp(service, "model") as? String, !s.isEmpty {
            name = s
        } else if let d = Self.ioProp(service, "model") as? Data, let s = String(data: d, encoding: .utf8) {
            name = s.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces))
        } else {
            let opts = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            if let v = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "model" as CFString, kCFAllocatorDefault, opts) {
                if let d = v as? Data, let s = String(data: d, encoding: .utf8) {
                    name = s.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces))
                } else if let s = v as? String {
                    name = s
                }
            }
        }

        let resolvedName = (name?.isEmpty == false ? name! : fallback)
        let kind: GPUKind
        if isAppleGPU || resolvedName.hasPrefix("Apple") {
            kind = .appleSilicon
        } else if isIntelGPU || resolvedName.lowercased().contains("intel") {
            kind = .integrated
        } else {
            kind = .discrete
        }

        var cores: Int?
        if let c = (Self.ioProp(service, "gpu-core-count") as? NSNumber)?.intValue, c > 0 {
            cores = c
        }

        let resolved = (resolvedName, cores, kind)
        metaCache[id] = resolved
        return resolved
    }

    private func appName(_ pid: Int32) -> String {
        if let n = appCache[pid] { return n }
        var name = NSRunningApplication(processIdentifier: pid)?.localizedName
        if name == nil {
            var buf = [CChar](repeating: 0, count: 256)
            if proc_name(pid, &buf, UInt32(buf.count)) > 0 { name = String(cString: buf) }
        }
        let n = name ?? "PID \(pid)"
        if appCache.count > 200 { appCache.removeAll() }
        appCache[pid] = n
        return n
    }
}
