//
//  SystemSampler.swift
//  nKeyboard
//

import Darwin
import Foundation
import IOKit
import SystemConfiguration

/// Reads the system's counters. An actor, so the work stays off the main thread and the previous
/// counters, which rates are computed from, are never read by two samplings at once.
actor SystemSampler {
    /// Remembers a counter's last value to turn it into a rate.
    private struct Rate<Counters> {
        private var last: (time: Double, counters: Counters)?

        /// Previous counters and the seconds since then, `nil` the first time or after a long
        /// pause, when an average would say nothing about the present.
        mutating func advance(to counters: Counters) -> (old: Counters, seconds: Double)? {
            let now = ProcessInfo.processInfo.systemUptime
            defer { last = (now, counters) }
            guard let last, now - last.time > 0.1, now - last.time < 150 else { return nil }
            return (last.counters, now - last.time)
        }
    }

    private struct Bytes {
        var into: UInt64 = 0
        var out: UInt64 = 0
    }

    private var cpuTicks = Rate<[[UInt32]]>()
    private var diskBytes = Rate<Bytes>()
    private var networkBytes = Rate<[String: Bytes]>()
    /// Traffic since the app started. The system's own totals can't be shown, see `networkGrowth`.
    private var transferred = Bytes()
    private lazy var diskDriver = Self.startupDiskDriver()
    private lazy var sensors = SensorReader()
    /// Kept open: connecting costs more than everything else that is read for the network.
    private lazy var networkState = SCDynamicStoreCreate(nil, "nKeyboard" as CFString, nil, nil)

    func sample(_ groups: Set<MetricGroup>) -> [MetricGroup: MetricReading] {
        var readings: [MetricGroup: MetricReading] = [:]
        for group in groups {
            readings[group] =
                switch group {
                case .cpu: cpu()
                case .gpu: gpu()
                case .ram: ram()
                case .disk: disk()
                case .sensors: MetricReading(values: sensors.read())
                case .network: network()
                }
        }
        return readings
    }

    // MARK: - CPU

    private func cpu() -> MetricReading {
        var reading = MetricReading()
        var load = 0.0
        if getloadavg(&load, 1) == 1 { reading.values[.loadAverage] = load }
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 {
            reading.values[.uptime] = Date().timeIntervalSince1970 - Double(boot.tv_sec)
        }

        guard let ticks = Self.coreTicks(), let (old, _) = cpuTicks.advance(to: ticks),
            old.count == ticks.count
        else { return reading }
        var user = 0.0
        var system = 0.0
        var total = 0.0
        for (new, old) in zip(ticks, old) {
            // The counters are 32-bit and wrap around.
            let delta = zip(new, old).map { Double($0 &- $1) }
            let all = delta.reduce(0, +)
            user += delta[Int(CPU_STATE_USER)] + delta[Int(CPU_STATE_NICE)]
            system += delta[Int(CPU_STATE_SYSTEM)]
            total += all
            reading.cores.append(all > 0 ? 100 * (1 - delta[Int(CPU_STATE_IDLE)] / all) : 0)
        }
        guard total > 0 else { return reading }
        reading.values[.cpuUser] = 100 * user / total
        reading.values[.cpuSystem] = 100 * system / total
        reading.values[.cpuUsage] = 100 * (user + system) / total
        return reading
    }

    private static func coreTicks() -> [[UInt32]]? {
        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard
            host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &infoCount)
                == KERN_SUCCESS, let info
        else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        return (0..<Int(coreCount)).map { core in
            (0..<states).map { UInt32(bitPattern: info[core * states + $0]) }
        }
    }

    // MARK: - GPU

    /// `IOAccelerator` publishes its statistics in the I/O registry. Undocumented, but it is where
    /// the drivers have kept them for years, on both Apple and Intel GPUs.
    private func gpu() -> MetricReading {
        var reading = MetricReading()
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return reading }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let statistics = Self.property("PerformanceStatistics", of: service) else {
                continue
            }
            let keys: [(MetricKey, String)] = [
                (.gpuUsage, "Device Utilization %"), (.gpuRenderer, "Renderer Utilization %"),
                (.gpuTiler, "Tiler Utilization %"), (.gpuMemory, "In use system memory"),
            ]
            // With two GPUs, show the busier one.
            for (key, name) in keys {
                guard let value = (statistics[name] as? NSNumber)?.doubleValue else { continue }
                reading.values[key] = max(value, reading.values[key] ?? 0)
            }
        }
        return reading
    }

    private static func property(_ name: String, of entry: io_registry_entry_t) -> [String: Any]? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
    }

    // MARK: - RAM

    private func ram() -> MetricReading {
        var reading = MetricReading()
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let page = Double(getpagesize())
            // Same split as Activity Monitor.
            let purgeable = Double(statistics.purgeable_count)
            let app = max(Double(statistics.internal_page_count) - purgeable, 0) * page
            let wired = Double(statistics.wire_count) * page
            let compressed = Double(statistics.compressor_page_count) * page
            let total = Double(ProcessInfo.processInfo.physicalMemory)
            let used = min(app + wired + compressed, total)
            let cached = (Double(statistics.external_page_count) + purgeable) * page
            reading.values = [
                .ramApp: app, .ramWired: wired, .ramCompressed: compressed, .ramUsed: used,
                .ramCached: cached, .ramFree: max(total - used - cached, 0),
                .ramTotal: total, .ramUsage: 100 * used / total,
            ]
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            reading.values[.swapUsed] = Double(swap.xsu_used)
        }
        var pressure: Int32 = 0
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0 {
            reading.values[.ramPressure] = Double(pressure)
        }
        return reading
    }

    // MARK: - Disk

    private func disk() -> MetricReading {
        var reading = MetricReading()
        var volume = statfs()
        if statfs("/", &volume) == 0, volume.f_blocks > 0 {
            let block = Double(volume.f_bsize)
            let total = Double(volume.f_blocks) * block
            // What is really free now. Finder also counts files macOS could delete if needed, but
            // programs run out of space before that happens.
            let free = Double(volume.f_bavail) * block
            reading.values = [
                .diskTotal: total, .diskFree: free, .diskUsed: total - free,
                .diskUsage: 100 * (total - free) / total,
            ]
            // The disk is shared by several volumes. macOS spreads over many small ones, some not
            // mounted, so it gets what the other two don't use.
            if let data = Self.usedSpace("/System/Volumes/Data") {
                let swap = Self.usedSpace("/System/Volumes/VM") ?? 0
                reading.values[.diskData] = data
                reading.values[.diskSwap] = swap
                reading.values[.diskSystem] = max(total - free - data - swap, 0)
            }
            let available = try? URL(fileURLWithPath: "/").resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            reading.values[.diskAvailable] = available?.volumeAvailableCapacityForImportantUsage
                .map(Double.init)
        }
        if diskDriver != 0, let statistics = Self.property("Statistics", of: diskDriver),
            let read = (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value,
            let written = (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value
        {
            reading.values[.diskReadTotal] = Double(read)
            reading.values[.diskWriteTotal] = Double(written)
            if let (old, seconds) = diskBytes.advance(to: Bytes(into: read, out: written)) {
                reading.values[.diskRead] = Double(Self.growth(read, old.into)) / seconds
                reading.values[.diskWrite] = Double(Self.growth(written, old.out)) / seconds
            }
        }
        return reading
    }

    /// Bytes used by one volume alone, not by all those it shares the disk with.
    private static func usedSpace(_ mountPoint: String) -> Double? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        // The reply is its own length, in 4 bytes, then the value.
        var reply = [UInt8](repeating: 0, count: 12)
        guard getattrlist(mountPoint, &request, &reply, reply.count, 0) == 0 else { return nil }
        return Double(
            reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) })
    }

    /// The driver below the startup volume, or 0. Kept for the life of the app.
    private static func startupDiskDriver() -> io_registry_entry_t {
        var volume = statfs()
        guard statfs("/", &volume) == 0 else { return 0 }
        let device = withUnsafeBytes(of: volume.f_mntfromname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        let name = device.replacingOccurrences(of: "/dev/", with: "")
        var entry = IOServiceGetMatchingService(
            kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, name))
        while entry != 0, IOObjectConformsTo(entry, "IOBlockStorageDriver") == 0 {
            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = result == KERN_SUCCESS ? parent : 0
        }
        return entry
    }

    // MARK: - Network

    private func network() -> MetricReading {
        var reading = MetricReading()
        let counters = Self.interfaceBytes()
        if let (old, seconds) = networkBytes.advance(to: counters) {
            var down: UInt64 = 0
            var up: UInt64 = 0
            // Per interface, so that plugging one in doesn't count its whole past as a burst.
            for (name, bytes) in counters {
                guard let old = old[name] else { continue }
                down += Self.networkGrowth(bytes.into, old.into)
                up += Self.networkGrowth(bytes.out, old.out)
            }
            transferred.into += down
            transferred.out += up
            reading.values[.download] = Double(down) / seconds
            reading.values[.upload] = Double(up) / seconds
            reading.values[.networkTotal] = Double(down + up) / seconds
        }
        reading.values[.received] = Double(transferred.into)
        reading.values[.sent] = Double(transferred.out)
        if let name = primaryInterface() {
            reading.facts.append(.init(name: "Interface", value: name))
            if let address = Self.address(of: name) {
                reading.facts.append(.init(name: "Local IP", value: address))
            }
        }
        return reading
    }

    /// Totals of the physical interfaces (Wi-Fi, Ethernet, tethering). VPN tunnels are left out:
    /// their traffic also goes through one of these and would count twice.
    private static func interfaceBytes() -> [String: Bytes] {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return [:] }

        var result: [String: Bytes] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                    offset + MemoryLayout<if_msghdr2>.size <= length
                {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil {
                        let name = String(cString: name)
                        if name.hasPrefix("en") {
                            result[name] = Bytes(
                                into: info.ifm_data.ifi_ibytes, out: info.ifm_data.ifi_obytes)
                        }
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return result
    }

    private func primaryInterface() -> String? {
        for family in ["IPv4", "IPv6"] {
            let key = "State:/Network/Global/\(family)" as CFString
            if let state = SCDynamicStoreCopyValue(networkState, key) as? [String: Any],
                let name = state["PrimaryInterface"] as? String
            {
                return name
            }
        }
        return nil
    }

    private static func address(of interface: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee, let address = entry.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET),
                String(cString: entry.ifa_name) == interface
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(
                address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
                NI_NUMERICHOST) == 0
            {
                return String(cString: host)
            }
        }
        return nil
    }

    /// Like `growth`, for counters that macOS cuts to 32 bits for third-party apps, so they wrap
    /// around every 4 GB. A huge jump means the interface was reset instead.
    private static func networkGrowth(_ new: UInt64, _ old: UInt64) -> UInt64 {
        if new >= old { return new - old }
        let wrapped = UInt64(UInt32(truncatingIfNeeded: new) &- UInt32(truncatingIfNeeded: old))
        return old <= UInt32.max && wrapped < 1 << 31 ? wrapped : 0
    }

    /// How much a counter grew; 0 when it was reset.
    private static func growth(_ new: UInt64, _ old: UInt64) -> UInt64 {
        new >= old ? new - old : 0
    }
}
