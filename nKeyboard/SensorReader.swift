//
//  SensorReader.swift
//  nKeyboard
//

import Foundation
import IOKit

/// Reads temperatures, fans and power. macOS has no public API for these, so this uses what the
/// hardware exposes and leaves out whatever a given Mac doesn't answer:
/// - the SMC, for the CPU and GPU cores, the fans and the power draw;
/// - HID temperature sensors (Apple Silicon only), for the chip, the SSD and the battery.
nonisolated final class SensorReader {
    private let smc = SMC()
    private let hid = HIDSensors()
    private var cpuKeys: [SMC.Key] = []
    private var gpuKeys: [SMC.Key] = []

    init() {
        #if arch(arm64)
            // Performance and efficiency cores. Other prefixes mean different things on different
            // chips (`Tf` on M3 mixes CPU and GPU), so they aren't guessed at.
            let (cpu, gpu) = (["Tp", "Te"], ["Tg"])
        #else
            let (cpu, gpu) = (["TC"], ["TG"])
        #endif
        for key in smc?.keys(withPrefixes: cpu + gpu) ?? [] {
            if gpu.contains(String(key.name.prefix(2))) {
                gpuKeys.append(key)
            } else {
                cpuKeys.append(key)
            }
        }
    }

    func read() -> [MetricKey: Double] {
        var values: [MetricKey: Double] = [:]
        if let smc {
            let cpu = cpuKeys.compactMap(smc.value).filter(Self.isPlausible)
            values[.cpuTemperature] = Self.average(cpu)
            values[.cpuHottest] = cpu.max()
            values[.gpuTemperature] = Self.average(
                gpuKeys.compactMap(smc.value).filter(Self.isPlausible))
            values[.fan1] = smc.value(named: "F0Ac")
            values[.fan2] = smc.value(named: "F1Ac")
            values[.systemPower] = smc.value(named: "PSTR").flatMap { $0 > 0 ? $0 : nil }
        }
        let sensors = hid.temperatures().filter { Self.isPlausible($0.value) }
        values[.socTemperature] = Self.average(
            sensors.filter { $0.name.hasPrefix("PMU tdie") }.map(\.value))
        values[.ssdTemperature] = sensors.filter { $0.name.hasPrefix("NAND") }.map(\.value).max()
        values[.batteryTemperature] = Self.average(
            sensors.filter { $0.name == "gas gauge battery" }.map(\.value))
        return values
    }

    /// Sleeping cores and absent sensors report 0 or absurd values.
    private static func isPlausible(_ celsius: Double) -> Bool { celsius > 5 && celsius < 130 }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// Minimal read-only client of the System Management Controller.
nonisolated private final class SMC {
    struct Key {
        let name: String
        fileprivate let code: UInt32
        fileprivate let size: UInt32
        fileprivate let type: String
    }

    /// The driver's request and reply, 80 bytes. The fields up to `status` keep C's layout.
    private struct Message {
        var key: UInt32 = 0
        var version: (UInt32, UInt16) = (0, 0)
        var limits: (UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0)
        var size: UInt32 = 0
        var type: UInt32 = 0
        var attributes: UInt32 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private enum Command {
        static let readValue: UInt8 = 5
        static let keyAtIndex: UInt8 = 8
        static let keyInfo: UInt8 = 9
    }

    private var connection: io_connect_t = 0
    private var known: [String: Key?] = [:]

    init?() {
        assert(MemoryLayout<Message>.size == 80)
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else {
            return nil
        }
    }

    deinit { IOServiceClose(connection) }

    func value(named name: String) -> Double? {
        let key: Key?
        if let cached = known[name] {
            key = cached
        } else {
            key = info(name.utf8.reduce(0) { $0 << 8 | UInt32($1) })
            known[name] = .some(key)
        }
        return key.flatMap(value)
    }

    func value(_ key: Key) -> Double? {
        var request = Message()
        request.key = key.code
        request.size = key.size
        request.command = Command.readValue
        guard let reply = send(request) else { return nil }
        let bytes = withUnsafeBytes(of: reply.bytes) { Array($0.prefix(Int(key.size))) }
        switch (key.type, bytes.count) {
        case ("flt ", 4):
            let value = bytes.withUnsafeBytes { Double($0.loadUnaligned(as: Float.self)) }
            return value.isFinite ? value : nil
        case ("sp78", 2): return Double(Int16(bitPattern: Self.bigEndian(bytes))) / 256
        case ("fpe2", 2): return Double(Self.bigEndian(bytes)) / 4
        default: return nil
        }
    }

    /// Goes through every key the SMC has, a few thousand: call it once.
    func keys(withPrefixes prefixes: [String]) -> [Key] {
        var request = Message()
        request.key = "#KEY".utf8.reduce(0) { $0 << 8 | UInt32($1) }
        request.size = 4
        request.command = Command.readValue
        guard let reply = send(request) else { return [] }
        let count = UInt32(bigEndian: withUnsafeBytes(of: reply.bytes) { $0.load(as: UInt32.self) })
        return (0..<min(count, 10_000)).compactMap { index in
            var request = Message()
            request.command = Command.keyAtIndex
            request.index = index
            guard let code = send(request)?.key, prefixes.contains(where: Self.name(code).hasPrefix)
            else { return nil }
            return info(code)
        }
    }

    private func info(_ code: UInt32) -> Key? {
        var request = Message()
        request.key = code
        request.command = Command.keyInfo
        guard let reply = send(request), reply.size <= 32 else { return nil }
        return Key(
            name: Self.name(code), code: code, size: reply.size, type: Self.name(reply.type))
    }

    private func send(_ request: Message) -> Message? {
        var request = request
        var reply = Message()
        var size = MemoryLayout<Message>.size
        let result = IOConnectCallStructMethod(connection, 2, &request, size, &reply, &size)
        return result == KERN_SUCCESS && reply.result == 0 ? reply : nil
    }

    private static func bigEndian(_ bytes: [UInt8]) -> UInt16 {
        UInt16(bytes[0]) << 8 | UInt16(bytes[1])
    }

    private static func name(_ code: UInt32) -> String {
        String(
            decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}

/// Apple Silicon's HID temperature sensors. The functions are private, so they are looked up at
/// run time: if a macOS update removes them, these readings go missing and the app still starts.
nonisolated private final class HIDSensors {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServices = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyProperty =
        @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEvent =
        @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValue = @convention(c) (AnyObject, Int32) -> Double

    private static let temperatureEvent: Int64 = 15

    private var client: AnyObject?
    private var services: [(name: String, service: AnyObject)] = []
    private var copyEvent: CopyEvent?
    private var floatValue: FloatValue?

    init() {
        #if arch(arm64)
            guard let create = Self.function("IOHIDEventSystemClientCreate", as: Create.self),
                let setMatching = Self.function(
                    "IOHIDEventSystemClientSetMatching", as: SetMatching.self),
                let copyServices = Self.function(
                    "IOHIDEventSystemClientCopyServices", as: CopyServices.self),
                let copyProperty = Self.function(
                    "IOHIDServiceClientCopyProperty", as: CopyProperty.self),
                let client = create(kCFAllocatorDefault)?.takeRetainedValue()
            else { return }
            self.client = client
            copyEvent = Self.function("IOHIDServiceClientCopyEvent", as: CopyEvent.self)
            floatValue = Self.function("IOHIDEventGetFloatValue", as: FloatValue.self)

            // Apple's vendor page, temperature sensor usage.
            _ = setMatching(
                client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
            // The same sensor is listed several times: one of each name is enough.
            var names: Set<String> = []
            for service in copyServices(client)?.takeRetainedValue() as? [AnyObject] ?? [] {
                let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue()
                guard let name = name as? String,
                    ["PMU tdie", "NAND", "gas gauge battery"].contains(where: name.hasPrefix),
                    names.insert(name).inserted
                else { continue }
                services.append((name, service))
            }
        #endif
    }

    func temperatures() -> [(name: String, value: Double)] {
        guard let copyEvent, let floatValue else { return [] }
        return services.compactMap { name, service in
            copyEvent(service, Self.temperatureEvent, 0, 0).map {
                (name, floatValue($0.takeRetainedValue(), Int32(Self.temperatureEvent << 16)))
            }
        }
    }

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT: IOKit is already loaded.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
}
