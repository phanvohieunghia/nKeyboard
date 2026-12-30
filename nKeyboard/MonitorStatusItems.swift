//
//  MonitorStatusItems.swift
//  nKeyboard
//

import AppKit
import Combine
import SwiftUI

/// Menu bar items of the system monitor: one per group, showing one live value.
/// A click opens a small popover.
class MonitorStatusItems: NSObject, NSPopoverDelegate {
    private let monitor: SystemMonitor
    private let openGroup: (MetricGroup) -> Void
    private var items: [MetricGroup: NSStatusItem] = [:]
    /// What each item shows now, to redraw only when it changes.
    private var shown: [MetricGroup: MonitorMenuBarImage] = [:]
    private var popover: (group: MetricGroup, view: NSPopover)?
    /// The click that closes a popover also reaches its icon, and must not open it again.
    private var lastClosed: (group: MetricGroup, time: Double)?
    private var cancellables = Set<AnyCancellable>()

    init(
        monitor: SystemMonitor, openGroup: @escaping (MetricGroup) -> Void
    ) {
        self.monitor = monitor
        self.openGroup = openGroup
        super.init()
        // `@Published` fires before the change: wait for the next run loop pass to read the result.
        monitor.$readings.map { _ in () }
            .merge(with: monitor.$settings.map { _ in () }, monitor.$isActive.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
            .store(in: &cancellables)
    }

    private func update() {
        // New items appear on the left, so go backwards to end up in sidebar order.
        for group in MetricGroup.allCases.reversed() {
            let settings = monitor.settings[group]
            guard monitor.isActive, settings.isEnabled, let key = settings.menuBarKey else {
                if let item = items.removeValue(forKey: group) {
                    NSStatusBar.system.removeStatusItem(item)
                }
                shown[group] = nil
                continue
            }
            let content = MonitorMenuBarImage(
                group: group, key: key, style: group.menuBarStyle(settings),
                reading: monitor.readings[group], history: monitor.history[group] ?? [],
                isAlerting: monitor.isOverLimit(group))
            let old = shown[group]
            guard old != content else { continue }
            shown[group] = content
            let item = items[group] ?? makeItem(group)
            if old?.drawing != content.drawing || old?.isAlerting != content.isAlerting {
                item.button?.image = content.image
            }
            if old?.description != content.description {
                item.button?.toolTip = content.description
                item.button?.setAccessibilityLabel(content.description)
            }
        }
    }

    private func makeItem(_ group: MetricGroup) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Remembers where the user dragged it.
        item.autosaveName = "monitor-\(group.rawValue)"
        item.button?.identifier = NSUserInterfaceItemIdentifier(group.rawValue)
        item.button?.target = self
        item.button?.action = #selector(handleClick(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        items[group] = item
        return item
    }

    private func group(of sender: NSUserInterfaceItemIdentification) -> MetricGroup? {
        (sender.identifier?.rawValue).flatMap(MetricGroup.init)
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let group = group(of: sender) else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu(group)
        } else {
            togglePopover(group, below: sender)
        }
    }

    private func togglePopover(_ group: MetricGroup, below button: NSStatusBarButton) {
        let wasOpen = popover?.group == group
        popover?.view.performClose(nil)
        let now = ProcessInfo.processInfo.systemUptime
        if wasOpen { return }
        if let lastClosed, lastClosed.group == group, now - lastClosed.time < 0.3 { return }

        let view = NSPopover()
        view.behavior = .transient
        view.delegate = self
        let content = NSHostingController(
            rootView: MonitorPopoverView(monitor: monitor, group: group) { [weak self] in
                self?.popover?.view.performClose(nil)
                self?.openGroup(group)
            })
        content.sizingOptions = .preferredContentSize
        view.contentViewController = content
        popover = (group, view)
        view.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // As for the main popover: without this its controls ignore the first click.
        NSApp.activate(ignoringOtherApps: true)
        content.view.window?.makeKey()
    }

    func popoverWillClose(_ notification: Notification) {
        guard let popover, notification.object as? NSPopover === popover.view else { return }
        lastClosed = (popover.group, ProcessInfo.processInfo.systemUptime)
        self.popover = nil
    }

    /// Drops the views, which would keep redrawing.
    func popoverDidClose(_ notification: Notification) {
        (notification.object as? NSPopover)?.contentViewController = nil
    }

    private func showMenu(_ group: MetricGroup) {
        let menu = NSMenu()
        let hide = NSMenuItem(
            title: "Hide", action: #selector(hide(_:)),
            keyEquivalent: "")
        hide.identifier = NSUserInterfaceItemIdentifier(group.rawValue)
        let details = NSMenuItem(
            title: "Details", action: #selector(showDetails(_:)), keyEquivalent: "")
        details.identifier = NSUserInterfaceItemIdentifier(group.rawValue)
        for item in [hide, details] {
            item.target = self
            menu.addItem(item)
        }
        items[group]?.menu = menu
        items[group]?.button?.performClick(nil)
        items[group]?.menu = nil
    }

    @objc private func hide(_ sender: NSMenuItem) {
        guard let group = group(of: sender) else { return }
        monitor.settings[group].menuBarKey = nil
    }

    @objc private func showDetails(_ sender: NSMenuItem) {
        if let group = group(of: sender) { openGroup(group) }
    }
}

