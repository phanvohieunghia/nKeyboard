//
//  TunnelListView.swift
//  nKeyboard
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// SSH tunnels page: the saved tunnels, with a switch to open and close each one.
struct TunnelListView: View {
    @ObservedObject var manager: TunnelManager
    /// Tunnel in the form: a saved one, or a new one.
    @State private var editing: SSHTunnel?
    /// Row waiting for a delete confirmation.
    @State private var confirming: SSHTunnel.ID?

    var body: some View {
        VStack(spacing: 0) {
            if manager.tunnels.isEmpty {
                ContentUnavailableView {
                    Label("No tunnels", systemImage: "terminal")
                } description: {
                    Text("Save an ssh -L command to open and close it with a switch.")
                } actions: {
                    Button("Add Tunnel") { editing = SSHTunnel() }
                }
            } else {
                List(manager.tunnels) { tunnel in
                    row(tunnel).padding(.vertical, 4)
                }
                Divider()
                HStack {
                    Text("\(manager.openCount) of \(manager.tunnels.count) open")
                    Spacer()
                    Text("Tunnels close when nKeyboard quits")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .frame(minWidth: 340, maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
        .toolbar {
            Button {
                editing = SSHTunnel()
            } label: {
                Label("Add Tunnel", systemImage: "plus")
            }
            .keyboardShortcut("n")
            .help("Add a tunnel (⌘N)")
        }
        .sheet(item: $editing) { TunnelForm(tunnel: $0, save: manager.save) }
    }

    @ViewBuilder
    private func row(_ tunnel: SSHTunnel) -> some View {
        if confirming == tunnel.id {
            HStack(spacing: 6) {
                Text("Delete \(tunnel.title)?").lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Button("Cancel") { confirming = nil }
                Button("Delete", role: .destructive) {
                    confirming = nil
                    manager.delete(tunnel)
                }
                .tint(.red)
            }
        } else {
            HStack(spacing: 10) {
                Toggle(tunnel.title, isOn: manager.binding(for: tunnel))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tunnel.title)
                    Text(
                        verbatim: "localhost:\(tunnel.localPort) → "
                            + "\(tunnel.remoteHost):\(tunnel.remotePort) · \(tunnel.server)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if case .failed(let message, let detail) = manager.state(of: tunnel) {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .help(detail)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer(minLength: 0)
                status(tunnel)
                iconButton("Edit", symbol: "pencil", tunnel) { editing = tunnel }
                iconButton("Delete", symbol: "trash", tunnel) { confirming = tunnel.id }
            }
            .contextMenu {
                Button("Copy ssh Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tunnel.command, forType: .string)
                }
            }
        }
    }

    @ViewBuilder
    private func status(_ tunnel: SSHTunnel) -> some View {
        switch manager.state(of: tunnel) {
        case .connecting:
            ProgressView().controlSize(.small).accessibilityLabel("Connecting")
        case .open:
            Button("Open") {
                if let url = tunnel.url { NSWorkspace.shared.open(url) }
            }
            .controlSize(.small)
            .help("Open \(tunnel.url?.absoluteString ?? "") in the browser")
        case .closed, .failed:
            EmptyView()
        }
    }

    private func iconButton(
        _ title: String, symbol: String, _ tunnel: SSHTunnel, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel("\(title) \(tunnel.title)")
    }
}

extension TunnelManager {
    /// The switch of a tunnel.
    func binding(for tunnel: SSHTunnel) -> Binding<Bool> {
        Binding(
            get: { self.isOn(tunnel) },
            set: { if $0 { self.open(tunnel) } else { self.close(tunnel) } })
    }
}

/// Form to add or edit a tunnel.
private struct TunnelForm: View {
    let save: (SSHTunnel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tunnel: SSHTunnel
    // Ports are edited as text, so that a field can be empty or half typed.
    @State private var sshPort: String
    @State private var localPort: String
    @State private var remotePort: String
    @State private var isChoosingKey = false
    private let isNew: Bool

    init(tunnel: SSHTunnel, save: @escaping (SSHTunnel) -> Void) {
        self.save = save
        isNew = tunnel.server.isEmpty
        _tunnel = State(initialValue: tunnel)
        _sshPort = State(initialValue: tunnel.sshPort.map(String.init) ?? "")
        _localPort = State(initialValue: isNew ? "" : String(tunnel.localPort))
        _remotePort = State(initialValue: isNew ? "" : String(tunnel.remotePort))
    }

    var body: some View {
        let result = result
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "New tunnel" : "Edit tunnel") {
                    TextField("Name", text: $tunnel.name, prompt: Text("Optional"))
                    TextField("Server", text: $tunnel.server, prompt: Text(verbatim: "user@ip"))
                    TextField("SSH port", text: $sshPort, prompt: Text(verbatim: "22"))
                    keyRow
                }
                Section {
                    TextField("Port on this Mac", text: $localPort, prompt: Text("e.g. 12646"))
                    TextField("Host on the server's side", text: $tunnel.remoteHost)
                    TextField(
                        "Port on the server's side", text: $remotePort,
                        prompt: Text(localPort.isEmpty ? "Same port" : localPort))
                } header: {
                    Text("Forwarding")
                } footer: {
                    Text(result.isValid ? result.command : "Fill in the server and the ports.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .formStyle(.grouped)
            .fileImporter(isPresented: $isChoosingKey, allowedContentTypes: [.data]) {
                if case .success(let url) = $0 { tunnel.keyPath = privateKey(url).path }
            }
            .fileDialogDefaultDirectory(.homeDirectory.appending(path: ".ssh"))
            .fileDialogBrowserOptions(.includeHiddenFiles)
            .fileDialogMessage("Choose the private key, the file without .pub")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!result.isValid)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var keyRow: some View {
        LabeledContent("SSH key") {
            if let path = tunnel.keyPath {
                Text((path as NSString).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
                Button {
                    tunnel.keyPath = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .help("Let ssh pick the key")
                .accessibilityLabel("Remove the SSH key")
            } else {
                Text("Automatic").foregroundStyle(.secondary)
            }
            Button("Choose…") { isChoosingKey = true }
        }
    }

    /// The two halves of a key sit side by side: take the private one if the public one was chosen.
    private func privateKey(_ url: URL) -> URL {
        let other = url.deletingPathExtension()
        return url.pathExtension == "pub" && FileManager.default.fileExists(atPath: other.path)
            ? other : url
    }

    /// The tunnel as typed. Text that isn't a number gives port 0, which isn't valid.
    private var result: SSHTunnel {
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func port(_ text: String) -> Int { Int(trim(text)) ?? 0 }
        var result = tunnel
        result.name = trim(tunnel.name)
        result.server = trim(tunnel.server)
        result.remoteHost = trim(tunnel.remoteHost)
        result.sshPort = trim(sshPort).isEmpty ? nil : port(sshPort)
        result.localPort = port(localPort)
        result.remotePort = port(trim(remotePort).isEmpty ? localPort : remotePort)
        return result
    }
}

#Preview {
    TunnelListView(manager: TunnelManager())
}
