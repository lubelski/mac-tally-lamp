import AppKit
import MacTallyLampCore
import SwiftUI

/// The menu bar item: one drawn dot, on a canvas of one size in every state, so the item never
/// changes width.
///
/// The hollow ring, the white dot, and the unreachable mark are template images: white is the
/// menu bar's own ink, so the system draws them white on a dark bar and dark on a light one.
/// The red and orange dots are not templates, since a template would lose their colour.
enum MenuBarDot {
    /// The canvas: the menu bar's 18 points high, and narrow, with room for the dot alone.
    static let size = CGSize(width: 14, height: 18)
    static let diameter: CGFloat = 8
    /// The hollow ring's line.
    static let ringWidth: CGFloat = 1.5

    static func image(_ mark: MenuBarMark) -> NSImage {
        let image = NSImage(size: size, flipped: false) { bounds in
            let dot = CGRect(
                x: (bounds.width - diameter) / 2, y: (bounds.height - diameter) / 2, width: diameter, height: diameter)
            switch mark {
            case .nothingHeld:
                ring(in: dot)
            case .held(let look):
                (look == .white ? NSColor.black : color(look)).setFill()
                NSBezierPath(ovalIn: dot).fill()
            case .unreachable:
                ring(in: dot)
                // A stroke across the ring, corner to corner, as a slashed symbol has.
                let slash = NSBezierPath()
                slash.move(to: CGPoint(x: dot.minX - 1.5, y: dot.minY - 1.5))
                slash.line(to: CGPoint(x: dot.maxX + 1.5, y: dot.maxY + 1.5))
                slash.lineWidth = ringWidth
                slash.lineCapStyle = .round
                slash.stroke()
            }
            return true
        }
        image.isTemplate = !mark.isColoured
        return image
    }

    /// The colour a resource shows as, in the menu bar and the panel. White is drawn in the
    /// surface's own ink wherever it would vanish, so callers draw it as `.labelColor`.
    static func color(_ look: ResourceLook) -> NSColor {
        switch look {
        case .red: .systemRed
        case .orange: .systemOrange
        case .white: .labelColor
        }
    }

    /// A small dot in a colour, for the Shows as menus. Not a template, so the menu keeps its
    /// colour. White gets a grey edge so it shows on a light menu.
    static func swatch(_ look: ResourceLook) -> NSImage {
        let image = NSImage(size: CGSize(width: 10, height: 10), flipped: false) { bounds in
            let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            (look == .white ? NSColor.white : color(look)).setFill()
            dot.fill()
            if look == .white {
                NSColor.gray.setStroke()
                dot.lineWidth = 0.75
                dot.stroke()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func ring(in dot: CGRect) {
        NSColor.black.setStroke()
        let ring = NSBezierPath(ovalIn: dot.insetBy(dx: ringWidth / 2, dy: ringWidth / 2))
        ring.lineWidth = ringWidth
        ring.stroke()
    }
}

extension MenuBarMark {
    /// Red and orange keep their colour. The rest draw in the menu bar's ink.
    var isColoured: Bool {
        if case .held(let look) = self { return look != .white }
        return false
    }
}

/// The menu bar item's label, kept up to date by the service.
struct MenuBarLabel: View {
    let service: LampService

    var body: some View {
        let failed = if case .failed = service.serving { true } else { false }
        let mark = MenuBarMark(service.claims, socketFailed: failed)
        let description = MenuBarMark.description(service.claims, socketFailed: failed)
        Image(nsImage: MenuBarDot.image(mark))
            .accessibilityLabel(description)
            .help(description)
    }
}
