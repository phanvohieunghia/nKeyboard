//
//  FolderListView.swift
//  nKeyboard
//

import AppKit
import SwiftUI

/// What takes the most space, on the disk page: by app or by folder. Rows open to show what is
/// inside.
struct FolderListView: View {
    @ObservedObject var scanner: FolderScanner
    /// Size of all apps and data, to tell how much the list doesn't explain.
    let dataSize: Double?
    /// Whether apps get an uninstall button.
    let canUninstall: Bool
    @State private var showsApps = true
    /// Identifiers of the open rows.
    @State private var open: Set<String> = []

    @State private var uninstalling: FolderSize?

    private static let count = 15
    private static let fullDiskAccessSettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    var body: some View {
        let items = showsApps ? scanner.apps : scanner.folders
        let shown = Array(items.prefix(Self.count))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Largest apps and folders").font(.headline)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if scanner.progress != nil {
                    Button("Stop") { scanner.stop() }
                } else {
                    Button(scanner.finished == nil ? "Scan" : "Scan Again") { scanner.start() }
                }
            }
            if let progress = scanner.progress {
                ProgressView(value: progress).accessibilityLabel("Scan progress")
            }
            if scanner.progress != nil || !scanner.folders.isEmpty {
                Picker("Group by", selection: $showsApps) {
                    Text("Apps").tag(true)
                    Text("Folders").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if showsApps {
                    Text(
                        scanner.finished == nil
                            ? "Apps are listed once the scan is finished."
                            : "Each app with its data, matched by folder name, so some may be missing."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            ForEach(rows(of: shown)) { row($0, largest: shown.first?.bytes ?? 1) }
            if scanner.finished != nil { rest(items) }
            if scanner.finished != nil, !FolderScanner.canReadEverything() {
                HStack {
                    Text(
                        "macOS hides some folders, such as the Trash, Mail and browser profiles. "
                            + "Allow Full Disk Access, then scan again to include them."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings") {
                        NSWorkspace.shared.open(Self.fullDiskAccessSettings)
                    }
                }
            }
        }
        .sheet(item: $uninstalling) { app in
            UninstallView(
                app: app, installed: scanner.apps.map(\.url),
                onRemove: { scanner.remove($0) })
        }
    }

    @ViewBuilder private func rest(_ items: [FolderSize]) -> some View {
        let smaller = items.dropFirst(Self.count).reduce(0) { $0 + $1.bytes }
        let listed = items.reduce(0) { $0 + $1.bytes }
        let scanned = scanner.folders.reduce(0) { $0 + $1.bytes }
        Divider()
        MetricRow(
            name: showsApps ? "Smaller apps" : "Smaller folders",
            value: MetricUnit.storage.text(smaller))
        if showsApps {
            MetricRow(
                name: "Folders of no known app",
                value: MetricUnit.storage.text(max(scanned - listed, 0)))
        }
        if let dataSize, dataSize > scanned {
            MetricRow(
                name: "Other, or not readable", value: MetricUnit.storage.text(dataSize - scanned))
        }
    }

    private var status: String {
        if scanner.progress != nil { return "Scanning…" }
        if let finished = scanner.finished {
            return "Scanned at \(finished.formatted(date: .omitted, time: .shortened))"
        }
        return "Takes a few minutes. macOS may ask for access to some folders."
    }

    private struct Row: Identifiable {
        let id: String
        let item: FolderSize
        let level: Int
        /// Stands for what is in a folder but not listed.
        var isRemainder = false
    }

    /// The items and, below each open one, what is inside.
    private func rows(of items: [FolderSize], level: Int = 0) -> [Row] {
        items.flatMap { item -> [Row] in
            var rows = [Row(id: item.id, item: item, level: level)]
            guard open.contains(item.id), !item.children.isEmpty else { return rows }
            rows += self.rows(of: item.children, level: level + 1)
            let remainder = item.bytes - item.children.reduce(0) { $0 + $1.bytes }
            if remainder >= FolderSize.smallest {
                let other = FolderSize(
                    id: item.id + "/*", url: item.url, label: "Files and smaller folders",
                    bytes: remainder, children: [])
                rows.append(Row(id: other.id, item: other, level: level + 1, isRemainder: true))
            }
            return rows
        }
    }

    private func row(_ row: Row, largest: Double) -> some View {
        let item = row.item
        let isOpen = open.contains(item.id)
        return HStack(alignment: .top, spacing: 6) {
            Button {
                if isOpen { open.remove(item.id) } else { open.insert(item.id) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 14, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(item.children.isEmpty ? 0 : 1)
            .disabled(item.children.isEmpty)
            .accessibilityHidden(item.children.isEmpty)
            .accessibilityLabel(isOpen ? "Hide contents" : "Show contents")
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                VStack(spacing: 4) {
                    HStack {
                        Text(verbatim: item.label).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(row.isRemainder ? .secondary : .primary)
                        Spacer()
                        Text(verbatim: MetricUnit.storage.text(item.bytes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    GeometryReader { area in
                        Capsule().fill(ChartColor.first.opacity(row.level == 0 ? 1 : 0.5))
                            .frame(
                                width: max(area.size.width * item.bytes / max(largest, 1), 4))
                    }
                    .frame(height: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show \(item.displayPath) in Finder")
            if canUninstall, showsApps, row.level == 0 {
                Button {
                    uninstalling = item
                } label: {
                    Image(systemName: "trash").frame(width: 20, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                // The app can't remove itself while it runs.
                .opacity(AppUninstaller.canUninstall(item) ? 1 : 0)
                .disabled(!AppUninstaller.canUninstall(item) || scanner.progress != nil)
                .help("Uninstall \(item.label)…")
                .accessibilityLabel("Uninstall \(item.label)")
            }
        }
        .padding(.leading, CGFloat(row.level) * 18)
    }
}
