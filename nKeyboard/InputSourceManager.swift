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
    /// Auto-revert to English.
    @Published var isEnabled: Bool = false {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: "autoRevert")
            if !isEnabled { statusText = isTelexEnabled ? "Telex on" : "Idle" }
            // Starts or cancels the countdown. Telex and the shortcuts keep working.
            handleInputSourceChange()
        }
    }
    @Published var hasAccessibility: Bool = false
    /// macOS keeps the keys from the app although Accessibility is granted, see `KeyAccess`.
    @Published var isKeyAccessBlocked: Bool = false
    @Published var isVietnamese: Bool = false
    @Published var isReverting: Bool = false
    @Published var revertProgress: Double = 1.0
    @Published var statusText: String = "Idle"
    @Published var timeout: Double = 10.0
    @Published var telexHotkey: RecordedHotkey? {
        didSet {
            if let hk = telexHotkey, let data = try? JSONEncoder().encode(hk) {
                UserDefaults.standard.set(data, forKey: "telexHotkey")
            } else {
                UserDefaults.standard.removeObject(forKey: "telexHotkey")
            }
        }
    }
    /// Built-in Telex engine (ported from OpenKey): when on, Vietnamese is
    /// composed on top of the system's default (English) layout.
    @Published var isTelexEnabled: Bool = false {
        didSet { UserDefaults.standard.set(isTelexEnabled, forKey: "telexEnabled") }
    }
    let windowMover = WindowMover()
    private let features: AppFeatures
    private var featuresObserver: AnyCancellable?

    private var accessibilityTimer: Timer?
    private var revertTimer: Timer?
    private var progressTimer: Timer?
    private var revertStartTime: Date?
    private var inputSourceObserver: Any?
    private var accessibilityObserver: Any?
    private var eventTap: CFMachPort?

    private var viKeyboard = "com.apple.inputmethod.VietnameseIM.VietnameseSimpleTelex"
    private var enKeyboard = "com.apple.keylayout.ABC"

    init(features: AppFeatures = AppFeatures()) {
        self.features = features
        isEnabled = UserDefaults.standard.bool(forKey: "autoRevert")
        if let data = UserDefaults.standard.data(forKey: "telexHotkey"),
            let saved = try? JSONDecoder().decode(RecordedHotkey.self, from: data)
        {
            telexHotkey = saved
        }
        TelexEngineSetup()
        isTelexEnabled = UserDefaults.standard.bool(forKey: "telexEnabled")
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
        featuresObserver = features.$disabled.sink { [weak self] disabled in
            guard let self, disabled.contains(.telex), isTelexEnabled else { return }
            toggleTelex()
        }
    }

    private func checkAccessibility() {
        let trusted = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.hasAccessibility = trusted
            // Keys can only be read with the permission, which often comes after the launch.
            if trusted, self.eventTap == nil {
                self.startKeyEventTap()
            } else if !trusted, let tap = self.eventTap {
                CFMachPortInvalidate(tap)
                self.eventTap = nil
            }
            let blocked = trusted && KeyAccess.isBlocked()
            if self.isKeyAccessBlocked != blocked { self.isKeyAccessBlocked = blocked }
        }
    }

    func repairKeyAccess() {
        // Without the reset, the user can still remove the entry by hand.
        if !KeyAccess.resetAndReopen() {
            NSWorkspace.shared.open(
                URL(
                    string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                )!)
        }
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        )
    }

    private func startListening() {
        if let obs = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            inputSourceObserver = nil
        }
        statusText = isEnabled ? "Listening..." : "Idle"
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

    private func startKeyEventTap() {
        // Active tap (not listen-only): the Telex engine must be able to
        // swallow key events and post its own replacements.
        let mask =
            CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
        let selfPtr = Unmanaged.passRetained(self)
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let ptr = userInfo else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<InputSourceManager>.fromOpaque(ptr)
                    .takeUnretainedValue()

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = manager.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                if type == .leftMouseDown || type == .rightMouseDown {
                    // A click likely moved the caret: drop the current word.
                    TelexEngineNewSession()
                    return Unmanaged.passUnretained(event)
                }

                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                let matchedHotkey = manager.handleKeyEvent(keyCode: keyCode, flags: flags)
                if matchedHotkey {
                    return nil
                }
                if manager.isTelexEnabled, TelexEngineHandleKeyDown(proxy, event) {
                    return nil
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

    /// Returns true when the key matched one of the registered hotkeys
    /// (the event should then be swallowed by the tap).
    @discardableResult
    func handleKeyEvent(keyCode: Int64, flags: CGEventFlags) -> Bool {
        let pressedFlags = flags.intersection([
            .maskCommand, .maskShift, .maskAlternate, .maskControl,
        ])

        if features.isOn(.telex), let hk = telexHotkey,
            keyCode == hk.keyCode,
            pressedFlags == CGEventFlags(rawValue: hk.modifiers)
        {
            DispatchQueue.main.async {
                self.toggleTelex()
            }
            return true
        }

        if features.isOn(.moveWindow), windowMover.matches(keyCode: keyCode, flags: flags) {
            DispatchQueue.main.async {
                if let status = self.windowMover.moveToNextScreen() {
                    self.statusText = status
                }
            }
            return true
        }

        guard isEnabled, let currentID = getCurrentInputSourceID(), currentID == viKeyboard else {
            return false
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
        return false
    }

    /// Toggle between the built-in Telex engine and the machine's default
    /// typing. Enabling forces the system layout to English so the engine
    /// composes Vietnamese on top of it.
    func toggleTelex() {
        isTelexEnabled.toggle()
        TelexEngineNewSession()
        if isTelexEnabled {
            revertTimer?.invalidate()
            revertTimer = nil
            isReverting = false
            stopProgressTimer()
            if getCurrentInputSourceID() != enKeyboard {
                switchTo(sourceID: enKeyboard)
            }
            statusText = "Telex on"
        } else {
            statusText = isEnabled ? "Listening..." : "Idle"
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
        // Avoid double composition: the system Vietnamese IM and the built-in
        // Telex engine must never be active at the same time.
        if currentID == viKeyboard, isTelexEnabled {
            isTelexEnabled = false
            TelexEngineNewSession()
        }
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
