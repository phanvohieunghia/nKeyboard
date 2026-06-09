//
//  WindowMover.swift
//  nKeyboard
//
//  Created by Noah on 30/5/26.
//

import AppKit
import Carbon
import Combine
import SwiftUI

/// Owns the "move window" hotkey (persisted in UserDefaults) and the action that
/// moves the frontmost window to the next screen. Kept separate from
/// `InputSourceManager` so the input-source logic and the window-moving logic
/// don't share state beyond what's strictly needed.
class WindowMover: ObservableObject {
    @Published var hotkey: RecordedHotkey? {
        didSet {
            if let hk = hotkey, let data = try? JSONEncoder().encode(hk) {
                UserDefaults.standard.set(data, forKey: "moveWindowHotkey")
            } else {
                UserDefaults.standard.removeObject(forKey: "moveWindowHotkey")
            }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: "moveWindowHotkey"),
            let saved = try? JSONDecoder().decode(RecordedHotkey.self, from: data)
        {
            hotkey = saved
        }
    }

    /// Whether a key event matches the configured hotkey.
    func matches(keyCode: Int64, flags: CGEventFlags) -> Bool {
        guard let hk = hotkey else { return false }
        let pressedFlags = flags.intersection([
            .maskCommand, .maskShift, .maskAlternate, .maskControl,
        ])
        return keyCode == hk.keyCode && pressedFlags == CGEventFlags(rawValue: hk.modifiers)
    }

    /// Moves the frontmost window to the next screen. Returns a status message
    /// describing the result, or `nil` when there was nothing to move.
    @discardableResult
    func moveToNextScreen() -> String? {
        guard NSScreen.screens.count > 1 else {
            NSSound(named: "Sosumi")?.play()
            return "No external screen"
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)

        var windowRef: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &windowRef)
                == .success,
            let windowRef = windowRef
        else { return nil }
        let axWindow = windowRef as! AXUIElement

        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &posRef)
        AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef)

        var currentPos = CGPoint.zero
        var currentSize = CGSize.zero
        if let pos = posRef { AXValueGetValue(pos as! AXValue, .cgPoint, &currentPos) }
        if let sz = sizeRef { AXValueGetValue(sz as! AXValue, .cgSize, &currentSize) }

        // AX uses top-left origin; NSScreen uses bottom-left of primary screen
        let primaryHeight = NSScreen.screens[0].frame.height
        let nsWindowOrigin = CGPoint(
            x: currentPos.x,
            y: primaryHeight - currentPos.y - currentSize.height
        )
        let windowCenter = CGPoint(
            x: nsWindowOrigin.x + currentSize.width / 2,
            y: nsWindowOrigin.y + currentSize.height / 2
        )

        let currentScreen =
            NSScreen.screens.first { $0.frame.contains(windowCenter) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
        let currentIndex = NSScreen.screens.firstIndex(of: currentScreen) ?? 0
        let targetScreen = NSScreen.screens[(currentIndex + 1) % NSScreen.screens.count]

        let targetFrame = targetScreen.visibleFrame
        var newAxPos = CGPoint(
            x: targetFrame.origin.x, y: primaryHeight - targetFrame.origin.y - targetFrame.height)
        var newSize = CGSize(width: targetFrame.width, height: targetFrame.height)

        if let axPos = AXValueCreate(.cgPoint, &newAxPos) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, axPos)
        }
        if let axSize = AXValueCreate(.cgSize, &newSize) {
            AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, axSize)
        }
        return "Window moved"
    }
}
