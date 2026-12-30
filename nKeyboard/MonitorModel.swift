//
//  MonitorModel.swift
//  nKeyboard
//

import Foundation

/// One of the six groups of measurements, in sidebar order.
nonisolated enum MetricGroup: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable,
    Sendable
{
    case cpu
    case gpu
    case ram
    case disk
    case sensors
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .ram: "RAM"
        case .disk: "Disk"
        case .sensors: "Sensors"
        case .network: "Network"
        }
    }

    var symbolName: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "display"
        case .ram: "memorychip"
        case .disk: "internaldrive"
        case .sensors: "fanblades"
        case .network: "network"
        }
    }

    /// The value compared with the alert limits.
    var alertKey: MetricKey {
        switch self {
        case .cpu: .cpuUsage
        case .gpu: .gpuUsage
        case .ram: .ramUsage
        case .disk: .diskUsage
        case .sensors: .cpuTemperature
        case .network: .networkTotal
        }
    }

    /// The history charts, main one first.
    var charts: [MetricChartSpec] {
        switch self {
        case .cpu: [.init(title: "Usage history", keys: [.cpuUsage])]
        case .gpu:
            [
                .init(title: "Usage history", keys: [.gpuUsage]),
                .init(title: "Memory usage history", keys: [.gpuMemory]),
            ]
        case .ram:
            [
                .init(title: "Usage history", keys: [.ramUsage]),
                .init(title: "Swap history", keys: [.swapUsed]),
            ]
        case .disk: [.init(title: "Activity history", keys: [.diskRead, .diskWrite])]
        case .sensors:
            [
                .init(title: "Temperature history", keys: [.cpuTemperature, .gpuTemperature]),
                .init(title: "Fan history", keys: [.fan1, .fan2]),
            ]
        case .network: [.init(title: "Traffic history", keys: [.download, .upload])]
        }
    }

    /// Values that add up to a whole, drawn as a ring; empty when the group has none. The last one
    /// is what is left over.
    var partKeys: [MetricKey] {
        switch self {
        case .ram: [.ramApp, .ramWired, .ramCompressed, .ramCached, .ramFree]
        case .disk: [.diskData, .diskSystem, .diskSwap, .diskFree]
        default: []
        }
    }

    /// The amount in use, shown in the middle of the ring.
    var usedKey: MetricKey { self == .disk ? .diskUsed : .ramUsed }

    /// The two values below the chart on the overview page.
    var overviewKeys: [MetricKey] {
        switch self {
        case .cpu: [.cpuUser, .cpuSystem]
        case .gpu: [.gpuRenderer, .gpuMemory]
        case .ram: [.ramUsed, .swapUsed]
        case .disk: [.diskUsed, .diskFree]
        case .sensors: [.ssdTemperature, .fan1]
        case .network: [.download, .upload]
        }
    }

    /// The few values listed in the menu bar popover.
    var popoverKeys: [MetricKey] {
        switch self {
        case .cpu: [.cpuUser, .cpuSystem, .loadAverage]
        case .gpu: [.gpuMemory]
        case .ram: [.ramUsed, .swapUsed, .ramPressure]
        case .disk: [.diskFree, .diskRead, .diskWrite]
        case .sensors: [.cpuHottest, .gpuTemperature, .ssdTemperature, .fan1, .fan2, .systemPower]
        case .network: [.download, .upload]
        }
    }

    /// What the menu bar item can show, default first.
    var menuBarKeys: [MetricKey] {
        switch self {
        case .cpu: [.cpuUsage, .loadAverage]
        case .gpu: [.gpuUsage, .gpuMemory]
        case .ram: [.ramUsage, .ramUsed, .swapUsed]
        case .disk: [.diskUsage, .diskFree]
        case .sensors: [.cpuTemperature, .gpuTemperature, .fan1, .systemPower]
        case .network: [.networkTotal, .download, .upload]
        }
    }

    /// How the menu bar can draw `key`.
    func menuBarStyles(_ key: MetricKey) -> [MenuBarStyle] {
        var styles: [MenuBarStyle] = [.value, .iconAndValue]
        // Only the values of the charts have a history.
        if key == .networkTotal || charts.contains(where: { $0.keys.contains(key) }) {
            styles.append(.chart)
        }
        if key.unit == .percent { styles.append(.pie) }
        return styles
    }

    /// Different for groups that are often shown together, to tell them apart without icons.
    private var preferredMenuBarStyle: MenuBarStyle {
        switch self {
        case .cpu, .gpu, .network: .chart
        case .ram, .sensors: .value
        case .disk: .pie
        }
    }

    /// The user's choice, unless it doesn't fit the value shown.
    func menuBarStyle(_ settings: GroupSettings) -> MenuBarStyle {
        let styles = settings.menuBarKey.map(menuBarStyles) ?? []
        return [settings.menuBarStyle, preferredMenuBarStyle].compactMap { $0 }
            .first(where: styles.contains) ?? .value
    }

    var detailKeys: [MetricKey] {
        switch self {
        case .cpu: [.cpuUser, .cpuSystem, .loadAverage, .uptime]
        case .gpu: [.gpuRenderer, .gpuTiler, .gpuMemory]
        case .ram:
            [.swapUsed, .ramPressure]
        case .disk: [.diskAvailable, .diskRead, .diskWrite, .diskReadTotal, .diskWriteTotal]
        case .sensors:
            [
                .cpuTemperature, .cpuHottest, .gpuTemperature, .socTemperature, .ssdTemperature,
                .batteryTemperature, .fan1, .fan2, .systemPower,
            ]
        case .network: [.download, .upload, .received, .sent]
        }
    }
}

