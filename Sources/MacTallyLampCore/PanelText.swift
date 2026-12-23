import Foundation

/// The words the person at the Mac reads in the menu panel and Settings, kept apart from the
/// views so they can be tested.
public enum PanelText {
    /// The line under a resource's name in the panel:
    /// - "Free"
    /// - "acme-web (wt-02) · 4 min · docs-site is waiting"
    /// - "Do Not Disturb since 2:02 PM"
    /// - "Asked acme-web (wt-02) to finish · 20 s ago"
    /// - "3 hold it · over the 2 advised", for a shared resource held by more than one session,
    ///   whose names `holdersLine` gives.
    public static func statusLine(_ status: ResourceStatus, now: Date, timeFormat: Date.FormatStyle = .init(date: .omitted, time: .shortened)) -> String {
        // The person at the Mac, when they wait first, is not counted among "waiting": the
        // line says so in its own words.
        let agentsWaiting = status.waiting.filter { !$0.isOperator }
        guard let holder = status.holder else { return "Free" }
        var parts: [String]
        let agents = status.agentHolders
        if agents.count > 1 {
            parts = ["\(agents.count) hold it"]
            if holder.isAskedToFinish, let asked = status.waiting.first(where: \.isOperator)?.since {
                parts = ["Asked \(agents.count) to finish", "\(TimeFormat.duration(now.timeIntervalSince(asked))) ago"]
            }
            if status.isOverAdvised, let advised = status.resource.advisedHolders {
                parts.append("over the \(advised) advised")
            }
        } else if holder.isOperator {
            parts = ["Do Not Disturb since \(holder.since.formatted(timeFormat))"]
        } else if holder.isAskedToFinish, let asked = status.waiting.first(where: \.isOperator)?.since {
            parts = ["Asked \(holder.name) to finish", "\(TimeFormat.duration(now.timeIntervalSince(asked))) ago"]
        } else {
            parts = [holder.name, TimeFormat.duration(now.timeIntervalSince(holder.since))]
        }
        switch agentsWaiting.count {
        case 0: break
        case 1: parts.append("\(agentsWaiting[0].name) is waiting")
        case let count: parts.append("\(count) waiting")
        }
        return parts.joined(separator: " · ")
    }

    /// The names of the sessions that hold a shared resource, when more than one does, for the
    /// line under its status: "acme-web (wt-02), docs-site, PxOS". Nil otherwise.
    public static func holdersLine(_ status: ResourceStatus) -> String? {
        let agents = status.agentHolders
        guard agents.count > 1 else { return nil }
        return agents.map(\.name).joined(separator: ", ")
    }

    /// What a connected session holds and waits for, by the names people see:
    /// "Has Screen, Browser · waiting for Sound", or "Connected".
    public static func sessionRole(holds: [String], waitsFor: [String]) -> String {
        var parts: [String] = []
        if !holds.isEmpty { parts.append("Has \(holds.joined(separator: ", "))") }
        if !waitsFor.isEmpty { parts.append("waiting for \(waitsFor.joined(separator: ", "))") }
        guard let first = parts.first else { return "Connected" }
        parts[0] = first.prefix(1).uppercased() + first.dropFirst()
        return parts.joined(separator: " · ")
    }

    /// The line under a row in Settings, Resources, when an agent or a script made the last
    /// change: "Added by acme-web (wt-02) at 2:04 PM", or "Changed by docs-site on Dec 22 at
    /// 9:15 AM" for a day before today.
    public static func lastChange(_ change: ResourceChangeRecord, now: Date, calendar: Calendar = .current) -> String {
        let verb = change.wasAdded ? "Added" : "Changed"
        let time = change.at.formatted(.dateTime.hour().minute())
        guard !calendar.isDate(change.at, inSameDayAs: now) else { return "\(verb) by \(change.by) at \(time)" }
        return "\(verb) by \(change.by) on \(change.at.formatted(.dateTime.month(.abbreviated).day())) at \(time)"
    }

