import Foundation

/// How a resource shows in the menu bar while an agent holds it. Louder first: red, then
/// orange, then white.
public enum ResourceLook: String, Codable, Sendable, CaseIterable, Comparable {
    case red
    case orange
    case white

    public var title: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .white: "White"
        }
    }

    /// Red sorts first, so the loudest of several is `min()`.
    public static func < (a: Self, b: Self) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// Who last added or changed a resource from outside Settings: an agent through MCP or a script
/// through `mac-tally-lamp-ctl`. Settings, Resources shows it under the row.
public struct ResourceChangeRecord: Codable, Sendable, Equatable, Hashable {
    /// The session's name, as the panel shows it, such as `acme-web (wt-02)`.
    public var by: String
    public var at: Date
    /// True when that change added the resource. Left out for an edit.
    public var added: Bool?

    public init(by: String, at: Date, added: Bool = false) {
        self.by = by
        self.at = at
        self.added = added ? true : nil
    }

    public var wasAdded: Bool { added == true }
}

/// One thing on this Mac that parties take turns with, such as the screen, sound, a browser an
/// agent drives, or a phone plugged in for testing. Most are one at a time. A shared one can be
/// held by several sessions at once. The person at the Mac changes the list in Settings, and
/// agents and scripts through the running app (see `ResourceChange`).
public struct Resource: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// The short name agents pass, such as `screen` or `pixel-phone`.
    public var key: String
    /// The name people see, such as "Pixel phone".
    public var name: String
    /// One line that tells agents what holding it covers.
    public var covers: String
    public var shows: ResourceLook
    /// How long an agent keeps it while others wait, in minutes. Nil is no limit.
    public var holdLimitMinutes: Int?
    /// The system symbol (SF Symbols) its badge in the menu bar holds, such as `display`.
    public var symbol: String
    /// Several sessions may hold it at once. False, the default, is one at a time: one holder
    /// and a line.
    public var shared: Bool
    /// For a shared resource, how many sessions should hold it at once, or nil for no number.
    /// Advisory: a request past it is still granted, and told it is over.
    public var advisedHolders: Int?
    /// Who last added or changed it, when that was an agent or a script. Nil when the person at
    /// the Mac made the last change, or for a list saved before agents could change it.
    public var lastChange: ResourceChangeRecord?

    public var id: String { key }

    public init(
        key: String, name: String, covers: String, shows: ResourceLook, holdLimitMinutes: Int?,
        symbol: String = Resource.fallbackSymbol, shared: Bool = false, advisedHolders: Int? = nil,
        lastChange: ResourceChangeRecord? = nil
    ) {
        self.key = key
        self.name = name
        self.covers = covers
        self.shows = shows
        self.holdLimitMinutes = holdLimitMinutes
        self.symbol = symbol
        self.shared = shared
        self.advisedHolders = advisedHolders
        self.lastChange = lastChange
    }

    private enum CodingKeys: String, CodingKey {
        case key, name, covers, shows, holdLimitMinutes, symbol, shared, advisedHolders, lastChange
    }

    /// The same resource apart from who last changed it.
    public func hasSameSettings(as other: Resource) -> Bool {
        var a = self, b = other
        a.lastChange = nil
        b.lastChange = nil
        return a == b
    }

    /// Whether `count` sessions holding it is past its advised number.
    public func isOverAdvised(_ count: Int) -> Bool {
        guard shared, let advisedHolders else { return false }
        return count > advisedHolders
    }

    /// A list saved before resources had a symbol gets one: a shipped default its own, by short
    /// name, and any other resource the fallback.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        name = try container.decode(String.self, forKey: .name)
        covers = try container.decode(String.self, forKey: .covers)
        shows = try container.decode(ResourceLook.self, forKey: .shows)
        holdLimitMinutes = try container.decodeIfPresent(Int.self, forKey: .holdLimitMinutes)
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? Self.defaultSymbol(forKey: key)
        // A list saved before shared resources is one at a time throughout.
        shared = try container.decodeIfPresent(Bool.self, forKey: .shared) ?? false
        advisedHolders = shared ? try container.decodeIfPresent(Int.self, forKey: .advisedHolders) : nil
        // Optional, and a record that cannot be read is dropped rather than losing the resource.
        lastChange = try? container.decodeIfPresent(ResourceChangeRecord.self, forKey: .lastChange)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(name, forKey: .name)
        try container.encode(covers, forKey: .covers)
        try container.encode(shows, forKey: .shows)
        try container.encodeIfPresent(holdLimitMinutes, forKey: .holdLimitMinutes)
        try container.encode(symbol, forKey: .symbol)
        try container.encode(shared, forKey: .shared)
        if shared { try container.encodeIfPresent(advisedHolders, forKey: .advisedHolders) }
        try container.encodeIfPresent(lastChange, forKey: .lastChange)
    }

    /// The symbol a resource gets when none was chosen: a plain filled circle.
    public static let fallbackSymbol = "circle.fill"

    /// The symbol of the shipped default with this short name, or the fallback.
    public static func defaultSymbol(forKey key: String) -> String {
        defaults.first { $0.key == key }?.symbol ?? fallbackSymbol
    }

    /// How long an agent keeps it while others wait. Nil is no limit.
    public var holdLimit: TimeInterval? {
        holdLimitMinutes.map { TimeInterval(max(1, $0) * 60) }
    }

    public static let screenKey = "screen"

    /// The five written on first run, as ordinary rows. Any of them can be edited or deleted.
    public static let defaults: [Resource] = [
        Resource(
            key: screenKey, name: "Screen",
            covers: "The screen, keyboard, and mouse: clicking, typing, opening or bringing forward apps and windows, and driving the interface with tools such as computer use or Peekaboo. Reading files, running commands that open nothing, and capturing the whole screen do not need it.",
            shows: .red, holdLimitMinutes: 10, symbol: "display"),
        Resource(
            key: "sound", name: "Sound",
            covers: "The speakers and the microphone: playing speech, alerts, or music aloud, and recording.",
            shows: .red, holdLimitMinutes: 10, symbol: "speaker.wave.2.fill"),
        Resource(
            key: "browser", name: "Browser",
            covers: "The shared browser window agents drive, such as Chrome through its extension: opening tabs, clicking, and typing in it.",
            shows: .orange, holdLimitMinutes: 10, symbol: "globe"),
        Resource(
            key: "pixel-phone", name: "Pixel phone",
            covers: "The Android phone plugged in for testing: installing, launching, and driving apps on it.",
            shows: .white, holdLimitMinutes: nil, symbol: "smartphone"),
        Resource(
            key: "e-reader", name: "E-reader",
            covers: "The e-reader plugged in for testing: copying files to it, flashing it, and driving it.",
            shows: .white, holdLimitMinutes: nil, symbol: "book.closed"),
    ]

    /// The defaults that are not in `list`, by short name, for adding one back.
    public static func missingDefaults(from list: [Resource]) -> [Resource] {
        let keys = Set(list.map(\.key))
        return defaults.filter { !keys.contains($0.key) }
    }

    /// Whether `key` can be a short name: lower-case letters and digits, with single hyphens
    /// between them, such as `pixel-phone`.
    public static func isValidKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        return !key.isEmpty && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
    }
}
