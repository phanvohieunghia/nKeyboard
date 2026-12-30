//
//  AlertNotifier.swift
//  nKeyboard
//

import AppKit
import Combine
import UserNotifications

/// Sends alerts as macOS notifications.
class AlertNotifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    /// `nil` until macOS has answered.
    @Published private(set) var status: UNAuthorizationStatus?
    /// Called when the user clicks an alert.
    var onOpen: ((MetricGroup) -> Void)?

    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        refreshStatus()
    }

    func refreshStatus() {
        Task { status = await center.notificationSettings().authorizationStatus }
    }

    func send(_ alert: MonitorAlert, reading: MetricReading) {
        send(title: alert.title, body: alert.body(reading), group: alert.group)
    }

    func sendTest() {
        send(title: "nKeyboard alerts are on", body: "This is a test.", group: .cpu)
    }

    /// macOS asks for permission the first time only, when there is something to say.
    private func send(title: String, body: String, group: MetricGroup) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["group": group.rawValue]
        // One notification per group: a newer one replaces the older.
        let request = UNNotificationRequest(
            identifier: "monitor-\(group.rawValue)", content: content, trigger: nil)
        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            try? await center.add(request)
            refreshStatus()
        }
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)"
        if let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show alerts even while one of the app's windows is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard let group = (info["group"] as? String).flatMap(MetricGroup.init) else { return }
        await MainActor.run { onOpen?(group) }
    }
}
