//
//  nKeyboardApp.swift
//  nKeyboard
//
//  Created by Noah on 30/5/26.
//

import SwiftUI

@main
struct nKeyboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        requestAccessibilityOnLaunch()
    }

    var body: some Scene {
        Settings { EmptyView() }
    }

    private func requestAccessibilityOnLaunch() {
        let options =
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }
}
