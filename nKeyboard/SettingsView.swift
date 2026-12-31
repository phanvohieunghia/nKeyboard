//
//  SettingsView.swift
//  nKeyboard
//

import SwiftUI
import UserNotifications

/// Settings page of the main window: which features are on, typing, shortcuts, notifications and permissions. The options of
/// a monitored group are on its own page.
struct SettingsView: View {
    @ObservedObject var features: AppFeatures
    @ObservedObject var manager: InputSourceManager
    @ObservedObject var windowMover: WindowMover
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var notifier: AlertNotifier
    @ObservedObject var hider: MenuBarHider

    private let recorderWidth: CGFloat = 150

    var body: some View {
        Form {
            Section {
                featureToggle(.telex)
                toggle(
                    "Auto-revert to EN", detail: "Leaves the macOS Vietnamese keyboard when idle",
                    isOn: $manager.isEnabled)
                ForEach([AppFeature.moveWindow, .ports, .tunnels, .monitor]) { featureToggle($0) }
            } header: {
                Text("Features")
            } footer: {
                Text("What is off stops working and disappears from the menus.")
            }
            if features.isOn(.monitor) {
                Section("System monitor") {
                    ForEach(MetricGroup.allCases) { group in
                        Toggle(isOn: $monitor.settings[group].isEnabled) {
                            Label(group.title, systemImage: group.symbolName)
                        }
                    }
                    featureToggle(.alerts)
                    featureToggle(.uninstaller)
                }
            }
            menuBar
            Section("Typing") {
                Picker("Revert to EN after", selection: $manager.timeout) {
                    ForEach([1.0, 2.0, 5.0, 10.0, 30.0, 60.0, 90.0, 120.0, 300.0], id: \.self) {
                        Text(formatTimeout($0)).tag($0)
                    }
                }
            }
            if features.isOn(.telex) || features.isOn(.moveWindow) {
                Section("Shortcuts") {
                    if features.isOn(.telex) {
                        shortcutRow("Toggle Telex", hotkey: $manager.telexHotkey)
                    }
                    if features.isOn(.moveWindow) {
                        shortcutRow("Move window to next screen", hotkey: $windowMover.hotkey)
                    }
                }
            }
            if features.isOn(.alerts) { alerts }
            Section("Permissions") {
                LabeledContent("Accessibility") {
                    if manager.hasAccessibility {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Open System Settings") { manager.openAccessibilitySettings() }
                    }
                }
                if manager.isKeyAccessBlocked {
                    LabeledContent {
                        Button("Reset and Reopen") { manager.repairKeyAccess() }
                    } label: {
                        Text("Input Monitoring")
                        Text("Belongs to another copy of nKeyboard, so macOS blocks the keys")
                    }
                }
                LabeledContent("Notifications") {
                    switch notifier.status {
                    case .denied:
                        Button("Open System Settings") { notifier.openSystemSettings() }
                    case .authorized, .provisional:
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    default: Text("Asked with the first alert").foregroundStyle(.secondary)
                    }
                }
            }
            Section("About") {
                LabeledContent("Version") { Text(version).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .onAppear { notifier.refreshStatus() }
        // The user may come back from System Settings.
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in notifier.refreshStatus() }
    }

    /// Only releases get their number, from the git tag: the one in the Xcode project never changes.
    private var version: String {
        #if DEBUG
            "Development build"
        #else
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        #endif
    }

    private var menuBar: some View {
        Section {
            toggle(
                "Hide menu bar icons",
                detail: "Adds a divider to the menu bar, for any app's icons",
                isOn: $hider.isEnabled)
            if hider.isEnabled {
                Toggle("Hide them now", isOn: $hider.isHiding)
            }
        } header: {
            Text("Menu bar")
        } footer: {
            if hider.isEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        "Hold ⌘ and drag the divider: the icons on its left get hidden. "
                            + "Click the divider to hide them.")
                    if hider.hasFailed {
                        Text("macOS didn't hide the icons on this screen.").foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private var alerts: some View {
        Section("Alerts") {
            Picker("Wait before repeating an alert", selection: $monitor.settings.alertPause) {
                ForEach(MonitorSettings.alertPauses, id: \.self) {
                    Text(formatTimeout($0 * 60)).tag($0)
                }
            }
            LabeledContent("Try it") {
                Button("Send Test Alert") { notifier.sendTest() }
                    .disabled(notifier.status == .denied)
            }
        }
    }

    private func featureToggle(_ feature: AppFeature) -> some View {
        toggle(feature.title, detail: feature.detail, isOn: $features[feature])
    }

    private func toggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
            Text(detail)
        }
    }

    /// An `HStack` because `LabeledContent` aligns the label to the top of the recorder.
    private func shortcutRow(_ title: String, hotkey: Binding<RecordedHotkey?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            HotkeyRecorderView(hotkey: hotkey).frame(width: recorderWidth)
        }
    }
}

func formatTimeout(_ seconds: Double) -> String {
    if seconds < 60 {
        return "\(Int(seconds))s"
    }
    let minutes = seconds / 60
    return minutes == minutes.rounded() ? "\(Int(minutes))m" : String(format: "%.1fm", minutes)
}

#Preview {
    SettingsView(
        features: AppFeatures(), manager: InputSourceManager(), windowMover: WindowMover(),
        monitor: SystemMonitor(),
        notifier: AlertNotifier(), hider: MenuBarHider())
}
