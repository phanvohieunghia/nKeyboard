//
//  KeyAccess.swift
//  nKeyboard
//

import AppKit
import CoreGraphics

/// Finds and repairs a stale Input Monitoring permission.
///
/// macOS ties that permission to the app's signature. When a copy signed differently replaces the
/// app, the old entry refuses it: the event tap is still created and enabled, but macOS silently
/// takes key events out of it, so Telex and the shortcuts do nothing.
enum KeyAccess {
    /// Whether the process has an event tap that should get keys but doesn't.
    static func isBlocked(process: pid_t = getpid()) -> Bool {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return false }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return false }
        let own = taps.prefix(Int(count)).filter { $0.tappingProcess == process }
        let keyDown = CGEventMask(1 << CGEventType.keyDown.rawValue)
        return !own.isEmpty && own.allSatisfy { $0.eventsOfInterest & keyDown == 0 }
    }

    /// Forgets this app's Input Monitoring entry, then reopens the app: a running one keeps the
    /// old answer. Returns false, and leaves the app running, when the entry can't be reset.
    static func resetAndReopen() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "ListenEvent", identifier]
        // Waits for this copy to quit, so that two never run at once.
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = [
            "-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh",
            String(getpid()), Bundle.main.bundlePath,
        ]
        do {
            try reset.run()
            reset.waitUntilExit()
            guard reset.terminationStatus == 0 else { return false }
            try reopen.run()
        } catch {
            return false
        }
        NSApp.terminate(nil)
        return true
    }
}
