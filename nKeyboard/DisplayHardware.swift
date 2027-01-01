//
//  DisplayHardware.swift
//  nKeyboard
//

import CoreGraphics
import Foundation
import IOKit

/// Brightness of the displays macOS controls itself: the built-in one and Apple's own. Levels go
/// from 0 to 1. The functions are private, so they are looked up at run time: if a macOS update
/// removes them, these displays fall back to `DDCBus` or `SoftwareDimmer`.
enum SystemBrightness {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get =
        @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let canChange = function(
        "DisplayServicesCanChangeBrightness", as: CanChange.self)
    private static let get = function("DisplayServicesGetBrightness", as: Get.self)
    private static let set = function("DisplayServicesSetBrightness", as: Set.self)

    /// Nil if macOS doesn't control this display's brightness.
    static func level(of display: CGDirectDisplayID) -> Double? {
        guard let canChange, let get, set != nil, canChange(display) else { return nil }
        var level: Float = 0
        return get(display, &level) == 0 ? Double(level) : nil
    }

    static func setLevel(_ level: Double, of display: CGDirectDisplayID) {
        // 0 turns the backlight off, and the slider with it.
        _ = set?(display, Float(max(level, 0.01)))
    }

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }
}

/// Backlight of external monitors, over DDC/CI: commands sent through the video cable. An actor,
/// because monitors need pauses between messages. Apple Silicon only, with private functions
/// looked up at run time.
actor DDCBus {
    private typealias DisplayInfo =
        @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    private typealias CreateService =
        @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<AnyObject>?
    private typealias Transfer =
        @convention(c) (AnyObject, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32

    private struct Monitor {
        /// Nil until it is looked up again after a screen change.
        var service: AnyObject?
        /// The monitor's own value for full brightness, usually 100.
        let maximum: Int
    }

    private static let address: UInt32 = 0x37
    private static let hostAddress: UInt32 = 0x51

    private let displayInfo = function(
        "CoreDisplay_DisplayCreateInfoDictionary", as: DisplayInfo.self)
    private let createService = function("IOAVServiceCreateWithService", as: CreateService.self)
    private let readI2C = function("IOAVServiceReadI2C", as: Transfer.self)
    private let writeI2C = function("IOAVServiceWriteI2C", as: Transfer.self)
    private var monitors: [CGDirectDisplayID: Monitor] = [:]

    /// Nil if the monitor, or something between it and the Mac, doesn't answer.
    func level(of display: CGDirectDisplayID) -> Double? {
        guard let readI2C, let writeI2C, let service = service(of: display) else { return nil }
        for attempt in 0..<4 {
            var request = DDCMessage.readBrightness(strictChecksum: attempt % 2 == 1)
            usleep(10_000)
            guard
                writeI2C(
                    service, Self.address, Self.hostAddress, &request, UInt32(request.count)) == 0
            else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 11)
            guard readI2C(service, Self.address, 0, &reply, UInt32(reply.count)) == 0,
                let value = DDCMessage.brightness(in: reply)
            else { continue }
            monitors[display] = Monitor(service: service, maximum: value.maximum)
            return Double(value.current) / Double(value.maximum)
        }
        return nil
    }

    /// A monitor that was connected again has a new service.
    func forgetConnections() {
        for display in monitors.keys { monitors[display]?.service = nil }
    }

    /// Only for a display whose level was read. False if the monitor is gone.
    func setLevel(_ level: Double, of display: CGDirectDisplayID) -> Bool {
        guard let writeI2C, let monitor = monitors[display],
            let service = monitor.service ?? service(of: display)
        else { return false }
        monitors[display]?.service = service
        let value = Int((level * Double(monitor.maximum)).rounded())
        var message = DDCMessage.writeBrightness(value)
        var isSent = false
        // Twice, because monitors miss messages and don't acknowledge them.
        for _ in 0..<2 {
            usleep(10_000)
            let result = writeI2C(
                service, Self.address, Self.hostAddress, &message, UInt32(message.count))
            isSent = isSent || result == 0
        }
        return isSent
    }

    /// The registry lists each display's framebuffer, then its I2C service, then the next display.
    private func service(of display: CGDirectDisplayID) -> AnyObject? {
        guard let createService,
            let info = displayInfo?(display)?.takeRetainedValue() as? [String: Any],
            let location = info["IODisplayLocation"] as? String
        else { return nil }
        var iterator: io_iterator_t = 0
        guard
            IORegistryEntryCreateIterator(
                IORegistryGetRootEntry(kIOMainPortDefault), kIOServicePlane,
                IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var isInDisplay = false
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if IOObjectConformsTo(entry, "IOMobileFramebuffer") != 0 {
                if isInDisplay { return nil }
                let path = IORegistryEntryCopyPath(entry, kIOServicePlane)?.takeRetainedValue()
                isInDisplay = path as String? == location
            } else if isInDisplay, IOObjectConformsTo(entry, "DCPAVServiceProxy") != 0 {
                let place = IORegistryEntryCreateCFProperty(
                    entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                guard place as? String == "External" else { continue }
                return createService(kCFAllocatorDefault, entry)?.takeRetainedValue()
            }
        }
        return nil
    }

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT: IOKit and CoreDisplay are already loaded.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
}

/// The DDC/CI messages for brightness. The two addresses aren't in the bytes, but they count in
/// the checksum.
nonisolated enum DDCMessage {
    private static let brightness: UInt8 = 0x10

    /// The checksum should include the host address, but many monitors only answer a read without
    /// it, and others only with it.
    static func readBrightness(strictChecksum: Bool) -> [UInt8] {
        let bytes: [UInt8] = [0x82, 0x01, brightness]
        return bytes + [checksum(bytes, seed: strictChecksum ? 0x6e ^ 0x51 : 0x6e)]
    }

    static func writeBrightness(_ value: Int) -> [UInt8] {
        let value = UInt16(clamping: value)
        let bytes: [UInt8] = [0x84, 0x03, brightness, UInt8(value >> 8), UInt8(value & 0xff)]
        return bytes + [checksum(bytes, seed: 0x6e ^ 0x51)]
    }

    /// Nil if the reply is damaged or the monitor doesn't support brightness.
    static func brightness(in reply: [UInt8]) -> (current: Int, maximum: Int)? {
        guard reply.count == 11, checksum(reply.dropLast(), seed: 0x50) == reply[10],
            reply[2] == 0x02, reply[3] == 0, reply[4] == brightness
        else { return nil }
        let maximum = Int(reply[6]) << 8 | Int(reply[7])
        let current = Int(reply[8]) << 8 | Int(reply[9])
        return maximum > 0 ? (min(current, maximum), maximum) : nil
    }

    private static func checksum(_ bytes: some Sequence<UInt8>, seed: UInt8) -> UInt8 {
        bytes.reduce(seed, ^)
    }
}

/// Darkens the picture of displays whose backlight can't be reached, with their color table.
/// macOS puts the tables back when the app quits.
class SoftwareDimmer {
    private struct Table {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]

        func scaled(by factor: Float) -> Table {
            Table(
                red: red.map { $0 * factor }, green: green.map { $0 * factor },
                blue: blue.map { $0 * factor })
        }

        func isClose(to other: Table) -> Bool {
            func isClose(_ a: [CGGammaValue], _ b: [CGGammaValue]) -> Bool {
                a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.01 }
            }
            return isClose(red, other.red) && isClose(green, other.green)
                && isClose(blue, other.blue)
        }
    }

    private struct Dimming {
        let level: Double
        /// The display's own colors.
        let original: Table
        let applied: Table
    }

    /// Share of the light left at level 0, so that the screen stays readable.
    private static let darkest = 0.2

    private var dimmings: [CGDirectDisplayID: Dimming] = [:]

    func level(of display: CGDirectDisplayID) -> Double { dimmings[display]?.level ?? 1 }

    func setLevel(_ level: Double, of display: CGDirectDisplayID) {
        guard let original = dimmings[display]?.original ?? read(display) else { return }
        apply(level, to: display, original: original)
    }

    /// macOS resets the tables when displays are connected or wake up: dims those again.
    func reapply() {
        for (display, dimming) in dimmings {
            guard let current = read(display), !current.isClose(to: dimming.applied) else {
                continue
            }
            apply(dimming.level, to: display, original: current)
        }
    }

    func restore(_ display: CGDirectDisplayID) {
        guard let dimming = dimmings.removeValue(forKey: display) else { return }
        write(dimming.original, to: display)
    }

    func restoreAll() { dimmings.keys.forEach(restore) }

    private func apply(_ level: Double, to display: CGDirectDisplayID, original: Table) {
        guard level < 1 else {
            write(original, to: display)
            dimmings[display] = nil
            return
        }
        let table = original.scaled(by: Float(Self.darkest + (1 - Self.darkest) * level))
        guard write(table, to: display) else { return }
        dimmings[display] = Dimming(level: level, original: original, applied: table)
    }

    private func read(_ display: CGDirectDisplayID) -> Table? {
        let capacity = CGDisplayGammaTableCapacity(display)
        guard capacity > 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red
        var count: UInt32 = 0
        guard
            CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success,
            count > 0
        else { return nil }
        return Table(
            red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))),
            blue: Array(blue.prefix(Int(count))))
    }

    @discardableResult
    private func write(_ table: Table, to display: CGDirectDisplayID) -> Bool {
        CGSetDisplayTransferByTable(
            display, UInt32(table.red.count), table.red, table.green, table.blue) == .success
    }
}
