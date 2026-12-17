import Foundation

/// A feature being tried, behind a switch in Settings, Experiments. Every experiment is off
/// until the owner turns it on, and may change or go. Kept in the app's preferences.
///
/// There are none yet. A new one is a case here with a key, a title, and a description, and
/// its four lines in `planning/decided.md` under Experiments.
public enum Experiment: CaseIterable, Sendable, Identifiable {
    public var id: String { key }

    public var key: String {
        switch self {}
    }

    public var title: String {
        switch self {}
    }

    public var description: String {
        switch self {}
    }

    public func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }
}

/// The settings people change, as keys and defaults, so views and the app read them the same way.
public enum LampPreference {
    /// Whether the app opens at login. Only the switch in Settings changes it.
    public static let openAtLoginKey = "OpenAtLogin"
    /// What each badge in the menu bar shows, a `MenuBarShows` raw value. The resource alone
    /// until the person chooses otherwise.
    public static let menuBarShowsKey = "MenuBarShows"
}

/// The list of resources, kept with the app's other preferences as JSON.
public enum ResourceStore {
    public static let key = "Resources"

    /// The list. On first run, when there is none, the defaults are written as ordinary rows and
    /// returned. A list that cannot be read is left in place, and the defaults are used until
    /// the person saves a new one.
    public static func load(_ defaults: UserDefaults = .standard) -> [Resource] {
        guard let data = defaults.data(forKey: key) else {
            save(Resource.defaults, to: defaults)
            return Resource.defaults
        }
        return (try? JSONDecoder().decode([Resource].self, from: data)) ?? Resource.defaults
    }

    /// The list as stored, without writing anything, or nil when none is stored or it cannot
    /// be read. For the MCP helper, which reads the app's list but never changes it.
    public static func stored(_ defaults: UserDefaults) -> [Resource]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode([Resource].self, from: data)
    }

    /// The list the app has, read from its preferences by another process, such as the MCP
    /// helper. The defaults when the app has not run yet, since it writes them on first run.
    public static func appList() -> [Resource] {
        let defaults = Bundle.main.bundleIdentifier == AppPaths.bundleIdentifier
            ? UserDefaults.standard
            : UserDefaults(suiteName: AppPaths.bundleIdentifier)
        return defaults.flatMap(stored) ?? Resource.defaults
    }

    public static func save(_ resources: [Resource], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(resources) else { return }
        defaults.set(data, forKey: key)
    }
}

/// The rules for updating the app, kept apart from Sparkle so they can be tested.
public enum AppUpdates {
    /// Whether a bundle with this Info.plist has a feed to update from. Only a release does.
    public static func hasFeed(_ info: [String: Any]?) -> Bool {
        guard let feed = info?["SUFeedURL"] as? String, let key = info?["SUPublicEDKey"] as? String else {
            return false
        }
        return !feed.isEmpty && !key.isEmpty
    }

    /// Whether the app may quit and relaunch into an update now. Who holds what lives only in
    /// memory, so a relaunch would drop every hold, every line, and every Do Not Disturb switch.
    public static func mayRelaunch(_ claims: ResourceClaims) -> Bool {
        claims.isIdle
    }
}
