//
//  MetricChart.swift
//  nKeyboard
//

import Charts
import SwiftUI

/// The last readings of up to two values with the same unit, shown under the pointer on hover.
struct MetricChart: View {
    let spec: MetricChartSpec
    let history: [MetricSample]
    /// Seconds between two samples.
    let interval: Double
    /// Alert limit to draw as a dashed line.
    var limit: Double?
    /// For popovers: no time axis, fewer labels.
    var isCompact = false
    @State private var hoverDate: Date?

    private var unit: MetricUnit { spec.keys[0].unit }

    /// Time the axis covers, in seconds.
    private var span: Double { interval * Double(SystemMonitor.historyLength) }

    /// The samples the time axis covers. After a pause, such as sleep, older ones are left in the
    /// history, and Swift Charts would draw them outside the chart.
    private var visible: [MetricSample] {
        guard let end = history.last?.date else { return [] }
        return history.filter { $0.date >= end.addingTimeInterval(-span) }
    }

    private var hovered: MetricSample? {
        hoverDate.flatMap { date in
            visible.min {
                abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
            }
        }
    }

    var body: some View {
        let end = history.last?.date ?? .now
        VStack(alignment: .leading, spacing: isCompact ? 4 : 8) {
            legend
            chart
                .chartXScale(domain: end.addingTimeInterval(-span)...end)
                .chartYScale(domain: 0...top)
                .chartXAxis {
                    if !isCompact {
                        AxisMarks(values: .automatic(desiredCount: 4)) {
                            AxisValueLabel(
                                format: span < 240
                                    ? .dateTime.hour().minute().second()
                                    : .dateTime.hour().minute())
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: isCompact ? 2 : 4)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(verbatim: unit.text(number))
                            }
                        }
                    }
                }
                .chartXSelection(value: $hoverDate)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(spec.keys, id: \.self) { key in
                ForEach(visible) { sample in
                    if let value = sample.values[key] {
                        // Two filled areas would hide each other, so only a lone line gets one.
                        if spec.keys.count == 1 {
                            AreaMark(x: .value("Time", sample.date), y: .value(key.name, value))
                                .foregroundStyle(color(key).opacity(0.25))
                        }
                        LineMark(
                            x: .value("Time", sample.date), y: .value(key.name, value),
                            series: .value("Value", key.name)
                        )
                        .foregroundStyle(color(key))
                        .lineStyle(
                            StrokeStyle(
                                lineWidth: isCompact ? 1.5 : 2, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            if let limit {
                RuleMark(y: .value("Limit", limit))
                    .foregroundStyle(.red.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let hovered {
                RuleMark(x: .value("Time", hovered.date))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
    }

    /// Names the lines, and shows their values at the hovered moment.
    private var legend: some View {
        HStack(spacing: 12) {
            if spec.keys.count == 1 { Text(verbatim: spec.title) }
            ForEach(spec.keys, id: \.self) { key in
                HStack(spacing: 5) {
                    if spec.keys.count > 1 {
                        Capsule().fill(color(key)).frame(width: 12, height: 3)
                        Text(verbatim: key.name)
                    }
                    if let hovered {
                        Text(verbatim: hovered.values[key].map(key.text) ?? "–")
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                }
            }
            if let limit, !isCompact {
                HStack(spacing: 5) {
                    Text(verbatim: "- -").foregroundStyle(.red)
                    Text(verbatim: "Alert at \(unit.text(limit))")
                }
            }
            Spacer(minLength: 0)
            if let hovered, !isCompact {
                Text(hovered.date, format: .dateTime.hour().minute().second()).monospacedDigit()
            }
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func color(_ key: MetricKey) -> Color {
        key == spec.keys[0] ? ChartColor.first : ChartColor.second
    }

    /// Top of the vertical axis: fixed for percentages and temperatures, so that small wiggles
    /// don't look dramatic.
    private var top: Double {
        let highest = visible.flatMap { sample in spec.keys.compactMap { sample.values[$0] } }.max()
        return switch unit {
        case .percent: 100
        case .temperature: max(110, highest ?? 0)
        case .rpm: max(1000, (highest ?? 0) * 1.1)
        default: max(100_000, (highest ?? 0) * 1.1)
        }
    }
}

/// How busy each core is, one bar per core.
struct CoreBars: View {
    let cores: [Double]
    private let height: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cores").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(cores.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(.quaternary)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(ChartColor.first)
                                .frame(height: height * min(max(cores[index], 0), 100) / 100)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .frame(maxWidth: 28)
                        .frame(height: height)
                        .help("Core \(index + 1): \(MetricUnit.percent.text(cores[index]))")
                        .accessibilityLabel("Core \(index + 1)")
                        .accessibilityValue(MetricUnit.percent.text(cores[index]))
                }
            }
        }
    }
}

/// Hues that stay apart for color-blind readers, stepped for light and dark windows.
enum ChartColor {
    static let first = adaptive(light: 0x257de0, dark: 0x338ced)
    static let second = adaptive(light: 0xf47230, dark: 0xe76624)
    static let third = adaptive(light: 0x00b894, dark: 0x00a888)
    static let fourth = adaptive(light: 0xf2a600, dark: 0xd28e05)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let hex =
                    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                    blue: CGFloat(hex & 0xff) / 255, alpha: 1)
            })
    }
}
