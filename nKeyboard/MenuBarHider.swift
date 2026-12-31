//
//  MenuBarHider.swift
//  nKeyboard
//

import AppKit
import Combine

/// Hides menu bar icons, of any app: those on the left of a divider that the user places among them.
///
/// macOS has no interface for this. The divider becomes so wide that it no longer fits, and macOS
/// then moves it and everything on its left out of the menu bar (macOS 27 may show a « button in
/// their place). Too wide, and macOS leaves out the divider alone; too narrow, and it only pushes the
/// icons aside. So a few widths are tried, until the divider is gone from the screen.
class MenuBarHider: NSObject, ObservableObject {
    /// The divider is in the menu bar. Off until the user asks for it.
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            update()
        }
    }
    @Published var isHiding: Bool {
        didSet {
            defaults.set(isHiding, forKey: Self.hidingKey)
            update()
        }
    }
    /// No width worked the last time.
    @Published private(set) var hasFailed = false

    private static let enabledKey = "menuBarDivider"
    private static let hidingKey = "menuBarIconsHidden"
    private static let dividerLength: CGFloat = 12
    /// Shares of the screen's width, the most likely to work first.
    private static let hidingShares: [CGFloat] = [0.4, 0.3, 0.48, 0.2]

    private let defaults: UserDefaults
    private var item: NSStatusItem?
    private var hiding: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        isHiding = defaults.bool(forKey: Self.hidingKey)
        super.init()
    }

    /// Call it once the app's own menu bar items exist: a new item appears on the left of the others.
    func start() {
        update()
        // The width that works depends on the screen.
        NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification
        )
        .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in self?.update() }
        .store(in: &cancellables)
    }

    private func update() {
        hiding?.cancel()
        guard isEnabled else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = self.item ?? makeItem()
        self.item = item
        if isHiding {
            hasFailed = false
            hiding = Task { await hide(item) }
        } else {
            showDivider(item)
        }
    }

    private func showDivider(_ item: NSStatusItem) {
        item.length = Self.dividerLength
        item.button?.image = Self.dividerImage
    }

    private func hide(_ item: NSStatusItem) async {
        // Seen behind the « button, the wide item should be blank.
        item.button?.image = nil
        let width = (item.button?.window?.screen ?? NSScreen.main)?.frame.width ?? 1500
        for share in Self.hidingShares {
            item.length = (width * share).rounded()
            // The menu bar belongs to another process: give it time to lay out the items.
            try? await Task.sleep(for: .milliseconds(700))
            if Task.isCancelled { return }
            if item.button?.window?.occlusionState.contains(.visible) != true { return }
        }
        hasFailed = true
        isHiding = false
    }

    private func makeItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: Self.dividerLength)
        // Remembers where the user dragged it.
        item.autosaveName = "menu-bar-divider"
        item.button?.target = self
        item.button?.action = #selector(dividerClicked)
        item.button?.toolTip = "Click to hide the icons on the left. Drag with ⌘ to move."
        item.button?.setAccessibilityLabel("Hide menu bar icons")
        return item
    }

    @objc private func dividerClicked() { isHiding = true }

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
