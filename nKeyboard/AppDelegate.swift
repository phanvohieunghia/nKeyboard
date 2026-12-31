//
//  AppDelegate.swift
//  nKeyboard
//
//  Created by Noah on 30/5/26.
//

import AppKit
import Combine
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let features = AppFeatures()
    private lazy var manager = InputSourceManager(features: features)
    private let monitor = SystemMonitor()
    private let notifier = AlertNotifier()
    private let tunnels = TunnelManager()
    private let hider = MenuBarHider()
    private lazy var window = MainWindowController(
        features: features, manager: manager, monitor: monitor, notifier: notifier,
        tunnels: tunnels, hider: hider)
    private var monitorItems: MonitorStatusItems?
    private var cancellables = Set<AnyCancellable>()

    /// "VI" key = Vietnamese typing active (system IM or built-in Telex).
    private func icon(vietnamese: Bool, telex: Bool) -> NSImage {
        vietnamese || telex ? MenuBarIcon.vietnamese : MenuBarIcon.english
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = MenuBarIcon.english
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
        }

        manager.$isVietnamese
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isVi in
                guard let self, !self.manager.isReverting else { return }
                statusItem.button?.image = self.icon(
                    vietnamese: isVi, telex: self.manager.isTelexEnabled)
            }
            .store(in: &cancellables)

        manager.$isTelexEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] telexOn in
                guard let self, !self.manager.isReverting else { return }
                statusItem.button?.image = self.icon(
                    vietnamese: self.manager.isVietnamese, telex: telexOn)
            }
            .store(in: &cancellables)

        manager.$isReverting
            .receive(on: DispatchQueue.main)
            .sink { [weak self] reverting in
                guard let self else { return }
                if !reverting {
                    self.statusItem.button?.image = self.icon(
                        vietnamese: self.manager.isVietnamese, telex: self.manager.isTelexEnabled)
                }
            }
            .store(in: &cancellables)

        manager.$revertProgress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progress in
                guard let self, self.manager.isReverting else { return }
                self.statusItem.button?.image = NSImage(
                    systemSymbolName: "circle",
                    variableValue: progress,
                    accessibilityDescription: "Reverting")
            }
            .store(in: &cancellables)

        popover = NSPopover()
        popover.behavior = .transient
        let content = NSHostingController(
            rootView: ContentView(
                manager: manager, features: features, tunnels: tunnels, hider: hider,
                openSettings: { [weak self] in self?.showSettings() },
                openPorts: { [weak self] in self?.showPorts() },
                openTunnels: { [weak self] in self?.showTunnels() },
                openMonitor: { [weak self] in self?.showMonitor() }))
        // Let the popover follow the content's height.
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content

        startMonitor()
        // After the first readings, which create the monitor's own items.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [hider] in hider.start() }
    }

    /// Opening the app again is the way back in when its own menu bar icon is hidden.
    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows: Bool
    ) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        tunnels.closeAll()
    }

    private func startMonitor() {
        monitorItems = MonitorStatusItems(
            monitor: monitor,
            openGroup: { [weak self] in self?.window.show(.monitor($0)) })
        monitor.onAlert = { [weak self] in
            guard let self, features.isOn(.alerts) else { return }
            notifier.send($0, reading: $1)
        }
        notifier.onOpen = { [weak self] in self?.window.show(.monitor($0)) }
        monitor.isActive = features.isOn(.monitor)
        monitor.start()
        features.$disabled
            // `@Published` fires before the change: wait for the next run loop pass.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                monitor.isActive = features.isOn(.monitor)
                if !features.isOn(.tunnels) { tunnels.closeAll() }
            }
            .store(in: &cancellables)
    }

    @objc private func showSettings() {
        popover.performClose(nil)
        window.show(.settings)
    }

    @objc private func showPorts() {
        popover.performClose(nil)
        window.show(.ports)
    }

    @objc private func showTunnels() {
        popover.performClose(nil)
        window.show(.tunnels)
    }

    @objc private func toggleIcons() { hider.isHiding.toggle() }

    @objc private func showMonitor() {
        popover.performClose(nil)
        window.show(.overview)
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent!
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            // Accessory apps aren't active by default, so the popover window never
            // becomes truly key — its controls then ignore the first click and only
            // respond after a hover wakes their tracking. Activating fixes that.
            NSApp.activate(ignoringOtherApps: true)
            NSApp.keyWindow?.makeFirstResponder(nil)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let portsItem = NSMenuItem(
            title: "Listening Ports…", action: #selector(showPorts), keyEquivalent: "")
        portsItem.target = self
        if features.isOn(.ports) { menu.addItem(portsItem) }
        let tunnelsItem = NSMenuItem(
            title: "SSH Tunnels…", action: #selector(showTunnels), keyEquivalent: "")
        tunnelsItem.target = self
        if features.isOn(.tunnels) { menu.addItem(tunnelsItem) }
        let monitorItem = NSMenuItem(
            title: "System Monitor…", action: #selector(showMonitor), keyEquivalent: "")
        monitorItem.target = self
        if features.isOn(.monitor) { menu.addItem(monitorItem) }
        let hideItem = NSMenuItem(
            title: hider.isHiding ? "Show Hidden Icons" : "Hide Menu Bar Icons",
            action: #selector(toggleIcons), keyEquivalent: "")
        hideItem.target = self
        if hider.isEnabled { menu.addItem(hideItem) }
        let settingsItem = NSMenuItem(
            title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit nKeyboard", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
}
