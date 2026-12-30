//
//  AppMemoryView.swift
//  nKeyboard
//

import SwiftUI

/// The apps that use the most memory, on the RAM page.
struct AppMemoryView: View {
    /// `nil` until the first answer.
    @State private var apps: [AppMemory]?

    private static let count = 12

    var body: some View {
        let shown = apps?.prefix(Self.count) ?? []
        let others = apps?.dropFirst(Self.count) ?? []
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Memory by app").font(.headline)
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(shown) { row($0, largest: shown.first?.bytes ?? 1) }
            if !others.isEmpty {
                Divider()
                MetricRow(
                    name: "\(others.count) others",
                    value: MetricUnit.memory.text(others.reduce(0) { $0 + $1.bytes }))
            }
        }
        // Runs only while the page is on screen.
        .task {
            while !Task.isCancelled {
                apps = await AppMemory.read()
                try? await Task.sleep(for: .seconds(TopProcess.interval(.ram)))
            }
        }
    }

    private var status: String {
        guard let apps else { return "Measuring…" }
        if apps.isEmpty { return "Not available" }
        return "Helpers included. Compressed memory counts at full size, "
            + "so the sum can exceed the RAM in use."
    }

    private func row(_ app: AppMemory, largest: Double) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(verbatim: app.name).lineLimit(1)
                Text(app.processCount == 1 ? "1 process" : "\(app.processCount) processes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: MetricUnit.memory.text(app.bytes)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            GeometryReader { area in
                Capsule().fill(ChartColor.first)
                    .frame(width: max(area.size.width * app.bytes / max(largest, 1), 4))
            }
            .frame(height: 4)
        }
        .help(app.id)
        .accessibilityElement(children: .combine)
    }
}
