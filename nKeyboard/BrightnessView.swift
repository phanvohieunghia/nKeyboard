//
//  BrightnessView.swift
//  nKeyboard
//

import SwiftUI

/// Displays page: a brightness slider for each connected display.
struct BrightnessView: View {
    @ObservedObject var manager: BrightnessManager

    var body: some View {
        Form {
            ForEach(manager.displays) { display in
                Section {
                    BrightnessSlider(manager: manager, display: display)
                    if display.control == .software {
                        LabeledContent("Backlight control") {
                            Button("Check Again") { manager.checkAgain(display.id) }
                                .help("The display may go black for a moment")
                        }
                    }
                } footer: {
                    Text(note(display))
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            Button {
                manager.refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r")
            .help("Read the displays again (⌘R)")
        }
        .task {
            manager.refresh()
            // Follow the brightness keys while the page is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                manager.refreshSystemLevels()
            }
        }
    }

    private func note(_ display: DisplayBrightness) -> String {
        switch display.control {
        case .system: "Same brightness as in System Settings."
        case .ddc: "Changes the monitor's own backlight."
        case .software:
            "This display doesn't take brightness commands, so only the picture gets darker. "
                + "Turning on DDC/CI in the monitor's menu or using another cable may help."
        }
    }
}

/// A display's name, level and slider. Also used in the popover.
struct BrightnessSlider: View {
    let manager: BrightnessManager
    let display: DisplayBrightness

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(display.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(display.level, format: .percent.precision(.fractionLength(0)))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { display.level }, set: { manager.setLevel($0, of: display.id) }),
                in: 0...1
            ) {
                Text("Brightness of \(display.name)")
            } minimumValueLabel: {
                Image(systemName: "sun.min").accessibilityHidden(true)
            } maximumValueLabel: {
                Image(systemName: "sun.max").accessibilityHidden(true)
            }
            .labelsHidden()
            .controlSize(.small)
            .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    BrightnessView(manager: BrightnessManager())
}
