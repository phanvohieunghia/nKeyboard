//
//  MenuBarView.swift
//  nKeyboard
//

import AppKit
import SwiftUI

/// Menu bar page of the main window: hides icons, and chooses which.
struct MenuBarView: View {
    @ObservedObject var hider: MenuBarHider

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $hider.isHiding) {
                    Text("Hide icons")
                    Text(hider.hasChosen ? "The icons you chose, of any app" : "Choose icons first")
                }
                .disabled(!hider.hasChosen || hider.isChoosing)
            } footer: {
                if hider.hasFailed {
                    Text("macOS didn't hide the icons on this screen.").foregroundStyle(.red)
                } else {
                    Text("macOS keeps a small empty space where the icons were.")
                }
            }
            Section {
                LabeledContent {
                    if hider.isChoosing {
                        Button("Done") { hider.finishChoosing() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Choose Icons…") { hider.startChoosing() }
                    }
                } label: {
                    Text("Icons to hide")
                    Text(
                        hider.isChoosing
                            ? "Hold ⌘ and drag the line in the menu bar, or the icons, so that what "
                                + "you want to hide is on the left of the line."
                            : "Shows a line in the menu bar while you choose")
                }
            }
            Section {
                LabeledContent {
                    Button("Open System Settings") {
                        if let url = URL(
                            string: "x-apple.systempreferences:"
                                + "com.apple.ControlCenter-Settings.extension")
                        {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    Text("Icons you never need")
                    Text("Turn them off in the Menu Bar page of macOS")
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { hider.finishChoosing() }
    }
}

#Preview {
    MenuBarView(hider: MenuBarHider())
}