/// One group's value, drawn as a single image. Its width depends on the style and the unit and not
/// on the value, so the neighbouring menu bar items don't move around.
struct MonitorMenuBarImage: Equatable {
    /// What is drawn, rounded to what can be seen, so that equal drawings aren't drawn again.
    enum Drawing: Equatable {
        case text([String], widest: String, symbolName: String?)
        /// Column heights in half points, oldest first; `nil` where there is no value.
        case chart([Int?])
        /// The same, above and below a middle line.
        case twoWayChart(up: [Int?], down: [Int?])
        /// Percent, `nil` when it couldn't be read.
        case pie(Int?)
    }

    let drawing: Drawing
    /// Drawn in red instead of the menu bar's own color.
    let isAlerting: Bool
    /// Names the group, which most styles don't show.
    let description: String

    private static let height: CGFloat = 18
    private static let gap: CGFloat = 4
    /// One sample per point.
    private static let chartWidth = 24
    private static let chartHeight: CGFloat = 14
    private static let pieSize: CGFloat = 13
    /// Traffic far below this stays small, instead of filling the chart with background noise.
    private static let smallestSpeedScale = 100_000.0

    init(
        group: MetricGroup, key: MetricKey, style: MenuBarStyle, reading: MetricReading?,
        history: [MetricSample], isAlerting: Bool
    ) {
        self.isAlerting = isAlerting
        let missing = "–"
        let text = reading?.text(key) ?? missing
        let up = reading?.text(.upload) ?? missing
        let down = reading?.text(.download) ?? missing
        let isTwoWay = key == .networkTotal
        description =
            isTwoWay
            ? "Network: upload \(up), download \(down)" : "\(group.title): \(key.name) \(text)"

        let samples = history.suffix(Self.chartWidth)
        switch style {
        case .value, .iconAndValue:
            drawing = .text(
                isTwoWay ? ["↑ \(up)", "↓ \(down)"] : [text],
                widest: isTwoWay ? "↑ \(key.unit.widestText)" : key.unit.widestText,
                symbolName: style == .iconAndValue ? group.symbolName : nil)
        case .chart where isTwoWay:
            let up = samples.map { $0.values[.upload] }
            let down = samples.map { $0.values[.download] }
            // The same scale for both, so that they can be compared.
            let scale = Self.scale(up + down, unit: key.unit)
            let height = Self.chartHeight / 2
            drawing = .twoWayChart(
                up: Self.columns(up, scale: scale, unit: key.unit, height: height),
                down: Self.columns(down, scale: scale, unit: key.unit, height: height))
        case .chart:
            let values = samples.map { $0.values[key] }
            drawing = .chart(
                Self.columns(
                    values, scale: Self.scale(values, unit: key.unit), unit: key.unit,
                    height: Self.chartHeight))
        case .pie:
            drawing = .pie((reading?.values[key]).map { Int($0.rounded()) })
        }
    }

    /// The value that fills the chart's height.
    private static func scale(_ values: [Double?], unit: MetricUnit) -> Double {
        switch unit {
        case .percent, .temperature: 100
        case .speed: max(values.compactMap { $0 }.max() ?? 0, smallestSpeedScale)
        default: max(values.compactMap { $0 }.max() ?? 0, 1)
        }
    }

