import Foundation

/// What an agent or a script asks to set on a resource, through the running app. Every field is
/// optional: an edit changes only the fields given. Sent in `LampMessage.change`.
///
/// Two fields use 0 for "none", since a field left out means "unchanged": `holdLimitMinutes` 0
/// is no hold limit, and `advisedHolders` 0 is no advised number.
public struct ResourceChange: Codable, Sendable, Equatable {
    /// For an edit, a new short name. For an add, the short name is the message's `resource`.
    public var key: String?
    public var name: String?
    public var covers: String?
    public var shows: ResourceLook?
    /// Minutes an agent keeps it while others wait. 0 is no limit.
    public var holdLimitMinutes: Int?
    public var symbol: String?
    public var shared: Bool?
    /// For a shared resource, how many should hold it at once. 0 is no number.
    public var advisedHolders: Int?

    public init(
        key: String? = nil, name: String? = nil, covers: String? = nil, shows: ResourceLook? = nil,
        holdLimitMinutes: Int? = nil, symbol: String? = nil, shared: Bool? = nil, advisedHolders: Int? = nil
    ) {
        self.key = key
        self.name = name
        self.covers = covers
        self.shows = shows
        self.holdLimitMinutes = holdLimitMinutes
        self.symbol = symbol
        self.shared = shared
        self.advisedHolders = advisedHolders
    }

    /// Nothing to change.
    public var isEmpty: Bool { self == ResourceChange() }
}

/// Why the app refused an agent's or a script's change to the list. The MCP helper and the
/// command turn it into words, in `ResourceWords`.
public struct ListRefusal: Codable, Sendable, Equatable, Error {
    public enum Reason: String, Codable, Sendable, Equatable {
        /// Someone else holds the resource or waits for it, so it cannot be removed or get a
        /// new short name now.
        case inUse
        /// The short name is not lower-case letters and digits with single hyphens between, or
        /// is too long.
        case invalidShortName
        /// Another resource has that short name.
        case shortNameTaken
        /// A new resource needs a name people see, and a name cannot be blank.
        case missingName
        /// A new resource needs a line saying what holding it covers.
        case missingCovers
        /// A text is longer than `ResourceLimits` allows. `field` says which.
        case tooLong
        /// The symbol is not one the app offers.
        case unknownSymbol
        /// The hold limit is out of range.
        case invalidHoldLimit
        /// The advised number is out of range, or given for a one-at-a-time resource.
        case invalidAdvisedHolders
        /// The list has as many resources as it may.
        case listFull
        /// An edit with no fields.
        case nothingToChange
        /// A reason from a newer app that this build does not know.
        case other

        public init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Reason(rawValue: raw) ?? .other
        }
    }

    public var reason: Reason
    /// The field the reason is about, such as `name` or `covers`, or the short name that is
    /// taken or not valid.
    public var detail: String?
    /// For `inUse`: who holds it, by name, `ResourceStatus.operatorName` for the person.
    public var holders: [String]?
    /// For `inUse`: who waits for it, in order.
    public var waiting: [String]?

    public init(_ reason: Reason, detail: String? = nil, holders: [String]? = nil, waiting: [String]? = nil) {
        self.reason = reason
        self.detail = detail
        self.holders = holders
        self.waiting = waiting
    }
}

/// The limits on what an agent or a script may set. Settings has its own checks in the sheet.
public enum ResourceLimits {
    public static let shortNameLength = 32
    public static let nameLength = 40
    public static let coversLength = 400
    public static let holdLimitMinutes = 1...1440
    public static let advisedHolders = 1...99
    /// The most resources the list may hold after an agent's add.
    public static let listSize = 40
    /// The hold limit a new resource gets when none is given, as a new one in Settings does.
    public static let defaultHoldLimitMinutes = 10
}

extension ResourceClaims {
    /// An agent or a script adds a resource. The person at the Mac sees it in Settings and the
    /// panel at once, with who added it.
    public mutating func addResource(
        _ key: String, _ change: ResourceChange, by connection: ConnectionID, now: Date
    ) -> Result<Resource, ListRefusal> {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = Self.shortNameProblem(key) { return .failure(problem) }
        if resource(key) != nil { return .failure(ListRefusal(.shortNameTaken, detail: key)) }
        guard resources.count < ResourceLimits.listSize else { return .failure(ListRefusal(.listFull)) }
        let name = change.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return .failure(ListRefusal(.missingName)) }
        let covers = change.covers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !covers.isEmpty else { return .failure(ListRefusal(.missingCovers)) }

