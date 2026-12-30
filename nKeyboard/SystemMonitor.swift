//
//  SystemMonitor.swift
//  nKeyboard
//

import Combine
import Foundation

/// Measures the enabled groups at their own pace, keeps a short history and raises alerts.
class SystemMonitor: ObservableObject {
    @Published var settings: MonitorSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
            if MetricGroup.allCases.contains(where: { isScheduleChanged($0, from: oldValue) }) {
                start()
            }
        }
    }
    @Published private(set) var readings: [MetricGroup: MetricReading] = [:]
    @Published private(set) var history: [MetricGroup: [MetricSample]] = [:]
    /// Whether the user wants the monitor at all. Nothing is measured while it is off.
    @Published var isActive = true {
        didSet { if isActive != oldValue { start() } }
    }
    var onAlert: ((MonitorAlert, MetricReading) -> Void)?

    static let historyLength = 150

    private static let settingsKey = "monitorSettings"
    private let defaults: UserDefaults
    private let sampler = SystemSampler()
    private var alerts = AlertEngine()
    private var loop: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings =
            defaults.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(MonitorSettings.self, from: $0) }
            ?? MonitorSettings()
    }

    /// Whether the last reading reached the alert limit.
    func isOverLimit(_ group: MetricGroup) -> Bool {
        guard let limit = settings[group].limit, let value = readings[group]?.values[group.alertKey]
        else { return false }
        return value >= limit
    }

    /// The group's charts, without those this Mac has no values for (fans, for example).
    func charts(_ group: MetricGroup) -> [MetricChartSpec] {
        group.charts.filter { spec in
            spec == group.charts[0]
                || spec.keys.contains { history[group]?.last?.values[$0] != nil }
        }
    }

    /// Starts measuring, or starts again with new settings.
    func start() {
        loop?.cancel()
        let groups = MetricGroup.allCases.filter { isActive && settings[$0].isEnabled }
        for group in MetricGroup.allCases where !groups.contains(group) {
            readings[group] = nil
            history[group] = nil
            alerts.reset(group)
        }
        guard !groups.isEmpty else { return }
        let intervals = Dictionary(uniqueKeysWithValues: groups.map { ($0, settings[$0].interval) })
        loop = Task { [weak self, sampler] in
            // Rates need two measurements, so the second one comes early.
            var isFirst = true
            var due = intervals.mapValues { _ in 0.0 }
            while !Task.isCancelled {
                let now = ProcessInfo.processInfo.systemUptime
                let groups = Set(due.filter { $0.value <= now }.keys)
                let readings = await sampler.sample(groups)
                guard !Task.isCancelled else { return }
                self?.apply(readings, at: now)
                for group in groups {
                    // Multiples of the interval, so that groups are measured in the same wake-up.
                    let interval = intervals[group] ?? 1
                    due[group] =
                        isFirst ? now + 1 : ((now / interval).rounded(.down) + 1) * interval
                }
                isFirst = false
                let next = due.values.min() ?? now + 1
                let delay = max(next - ProcessInfo.processInfo.systemUptime, 0.05)
                try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(100))
            }
        }
    }

    private func isScheduleChanged(_ group: MetricGroup, from old: MonitorSettings) -> Bool {
        settings[group].isEnabled != old[group].isEnabled
            || settings[group].interval != old[group].interval
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
    }

    private func apply(_ new: [MetricGroup: MetricReading], at time: Double) {
        let date = Date()
        var history = history
        for (group, reading) in new {
            let keys = group.charts.flatMap(\.keys)
            let values = reading.values.filter { keys.contains($0.key) }
            if !values.isEmpty {
                var samples = history[group] ?? []
                samples.append(MetricSample(date: date, values: values))
                history[group] = samples.suffix(Self.historyLength)
            }
            if let value = reading.values[group.alertKey],
                let alert = alerts.add(
                    value, for: group, at: time, settings: settings[group],
                    pause: settings.alertPause * 60)
            {
                onAlert?(alert, reading)
            }
        }
        self.history = history
        readings.merge(new) { $1 }
    }
}
