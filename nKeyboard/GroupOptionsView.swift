//
//  GroupOptionsView.swift
//  nKeyboard
//

import SwiftUI

/// The user's choices for one group, at the bottom of its page.
struct GroupOptionsView: View {
    let group: MetricGroup
    @Binding var settings: GroupSettings

    var body: some View {
        let unit = group.alertKey.unit
        VStack(alignment: .leading, spacing: 12) {
            Text("Options").font(.headline)
            row("Show in menu bar") {
                picker($settings.menuBarKey, group.menuBarKeys, none: "Hidden") { $0.name }
            }
            if let key = settings.menuBarKey {
                row("Menu bar style") {
                    Picker("", selection: style) {
                        ForEach(group.menuBarStyles(key), id: \.self) {
                            Text(verbatim: $0.name).tag($0)
                        }
                    }
                }
            }
            row("Update every") {
                Picker("", selection: $settings.interval) {
                    ForEach(MonitorSettings.intervals, id: \.self) {
                        Text(formatTimeout($0)).tag($0)
                    }
                }
            }
            row("Alert at", help: limitHelp) {
                picker($settings.limit, group.limitOptions, none: "Never") { unit.text($0) }
            }
            row(
                "Alert on jump",
                help: "This much above the average of the last 2 minutes, for at least 6 seconds."
            ) {
                picker($settings.jump, group.jumpOptions, none: "Never") { "+" + unit.text($0) }
            }
            Button("Turn Off \(group.title) Monitoring") { settings.isEnabled = false }
        }
        .padding(14)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private var style: Binding<MenuBarStyle> {
        Binding {
            group.menuBarStyle(settings)
        } set: {
            settings.menuBarStyle = $0
        }
    }

    private var limitHelp: String {
        let value = group == .sensors ? "CPU temperature" : "value"
        let hold = Int(group.limitHold)
        return hold == 0
            ? "As soon as the \(value) reaches this."
            : "When the \(value) stays there for \(hold) seconds."
    }

    private func row(
        _ title: String, help: String? = nil, @ViewBuilder control: () -> some View
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let help { Text(help).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            control()
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(title)
        }
    }

    private func picker<Value: Hashable>(
        _ selection: Binding<Value?>, _ options: [Value], none: String,
        text: @escaping (Value) -> String
    ) -> some View {
        Picker("", selection: selection) {
            Text(verbatim: none).tag(Value?.none)
            ForEach(options, id: \.self) { Text(verbatim: text($0)).tag(Value?.some($0)) }
        }
    }
}
