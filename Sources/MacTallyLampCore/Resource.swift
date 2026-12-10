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

/// One thing on this Mac that only one party can use at a time, such as the screen, sound, a
/// browser an agent drives, or a phone plugged in for testing. Only the person at the Mac changes
/// the list, in Settings. Agents read it.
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

    public var id: String { key }

    public init(key: String, name: String, covers: String, shows: ResourceLook, holdLimitMinutes: Int?) {
        self.key = key
        self.name = name
        self.covers = covers
        self.shows = shows
        self.holdLimitMinutes = holdLimitMinutes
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
            shows: .red, holdLimitMinutes: 10),
        Resource(
            key: "sound", name: "Sound",
            covers: "The speakers and the microphone: playing speech, alerts, or music aloud, and recording.",
            shows: .red, holdLimitMinutes: 10),
        Resource(
            key: "browser", name: "Browser",
            covers: "The shared browser window agents drive, such as Chrome through its extension: opening tabs, clicking, and typing in it.",
            shows: .orange, holdLimitMinutes: 10),
        Resource(
            key: "pixel-phone", name: "Pixel phone",
            covers: "The Android phone plugged in for testing: installing, launching, and driving apps on it.",
            shows: .white, holdLimitMinutes: nil),
        Resource(
            key: "e-reader", name: "E-reader",
            covers: "The e-reader plugged in for testing: copying files to it, flashing it, and driving it.",
            shows: .white, holdLimitMinutes: nil),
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
