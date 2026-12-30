//
//  AlertEngine.swift
//  nKeyboard
//

import Foundation

/// Something worth telling the user about.
nonisolated struct MonitorAlert: Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        /// The value stayed at or above the limit.
        case limit
        /// The value rose suddenly above its recent average.
        case jump(from: Double)
    }

    let group: MetricGroup
    let kind: Kind
    let value: Double
}

/// Decides when a group's value deserves an alert. No clock and no system calls, so it can be
/// tested with made-up values.
///
/// - Limit: the value stays at or above the limit for `limitHold` seconds. Sent once, then again
///   only after the value has dropped clearly below the limit and come back.
/// - Jump: every value of the last `jumpHold` seconds (three at least) is above the average of the
///   two minutes before by the chosen amount. A steady high value becomes the new average, so it
///   isn't reported again.
/// - The same kind of alert waits `pause` seconds before it is sent again. A limit reached during
///   the wait is reported after it; a jump, no longer news by then, is dropped.
nonisolated struct AlertEngine {
    private struct State {
        var samples: [(time: Double, value: Double)] = []
        var overSince: Double?
        var isOverReported = false
        var lastLimitAlert = -Double.infinity
        var lastJumpAlert = -Double.infinity
    }

    static let jumpHold = 6.0
    static let averageSpan = 120.0
    private static let minimumRecent = 3
    private static let minimumPast = 5

    private var states: [MetricGroup: State] = [:]

    /// Forgets a group's past, for when it is switched off.
    mutating func reset(_ group: MetricGroup) { states[group] = nil }

    /// Takes a new value, measured at `time` (in seconds, from any origin).
    mutating func add(
        _ value: Double, for group: MetricGroup, at time: Double, settings: GroupSettings,
        pause: Double
    ) -> MonitorAlert? {
        var state = states[group] ?? State()
        defer { states[group] = state }

        // After a gap (sleep, group switched off) the past says nothing about the present.
        if let last = state.samples.last, time - last.time > settings.interval * 3 + 5 {
            state.samples = []
            state.overSince = nil
        }
        state.samples.append((time, value))
        // Long intervals may not fit enough samples in the time span: keep a few whatever their age.
        let needed = Self.minimumRecent + Self.minimumPast
        let oldest = time - Self.averageSpan - Self.jumpHold
        while state.samples.count > needed, state.samples[0].time < oldest {
            state.samples.removeFirst()
        }

        if checkLimit(value, at: time, settings: settings, group: group, pause: pause, &state) {
            // Already told about the high value: don't follow up with "it jumped".
            state.lastJumpAlert = time
            return MonitorAlert(group: group, kind: .limit, value: value)
        }
        if let average = jumpAverage(group, settings.jump, state.samples),
            time - state.lastJumpAlert >= pause
        {
            state.lastJumpAlert = time
            return MonitorAlert(group: group, kind: .jump(from: average), value: value)
        }
        return nil
    }

    private func checkLimit(
        _ value: Double, at time: Double, settings: GroupSettings, group: MetricGroup,
        pause: Double, _ state: inout State
    ) -> Bool {
        guard let limit = settings.limit else {
            state.overSince = nil
            state.isOverReported = false
            return false
        }
        guard value >= limit else {
            state.overSince = nil
            // Hovering around the limit is one event, not many.
            if value < limit * 0.98 { state.isOverReported = false }
            return false
        }
        let since = state.overSince ?? time
        state.overSince = since
        guard !state.isOverReported, time - since >= group.limitHold,
            time - state.lastLimitAlert >= pause
        else { return false }
        state.isOverReported = true
        state.lastLimitAlert = time
        return true
    }

    /// The average the value jumped from, or `nil` if it didn't jump.
    private func jumpAverage(
        _ group: MetricGroup, _ jump: Double?, _ samples: [(time: Double, value: Double)]
    ) -> Double? {
        guard let jump, let now = samples.last?.time else { return nil }
        let inHold = samples.count { $0.time > now - Self.jumpHold }
        let recentCount = max(inHold, Self.minimumRecent)
        let past = samples.dropLast(recentCount)
        guard past.count >= Self.minimumPast else { return nil }
        let average = past.reduce(0) { $0 + $1.value } / Double(past.count)
        // On a busy network, the same amount more is no surprise.
        let floor = max(average + jump, group == .network ? average * 3 : 0)
        return samples.suffix(recentCount).allSatisfy { $0.value >= floor } ? average : nil
    }
}

extension MetricGroup {
    /// Seconds above the limit before an alert. Short bursts are normal for all but disk space.
    nonisolated var limitHold: Double {
        switch self {
        case .cpu, .gpu, .sensors, .network: 30
        case .ram: 10
        case .disk: 0
        }
    }
}

extension MonitorAlert {
    nonisolated var title: String {
        let value = group.alertKey.text(value)
        switch (kind, group) {
        case (.limit, .disk): return "Disk almost full"
        case (.limit, .ram): return "RAM almost full"
        case (.limit, .sensors): return "CPU is hot: \(value)"
        case (.limit, _): return "High \(group.title) usage: \(value)"
        case (.jump, .sensors): return "CPU temperature jumped to \(value)"
        case (.jump, .network): return "Network traffic jumped to \(value)"
        case (.jump, _): return "\(group.title) usage jumped to \(value)"
        }
    }

    nonisolated func body(_ reading: MetricReading) -> String {
        if case .jump(let average) = kind {
            return "The recent average was \(group.alertKey.text(average))."
        }
        switch group {
        case .disk: return "\(reading.text(.diskFree) ?? "?") free."
        case .ram:
            return "\(group.alertKey.text(value)) used, \(reading.text(.swapUsed) ?? "?") in swap."
        default: return "It has stayed high for \(Int(group.limitHold)) seconds."
        }
    }
}
