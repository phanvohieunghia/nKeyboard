//
//  UninstallView.swift
//  nKeyboard
//

import AppKit
import SwiftUI

/// Sheet that shows what belongs to an app and moves what is ticked to the Trash.
struct UninstallView: View {
    let app: FolderSize
    /// All installed apps, to tell their files apart.
    let installed: [URL]
    /// Called with the paths that are gone.
    let onRemove: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let url: URL
        let label: String
        /// `nil` for files the scan didn't measure.
        let bytes: Double?
        var id: String { url.path }
        var isProtected: Bool { AppUninstaller.isProtected(url) }
    }

    /// `nil` while searching.
    @State private var items: [Item]?
    @State private var kept: Set<String> = []
    @State private var isWorking = false
    @State private var message: String?
    /// Whether files are left that couldn't be moved.
    @State private var isPartlyDone = false

    private var selected: [Item] {
        (items ?? []).filter { !$0.isProtected && !kept.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isPartlyDone ? "Some files are left" : "Uninstall \(app.label)?")
                    .font(.headline)
                Text(
                    message
                        ?? "\(app.label) will quit. Everything ticked goes to the Trash, including "
                        + "settings and documents stored in these folders. Untick what you want to keep."
                )
                .font(.callout)
                .foregroundStyle(message == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .fixedSize(horizontal: false, vertical: true)
            }
            if let items {
                ScrollView {
                    VStack(spacing: 8) { ForEach(items) { row($0) } }.padding(10)
                }
                .frame(height: min(CGFloat(items.count) * 26 + 20, 320))
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                if items.contains(where: \.isProtected) {
                    Text(
                        "Files in /System are managed by macOS and stay. Remove simulators in Xcode, "
                            + "Settings, Components, before you uninstall it."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80)
            }
            HStack {
                Text(
                    "\(MetricUnit.storage.text(selected.reduce(0) { $0 + ($1.bytes ?? 0) })) selected"
                )
                .monospacedDigit()
                .foregroundStyle(.secondary)
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button(isPartlyDone ? "Close" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isPartlyDone ? "Try Again" : "Move to Trash", role: .destructive) {
                    Task { await uninstall() }
                }
                .disabled(selected.isEmpty)
            }
            .disabled(isWorking)
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled(isWorking)
        .task { await search() }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { !item.isProtected && !kept.contains(item.id) },
                    set: { if $0 { kept.remove(item.id) } else { kept.insert(item.id) } })
            ) {
                Text(verbatim: item.label).lineLimit(1).truncationMode(.middle)
            }
            .disabled(item.isProtected || isWorking)
            .help(item.label)
            Spacer()
            Text(verbatim: item.bytes.map(MetricUnit.storage.text) ?? "Not measured")
                .monospacedDigit()
                .foregroundStyle(item.bytes == nil ? .tertiary : .secondary)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Show in Finder")
            .accessibilityLabel("Show in Finder")
        }
    }

    private func search() async {
        let url = app.url
        let installed = installed
        let parts = app.children
        let small = await Task.detached {
            AppDataMatcher.smallFiles(of: url, installed: installed, parts: parts.map(\.url))
        }.value
        items =
            parts.map { Item(url: $0.url, label: $0.displayPath, bytes: $0.bytes) }
            + small.map {
                Item(
                    url: $0, label: ($0.path as NSString).abbreviatingWithTildeInPath, bytes: nil)
            }
    }

    private func uninstall() async {
        isWorking = true
        defer { isWorking = false }
        let files = selected.map(\.url)
        do {
            let left = Set(try await AppUninstaller.uninstall(app.url, files: files).map(\.path))
            onRemove(Set(files.map(\.path)).subtracting(left))
            if left.isEmpty { return dismiss() }
            items = items?.filter { left.contains($0.id) }
            isPartlyDone = true
            message =
                "macOS didn't allow moving these. Show them in Finder and move them to the Trash "
                + "there, or allow nKeyboard under Privacy & Security, Full Disk Access."
        } catch {
            message = "\(app.label) is still open. Quit it, then try again. Nothing was removed."
        }
    }
}