    private static func columns(
        _ values: [Double?], scale: Double, unit: MetricUnit, height: CGFloat
    ) -> [Int?] {
        let missing = [Int?](repeating: nil, count: chartWidth - values.count)
        return missing
            + values.map { value in
                value.map {
                    var share = min(max($0 / scale, 0), 1)
                    // Speeds vary a thousandfold: the square root keeps small ones visible next
                    // to a peak.
                    if unit == .speed { share = share.squareRoot() }
                    return Int((share * height * 2).rounded())
                }
            }
    }

    var image: NSImage {
        let image =
            switch drawing {
            case .text(let lines, let widest, let symbolName):
                textImage(lines, widest: widest, symbolName: symbolName)
            case .chart(let columns):
                makeImage(width: CGFloat(Self.chartWidth)) {
                    let bottom = (Self.height - Self.chartHeight) / 2
                    Self.fill(columns, from: bottom, direction: 1)
                    // Shows where the chart is while the values are near zero.
                    NSRect(x: 0, y: bottom, width: CGFloat(Self.chartWidth), height: 0.5).fill()
                }
            case .twoWayChart(let up, let down):
                makeImage(width: CGFloat(Self.chartWidth)) {
                    let middle = Self.height / 2
                    Self.fill(up, from: middle, direction: 1)
                    Self.fill(down, from: middle, direction: -1)
                    NSRect(
                        x: 0, y: middle - 0.5, width: CGFloat(Self.chartWidth), height: 1
                    ).fill()
                }
            case .pie(let percent):
                makeImage(width: Self.pieSize) { Self.drawPie(percent) }
            }
        image.isTemplate = !isAlerting
        return image
    }

    private static func fill(_ columns: [Int?], from base: CGFloat, direction: CGFloat) {
        for (index, column) in columns.enumerated() {
            guard let column, column > 0 else { continue }
            let height = CGFloat(column) / 2
            NSRect(
                x: CGFloat(index), y: direction > 0 ? base : base - height, width: 1,
                height: height
            ).fill()
        }
    }

    private static func drawPie(_ percent: Int?) {
        let bounds = NSRect(
            x: 0, y: (height - pieSize) / 2, width: pieSize, height: pieSize)
        let outline = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = 1
        outline.stroke()
        guard let percent, percent > 0 else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let slice = NSBezierPath()
        slice.move(to: center)
        slice.appendArc(
            withCenter: center, radius: pieSize / 2 - 0.5, startAngle: 90,
            endAngle: 90 - 3.6 * CGFloat(min(percent, 100)), clockwise: true)
        slice.close()
        slice.fill()
    }

    private func textImage(_ lines: [String], widest: String, symbolName: String?) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: lines.count > 1 ? 9 : 12, weight: lines.count > 1 ? .medium : .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.black,
        ]
        let symbol = symbolName.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        }
        let symbolSize = symbol?.size ?? .zero
        let textStart = symbol == nil ? 0 : symbolSize.width + Self.gap
        let textWidth =
            ([widest] + lines).map { ($0 as NSString).size(withAttributes: attributes) }
            .map(\.width).max() ?? 0
        return makeImage(width: ceil(textStart + textWidth)) {
            symbol?.draw(
                in: NSRect(
                    x: 0, y: (Self.height - symbolSize.height) / 2, width: symbolSize.width,
                    height: symbolSize.height))
            let lineHeight = Self.height / CGFloat(lines.count)
            for (index, line) in lines.enumerated() {
                let size = (line as NSString).size(withAttributes: attributes)
                let bottom = Self.height - CGFloat(index + 1) * lineHeight
                // A lone value sits in the middle of its item.
                let indent = symbol == nil && lines.count == 1 ? (textWidth - size.width) / 2 : 0
                (line as NSString).draw(
                    at: NSPoint(
                        x: textStart + indent, y: bottom + (lineHeight - size.height) / 2),
                    withAttributes: attributes)
            }
        }
    }

    private func makeImage(width: CGFloat, draw: @escaping () -> Void) -> NSImage {
        NSImage(size: NSSize(width: width, height: Self.height), flipped: false) { bounds in
            NSColor.black.set()
            draw()
            if isAlerting {
                NSColor.systemRed.set()
                bounds.fill(using: .sourceAtop)
            }
            return true
        }
    }
}
