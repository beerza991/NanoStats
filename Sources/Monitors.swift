import Foundation
import Darwin
import IOKit

enum PingSample {
    case ok(Double)   // milliseconds
    case timeout
}

// MARK: - CPU (with Apple Silicon P-core / E-core cluster breakdown)

struct CPUSample {
    var total: Double = 0      // 0...1 across all cores
    var pCore: Double?         // 0...1 across Performance cores
    var eCore: Double?         // 0...1 across Efficiency cores
}

final class CPUMonitor {
    enum Cluster { case efficiency, performance, unknown }

    let chipName: String
    let pCoreCount: Int
    let eCoreCount: Int

    private let coreClusters: [Int: Cluster]
    private var prevCoreTicks: [(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32)] = []
    private var prevHost: host_cpu_load_info?

    init() {
        chipName = CPUMonitor.readSysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let clusters = CPUMonitor.readCoreClusters()
        coreClusters = clusters

        let pFromDT = clusters.values.filter { $0 == .performance }.count
        let eFromDT = clusters.values.filter { $0 == .efficiency }.count
        if pFromDT > 0 || eFromDT > 0 {
            pCoreCount = pFromDT
            eCoreCount = eFromDT
        } else {
            pCoreCount = CPUMonitor.readSysctlInt("hw.perflevel0.logicalcpu") ?? 0
            eCoreCount = CPUMonitor.readSysctlInt("hw.perflevel1.logicalcpu") ?? 0
        }
    }

    /// Returns CPU usage 0...1 (plus Apple Silicon P/E cluster usage) since the previous call.
    func sample() -> CPUSample {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let r = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCpuInfo)
        if r == KERN_SUCCESS, let info = cpuInfo, numCPUs > 0 {
            defer {
                let bytes = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), bytes)
            }

            let count = Int(numCPUs)
            var current: [(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32)] = []
            current.reserveCapacity(count)

            for i in 0..<count {
                let base = i * Int(CPU_STATE_MAX)
                let u = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
                let s = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
                let id = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
                let n = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
                current.append((u, s, id, n))
            }

            let prev = prevCoreTicks
            prevCoreTicks = current
            guard prev.count == count else { return CPUSample() }

            var allActive = 0.0, allTotal = 0.0
            var pActive = 0.0, pTotal = 0.0
            var eActive = 0.0, eTotal = 0.0

            for i in 0..<count {
                let du = Double(current[i].user &- prev[i].user)
                let ds = Double(current[i].sys  &- prev[i].sys)
                let di = Double(current[i].idle &- prev[i].idle)
                let dn = Double(current[i].nice &- prev[i].nice)
                let act = du + ds + dn
                let tot = act + di

                allActive += act
                allTotal += tot

                switch coreClusters[i] ?? .unknown {
                case .performance:
                    pActive += act; pTotal += tot
                case .efficiency:
                    eActive += act; eTotal += tot
                case .unknown:
                    break
                }
            }

            return CPUSample(
                total: allTotal > 0 ? min(1, max(0, allActive / allTotal)) : 0,
                pCore: pTotal > 0 ? min(1, max(0, pActive / pTotal)) : nil,
                eCore: eTotal > 0 ? min(1, max(0, eActive / eTotal)) : nil
            )
        }

        // Fallback to aggregate host load
        return CPUSample(total: sampleHostAggregate(), pCore: nil, eCore: nil)
    }

    private func sampleHostAggregate() -> Double {
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        defer { prevHost = info }
        guard let p = prevHost else { return 0 }
        let user = Double(info.cpu_ticks.0 &- p.cpu_ticks.0)
        let sys  = Double(info.cpu_ticks.1 &- p.cpu_ticks.1)
        let idle = Double(info.cpu_ticks.2 &- p.cpu_ticks.2)
        let nice = Double(info.cpu_ticks.3 &- p.cpu_ticks.3)
        let total = user + sys + idle + nice
        return total > 0 ? (user + sys + nice) / total : 0
    }

    private static func readCoreClusters() -> [Int: Cluster] {
        let cpusEntry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpusEntry != 0 else { return [:] }
        defer { IOObjectRelease(cpusEntry) }

        var iter: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpusEntry, kIODeviceTreePlane, &iter) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iter) }

        var map: [Int: Cluster] = [:]
        var fallbackIdx = 0
        while case let cpu = IOIteratorNext(iter), cpu != 0 {
            defer { IOObjectRelease(cpu) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(cpu, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

            let clusterStr: String?
            if let d = props["cluster-type"] as? Data {
                let trimmed = d.prefix { $0 != 0 }
                clusterStr = String(data: trimmed, encoding: .utf8)
            } else if let s = props["cluster-type"] as? String {
                clusterStr = s
            } else {
                clusterStr = nil
            }
            guard let cs = clusterStr, !cs.isEmpty else { continue }

            let logicalID: Int
            if let n = props["logical-cpu-id"] as? NSNumber {
                logicalID = n.intValue
            } else if let d = props["logical-cpu-id"] as? Data, d.count >= 4 {
                logicalID = Int(UInt32(d[0]) | (UInt32(d[1]) << 8) | (UInt32(d[2]) << 16) | (UInt32(d[3]) << 24))
            } else {
                logicalID = fallbackIdx
            }
            fallbackIdx += 1

            if cs.hasPrefix("P") {
                map[logicalID] = .performance
            } else if cs.hasPrefix("E") {
                map[logicalID] = .efficiency
            }
        }
        return map
    }

    private static func readSysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readSysctlInt(_ name: String) -> Int? {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &val, &size, nil, 0) == 0 else { return nil }
        return Int(val)
    }
}

