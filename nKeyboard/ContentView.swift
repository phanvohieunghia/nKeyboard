// Xcode reindex trigger for HotkeyRecorderView visibility
//
//  ContentView.swift
//  nKeyboard
//
//  Created by Noah on 30/5/26.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var manager: InputSourceManager
    @ObservedObject var windowMover: WindowMover

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle()
                    .fill(manager.hasAccessibility ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text(manager.hasAccessibility ? "Accessibility granted" : "Accessibility required")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !manager.hasAccessibility {
                    Button("Open Settings") { manager.openAccessibilitySettings() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }

            Divider()
            HStack {
                Text("Auto-revert to EN")
                Spacer()
                Toggle("", isOn: $manager.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .onChange(of: manager.isEnabled) { _, newValue in
                        manager.setEnabled(newValue)
                    }
            }

            HStack {
                Text("Revert delay")
                    .foregroundStyle(.primary)
                Spacer()
                Picker("", selection: $manager.timeout) {
                    ForEach([1.0, 2.0, 5.0, 10.0, 30.0, 60.0, 90.0, 120.0, 300.0], id: \.self) {
                        value in
                        Text(formatTimeout(value)).tag(value)
                    }
                }

            }
            HStack {
                Text("Built-in Telex")
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { manager.isTelexEnabled },
                        set: { _ in manager.toggleTelex() }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Telex toggle hotkey")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HotkeyRecorderView(hotkey: $manager.telexHotkey)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Move window to next screen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HotkeyRecorderView(hotkey: $windowMover.hotkey)
            }

            Divider()

            Text(manager.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)

        }
        .padding(14)
        .frame(width: 240)
    }
}

private func formatTimeout(_ seconds: Double) -> String {
    if seconds < 60 {
        return "\(Int(seconds))s"
    }
    let minutes = seconds / 60
    return minutes == minutes.rounded() ? "\(Int(minutes))m" : String(format: "%.1fm", minutes)
}

#Preview {
    ContentView(manager: InputSourceManager(), windowMover: WindowMover())
}
