//
//  BrightnessManager.swift
//  nKeyboard
//

import AppKit
import Combine

/// A connected display and its brightness, from 0 to 1.
struct DisplayBrightness: Identifiable, Equatable {
    /// What the slider acts on, from best to worst.
    enum Control {
        /// The backlight, through macOS.
        case system
        /// The monitor's backlight, over the video cable.
        case ddc
        /// Only the picture: the monitor doesn't take commands.
        case software
    }

    let id: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    let control: Control
    var level: Double
}

/// Lists the connected displays and changes their brightness.
class BrightnessManager: ObservableObject {
    @Published private(set) var displays: [DisplayBrightness] = []

    /// Off: nothing is read, and dimmed pictures go back to normal.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive {
                refresh()
            } else {
                dimmer.restoreAll()
                displays = []
            }
        }
    }

    private let ddc = DDCBus()
    private let dimmer = SoftwareDimmer()
    private let defaults: UserDefaults
    private var isRefreshing = false
    private var needsRefresh = false
    /// Whether the next refresh may send commands to monitors whose level is already known.
    private var asksMonitors = false
    /// Last level of each monitor that answers, by `key(of:)`: kept when it disconnects.
    private var monitorLevels: [String: Double] = [:]
    /// Monitors that don't answer, by `key(of:)`. Saved, because asking can make a monitor with a
    /// poor connection disconnect: they are only asked again when the user wants to.
    private var silentMonitors: Set<String> {
        didSet { defaults.set(silentMonitors.sorted(), forKey: Self.silentKey) }
    }
    private static let silentKey = "displaysWithoutDDC"
    private var screenChange: Task<Void, Never>?
    /// Levels waiting to be sent: monitors are slower than a slider, so only the last one counts.
    private var pending: [CGDirectDisplayID: Double] = [:]
    private var sending: Set<CGDirectDisplayID> = []
    /// Displays changed during a refresh, whose level it may have read too early.
    private var changed: Set<CGDirectDisplayID> = []
    private var cancellables = Set<AnyCancellable>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        silentMonitors = Set(defaults.stringArray(forKey: Self.silentKey) ?? [])
        NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(
                with: NSWorkspace.shared.notificationCenter
                    .publisher(for: NSWorkspace.screensDidWakeNotification)
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.screensChanged() }
            .store(in: &cancellables)
    }

    /// Reads the displays again: their own buttons and the keyboard change them too.
    func refresh() {
        asksMonitors = true
        readAgain()
    }

    /// Asks a monitor that didn't answer before. It may go black for a moment.
    func checkAgain(_ id: CGDirectDisplayID) {
        silentMonitors.remove(Self.key(of: id))
        refresh()
    }

    private func readAgain() {
        guard isActive else { return }
        guard !isRefreshing else {
            needsRefresh = true
            return
        }
        isRefreshing = true
        Task {
            repeat {
                needsRefresh = false
                let asksMonitors = asksMonitors
                self.asksMonitors = false
                await readDisplays(askingMonitors: asksMonitors)
            } while needsRefresh
            isRefreshing = false
        }
    }

    /// Cheaper than `refresh`: only the displays macOS controls, which the brightness keys change.
    func refreshSystemLevels() {
        for index in displays.indices where displays[index].control == .system {
            guard let level = SystemBrightness.level(of: displays[index].id),
                level != displays[index].level
            else { continue }
            displays[index].level = level
        }
    }

    func setLevel(_ level: Double, of id: CGDirectDisplayID) {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return }
        displays[index].level = level
        changed.insert(id)
        if displays[index].control == .ddc { monitorLevels[Self.key(of: id)] = level }
        switch displays[index].control {
        case .system: SystemBrightness.setLevel(level, of: id)
        case .ddc: send(level, to: id)
        case .software: dimmer.setLevel(level, of: id)
        }
    }

    private func send(_ level: Double, to id: CGDirectDisplayID) {
        pending[id] = level
        guard sending.insert(id).inserted else { return }
        Task {
            var isSent = true
            while let level = pending.removeValue(forKey: id) {
                isSent = await ddc.setLevel(level, of: id)
            }
            sending.remove(id)
            // Show the real level rather than one the monitor never got.
            if !isSent { refresh() }
        }
    }

    private func screensChanged() {
        guard isActive else { return }
        screenChange?.cancel()
        screenChange = Task {
            // Several changes come in a row, and monitors don't answer at once.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, isActive else { return }
            dimmer.reapply()
            await ddc.forgetConnections()
            // Never ask the monitors here: if that made one disconnect, it would come back as
            // another screen change, and so on forever.
            readAgain()
        }
    }

    private func readDisplays(askingMonitors: Bool) async {
        changed = sending
        let names = Dictionary(
            NSScreen.screens.compactMap { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? CGDirectDisplayID).map { ($0, screen.localizedName) }
            }, uniquingKeysWith: { first, _ in first })
        var result: [DisplayBrightness] = []
        for id in Self.onlineDisplays() {
            let (control, level) = await read(id, askingMonitor: askingMonitors)
            result.append(
                DisplayBrightness(
                    id: id, name: names[id] ?? "Display", isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                    control: control, level: level))
        }
        // It may have been turned off meanwhile.
        guard isActive else { return }
        for index in result.indices {
            let id = result[index].id
            if result[index].control != .software { dimmer.restore(id) }
            if changed.contains(id), let shown = displays.first(where: { $0.id == id }) {
                result[index].level = shown.level
            }
        }
        if result != displays { displays = result }
    }

    private func read(
        _ id: CGDirectDisplayID, askingMonitor: Bool
    ) async -> (DisplayBrightness.Control, Double) {
        if let level = SystemBrightness.level(of: id) { return (.system, level) }
        let key = Self.key(of: id)
        if let known = monitorLevels[key] {
            guard askingMonitor else { return (.ddc, known) }
            // A monitor that answered before is only busy.
            let level = await ddc.level(of: id) ?? known
            monitorLevels[key] = level
            return (.ddc, level)
        }
        if !silentMonitors.contains(key) {
            // Noted before asking, so that a monitor that disconnects isn't asked twice.
            silentMonitors.insert(key)
            if let level = await ddc.level(of: id) {
                silentMonitors.remove(key)
                monitorLevels[key] = level
                return (.ddc, level)
            }
        }
        return (.software, dimmer.level(of: id))
    }

    /// Names a monitor for good, unlike its display ID.
    private static func key(of id: CGDirectDisplayID) -> String {
        CGDisplayCreateUUIDFromDisplayID(id).map {
            CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
        } ?? "\(id)"
    }

    private static func onlineDisplays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }
}