// MARK: - Memory

struct MemorySnapshot {
    var used: Double = 0
    var total: Double = 1
    var app: Double = 0
    var wired: Double = 0
    var compressed: Double = 0
    var swapUsed: Double = 0
    var swapTotal: Double = 0
}

final class MemoryMonitor {
    let total = Double(ProcessInfo.processInfo.physicalMemory)

    /// Used bytes, matching Activity Monitor's "Memory Used" on 16KB Apple Silicon pages.
    func sample() -> Double {
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var stats = vm_statistics64()
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let ps = Double(vm_kernel_page_size)
        let app = max(0, Double(stats.internal_page_count) - Double(stats.purgeable_count))
        return (app + Double(stats.wire_count) + Double(stats.compressor_page_count)) * ps
    }

    func sampleDetailed() -> MemorySnapshot {
        var snap = MemorySnapshot()
        snap.total = total

        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var stats = vm_statistics64()
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        if r == KERN_SUCCESS {
            let ps = Double(vm_kernel_page_size)
            snap.app = max(0, Double(stats.internal_page_count) - Double(stats.purgeable_count)) * ps
            snap.wired = Double(stats.wire_count) * ps
            snap.compressed = Double(stats.compressor_page_count) * ps
            snap.used = snap.app + snap.wired + snap.compressed
        }

        var xsw = xsw_usage()
        var xswSize = MemoryLayout<xsw_usage>.stride
        if sysctlbyname("vm.swapusage", &xsw, &xswSize, nil, 0) == 0 {
            snap.swapUsed = Double(xsw.xsu_used)
            snap.swapTotal = Double(xsw.xsu_total)
        }
        return snap
    }
}

// MARK: - Network

final class NetworkMonitor {
    private var prev: [String: (inB: UInt32, outB: UInt32)] = [:]
    private var prevTime: TimeInterval = 0
    private(set) var sessionDown: Double = 0
    private(set) var sessionUp: Double = 0

    func resetDelta() {
        prev.removeAll()
        prevTime = 0
    }

    private static func counterDelta(_ current: UInt32, _ previous: UInt32, dt: TimeInterval) -> UInt64 {
        guard dt > 0 else { return 0 }
        let maxPlausibleBytesPerSec = 12_500_000_000.0 // 100 Gbps sanity cap
        if current >= previous {
            let d = UInt64(current - previous)
            return Double(d) / dt <= maxPlausibleBytesPerSec ? d : 0
        }
        // Distinguish real 32-bit wraparound from interface counter reset to 0.
        let wrapped = UInt64(current &- previous)
        let maxWrapBytesPerSec = 2_500_000_000.0 // 20 Gbps
        return Double(wrapped) / dt <= maxWrapBytesPerSec ? wrapped : 0
    }

    /// Returns bytes/sec (down, up) since the previous call. Counts physical "en*" interfaces only.
    func sample() -> (down: Double, up: Double) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var current: [String: (inB: UInt32, outB: UInt32)] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            if let addr = ifa.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               (ifa.ifa_flags & UInt32(IFF_UP)) != 0,
               (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0,
               let data = ifa.ifa_data {
                let name = String(cString: ifa.ifa_name)
                if name.hasPrefix("en") {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    current[name] = (d.ifi_ibytes, d.ifi_obytes)
                }
            }
            ptr = ifa.ifa_next
        }

