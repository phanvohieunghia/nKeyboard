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

    /// Combo formatted per Apple conventions: modifiers (⌃⌥⇧⌘) grouped together,
    /// a single space, then the main key glyph. E.g. `⌘ /`, `⇧⌘ K`.
    var displayString: String {
        let flags = CGEventFlags(rawValue: modifiers)
        var mods = ""
        if flags.contains(.maskControl) { mods += "⌃" }
        if flags.contains(.maskAlternate) { mods += "⌥" }
        if flags.contains(.maskShift) { mods += "⇧" }
        if flags.contains(.maskCommand) { mods += "⌘" }
        let key = Self.keyGlyph(keyCode)
        return mods.isEmpty ? key : "\(mods) \(key)"
    }

    /// Spelled-out combo for VoiceOver, e.g. "Command Slash".
    var accessibilityLabel: String {
        let flags = CGEventFlags(rawValue: modifiers)
        var names: [String] = []
        if flags.contains(.maskControl) { names.append("Control") }
        if flags.contains(.maskAlternate) { names.append("Option") }
        if flags.contains(.maskShift) { names.append("Shift") }
        if flags.contains(.maskCommand) { names.append("Command") }
        names.append(Self.keyGlyph(keyCode))
        return names.joined(separator: " ")
    }

    private static let keyCodeMap: [Int64: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
        37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space",
        50: "`", 51: "⌫", 53: "⎋", 55: "⌘", 56: "⇧", 57: "⇪", 58: "⌥",
        59: "⌃", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    static func keyCodeName(_ code: Int64) -> String {
        return keyCodeMap[code] ?? "(\(code))"
    }

    /// Glyphs for keys that have no printable character.
    private static let specialGlyphs: [Int64: String] = [
        36: "↩", 76: "↩", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// Glyph shown for a key: special glyph, else the printable character for
    /// the *current* keyboard layout (not hardcoded QWERTY), else a fallback.
    static func keyGlyph(_ code: Int64) -> String {
        if let glyph = specialGlyphs[code] { return glyph }
        if let character = layoutCharacter(for: code) { return character }
        return keyCodeName(code)
    }

    private static func layoutCharacter(for code: Int64) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let layoutPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPtr).takeUnretainedValue() as Data
        var result: String?
        layoutData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(
                layout,
                UInt16(code),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars)
            guard status == noErr, length > 0 else { return }
            let string = String(utf16CodeUnits: chars, count: length)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !string.isEmpty { result = string.uppercased() }
        }
        return result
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
    let windowMover = WindowMover()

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
            let saved = try? JSONDecoder().decode(RecordedHotkey.self, from: data)
        {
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
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) {
            [weak self] _ in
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
        let pressedFlags = flags.intersection([
            .maskCommand, .maskShift, .maskAlternate, .maskControl,
        ])

        if let hk = hotkey,
            keyCode == hk.keyCode,
            pressedFlags == CGEventFlags(rawValue: hk.modifiers)
        {
            // Capture the target synchronously, before any pending auto-revert can
            // fire and change the current source out from under us. A relative
            // toggle read inside the async block could otherwise see a state that
            // auto-revert just flipped, sending the swap to the wrong language.
            let target = (getCurrentInputSourceID() == viKeyboard) ? enKeyboard : viKeyboard
            DispatchQueue.main.async {
                self.revertTimer?.invalidate()
                self.revertTimer = nil
                self.switchTo(sourceID: target)
                self.statusText = "Swapped"
            }
            return
        }

        if windowMover.matches(keyCode: keyCode, flags: flags) {
            DispatchQueue.main.async {
                if let status = self.windowMover.moveToNextScreen() {
                    self.statusText = status
                }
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
            self.revertTimer = Timer.scheduledTimer(withTimeInterval: self.timeout, repeats: false)
            {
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
        print("currentID \(currentID)")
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
