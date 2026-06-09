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
    private var manager = InputSourceManager()
    private var cancellables = Set<AnyCancellable>()

    private var normalSymbolName: String {
        manager.isVietnamese
            ? "button.angledbottom.horizontal.right"
            : "button.angledbottom.horizontal.right.fill"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "button.angledbottom.horizontal.right",
                accessibilityDescription: "nKeyboard")
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
        }

        manager.$isVietnamese
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isVi in
                guard let self, !self.manager.isReverting else { return }
                let name =
                    isVi
                    ? "button.angledbottom.horizontal.right.fill"
                    : "button.angledbottom.horizontal.right"
                statusItem.button?.image = NSImage(
                    systemSymbolName: name, accessibilityDescription: "nKeyboard")
            }
            .store(in: &cancellables)

        manager.$isReverting
            .receive(on: DispatchQueue.main)
            .sink { [weak self] reverting in
                guard let self else { return }
                if !reverting {
                    self.statusItem.button?.image = NSImage(
                        systemSymbolName: self.normalSymbolName,
                        accessibilityDescription: "nKeyboard")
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
        popover.contentSize = NSSize(width: 240, height: 300)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: ContentView(manager: manager, windowMover: manager.windowMover)
        )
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
        menu.addItem(
            NSMenuItem(
                title: "Quit nKeyboard", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
}
