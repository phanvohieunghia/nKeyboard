//
//  AppFeatures.swift
//  nKeyboard
//

import Combine
import Foundation

/// A part of the app the user can turn off. Auto-revert isn't here: it has its own switch in
/// `InputSourceManager`.
enum AppFeature: String, CaseIterable, Identifiable {
    case telex
    case moveWindow
    case brightness
    case ports
    case tunnels
    case monitor
    case alerts
    case uninstaller

    var id: String { rawValue }

    var title: String {
        switch self {
        case .telex: "Vietnamese Telex"
        case .moveWindow: "Move window to next screen"
        case .brightness: "Display brightness"
        case .ports: "Listening ports"
        case .tunnels: "SSH tunnels"
        case .monitor: "System monitor"
        case .alerts: "Alerts"
        case .uninstaller: "Uninstall apps"
        }
    }

    var detail: String {
        switch self {
        case .telex: "Built-in Vietnamese typing and its shortcut"
        case .moveWindow: "Shortcut that moves the front window"
        case .brightness: "Sliders for the built-in and external displays"
        case .ports: "Page that lists and stops local servers"
        case .tunnels: "Saved ssh -L commands, opened with a switch"
        case .monitor: "Menu bar values, charts, memory and disk lists"
        case .alerts: "Notifications when a monitored value is high"
        case .uninstaller: "Trash button next to apps on the disk page"
        }
    }

    /// Feature this one is part of: without it, it does nothing.
    var parent: AppFeature? {
        switch self {
        case .alerts, .uninstaller: .monitor
        default: nil
        }
    }
}

/// Which features are on. Everything is, until the user turns it off.
class AppFeatures: ObservableObject {
    @Published private(set) var disabled: Set<AppFeature> {
        didSet { defaults.set(disabled.map(\.rawValue).sorted(), forKey: Self.key) }
    }

    private static let key = "disabledFeatures"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        disabled = Set(
            (defaults.stringArray(forKey: Self.key) ?? []).compactMap(AppFeature.init))
    }

    /// The feature works: it is on, and so is the one it is part of.
    func isOn(_ feature: AppFeature) -> Bool {
        !disabled.contains(feature) && (feature.parent.map(isOn) ?? true)
    }

    /// The user's own choice, for the switch.
    subscript(feature: AppFeature) -> Bool {
        get { !disabled.contains(feature) }
        set { if newValue { disabled.remove(feature) } else { disabled.insert(feature) } }
    }

    func isAvailable(_ page: AppPage) -> Bool {
        switch page {
        case .overview, .monitor: isOn(.monitor)
        case .displays: isOn(.brightness)
        case .ports: isOn(.ports)
        case .tunnels: isOn(.tunnels)
        case .settings: true
        }
    }
}
