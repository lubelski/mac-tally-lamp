import AppKit
import MacTallyLampCore
import SwiftUI

/// The menu bar item: a row of badges, one per resource an agent holds, or one small mark when
/// none is held or the socket failed.
///
/// The hollow ring and the unreachable mark are template images: the system draws them white on
/// a dark bar and dark on a light one. Badges are not templates, since a template would lose
/// their colour. A white badge has a dark edge, symbol, and name, so it reads on either bar.
///
/// Every badge has a slot of one width for its symbol, so in "the resource" every badge is the
/// same width, and a badge coming or going moves only the badges on its left: the status item
/// grows and shrinks from its left edge.
///
/// A shared resource held by more than one session shows how many beside its symbol, in place
/// of a name. The count sits in a slot two digits wide, in digits of one width, so it can go from
/// 2 to 99 without the badge changing width. Past the resource's advised number, the count is
/// underlined.
enum MenuBarDot {
    /// The canvas for the ring and the unreachable mark: the menu bar's 18 points high, and
    /// narrow, with room for the mark alone.
    static let size = CGSize(width: 14, height: 18)
    static let diameter: CGFloat = 8
    /// The hollow ring's line.
    static let ringWidth: CGFloat = 1.5

    /// A badge's height, corner radius, inner padding, and the gap between two badges.
    static let badgeHeight: CGFloat = 16
    static let badgeRadius: CGFloat = 4
    static let badgePadding: CGFloat = 3
    static let badgeGap: CGFloat = 3
    /// The slot a symbol sits in, the same for every symbol.
    static let symbolSlot = CGSize(width: 14, height: 12)
    static let symbolPointSize: CGFloat = 10
    /// The space between the symbol and the holder's name, and the widest a name draws before
    /// it is cut short.
    static let nameGap: CGFloat = 3
    static let nameMaxWidth: CGFloat = 120
    static var nameFont: NSFont { .systemFont(ofSize: 11, weight: .semibold) }
    /// The count's font, with digits of one width.
    static var countFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .semibold) }
    /// The count's slot: two digits wide, so 2 to 99 take the same room.
    static var countSlotWidth: CGFloat { textWidth("88", countFont) }

    static func image(_ mark: MenuBarMark, shows: MenuBarShows = .resource) -> NSImage {
        if case .held(let badges) = mark {
            return badgesImage(badges, shows: shows)
        }
        let image = NSImage(size: size, flipped: false) { bounds in
            let dot = CGRect(
                x: (bounds.width - diameter) / 2, y: (bounds.height - diameter) / 2, width: diameter, height: diameter)
            ring(in: dot)
            if case .unreachable = mark {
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
        image.isTemplate = true
        return image
    }

    /// The width a badge takes, given what it shows.
    static func badgeWidth(_ badge: MenuBarBadge, shows: MenuBarShows) -> CGFloat {
        var width = badgePadding * 2 + symbolSlot.width
        if badge.showsCount {
            width += nameGap + countWidth(badge.count)
        } else if shows == .resourceAndHolder {
            width += nameGap + nameWidth(badge.holder) + 1
        }
        return ceil(width)
    }

    private static func nameWidth(_ name: String) -> CGFloat {
        min(nameMaxWidth, textWidth(name, nameFont))
    }

    /// The room a count takes: its slot, or more for three digits or more.
    private static func countWidth(_ count: Int) -> CGFloat {
        max(countSlotWidth, textWidth("\(count)", countFont))
    }

    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
    }

    private static func badgesImage(_ badges: [MenuBarBadge], shows: MenuBarShows) -> NSImage {
        let widths = badges.map { badgeWidth($0, shows: shows) }
        let total = widths.reduce(0, +) + badgeGap * CGFloat(max(0, badges.count - 1))
        let image = NSImage(size: CGSize(width: total, height: size.height), flipped: false) { bounds in
            var x: CGFloat = 0
            for (badge, width) in zip(badges, widths) {
                draw(badge, in: CGRect(x: x, y: (bounds.height - badgeHeight) / 2, width: width, height: badgeHeight), shows: shows)
                x += width + badgeGap
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func draw(_ badge: MenuBarBadge, in rect: CGRect, shows: MenuBarShows) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: badgeRadius, yRadius: badgeRadius)
        let ink: NSColor
        if badge.look == .white {
            NSColor.white.setFill()
            shape.fill()
            let edge = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: badgeRadius - 0.5, yRadius: badgeRadius - 0.5)
            NSColor(white: 0, alpha: 0.45).setStroke()
            edge.lineWidth = 1
            edge.stroke()
            ink = NSColor(white: 0.1, alpha: 1)
        } else {
            color(badge.look).setFill()
            shape.fill()
            ink = .white
        }

        let slot = CGRect(
            x: rect.minX + badgePadding, y: rect.midY - symbolSlot.height / 2,
            width: symbolSlot.width, height: symbolSlot.height)
        let configuration = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
        let symbol = (NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: Resource.fallbackSymbol, accessibilityDescription: nil))?
            .withSymbolConfiguration(configuration)
        if let symbol {
            // Fit the symbol inside its slot, keeping its shape, centred.
            let scale = min(1, slot.width / symbol.size.width, slot.height / symbol.size.height)
            let drawn = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.draw(in: CGRect(
                x: slot.midX - drawn.width / 2, y: slot.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
        }

        if badge.showsCount {
            let count = NSAttributedString(string: "\(badge.count)", attributes: [.font: countFont, .foregroundColor: ink])
            let size = count.size()
            let slotWidth = countWidth(badge.count)
            let origin = CGPoint(x: slot.maxX + nameGap + (slotWidth - size.width) / 2, y: rect.midY - ceil(size.height) / 2 - 0.5)
            count.draw(at: origin)
            if badge.overAdvised {
                // A thin line under the count: quiet, and it takes no room.
                let underline = NSBezierPath()
                underline.move(to: CGPoint(x: origin.x, y: rect.minY + 2.5))
                underline.line(to: CGPoint(x: origin.x + size.width, y: rect.minY + 2.5))
                underline.lineWidth = 1
                ink.setStroke()
                underline.stroke()
            }
            return
        }
        guard shows == .resourceAndHolder else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let name = NSAttributedString(
            string: badge.holder, attributes: [.font: nameFont, .foregroundColor: ink, .paragraphStyle: paragraph])
        let height = ceil(name.size().height)
        name.draw(with: CGRect(
            x: slot.maxX + nameGap, y: rect.midY - height / 2 - 0.5, width: nameWidth(badge.holder) + 1, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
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

/// The menu bar item's label, kept up to date by the service.
struct MenuBarLabel: View {
    let service: LampService
    @AppStorage(LampPreference.menuBarShowsKey) private var shows: MenuBarShows = .resource

    var body: some View {
        let failed = if case .failed = service.serving { true } else { false }
        let mark = MenuBarMark(service.claims, socketFailed: failed)
        let description = MenuBarMark.description(service.claims, socketFailed: failed)
        Image(nsImage: MenuBarDot.image(mark, shows: shows))
            .accessibilityLabel(description)
            .help(description)
    }
}