/// A history chart: one or two values that share a unit, hence an axis.
nonisolated struct MetricChartSpec: Identifiable, Equatable, Sendable {
    let title: String
    let keys: [MetricKey]
    var id: String { title }
}

/// A single measured number.
nonisolated enum MetricKey: String, Codable, Sendable {
    case cpuUsage
    case cpuUser
    case cpuSystem
    case loadAverage
    case uptime
    case gpuUsage
    case gpuRenderer
    case gpuTiler
    case gpuMemory
    case ramUsage
    case ramUsed
    case ramApp
    case ramWired
    case ramCompressed
    case ramCached
    case ramFree
    case ramTotal
    case swapUsed
    case ramPressure
    case diskUsage
    case diskUsed
    case diskFree
    case diskData
    case diskSystem
    case diskSwap
    case diskAvailable
    case diskReadTotal
    case diskWriteTotal
    case diskTotal
    case diskRead
    case diskWrite
    case cpuTemperature
    case cpuHottest
    case gpuTemperature
    case socTemperature
    case ssdTemperature
    case batteryTemperature
    case fan1
    case fan2
    case systemPower
    case download
    case upload
    case networkTotal
    case received
    case sent

    var name: String {
        switch self {
        case .cpuUsage, .gpuUsage, .ramUsage, .diskUsage: "Usage"
        case .cpuUser: "User"
        case .cpuSystem: "System"
        case .loadAverage: "Load average (1 min)"
        case .uptime: "Uptime"
        case .gpuRenderer: "Renderer"
        case .gpuTiler: "Tiler"
        case .gpuMemory: "Memory in use"
        case .ramUsed, .diskUsed: "Used"
        case .ramApp: "App memory"
        case .ramWired: "Wired"
        case .ramCompressed: "Compressed"
        case .ramCached: "Cached files"
        case .ramTotal, .diskTotal: "Total"
        case .swapUsed: "Swap used"
        case .ramPressure: "Memory pressure"
        case .ramFree, .diskFree: "Free"
        case .diskData: "Apps and data"
        case .diskSystem: "macOS"
        case .diskSwap: "Swap"
        case .diskAvailable: "Free, counting purgeable files"
        case .diskReadTotal: "Read since startup"
        case .diskWriteTotal: "Written since startup"
        case .diskRead: "Read"
        case .diskWrite: "Write"
        case .cpuTemperature: "CPU"
        case .cpuHottest: "CPU hottest spot"
        case .gpuTemperature: "GPU"
        case .socTemperature: "Chip"
        case .ssdTemperature: "SSD"
        case .batteryTemperature: "Battery"
        case .fan1: "Fan 1"
        case .fan2: "Fan 2"
        case .systemPower: "System power"
        case .download: "Download"
        case .upload: "Upload"
        case .networkTotal: "Up and down"
        case .received: "Received since app start"
        case .sent: "Sent since app start"
        }
    }

    var unit: MetricUnit {
        switch self {
        case .cpuUsage, .cpuUser, .cpuSystem, .gpuUsage, .gpuRenderer, .gpuTiler, .ramUsage,
            .diskUsage:
            .percent
        case .loadAverage: .number
        case .uptime: .duration
        case .gpuMemory, .ramUsed, .ramApp, .ramWired, .ramCompressed, .ramCached, .ramFree,
            .ramTotal, .swapUsed:
            .memory
        case .ramPressure: .pressure
        case .diskUsed, .diskFree, .diskTotal, .diskData, .diskSystem, .diskSwap, .diskAvailable,
            .diskReadTotal, .diskWriteTotal, .received, .sent:
            .storage
        case .diskRead, .diskWrite, .download, .upload, .networkTotal: .speed
        case .cpuTemperature, .cpuHottest, .gpuTemperature, .socTemperature, .ssdTemperature,
            .batteryTemperature:
            .temperature
        case .fan1, .fan2: .rpm
        case .systemPower: .watts
        }
    }

    func text(_ value: Double) -> String { unit.text(value) }
}

