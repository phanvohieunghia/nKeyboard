import AppKit
import SwiftUI

/// Records a key combination. Three full-width states sharing one capsule shape:
/// an empty "Record Shortcut" button, a "Press Shortcut" listening state, and a
/// recorded field showing the combo glyph with a circular remove (✕) button.
struct HotkeyRecorderView: View {
    @Binding var hotkey: RecordedHotkey?
    @Environment(\.colorScheme) private var colorScheme
    @State private var isRecording = false
    @State private var isHovering = false
    @State private var monitor: Any?

    private let cornerRadius: CGFloat = 16
    private let controlHeight: CGFloat = 28

    var body: some View {
        Group {
            if isRecording {
                listeningField
            } else if let hotkey {
                recordedField(hotkey)
            } else {
                emptyButton
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isRecording)
        .animation(.easeInOut(duration: 0.15), value: hotkey)
        .onDisappear { stopRecording() }
    }

    // MARK: - States

    private var emptyButton: some View {
        Button(action: startRecording) {
            Text("Record Shortcut")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: controlHeight)
                .background(fieldBackground)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Record shortcut")
    }

    private var listeningField: some View {
        Text("Press Shortcut...")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity)
            .frame(height: controlHeight)
            .background(Color.accentColor.opacity(0.12), in: shape)
            .overlay(shape.strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1))
            .contentShape(shape)
            .onTapGesture { stopRecording() }
            .accessibilityLabel("Listening for shortcut")
    }

    private func recordedField(_ hotkey: RecordedHotkey) -> some View {
        ZStack {
            // Tap target for re-recording. Kept as a sibling (not a wrapping
            // Button) so the trailing ✕ button below can receive clicks directly
            // instead of being swallowed by an enclosing button's hit area.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { startRecording() }
                .accessibilityLabel(hotkey.accessibilityLabel)
                .accessibilityAddTraits(.isButton)

            Text(hotkey.displayString)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .allowsHitTesting(false)

            HStack {
                Spacer()
                Button {
                    self.hotkey = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 8)
                .accessibilityLabel("Remove shortcut")
                // Hidden until the field is hovered. Keep it accessible while
                // hidden so VoiceOver can still reach it.
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: controlHeight)
        .background(fieldBackground)
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovering)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Shared style

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    private var fieldBackground: some View {
        shape.fill(fieldFill)
    }

    private var fieldFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
    }

    // MARK: - Recording

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            guard self.isRecording else { return event }

            // Esc cancels recording, keeping any existing hotkey.
            if event.keyCode == 53 {
                self.stopRecording()
                return nil
            }

            let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
            let relevant = flags.intersection([
                .maskCommand, .maskShift, .maskAlternate, .maskControl,
            ])

            // Require at least one modifier so we never swallow normal typing.
            guard !relevant.isEmpty else {
                NSSound.beep()
                return nil
            }

            self.hotkey = RecordedHotkey(
                keyCode: Int64(event.keyCode), modifiers: relevant.rawValue)
            self.stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

#Preview("Empty") {
    @Previewable @State var hotkey: RecordedHotkey?
    HotkeyRecorderView(hotkey: $hotkey)
        .padding()
        .frame(width: 260)
}

#Preview("Recorded") {
    @Previewable @State var hotkey: RecordedHotkey? = RecordedHotkey(
        keyCode: 40,  // K
        modifiers: CGEventFlags([.maskShift, .maskCommand]).rawValue)
    HotkeyRecorderView(hotkey: $hotkey)
        .padding()
        .frame(width: 260)
}
