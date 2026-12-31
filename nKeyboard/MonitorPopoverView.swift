//
//  MonitorPopoverView.swift
//  nKeyboard
//

import SwiftUI

/// Small popover below a group's menu bar item: history, a few values and the top processes.
struct MonitorPopoverView: View {
    @ObservedObject var monitor: SystemMonitor
    let group: MetricGroup
    let openDetails: () -> Void
    /// `nil` until the first answer.
    @State private var processes: [TopProcess]?

    var body: some View {
        let reading = monitor.readings[group]
        VStack(alignment: .leading, spacing: 10) {
            Label(group.title, systemImage: group.symbolName).font(.headline)
            MetricHeadline(monitor: monitor, group: group, size: 24)
            ForEach(monitor.charts(group)) { spec in
                MetricChart(
                    spec: spec, history: monitor.history[group] ?? [],
                    interval: monitor.settings[group].interval, isCompact: true
                )
                .frame(height: 80)
            }
            Divider()
            VStack(spacing: 5) {
                ForEach(group.popoverKeys, id: \.self) { key in
                    MetricRow(name: key.name, value: reading?.text(key))
                }
                ForEach(reading?.facts ?? [], id: \.name) {
                    MetricRow(name: $0.name, value: $0.value)
                }
            }
            if TopProcess.isAvailable(group) {
                Divider()
                topProcesses
            }
            Divider()
            Button(action: openDetails) {
                HStack {
                    Text("Details")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The only control, so it gets the focus on opening: the ring would always show.
            .focusEffectDisabled()
        }
        .padding(14)
        .frame(width: 270)
        // Runs only while the popover is on screen.
        .task {
            guard TopProcess.isAvailable(group) else { return }
            while !Task.isCancelled {
                processes = await TopProcess.read(group)
                try? await Task.sleep(for: .seconds(TopProcess.interval(group)))
            }
        }
    }

    private var topProcesses: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Top processes").font(.caption).foregroundStyle(.secondary)
            // Always the same number of rows, so the popover doesn't change height.
            ForEach(0..<TopProcess.count, id: \.self) { index in
                if let processes, index < processes.count {
                    MetricRow(name: processes[index].name, value: processes[index].usage)
                } else {
                    MetricRow(name: processes == nil ? "…" : " ", value: "")
                }
            }
        }
    }
}