nonisolated enum MetricUnit: Sendable {
    case percent
    case number
    case duration
    /// Bytes in steps of 1024, as macOS shows memory.
    case memory
    /// Bytes in steps of 1000, as macOS shows disks.
    case storage
    case speed
    case pressure
    case temperature
    case rpm
    case watts

    func text(_ value: Double) -> String {
        switch self {
        case .percent: "\(Int(value.rounded()))%"
        case .number: String(format: "%.1f", value)
        case .duration:
            Duration.seconds(value).formatted(
                .units(
                    allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)
            )
        case .memory: Self.bytes(value, step: 1024)
        case .storage: Self.bytes(value, step: 1000)
        case .speed: Self.bytes(value, step: 1000) + "/s"
        case .pressure: value >= 4 ? "Critical" : value >= 2 ? "Warning" : "Normal"
        case .temperature: "\(Int(value.rounded()))°C"
        case .rpm: "\(Int(value.rounded())) rpm"
        case .watts: String(format: "%.1f W", value)
        }
    }

    /// The widest text this unit normally needs, so that menu bar items keep a steady width.
    var widestText: String {
        switch self {
        case .percent: "100%"
        case .number: "88.8"
        case .duration: "88d 88h"
        case .memory, .storage: "88.8 GB"
        case .speed: "88.8 MB/s"
        case .pressure: "Warning"
        case .temperature: "100°C"
        case .rpm: "8888 rpm"
        case .watts: "88.8 W"
        }
    }

    /// Three significant digits at most, and never smaller than KB: bytes only add flicker.
    private static func bytes(_ value: Double, step: Double) -> String {
        var amount = max(value, 0) / step
        var unit = "KB"
        for next in ["MB", "GB", "TB"] where amount >= 999.5 {
            amount /= step
            unit = next
        }
        return String(format: unit == "KB" || amount >= 99.95 ? "%.0f %@" : "%.1f %@", amount, unit)
    }
}

/// Everything measured for a group at one moment. A missing key means "couldn't be read".
nonisolated struct MetricReading: Sendable {
    var values: [MetricKey: Double] = [:]
    /// Usage of each CPU core, in percent.
    var cores: [Double] = []
    /// Facts that aren't numbers, such as the network interface.
    var facts: [Fact] = []

    struct Fact: Sendable, Hashable {
        let name: String
        let value: String
    }

    /// Text for `key`, or `nil` when it couldn't be read.
    func text(_ key: MetricKey) -> String? { values[key].map(key.text) }
}

/// A past reading, reduced to what the chart draws.
nonisolated struct MetricSample: Identifiable, Sendable {
    let date: Date
    let values: [MetricKey: Double]
    var id: Date { date }
}

// MARK: - Settings

/// How a value is drawn in the menu bar.
nonisolated enum MenuBarStyle: String, Codable, Sendable {
    case value
    case iconAndValue
    case chart
    case pie

    var name: String {
        switch self {
        case .value: "Value"
        case .iconAndValue: "Icon and value"
        case .chart: "Chart"
        case .pie: "Pie"
        }
    }
}

/// The user's choices for one group.
nonisolated struct GroupSettings: Codable, Equatable, Sendable {
    var isEnabled = true
    /// Value shown in the menu bar, `nil` to hide the item.
    var menuBarKey: MetricKey?
    /// `nil` for the group's default. Read it through `MetricGroup.menuBarStyle`.
    var menuBarStyle: MenuBarStyle?
    /// Seconds between two measurements.
    var interval: Double
    /// Alert when the value stays at or above this, `nil` for never.
    var limit: Double?
    /// Alert when the value rises this much above its recent average, `nil` for never.
    var jump: Double?
}

nonisolated struct MonitorSettings: Codable, Equatable, Sendable {
    var groups: [MetricGroup: GroupSettings] = [:]
    /// Minutes before the same kind of alert can be sent again.
    var alertPause: Double = 10

    static let intervals: [Double] = [1, 2, 4, 10, 30, 60]
    static let alertPauses: [Double] = [5, 10, 30, 60]

    subscript(group: MetricGroup) -> GroupSettings {
        get { groups[group] ?? group.defaultSettings }
        set { groups[group] = newValue }
    }
}

extension MetricGroup {
    nonisolated var defaultSettings: GroupSettings {
        switch self {
        case .cpu: GroupSettings(menuBarKey: .cpuUsage, interval: 2, limit: 90, jump: 50)
        case .gpu: GroupSettings(interval: 2, limit: 90, jump: 50)
        case .ram: GroupSettings(menuBarKey: .ramUsage, interval: 4, limit: 90, jump: 15)
        case .disk: GroupSettings(interval: 4, limit: 90, jump: 2)
        case .sensors: GroupSettings(interval: 4, limit: 95, jump: 30)
        case .network:
            GroupSettings(menuBarKey: .networkTotal, interval: 2, limit: nil, jump: 20_000_000)
        }
    }

    nonisolated var limitOptions: [Double] {
        switch self {
        case .cpu, .gpu: [50, 60, 70, 80, 90, 95]
        case .ram, .disk: [70, 80, 85, 90, 95, 98]
        case .sensors: [70, 80, 85, 90, 95, 100, 105]
        case .network: [1e6, 5e6, 10e6, 20e6, 50e6, 100e6]
        }
    }

    nonisolated var jumpOptions: [Double] {
        switch self {
        case .cpu, .gpu: [20, 30, 40, 50, 60, 70]
        case .ram: [5, 10, 15, 20, 30]
        case .disk: [1, 2, 5, 10]
        case .sensors: [10, 15, 20, 30, 40]
        case .network: [1e6, 5e6, 10e6, 20e6, 50e6]
        }
    }
}