        let now = ProcessInfo.processInfo.systemUptime
        defer { prev = current; prevTime = now }
        let dt = now - prevTime
        guard prevTime > 0, dt > 0, dt < 60 else { return (0, 0) }

        var dIn: UInt64 = 0, dOut: UInt64 = 0
        for (name, c) in current {
            guard let p = prev[name] else { continue }
            dIn  += Self.counterDelta(c.inB, p.inB, dt: dt)
            dOut += Self.counterDelta(c.outB, p.outB, dt: dt)
        }
        sessionDown += Double(dIn)
        sessionUp += Double(dOut)
        return (Double(dIn) / dt, Double(dOut) / dt)
    }

    static func activeInterfaceInfo() -> (name: String, ip: String)? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: (String, String)?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            if let addr = ifa.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               (ifa.ifa_flags & UInt32(IFF_UP)) != 0,
               (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 {
                let name = String(cString: ifa.ifa_name)
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                if inet_ntop(AF_INET, &sin, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    let ip = String(cString: buf)
                    if name == "en0" { return (name, ip) }
                    if name.hasPrefix("en") && fallback == nil { fallback = (name, ip) }
                }
            }
            ptr = ifa.ifa_next
        }
        return fallback
    }
}

// MARK: - System Helpers

enum SysInfo {
    static func loadAverage() -> (Double, Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return (0, 0, 0) }
        return (loads[0], loads[1], loads[2])
    }

    static func uptimeString() -> String {
        let secs = Int(ProcessInfo.processInfo.systemUptime)
        let days = secs / 86400
        let hrs = (secs % 86400) / 3600
        let mins = (secs % 3600) / 60
        if days > 0 { return "\(days)d \(hrs)h" }
        if hrs > 0 { return "\(hrs)h \(mins)m" }
        return "\(max(1, mins))m"
    }
}

// MARK: - Ping

final class PingMonitor {
    private let queue = DispatchQueue(label: "nanostats.ping")
    private(set) var inFlight = false
    private var seq: UInt16 = 0
    private var resolvedCache: (host: String, addr: sockaddr_in, at: Date)?

    func invalidateCache() {
        queue.async { self.resolvedCache = nil }
    }

    private enum ICMPResult {
        case ok(Double)
        case timeout
        case unavailable
    }

