//
//  MenuBarIcon.swift
//  nKeyboard
//

import AppKit

/// Menu bar version of the app logo: a keycap, solid with "VI" while typing Vietnamese and
/// outlined with "EN" otherwise. Template images, so macOS tints them for light and dark menu bars.
enum MenuBarIcon {
    static let vietnamese = image(description: "nKeyboard: Vietnamese") {
        keyTop.fill()
        knockOut {
            stroke(letters: [
                [(5.2, 12.7), (7.8, 6.8), (10.4, 12.7)], [(14.4, 12.7), (14.4, 6.8)],
            ])
        }
    }

    static let english = image(description: "nKeyboard: English") {
        let outline = NSBezierPath(
            roundedRect: keyTopRect.insetBy(dx: 0.6, dy: 0.6), xRadius: 3.2, yRadius: 3.2)
        outline.lineWidth = 1.2
        outline.stroke()
        stroke(letters: [
            [(8.6, 12.5), (5.6, 12.5), (5.6, 7), (8.6, 7)], [(5.6, 9.75), (8.2, 9.75)],
            [(11.2, 7), (11.2, 12.5), (14.6, 7), (14.6, 12.5)],
        ])
    }

    private static let keyTopRect = NSRect(x: 1, y: 4, width: 18, height: 11.5)
    private static var keyTop: NSBezierPath {
        NSBezierPath(roundedRect: keyTopRect, xRadius: 3.8, yRadius: 3.8)
    }

    private static func image(
        description: String, drawTop: @escaping () -> Void
    ) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.set()
            // The key's front edge: a lower keycap with the top one (plus a gap) cut out of it.
            NSBezierPath(
                roundedRect: NSRect(x: 1, y: 0.8, width: 18, height: 13), xRadius: 3.8, yRadius: 3.8
            ).fill()
            knockOut {
                NSBezierPath(
                    roundedRect: NSRect(x: -1, y: 3, width: 22, height: 14), xRadius: 4.8,
                    yRadius: 4.8
                ).fill()
            }
            drawTop()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private static func knockOut(_ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func stroke(letters: [[(x: Double, y: Double)]]) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for points in letters {
            path.move(to: NSPoint(x: points[0].x, y: points[0].y))
            for point in points.dropFirst() { path.line(to: NSPoint(x: point.x, y: point.y)) }
        }
        path.stroke()
    }
}
