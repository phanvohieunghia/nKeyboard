//
//  MainWindowController.swift
//  nKeyboard
//

import AppKit
import SwiftUI

/// Owns the app's only window: monitor, displays, listening ports, SSH tunnels and settings.
class MainWindowController: NSObject, NSWindowDelegate {
    private let features: AppFeatures
    private let manager: InputSourceManager
    private let monitor: SystemMonitor
    private let notifier: AlertNotifier
    private let tunnels: TunnelManager
    private let brightness: BrightnessManager
    private let scanner = PortScanner()
    private let folderScanner = FolderScanner()
    private let navigation = AppNavigation()
    private var window: NSWindow?

    init(
        features: AppFeatures, manager: InputSourceManager, monitor: SystemMonitor,
        notifier: AlertNotifier, tunnels: TunnelManager, brightness: BrightnessManager
    ) {
        self.features = features
        self.manager = manager
        self.monitor = monitor
        self.notifier = notifier
        self.tunnels = tunnels
        self.brightness = brightness
    }

    func show(_ page: AppPage) {
        navigation.page = page
        let window = self.window ?? makeWindow()
        self.window = window
        // Accessory apps aren't active by default, so the window would open behind other apps.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Servers start and stop while the user works elsewhere: rescan when they come back.
    func windowDidBecomeKey(_ notification: Notification) {
        if navigation.page == .ports { scanner.refresh() }
    }

    /// Drops the views with the window: hidden charts would keep redrawing, and a hidden shortcut
    /// recorder would keep capturing keys.
    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
    }

    private func makeWindow() -> NSWindow {
        let size = NSSize(width: 800, height: 680)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "nKeyboard"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: MainView(
                navigation: navigation, features: features, monitor: monitor,
                tunnels: tunnels, brightness: brightness, manager: manager, notifier: notifier,
                scanner: scanner, folderScanner: folderScanner))
        window.setContentSize(size)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Main")
        return window
    }
}