    /// Pings once on a background queue using native non-privileged ICMP socket (falling back to /sbin/ping only if the socket is unavailable).
    func ping(host: String, timeoutSeconds: Int, completion: @escaping (Double?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !inFlight else { return }
        inFlight = true
        queue.async {
            self.seq &+= 1
            let s = self.seq
            let result: Double?
            switch self.runICMP(host: host, seq: s, timeout: timeoutSeconds) {
            case .ok(let ms):  result = ms
            case .timeout:     result = nil
            case .unavailable: result = PingMonitor.runProcess(host: host, timeout: timeoutSeconds)
            }
            DispatchQueue.main.async {
                self.inFlight = false
                completion(result)
            }
        }
    }

    static func isValidHost(_ h: String) -> Bool {
        guard !h.isEmpty, h.count < 254, !h.hasPrefix("-") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-:_"))
        return h.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func resolveIPv4(_ host: String) -> sockaddr_in? {
        if let c = resolvedCache, c.host == host, Date().timeIntervalSince(c.at) < 60 {
            return c.addr
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let info = res else { return nil }
        defer { freeaddrinfo(res) }
        guard let sa = info.pointee.ai_addr else { return nil }
        let sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
        resolvedCache = (host, sin, Date())
        return sin
    }

    private func runICMP(host: String, seq: UInt16, timeout: Int) -> ICMPResult {
        guard PingMonitor.isValidHost(host), var addr = resolveIPv4(host) else { return .unavailable }
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return .unavailable }
        defer { Darwin.close(fd) }

        let ident = UInt16(ProcessInfo.processInfo.processIdentifier & 0xFFFF)
        let magic: [UInt8] = Array("PINGSTAT".utf8)
        var pkt = [UInt8](repeating: 0, count: 16)
        pkt[0] = 8 // ICMP Echo Request
        pkt[1] = 0
        pkt[4] = UInt8(ident >> 8); pkt[5] = UInt8(ident & 0xFF)
        pkt[6] = UInt8(seq >> 8);   pkt[7] = UInt8(seq & 0xFF)
        for i in 0..<8 { pkt[8 + i] = magic[i] }

        // Internet checksum (RFC 1071)
        var sum: UInt32 = 0
        var i = 0
        while i < pkt.count {
            sum += (UInt32(pkt[i]) << 8) | UInt32(pkt[i + 1])
            i += 2
        }
        while (sum >> 16) != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        let chk = ~UInt16(sum & 0xFFFF)
        pkt[2] = UInt8(chk >> 8); pkt[3] = UInt8(chk & 0xFF)

        let t0 = DispatchTime.now().uptimeNanoseconds
        let sent = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                pkt.withUnsafeBytes { buf in
                    Darwin.sendto(fd, buf.baseAddress, buf.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == pkt.count else { return .unavailable }

        let deadlineNs = t0 + UInt64(max(1, timeout)) * 1_000_000_000
        var recvBuf = [UInt8](repeating: 0, count: 512)
        while true {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            if nowNs >= deadlineNs { return .timeout }
            let remMs = Int32(max(1, (deadlineNs - nowNs) / 1_000_000))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = Darwin.poll(&pfd, 1, remMs)
            if pr == 0 { return .timeout }
            if pr < 0 { return .unavailable }

            var fromAddr = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = recvBuf.withUnsafeMutableBytes { buf in
                withUnsafeMutablePointer(to: &fromAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        Darwin.recvfrom(fd, buf.baseAddress, buf.count, 0, sa, &fromLen)
                    }
                }
            }
            if n <= 0 { return .timeout }
            guard n >= 20 else { continue }
            guard fromAddr.sin_addr.s_addr == addr.sin_addr.s_addr else { continue }

            let version = recvBuf[0] >> 4
            let ihl = Int(recvBuf[0] & 0x0F) * 4
            guard version == 4, ihl >= 20, n >= ihl + 16 else { continue }

            let rType = recvBuf[ihl]
            let rCode = recvBuf[ihl + 1]
            let rIdent = (UInt16(recvBuf[ihl + 4]) << 8) | UInt16(recvBuf[ihl + 5])
            let rSeq = (UInt16(recvBuf[ihl + 6]) << 8) | UInt16(recvBuf[ihl + 7])
            var matchPayload = true
            for k in 0..<8 where recvBuf[ihl + 8 + k] != magic[k] { matchPayload = false; break }

            if rType == 0 && rCode == 0 && rIdent == ident && rSeq == seq && matchPayload {
                let dtNs = DispatchTime.now().uptimeNanoseconds - t0
                return .ok(Double(dtNs) / 1_000_000.0)
            }
        }
    }

    private static func runProcess(host: String, timeout: Int) -> Double? {
        guard isValidHost(host) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/sbin/ping")
        p.arguments = ["-c", "1", "-n", "-t", String(timeout), host]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }

        let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeout + 2), execute: watchdog)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        watchdog.cancel()

        guard let s = String(data: data, encoding: .utf8),
              let r = s.range(of: "time=") else { return nil }
        let num = s[r.upperBound...].prefix { "0123456789.".contains($0) }
        return Double(num)
    }

    /// Default gateway IP (your router), or nil. Safe to call off the main thread.
    static func defaultGateway() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/sbin/route")
        p.arguments = ["-n", "get", "default"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }

