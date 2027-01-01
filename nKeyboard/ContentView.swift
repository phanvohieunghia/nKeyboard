// Xcode reindex trigger for HotkeyRecorderView visibility
//
//  ContentView.swift
//  nKeyboard
//
//  Created by Noah on 30/5/26.
//

import SwiftUI

/// Popover opened from the menu bar: status and everyday switches. The rest is in `SettingsView`.
struct ContentView: View {
    @ObservedObject var manager: InputSourceManager
    @ObservedObject var features: AppFeatures
    @ObservedObject var tunnels: TunnelManager
    @ObservedObject var brightness: BrightnessManager
    let openSettings: () -> Void
    let openDisplays: () -> Void
    let openPorts: () -> Void
    let openTunnels: () -> Void
    let openMonitor: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("nKeyboard").font(.headline)
                    Text(manager.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape").font(.system(size: 14))
                }
                .buttonStyle(.borderless)
                .help("Settings")
                .accessibilityLabel("Settings")
            }

            if !manager.hasAccessibility {
                Button {
                    manager.openAccessibilitySettings()
                } label: {
                    Label(
                        "Allow Accessibility access", systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
            } else if manager.isKeyAccessBlocked {
                VStack(alignment: .leading, spacing: 6) {
                    Label(
                        "macOS is blocking the keys", systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)
                    Text(
                        "Telex and shortcuts can't work: the Input Monitoring permission belongs to another copy of nKeyboard."
                    )
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Button("Reset and Reopen") { manager.repairKeyAccess() }
                        .controlSize(.small)
                }
                .font(.caption)
            }

            Divider()

            if features.isOn(.telex) {
                switchRow(
                    "Vietnamese Telex", detail: manager.telexHotkey?.displayString,
                    isOn: Binding(
                        get: { manager.isTelexEnabled }, set: { _ in manager.toggleTelex() }))
            }
            switchRow(
                "Auto-revert to EN", detail: formatTimeout(manager.timeout),
                isOn: $manager.isEnabled)

            if features.isOn(.brightness), !brightness.displays.isEmpty {
                Divider()
                ForEach(brightness.displays) {
                    BrightnessSlider(manager: brightness, display: $0)
                }
            }

            if features.isOn(.tunnels), !tunnels.tunnels.isEmpty {
                Divider()
                // Keeps the popover short: the others are on the tunnels page.
                ForEach(tunnels.tunnels.prefix(6)) { tunnel in
                    switchRow(
                        tunnel.title, detail: tunnelDetail(tunnel),
                        isOn: tunnels.binding(for: tunnel))
                }
            }

            if [.brightness, .ports, .tunnels, .monitor].contains(where: features.isOn) {
                Divider()
            }
            if features.isOn(.brightness) { windowRow("Displays", action: openDisplays) }
            if features.isOn(.ports) { windowRow("Listening ports", action: openPorts) }
            if features.isOn(.tunnels) { windowRow("SSH tunnels", action: openTunnels) }
            if features.isOn(.monitor) { windowRow("System monitor", action: openMonitor) }
        }
        .padding(14)
        .frame(width: 240)
    }

    private func tunnelDetail(_ tunnel: SSHTunnel) -> String {
        switch tunnels.state(of: tunnel) {
        case .closed, .open: ":\(tunnel.localPort)"
        case .connecting: "Connecting…"
        case .failed: "Failed"
        }
    }

    private func windowRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func switchRow(_ title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}

#Preview {
    ContentView(
        manager: InputSourceManager(), features: AppFeatures(), tunnels: TunnelManager(),
        brightness: BrightnessManager(),
        openSettings: {}, openDisplays: {}, openPorts: {}, openTunnels: {}, openMonitor: {})
}
