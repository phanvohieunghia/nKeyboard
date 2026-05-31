import Carbon
import Combine
import SwiftUI

struct RecordedHotkey: Codable, Equatable {
    let keyCode: Int64
    let modifiers: UInt64

    var keyParts: [String] {
        var parts: [String] = []
        let flags = CGEventFlags(rawValue: modifiers)
        if flags.contains(.maskControl) { parts.append("⌃") }
        if flags.contains(.maskAlternate) { parts.append("⌥") }
        if flags.contains(.maskShift) { parts.append("Shift") }
        if flags.contains(.maskCommand) { parts.append("⌘") }
        parts.append(Self.keyCodeName(keyCode))
        return parts
    }

    var displayString: String {
        keyParts.joined()
    }

    static func keyCodeName(_ code: Int64) -> String {
        let map: [Int64: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
            37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
            44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space",
            50: "`", 51: "⌫", 53: "⎋", 55: "⌘", 56: "⇧", 57: "⇪", 58: "⌥", 59: "⌃",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        return map[code] ?? "(\(code))"
    }
}

class InputSourceManager: ObservableObject {
    @Published var isEnabled: Bool = false
    @Published var hasAccessibility: Bool = false
    @Published var isVietnamese: Bool = false
    @Published var isReverting: Bool = false
    @Published var revertProgress: Double = 1.0
    @Published var statusText: String = "Idle"
    @Published var timeout: Double = 10.0
    @Published var hotkey: RecordedHotkey? {
        didSet {
            if let hk = hotkey, let data = try? JSONEncoder().encode(hk) {
                UserDefaults.standard.set(data, forKey: "hotkey")
            } else {
                UserDefaults.standard.removeObject(forKey: "hotkey")
            }
        }
    }

    private var accessibilityTimer: Timer?
    private var revertTimer: Timer?
    private var progressTimer: Timer?
    private var revertStartTime: Date?
    private var inputSourceObserver: Any?
    private var accessibilityObserver: Any?
    private var eventTap: CFMachPort?

    private var viKeyboard = "com.apple.inputmethod.VietnameseIM.VietnameseSimpleTelex"
    private var enKeyboard = "com.apple.keylayout.ABC"

    init() {
        if let data = UserDefaults.standard.data(forKey: "hotkey"),
            let saved = try? JSONDecoder().decode(RecordedHotkey.self, from: data) {
            hotkey = saved
        }
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) {
            [weak self] _ in
            self?.checkAccessibility()
        }
        checkAccessibility()
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.checkAccessibility()
        }
        isVietnamese = (getCurrentInputSourceID() == viKeyboard)
        startListening()
    }

    private func checkAccessibility() {
        let trusted = AXIsProcessTrusted()
        DispatchQueue.main.async { self.hasAccessibility = trusted }
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        )
    }

    func setEnabled(_ on: Bool) {
        on ? startListening() : stopListening()
    }

    private func startListening() {
        if let obs = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            inputSourceObserver = nil
        }
        statusText = "Listening..."
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleInputSourceChange()
        }
        startKeyEventTap()
    }

    private func startProgressTimer() {
        revertStartTime = Date()
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            let elapsed = Date().timeIntervalSince(self.revertStartTime ?? Date())
            self.revertProgress = max(0, 1.0 - elapsed / self.timeout)
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
        revertStartTime = nil
        revertProgress = 1.0
    }

    private func stopListening() {
        statusText = "Idle"
        revertTimer?.invalidate()
        revertTimer = nil
        isReverting = false
        stopProgressTimer()
        if let obs = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            inputSourceObserver = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
    }

    private func startKeyEventTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let selfPtr = Unmanaged.passRetained(self)
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, _, event, userInfo in
                if let ptr = userInfo {
                    let manager = Unmanaged<InputSourceManager>.fromOpaque(ptr)
                        .takeUnretainedValue()
                    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                    let flags = event.flags
                    manager.handleKeyEvent(keyCode: keyCode, flags: flags)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: selfPtr.toOpaque()
        )
        if let tap = eventTap {
            let runLoopSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            selfPtr.release()
        }
    }

    func handleKeyEvent(keyCode: Int64, flags: CGEventFlags) {
        if let hk = hotkey,
            keyCode == hk.keyCode,
            flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
                == CGEventFlags(rawValue: hk.modifiers) {
            DispatchQueue.main.async {
                self.revertTimer?.invalidate()
                self.revertTimer = nil
                self.toggleInputSource(defaultID: self.enKeyboard, alternateID: self.viKeyboard)
                self.statusText = "Swapped"
            }
            return
        }

        guard isEnabled, let currentID = getCurrentInputSourceID(), currentID == viKeyboard else {
            return
        }
        DispatchQueue.main.async {
            self.statusText = "Reverting in \(Int(self.timeout))s..."
            self.isReverting = true
            self.startProgressTimer()
            self.revertTimer?.invalidate()
            self.revertTimer = Timer.scheduledTimer(withTimeInterval: self.timeout, repeats: false) {
                [weak self] _ in
                guard let self else { return }
                self.switchTo(sourceID: self.enKeyboard)
                DispatchQueue.main.async {
                    self.isReverting = false
                    self.stopProgressTimer()
                    self.statusText = "Listening..."
                }
            }
        }
    }

    private func currentInputSourceName() -> String? {
        guard let ref = TISCopyCurrentKeyboardInputSource() else { return nil }
        let source = ref.takeRetainedValue()
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private func getCurrentInputSourceID() -> String? {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private func handleInputSourceChange() {
        guard let currentID = getCurrentInputSourceID() else { return }
        isVietnamese = (currentID == viKeyboard)
        if currentID == viKeyboard, isEnabled {
            statusText = "Reverting in \(Int(timeout))s..."
            isReverting = true
            startProgressTimer()
            revertTimer?.invalidate()
            revertTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) {
                [weak self] _ in
                guard let self else { return }
                self.switchTo(sourceID: self.enKeyboard)
                DispatchQueue.main.async {
                    self.isReverting = false
                    self.stopProgressTimer()
                    self.statusText = "Listening..."
                }
            }
        } else {
            revertTimer?.invalidate()
            revertTimer = nil
            isReverting = false
            stopProgressTimer()
            if isEnabled { statusText = "Listening..." }
        }
    }
    private func getInputSources() -> [TISInputSource] {
        guard
            let sources = TISCreateInputSourceList(nil, false)?
                .takeRetainedValue() as? [TISInputSource]
        else {
            return []
        }
        return sources
    }

    func switchTo(sourceID: String) {
        guard
            let sources = TISCreateInputSourceList(nil, false)?
                .takeRetainedValue() as? [TISInputSource]
        else { return }

        for source in sources {
            guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
                continue
            }
            let id = Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
            if id == sourceID {
                TISSelectInputSource(source)
                return
            }
        }
    }

    func toggleInputSource(defaultID: String, alternateID: String) {
        let current = getCurrentInputSourceID() ?? defaultID
        let next = (current == defaultID) ? alternateID : defaultID
        switchTo(sourceID: next)
    }

    func observeInputSourceChange(handler: @escaping () -> Void) {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(
                "com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"),
            object: nil,
            queue: .main
        ) { _ in
            handler()
        }
    }
    func printAllInputSources() {
        guard
            let sources = TISCreateInputSourceList(nil, false)?
                .takeRetainedValue() as? [TISInputSource]
        else { return }

        for source in sources {
            if let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) {
                let id = Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
                print(id)
            }
        }
    }
}