        let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(2), execute: watchdog)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        watchdog.cancel()

        guard let s = String(data: data, encoding: .utf8) else { return nil }
        for line in s.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("gateway:") {
                return t.dropFirst("gateway:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

// MARK: - Stats helpers

struct PingStats {
    var min = 0.0, avg = 0.0, max = 0.0, jitter = 0.0, loss = 0.0, count = 0

    init(_ samples: [PingSample]) {
        count = samples.count
        guard count > 0 else { return }
        let oks = samples.compactMap { s -> Double? in if case .ok(let v) = s { return v }; return nil }
        loss = Double(count - oks.count) / Double(count)
        guard !oks.isEmpty else { return }
        min = oks.min()!
        max = oks.max()!
        avg = oks.reduce(0, +) / Double(oks.count)
        if oks.count > 1 {
            var sum = 0.0
            for i in 1..<oks.count { sum += abs(oks[i] - oks[i - 1]) }
            jitter = sum / Double(oks.count - 1)
        }
    }
}

enum NetworkUnit: String, CaseIterable {
    case autoBytes = "autoBytes"
    case kb        = "kb"
    case mb        = "mb"
    case autoBits  = "autoBits"
    case mbps      = "mbps"

    var title: String {
        switch self {
        case .autoBytes: return "Auto (KB/s, MB/s)"
        case .kb:        return "KB/s"
        case .mb:        return "MB/s"
        case .autoBits:  return "Auto (Kbps, Mbps)"
        case .mbps:      return "Mbps"
        }
    }

    var menuTemplate: String {
        switch self {
        case .autoBytes: return "↓9.9M/s"
        case .kb:        return "↓999K/s"
        case .mb:        return "↓9.9M/s"
        case .autoBits:  return "↓99Mb"
        case .mbps:      return "↓999Mb"
        }
    }

    func format(_ bytesPerSec: Double, compact: Bool = false) -> String {
        let b = max(0, bytesPerSec)
        switch self {
        case .autoBytes:
            let kb = b / 1024
            if kb < 1024 {
                if compact { return String(format: "%.0fK/s", kb) }
                if kb < 0.05 { return "0 KB/s" }
                return String(format: kb < 10 ? "%.1f KB/s" : "%.0f KB/s", kb)
            }
            let mb = kb / 1024
            let unitM = compact ? "M/s" : " MB/s"
            if mb < 1024 { return String(format: mb < 10 ? "%.1f%@" : "%.0f%@", mb, unitM) }
            let unitG = compact ? "G/s" : " GB/s"
            return String(format: "%.1f%@", mb / 1024, unitG)

        case .kb:
            let kb = b / 1024
            if compact { return String(format: "%.0fK/s", kb) }
            if kb < 0.05 { return "0 KB/s" }
            return String(format: kb < 10 ? "%.1f KB/s" : "%.0f KB/s", kb)

        case .mb:
            let mb = b / 1_048_576
            if compact {
                if mb < 0.05 { return "0M/s" }
                return String(format: mb < 10 ? "%.1fM/s" : "%.0fM/s", mb)
            }
            if mb < 0.005 { return "0.0 MB/s" }
            if mb < 1 { return String(format: "%.2f MB/s", mb) }
            return String(format: mb < 100 ? "%.1f MB/s" : "%.0f MB/s", mb)

        case .autoBits:
            let kbps = (b * 8) / 1000
            if kbps < 1000 {
                if compact { return String(format: "%.0fKb", kbps) }
                if kbps < 0.05 { return "0 Kbps" }
                return String(format: kbps < 10 ? "%.1f Kbps" : "%.0f Kbps", kbps)
            }
            let mbps = kbps / 1000
            let unitM = compact ? "Mb" : " Mbps"
            if mbps < 1000 { return String(format: mbps < 10 ? "%.1f%@" : "%.0f%@", mbps, unitM) }
            let unitG = compact ? "Gb" : " Gbps"
            return String(format: "%.1f%@", mbps / 1000, unitG)

        case .mbps:
            let mbps = (b * 8) / 1_000_000
            if compact {
                if mbps < 0.05 { return "0Mb" }
                return String(format: mbps < 10 ? "%.1fMb" : "%.0fMb", mbps)
            }
            if mbps < 0.05 { return "0.0 Mbps" }
            return String(format: mbps < 100 ? "%.1f Mbps" : "%.0f Mbps", mbps)
        }
    }
}

enum Fmt {
    static func rate(_ b: Double, unit: NetworkUnit = .autoBytes) -> String {
        unit.format(b, compact: false)
    }

    static func rateShort(_ b: Double, unit: NetworkUnit = .autoBytes) -> String {
        unit.format(b, compact: true)
    }

    static func rateTiny(_ b: Double) -> String {
        let kb = max(0, b) / 1024
        if kb < 1024 { return String(format: "%.0fK", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: mb < 10 ? "%.1fM" : "%.0fM", mb) }
        return String(format: "%.1fG", mb / 1024)
    }

    static func gb(_ b: Double) -> String { String(format: "%.1f GB", b / 1_073_741_824) }

    static func mem(_ b: Double) -> String {
        let mb = b / 1_048_576
        if mb < 1024 { return String(format: "%.0f MB", mb) }
        return String(format: "%.1f GB", mb / 1024)
    }

    static func memShort(_ b: Double) -> String {
        let mb = b / 1_048_576
        if mb < 1024 { return String(format: "%.0fM", mb) }
        return String(format: "%.1fG", mb / 1024)
    }

    /// Compact fan speed in thousands of RPM (e.g. 0 -> "0", 2500 -> "2.5").
    static func rpmShort(_ rpm: Int) -> String {
        if rpm <= 0 { return "0" }
        return String(format: "%.1f", Double(rpm) / 1000.0)
    }

    static func ping(_ s: PingSample?) -> String {
        switch s {
        case .some(.ok(let ms)): return ms < 10 ? String(format: "%.1fms", ms) : "\(Int(ms.rounded()))ms"
        case .some(.timeout): return "T/O"
        case .none: return "—"
        }
    }
}