        var resource = Resource(
            key: key, name: name, covers: covers, shows: .white, holdLimitMinutes: ResourceLimits.defaultHoldLimitMinutes)
        var rest = change
        rest.key = nil
        switch Self.applying(rest, to: resource) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let made): resource = made
        }
        resource.lastChange = ResourceChangeRecord(by: changer(connection), at: now, added: true)
        setResources(resources + [resource], now: now)
        return .success(resource)
    }

    /// An agent or a script changes the fields of `change` on the resource with short name
    /// `key`, keeping the rest. A new short name is refused while someone else holds the
    /// resource or waits for it. The session's own hold and place in line carry over to it.
    public mutating func editResource(
        _ key: String, _ change: ResourceChange, by connection: ConnectionID, now: Date
    ) -> Result<Resource, ListRefusal> {
        guard let index = resources.firstIndex(where: { $0.key == key }) else {
            return .failure(ListRefusal(.other, detail: key))
        }
        guard !change.isEmpty else { return .failure(ListRefusal(.nothingToChange)) }
        let old = resources[index]
        var newKey = old.key
        if let given = change.key?.trimmingCharacters(in: .whitespacesAndNewlines), given != old.key {
            if let problem = Self.shortNameProblem(given) { return .failure(problem) }
            if resource(given) != nil { return .failure(ListRefusal(.shortNameTaken, detail: given)) }
            if let inUse = inUse(key, apartFrom: connection) { return .failure(inUse) }
            newKey = given
        }
        var rest = change
        rest.key = nil
        var edited: Resource
        switch Self.applying(rest, to: old) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let made): edited = made
        }
        edited.key = newKey
        guard !edited.hasSameSettings(as: old) else { return .success(old) }
        edited.lastChange = ResourceChangeRecord(by: changer(connection), at: now)
        var list = resources
        list[index] = edited
        setResources(list, renamed: newKey == old.key ? [:] : [old.key: newKey], now: now)
        return .success(edited)
    }

    /// An agent or a script takes a resource off the list. Refused while someone else holds it
    /// or waits for it. The session's own hold and place in line go with it, without a notice,
    /// since it asked.
    public mutating func removeResource(_ key: String, by connection: ConnectionID, now: Date) -> Result<Resource, ListRefusal> {
        guard let resource = resource(key) else { return .failure(ListRefusal(.other, detail: key)) }
        if let inUse = inUse(key, apartFrom: connection) { return .failure(inUse) }
        setResources(resources.filter { $0.key != key }, quiet: session(of: connection), now: now)
        return .success(resource)
    }

    // MARK: Checks

    /// Why `key` cannot be a short name, or nil when it can.
    static func shortNameProblem(_ key: String) -> ListRefusal? {
        guard Resource.isValidKey(key), key.count <= ResourceLimits.shortNameLength else {
            return ListRefusal(.invalidShortName, detail: key)
        }
        return nil
    }

    /// `resource` with the fields of `change` set, other than the short name, or why not.
    static func applying(_ change: ResourceChange, to resource: Resource) -> Result<Resource, ListRefusal> {
        var resource = resource
        if let name = change.name?.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard !name.isEmpty else { return .failure(ListRefusal(.missingName)) }
            guard name.count <= ResourceLimits.nameLength else { return .failure(ListRefusal(.tooLong, detail: "name")) }
            resource.name = name
        }
        if let covers = change.covers?.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard !covers.isEmpty else { return .failure(ListRefusal(.missingCovers)) }
            guard covers.count <= ResourceLimits.coversLength else { return .failure(ListRefusal(.tooLong, detail: "covers")) }
            resource.covers = covers
        }
        if let shows = change.shows { resource.shows = shows }
        if let minutes = change.holdLimitMinutes {
            guard minutes == 0 || ResourceLimits.holdLimitMinutes.contains(minutes) else {
                return .failure(ListRefusal(.invalidHoldLimit, detail: String(minutes)))
            }
            resource.holdLimitMinutes = minutes == 0 ? nil : minutes
        }
        if let symbol = change.symbol?.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard Resource.symbolChoices.contains(symbol) || symbol == resource.symbol else {
                return .failure(ListRefusal(.unknownSymbol, detail: symbol))
            }
            resource.symbol = symbol
        }
        if let shared = change.shared {
            resource.shared = shared
            if !shared { resource.advisedHolders = nil }
        }
        if let advised = change.advisedHolders {
            guard advised == 0 || (resource.shared && ResourceLimits.advisedHolders.contains(advised)) else {
                return .failure(ListRefusal(.invalidAdvisedHolders, detail: String(advised)))
            }
            resource.advisedHolders = advised == 0 ? nil : advised
        }
        return .success(resource)
    }

    /// Who other than the connection's session holds the resource or waits for it, as a
    /// refusal, or nil when nobody does.
    func inUse(_ key: String, apartFrom connection: ConnectionID) -> ListRefusal? {
        guard let status = status(of: key, for: connection) else { return nil }
        let holders = status.allHolders.filter { !$0.isYou }.map(\.name)
        let waiting = status.waiting.filter { !$0.isYou }.map(\.name)
        guard !holders.isEmpty || !waiting.isEmpty else { return nil }
        return ListRefusal(.inUse, detail: key, holders: holders, waiting: waiting)
    }

    /// The name a change is recorded under: the session's, as the panel shows it.
    func changer(_ connection: ConnectionID) -> String {
        session(of: connection).map(displayName(of:)) ?? AgentIdentity.unnamed
    }
}
