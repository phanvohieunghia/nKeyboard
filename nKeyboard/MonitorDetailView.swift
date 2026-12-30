//
//  MonitorDetailView.swift
//  nKeyboard
//

import SwiftUI

/// Page of one group in the main window: its value, charts, details and options.
struct MonitorDetailView: View {
    @ObservedObject var monitor: SystemMonitor
    let folderScanner: FolderScanner
    let group: MetricGroup
    let canUninstall: Bool

    private var reading: MetricReading? { monitor.readings[group] }

    var body: some View {
        if monitor.settings[group].isEnabled {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    MetricHeadline(monitor: monitor, group: group, size: 34)
                    ForEach(monitor.charts(group)) { spec in
                        MetricChart(
                            spec: spec, history: monitor.history[group] ?? [],
                            interval: monitor.settings[group].interval,
                            limit: spec.keys.contains(group.alertKey)
                                ? monitor.settings[group].limit : nil
                        )
                        .frame(height: spec == group.charts[0] ? 180 : 110)
                    }
                    if let cores = reading?.cores, !cores.isEmpty { CoreBars(cores: cores) }
                    if !group.partKeys.isEmpty, let reading {
                        PartsChart(group: group, reading: reading)
                    }
                    if group == .ram { AppMemoryView() }
                    details
                    if group == .disk {
                        FolderListView(
                            scanner: folderScanner, dataSize: reading?.values[.diskData],
                            canUninstall: canUninstall)
                    }
                    GroupOptionsView(group: group, settings: $monitor.settings[group])
                }
                .padding(20)
            }
        } else {
            ContentUnavailableView {
                Label("\(group.title) is off", systemImage: group.symbolName)
            } actions: {
                Button("Turn On") { monitor.settings[group].isEnabled = true }
            }
        }
    }

    private var details: some View {
        VStack(spacing: 0) {
            ForEach(group.detailKeys, id: \.self) { key in
                Divider()
                MetricRow(name: key.name, value: reading?.text(key)).padding(.vertical, 7)
            }
            ForEach(reading?.facts ?? [], id: \.name) {
                Divider()
                MetricRow(name: $0.name, value: $0.value).padding(.vertical, 7)
            }
        }
    }
}

/// The group's main value in large type, with a warning when it is above the alert limit.
struct MetricHeadline: View {
    @ObservedObject var monitor: SystemMonitor
    let group: MetricGroup
    let size: CGFloat

    var body: some View {
        let reading = monitor.readings[group]
        let isOverLimit = monitor.isOverLimit(group)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: reading?.text(group.alertKey) ?? "–")
                    .font(.system(size: size, weight: .semibold))
                    .monospacedDigit()
                Text(caption(reading)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if isOverLimit {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .help("Above the alert limit")
                        .accessibilityLabel("Above the alert limit")
                }
            }
            // The disk chart shows its activity, so show how full it is here.
            if group == .disk, let usage = reading?.values[.diskUsage] {
                ProgressView(value: min(max(usage, 0), 100), total: 100)
                    .tint(isOverLimit ? .red : .accentColor)
                    .accessibilityLabel("Disk usage")
            }
        }
    }

    private func caption(_ reading: MetricReading?) -> String {
        switch group {
        case .cpu, .gpu: "in use"
        case .ram:
            "of \(reading?.text(.ramTotal) ?? "–") used"
        case .disk:
            "of \(reading?.text(.diskTotal) ?? "–") used"
        case .sensors: "CPU average"
        case .network: "up and down"
        }
    }
}

/// A name and its value, or "Not available".
struct MetricRow: View {
    let name: String
    let value: String?

    var body: some View {
        HStack {
            Text(verbatim: name).lineLimit(1)
            Spacer()
            Text(verbatim: value ?? "Not available")
                .monospacedDigit()
                .foregroundStyle(value == nil ? .tertiary : .secondary)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}
