//
//  PortListView.swift
//  nKeyboard
//

import AppKit
import SwiftUI

/// Content of the port window: the listening ports, with search, open and kill actions.
struct PortListView: View {
    @ObservedObject var scanner: PortScanner
    /// Row waiting for a kill confirmation, shown in place of the row itself.
    @State private var confirming: ListeningPort.ID?
    @State private var query = ""
    @State private var collapsed: Set<String> = []
    @AppStorage("portsShownAsTree") private var isTree = false

    private let rowHeight: CGFloat = 40
    private let folderRowHeight: CGFloat = 28

    var body: some View {
        let ports = scanner.ports(matching: query)
        VStack(spacing: 0) {
            toolbar.padding(12)
            Divider()
            if ports.isEmpty {
                Text(
                    scanner.isScanning ? "Scanning…" : query.isEmpty ? "No open ports" : "No match"
                )
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(ports)
            }
            Divider()
            HStack {
                Text(ports.count == 1 ? "1 port" : "\(ports.count) ports")
                    .foregroundStyle(.secondary)
                Spacer()
                if let message = scanner.message {
                    Text(message).foregroundStyle(.red).lineLimit(1)
                }
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .frame(minWidth: 340, minHeight: 260)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField("Port, app or folder", text: $query)
                .textFieldStyle(.roundedBorder)
            Picker("View", selection: $isTree) {
                Image(systemName: "list.bullet").accessibilityLabel("List").tag(false)
                Image(systemName: "list.bullet.indent").accessibilityLabel("Folder tree").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Show as list or folder tree")
            Button {
                confirming = nil
                scanner.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(scanner.isScanning)
            .keyboardShortcut("r")
            .help("Scan again (⌘R)")
            .accessibilityLabel("Scan ports again")
        }
    }

    private func list(_ ports: [ListeningPort]) -> some View {
        // Overlay scroll bars are drawn over the rows and would cover the kill buttons, so keep a
        // gutter for them. Always-visible (legacy) bars already take their own space.
        let gutter =
            NSScroller.preferredScrollerStyle == .overlay
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay) : 0
        return ScrollView {
            LazyVStack(spacing: 0) {
                if isTree {
                    // Searching shows every match, whatever was collapsed before.
                    ForEach(PortTree(ports).rows(collapsed: query.isEmpty ? collapsed : [])) {
                        treeRow($0).frame(height: height(of: $0))
                    }
                } else {
                    ForEach(ports) { item in
                        portRow(
                            item, title: item.folderName ?? item.processName,
                            subtitle: item.displayPath.map { "\(item.processName) · \($0)" }
                        )
                        .frame(height: rowHeight)
                    }
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, max(gutter, 12))
            .padding(.vertical, 4)
        }
    }

    private func height(of row: PortTreeRow) -> CGFloat {
        if case .folder = row { folderRowHeight } else { rowHeight }
    }

    @ViewBuilder
    private func treeRow(_ row: PortTreeRow) -> some View {
        switch row {
        case .folder(let path, let name, let depth, let count):
            let isCollapsed = query.isEmpty && collapsed.contains(path)
            Button {
                collapsed.formSymmetricDifference([path])
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .frame(width: 10)
                    Image(systemName: "folder")
                    Text(name).truncationMode(.head)
                    Spacer(minLength: 0)
                    Text(verbatim: "\(count)")
                }
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!query.isEmpty)
            .padding(.leading, indent(depth))
            .help(name)
        case .port(let item, let title, let depth):
            portRow(
                item, title: title, subtitle: title == item.processName ? nil : item.processName
            )
            .padding(.leading, indent(depth))
        }
    }

    private func indent(_ depth: Int) -> CGFloat { CGFloat(depth) * 16 }

    @ViewBuilder
    private func portRow(_ item: ListeningPort, title: String, subtitle: String?) -> some View {
        if scanner.stopping.contains(item.pid) {
            HStack {
                Text("Stopping \(item.processName)…")
                    .foregroundStyle(.secondary)
                Spacer()
                ProgressView().controlSize(.small)
            }
        } else if confirming == item.id {
            confirmation(item)
        } else {
            HStack(spacing: 4) {
                Button {
                    scanner.open(item)
                } label: {
                    HStack(spacing: 8) {
                        Text(verbatim: "\(item.port)")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 52, alignment: .leading)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title)
                            if let subtitle {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    "Open \(item.url?.absoluteString ?? "") in Chrome\n\(item.folder?.path ?? "")")

                Button {
                    confirming = item.id
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .help("Kill \(item.processName) (PID \(String(item.pid)))")
                .accessibilityLabel("Kill port \(String(item.port))")
            }
        }
    }

    private func confirmation(_ item: ListeningPort) -> some View {
        let force = scanner.unresponsive.contains(item.pid)
        let others = scanner.otherPorts(of: item)
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(force ? "Force kill" : "Kill") \(item.processName)?")
                if !others.isEmpty {
                    Text("Also closes \(others.map(String.init).joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
            Button("Cancel") { confirming = nil }
            Button(force ? "Force" : "Kill", role: .destructive) {
                confirming = nil
                scanner.stop(item, force: force)
            }
            .tint(.red)
        }
    }
}
