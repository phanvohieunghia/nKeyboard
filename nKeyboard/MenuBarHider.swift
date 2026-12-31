//
//  MenuBarHider.swift
//  nKeyboard
//

import AppKit
import Combine

/// Hides menu bar icons, of any app: those on the left of a divider that the user places among them.
/// The divider is only seen while the user chooses the icons.
///
/// macOS has no interface for this. The divider becomes so wide that it no longer fits, and macOS
/// then moves it and everything on its left out of the menu bar (macOS 27 keeps a small space there
/// for its own « button, whatever the width). Too wide, and macOS leaves out the divider alone; too
/// narrow, and it only pushes the icons aside. So a few widths are tried, until the divider is gone
/// from the screen.
class MenuBarHider: ObservableObject {
    /// The feature is on.
    var isActive = false {
        didSet { if isActive != oldValue { update() } }
    }
    @Published var isHiding: Bool {
        didSet {
            defaults.set(isHiding, forKey: Self.hidingKey)
            update()
        }
    }
    /// The divider is shown, for the user to drag it.
    @Published private(set) var isChoosing = false
    /// No width worked the last time.
    @Published private(set) var hasFailed = false
    /// Where the divider goes, as macOS counts it: roughly the distance to the clock. Nil until the
    /// user has chosen. macOS forgets it with the item, so it is saved here.
    @Published private var place: Double? {
        didSet { defaults.set(place, forKey: Self.placeKey) }
    }

    private static let hidingKey = "menuBarIconsHidden"
    private static let placeKey = "menuBarDividerPlace"
    private static let itemName = "menu-bar-divider"
    private static let dividerLength: CGFloat = 12
    /// Shares of the screen's width, the most likely to work first.
    private static let hidingShares: [CGFloat] = [0.4, 0.3, 0.48, 0.2]
    /// The menu bar belongs to another process, which needs time to lay out the items.
    private static let layoutTime = Duration.milliseconds(700)

    private let defaults: UserDefaults
    private var item: NSStatusItem?
    private var work: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let place = defaults.object(forKey: Self.placeKey) as? Double
        self.place = place
        isHiding = place != nil && defaults.bool(forKey: Self.hidingKey)
        // The width that works depends on the screen.
        NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification
        )
        .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in self?.update() }
        .store(in: &cancellables)
    }

    var hasChosen: Bool { place != nil }

    func startChoosing() {
        isChoosing = true
        hasFailed = false
        update()
    }

    /// Remembers where the divider is, and hides what is on its left.
    func finishChoosing() {
        guard isChoosing else { return }
        isChoosing = false
        work?.cancel()
        work = Task {
            await savePlace()
            if !Task.isCancelled { isHiding = true }
        }
    }

    private func update() {
        work?.cancel()
        guard isActive, isChoosing || isHiding else {
            removeItem()
            return
        }
        let item = self.item ?? makeItem(at: place)
        if isChoosing {
            item.length = Self.dividerLength
            item.button?.image = Self.dividerImage
        } else {
            hasFailed = false
            work = Task { await hide(item) }
        }
    }

    private func hide(_ item: NSStatusItem) async {
        // Seen behind the « button, the wide item should be blank.
        item.button?.image = nil
        let width = (item.button?.window?.screen ?? NSScreen.main)?.frame.width ?? 1500
        for share in Self.hidingShares {
            item.length = (width * share).rounded()
            try? await Task.sleep(for: Self.layoutTime)
            if Task.isCancelled { return }
            if item.button?.window?.occlusionState.contains(.visible) != true { return }
        }
        hasFailed = true
        isHiding = false
    }

    /// Finds the number that puts the divider back where the user left it, by trying: how macOS
    /// counts depends on the width of the clock.
    private func savePlace() async {
        guard let window = item?.button?.window, let screen = window.screen else { return }
        let target = window.frame.maxX
        var guess = max(screen.frame.maxX - target - 80, 1)
        for _ in 0..<5 {
            removeItem()
            let edge = makeItem(at: guess).button?.window
            try? await Task.sleep(for: Self.layoutTime)
            if Task.isCancelled { return }
            place = guess
            guard let edge, abs(edge.frame.maxX - target) > 3 else { return }
            guess = max(guess + edge.frame.maxX - target, 1)
        }
    }

    @discardableResult
    private func makeItem(at place: Double?) -> NSStatusItem {
        if let place {
            // Read by macOS when the item gets its name.
            defaults.set(place, forKey: "NSStatusItem Preferred Position \(Self.itemName)")
        }
        let item = NSStatusBar.system.statusItem(withLength: Self.dividerLength)
        item.autosaveName = Self.itemName
        item.button?.toolTip = "Drag with ⌘: the icons on the left get hidden"
        item.button?.setAccessibilityLabel("Divider of hidden icons")
        self.item = item
        return item
    }

    private func removeItem() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private static let dividerImage: NSImage = {
        let image = NSImage(size: NSSize(width: 6, height: 18), flipped: false) { bounds in
            NSColor.black.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: bounds.midX - 0.75, y: 2, width: 1.5, height: 14),
                xRadius: 0.75, yRadius: 0.75
            ).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
