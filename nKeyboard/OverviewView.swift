//
//  OverviewView.swift
//  nKeyboard
//

import SwiftUI

/// All groups at a glance, one card each. A click on a card opens the group's page.
struct OverviewView: View {
    @ObservedObject var monitor: SystemMonitor
    let open: (MetricGroup) -> Void

    private let spacing: CGFloat = 12
    private let padding: CGFloat = 16
    private let minimumHeight: CGFloat = 184

    var body: some View {
        // The cards share the whole window, and scroll only when it is too small for them.
        GeometryReader { area in
            let columns = area.size.width >= 860 ? 3 : area.size.width >= 500 ? 2 : 1
            let rows = MetricGroup.allCases.count / columns
            let free = area.size.height - 2 * padding - CGFloat(rows - 1) * spacing
            let height = max(minimumHeight, free / CGFloat(rows))
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(spacing: spacing), count: columns),
                    spacing: spacing
                ) {
                    ForEach(MetricGroup.allCases) { group in
                        Button {
                            open(group)
                        } label: {
                            OverviewCard(monitor: monitor, group: group, height: height)
                        }
                        .buttonStyle(.plain)
                        .help("Show \(group.title) details")
                    }
                }
                .padding(padding)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct OverviewCard: View {
    @ObservedObject var monitor: SystemMonitor
    let group: MetricGroup
    let height: CGFloat
    @State private var isHovered = false

    /// Room for larger text, the time axis and more values.
    private var isLarge: Bool { height >= 300 }

    private var keys: [MetricKey] {
        guard isLarge else { return group.overviewKeys }
        var keys = group.overviewKeys
        for key in group.popoverKeys + group.detailKeys where !keys.contains(key) {
            keys.append(key)
        }
        return Array(keys.prefix(4))
    }

    var body: some View {
        let isEnabled = monitor.settings[group].isEnabled
        VStack(alignment: .leading, spacing: isLarge ? 12 : 8) {
            header(isEnabled: isEnabled)
            if isEnabled {
                MetricChart(
                    spec: group.charts[0], history: monitor.history[group] ?? [],
                    interval: monitor.settings[group].interval, isCompact: !isLarge
                )
                // Clicks belong to the card.
                .allowsHitTesting(false)
                VStack(spacing: isLarge ? 6 : 3) {
                    ForEach(keys, id: \.self) { key in
                        row(key)
                    }
                }
                .font(isLarge ? .body : .callout)
            } else {
                Text("Not monitored")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(isLarge ? 16 : 12)
        .frame(height: height)
        .background(
            .quaternary.opacity(isHovered ? 0.7 : 0.4), in: RoundedRectangle(cornerRadius: 10)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
    }

    private func header(isEnabled: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: group.symbolName).foregroundStyle(.secondary)
            Text(group.title).font(isLarge ? .title3.weight(.semibold) : .headline)
            Spacer()
            if monitor.isOverLimit(group) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .help("Above the alert limit")
                    .accessibilityLabel("Above the alert limit")
            }
            Text(verbatim: isEnabled ? monitor.readings[group]?.text(group.alertKey) ?? "–" : "Off")
                .font(isLarge ? .largeTitle.weight(.semibold) : .title2.weight(.semibold))
                .monospacedDigit()
        }
    }

    /// Not a `MetricRow`: its selectable text would swallow the click.
    private func row(_ key: MetricKey) -> some View {
        HStack {
            Text(verbatim: key.name)
            Spacer()
            Text(verbatim: monitor.readings[group]?.text(key) ?? "Not available").monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}