    /// "10 minutes", "1 minute", or "No limit", for how long an agent keeps a resource.
    public static func holdLimit(_ minutes: Int?) -> String {
        guard let minutes else { return "No limit" }
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

extension Resource {
    /// The hold limits Settings offers, in minutes. Nil is no limit.
    public static let holdLimitChoices: [Int?] = [5, 10, 15, 30, 60, nil]

    /// The symbols the edit sheet offers for a resource's menu bar badge: the five defaults',
    /// the plain circle new resources get, then common devices and apps.
    public static let symbolChoices: [String] = defaults.map(\.symbol) + [fallbackSymbol] + [
        "keyboard", "mic.fill", "headphones", "camera.fill", "video.fill", "printer.fill", "tv",
        "laptopcomputer", "desktopcomputer", "ipad", "externaldrive.fill", "server.rack", "cpu",
        "terminal", "gamecontroller.fill",
    ]

    /// The symbols to offer for a resource whose symbol is `current`: the usual set, with a
    /// symbol set some other way kept on offer at the end.
    public static func symbolChoices(keeping current: String) -> [String] {
        symbolChoices.contains(current) ? symbolChoices : symbolChoices + [current]
    }

    /// A short name made from the name people see: "Pixel phone" is `pixel-phone`.
    public static func suggestedKey(for name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var key = ""
        for character in folded {
            if ("a"..."z").contains(character) || ("0"..."9").contains(character) {
                key.append(character)
            } else if !key.isEmpty, key.last != "-" {
                key.append("-")
            }
        }
        while key.hasSuffix("-") { key.removeLast() }
        return key
    }

    /// The grey line under a row in Settings, Resources: "browser · an agent keeps it 10 minutes
    /// while others wait", "pixel-phone · no hold limit", or for a shared one
    /// "agent-browser · shared, 10 advised · no hold limit".
    public var settingsDetail: String {
        var parts = [key]
        if shared { parts.append(advisedHolders.map { "shared, \($0) advised" } ?? "shared") }
        if let minutes = holdLimitMinutes {
            parts.append("an agent keeps it \(PanelText.holdLimit(minutes).lowercased()) while others wait")
        } else {
            parts.append("no hold limit")
        }
        return parts.joined(separator: " · ")
    }

    /// The advised numbers the edit sheet offers for a shared resource. Nil is no number.
    public static let advisedHoldersChoices: [Int?] = [nil, 2, 3, 4, 5, 8, 10, 15, 20]

    /// The advised numbers to offer when the current one is `current`: the usual set, with a
    /// number set some other way kept on offer in order.
    public static func advisedHoldersChoices(keeping current: Int?) -> [Int?] {
        guard let current, !advisedHoldersChoices.contains(current) else { return advisedHoldersChoices }
        return [nil] + (advisedHoldersChoices.compactMap(\.self) + [current]).sorted().map(Optional.some)
    }

    /// A copy to edit, for Duplicate: "Browser copy", with a short name nothing in `list` has,
    /// such as `browser-copy`, then `browser-copy-2`.
    public func duplicate(in list: [Resource]) -> Resource {
        var copy = self
        copy.name = "\(name) copy"
        let base = Resource.suggestedKey(for: copy.name).isEmpty ? "copy" : Resource.suggestedKey(for: copy.name)
        let taken = Set(list.map(\.key))
        var key = base
        var number = 2
        while taken.contains(key) {
            key = "\(base)-\(number)"
            number += 1
        }
        copy.key = key
        return copy
    }

    /// Why this resource cannot be saved into `list` in place of the one whose short name was
    /// `replacing`, or nil when it can.
    public func problem(in list: [Resource], replacing: String?) -> String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give it a name." }
        if !Resource.isValidKey(key) {
            return "The short name takes lower-case letters and digits, with hyphens between words."
        }
        if key != replacing, list.contains(where: { $0.key == key }) {
            return "Another resource already has the short name \(key)."
        }
        return nil
    }
}

/// What the menu bar item shows: a badge for each resource an agent holds, a small hollow ring
/// when none is held, or the mark for a failed socket.
public enum MenuBarMark: Equatable, Sendable {
    /// No agent holds anything: a small hollow ring. What the person holds does not count.
    case nothingHeld
    /// Agents hold something: one badge per resource an agent holds, in list order.
    case held([MenuBarBadge])
    /// Agents cannot reach the app, because its socket failed.
    case unreachable

    public init(_ claims: ResourceClaims, socketFailed: Bool) {
        if socketFailed {
            self = .unreachable
            return
        }
        let badges = claims.resources.compactMap { resource -> MenuBarBadge? in
            guard let status = claims.status(of: resource.key, for: nil) else { return nil }
            let holders = status.agentHolders
            guard let first = holders.first else { return nil }
            return MenuBarBadge(
                key: resource.key, symbol: resource.symbol, look: resource.shows, holder: first.name,
                count: holders.count, overAdvised: status.isOverAdvised)
        }
        self = badges.isEmpty ? .nothingHeld : .held(badges)
    }

    /// What VoiceOver and the tooltip say: "Tally Lamp: agents hold Screen, Browser".
    public static func description(_ claims: ResourceClaims, socketFailed: Bool) -> String {
        if socketFailed { return "Tally Lamp: agents cannot reach it" }
        let held = claims.resources.filter { !claims.turn($0.key).holds.isEmpty }.map { resource in
            let count = claims.turn(resource.key).holds.count
            return count > 1 ? "\(resource.name) (\(count) sessions)" : resource.name
        }
        if held.isEmpty { return "Tally Lamp: no agent holds anything" }
        return "Tally Lamp: agents hold \(held.joined(separator: ", "))"
    }
}

/// One badge in the menu bar: a resource an agent holds, in the resource's colour, with its
/// symbol and, when the menu bar shows who holds it, the holding session's name. A shared
/// resource held by more than one session shows how many instead of a name.
public struct MenuBarBadge: Equatable, Sendable, Identifiable {
    public var key: String
    public var symbol: String
    public var look: ResourceLook
    /// The first holding session's name, as the panel shows it.
    public var holder: String
    /// How many sessions hold it. More than one only for a shared resource.
    public var count: Int
    /// More sessions hold it than its advised number.
    public var overAdvised: Bool

    public var id: String { key }

    public init(key: String, symbol: String, look: ResourceLook, holder: String, count: Int = 1, overAdvised: Bool = false) {
        self.key = key
        self.symbol = symbol
        self.look = look
        self.holder = holder
        self.count = count
        self.overAdvised = overAdvised
    }

    /// Whether the badge shows a count beside its symbol, in place of a name.
    public var showsCount: Bool { count > 1 }
}

/// What each badge in the menu bar shows, chosen in Settings, General.
public enum MenuBarShows: String, CaseIterable, Sendable, Identifiable {
    /// The resource's symbol alone. The smallest. The panel says who holds it.
    case resource
    /// The resource's symbol and the name of the session that holds it.
    case resourceAndHolder

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .resource: "The resource"
        case .resourceAndHolder: "The resource and who holds it"
        }
    }
}
