import AppKit
import SwiftUI

struct HotkeyRecorderView: View {
    @Binding var hotkey: RecordedHotkey?
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            if isRecording {
                Text("Press keys...")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.orange)
                    .frame(minWidth: 80, alignment: .leading)
            } else if let hotkey {
                HStack(spacing: 4) {
                    ForEach(hotkey.keyParts, id: \.self) { part in
                        KeyCapView(label: part)
                    }
                }
            } else {
                Text("Not set")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 80, alignment: .leading)
            }

            Button(isRecording ? "Cancel" : "Record") {
                isRecording ? stopRecording() : startRecording()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if hotkey != nil && !isRecording {
                Button {
                    hotkey = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            guard self.isRecording else { return event }

            // Ignore lone modifier keystrokes — wait for a non-modifier key
            let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
            if modifierKeyCodes.contains(event.keyCode) { return event }

            if event.keyCode == 53 {
                // Esc cancels recording without saving
                self.stopRecording()
                return nil
            }

            let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
            let relevant = flags.intersection([
                .maskCommand, .maskShift, .maskAlternate, .maskControl,
            ])
            self.hotkey = RecordedHotkey(
                keyCode: Int64(event.keyCode), modifiers: relevant.rawValue)
            self.stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}
