import Foundation

/// Who holds one resource and who waits for it, as one session sees it. Sent to the MCP helper
/// and the command with every reply, and drawn by the app.
public struct ResourceStatus: Codable, Sendable, Equatable {
    public struct Party: Codable, Sendable, Equatable {
        /// The agent's name, or `operatorName` for the person at the Mac.
        public var name: String
        public var isOperator: Bool
        /// What the agent said it will do with the resource.
        public var purpose: String?
        /// When it got the resource, or when it started waiting.
        public var since: Date
        /// Whether this is the session the status was made for.
        public var isYou: Bool
        /// The agent's MCP client, such as `claude-code 2.1.0`.
        public var client: String?
        /// True when the agent holds the resource and the person at the Mac has asked it to
        /// finish. Left out otherwise.
        public var askedToFinish: Bool?
        /// True when your session holds the resource through another of its connections, such
        /// as a `mac-tally-lamp-ctl hold` the agent runs, and not through the one asking. That
        /// connection lets go of it, not this one. Left out otherwise.
        public var throughAnotherConnection: Bool?

        public init(
            name: String, isOperator: Bool, purpose: String?, since: Date, isYou: Bool, client: String? = nil,
            askedToFinish: Bool? = nil, throughAnotherConnection: Bool? = nil
        ) {
            self.name = name
            self.isOperator = isOperator
            self.purpose = purpose
            self.since = since
            self.isYou = isYou
            self.client = client
            self.askedToFinish = askedToFinish
            self.throughAnotherConnection = throughAnotherConnection
        }

        /// The person at the Mac, holding or waiting since `since`.
        public static func person(since: Date) -> Party {
            Party(name: ResourceStatus.operatorName, isOperator: true, purpose: nil, since: since, isYou: false)
        }

        public var isAskedToFinish: Bool { askedToFinish == true }
        public var isThroughAnotherConnection: Bool { throughAnotherConnection == true }
    }

    public static let operatorName = "the person at the Mac"

    public var resource: Resource
    /// Who holds it: for a shared resource held by several, your own hold when you have one,
    /// and the first holder otherwise.
    public var holder: Party?
    /// Everyone who holds it, in the order they got it. Left out while nobody does. A helper
    /// older than shared resources reads only `holder`.
    public var holders: [Party]?
    /// The line in order. The person at the Mac is first when they wait.
    public var waiting: [Party]
    /// When the hold lapses, while someone waits and the resource has a limit: your own hold's
    /// when you have one, otherwise the first to lapse.
    public var holdEnds: Date?
    /// The resource's Do Not Disturb switch.
    public var doNotDisturb: Bool

    public init(
        resource: Resource, holder: Party?, holders: [Party]? = nil, waiting: [Party], holdEnds: Date?, doNotDisturb: Bool
    ) {
        self.resource = resource
        self.holder = holder
        self.holders = holders ?? holder.map { [$0] }
        self.waiting = waiting
        self.holdEnds = holdEnds
        self.doNotDisturb = doNotDisturb
    }

    /// Everyone who holds it, from `holders`, or from `holder` in a reply from an older app.
    public var allHolders: [Party] { holders ?? holder.map { [$0] } ?? [] }

    /// The agent sessions that hold it.
    public var agentHolders: [Party] { allHolders.filter { !$0.isOperator } }

    public var youHold: Bool { allHolders.contains { $0.isYou } }

    /// Your own hold, when you have one.
    public var yourHold: Party? { allHolders.first { $0.isYou } }

    /// More sessions hold this shared resource than its advised number.
    public var isOverAdvised: Bool { resource.isOverAdvised(agentHolders.count) }

    /// Your place in line, from 1, or nil when you are not waiting.
    public var yourPosition: Int? { waiting.firstIndex { $0.isYou }.map { $0 + 1 } }

    /// A free resource with nobody waiting.
    public static func free(_ resource: Resource) -> ResourceStatus {
        ResourceStatus(resource: resource, holder: nil, waiting: [], holdEnds: nil, doNotDisturb: false)
    }
}

/// A message from the MCP helper or the command to the app, one JSON object per line.
public struct LampMessage: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// Says who the session is. Sent first on every connection, and again when it changes.
        case hello
        /// Asks for a resource, or renews a hold on it.
        case request
        /// Lets go of a resource, or stops waiting for it.
        case leave
        /// Asks who holds and waits for one resource, or for every one when `resource` is left
        /// out. Also how a session reads the list.
        case status
        /// Adds a resource with the short name `resource` and the fields in `change`. Added after
        /// the first release: an app from before answers it with an `error` and id 0.
        case addResource
        /// Changes the fields in `change` on the resource named `resource`, keeping the rest.
        case editResource
        /// Takes the resource named `resource` off the list.
        case removeResource
    }

    public var id: Int
    public var kind: Kind
    /// For `hello`.
    public var identity: AgentIdentity?
    /// For `request`, `leave`, and `status`: the resource's short name.
    public var resource: String?
    /// For `request`: what the agent will do with the resource.
    public var purpose: String?
    /// For `request`: join the line when someone else holds it.
    public var wait: Bool?
    /// For `addResource` and `editResource`: the fields to set.
    public var change: ResourceChange?

    public init(
        id: Int = 0, kind: Kind, identity: AgentIdentity? = nil, resource: String? = nil, purpose: String? = nil,
        wait: Bool? = nil, change: ResourceChange? = nil
    ) {
        self.id = id
        self.kind = kind
        self.identity = identity
        self.resource = resource
        self.purpose = purpose
        self.wait = wait
        self.change = change
    }

    public static func hello(_ identity: AgentIdentity) -> LampMessage { LampMessage(kind: .hello, identity: identity) }
    public static func request(_ resource: String, purpose: String, wait: Bool) -> LampMessage {
        LampMessage(kind: .request, resource: resource, purpose: purpose, wait: wait)
    }
    public static func leave(_ resource: String) -> LampMessage { LampMessage(kind: .leave, resource: resource) }
    /// One resource, or every one when `resource` is nil.
    public static func status(_ resource: String? = nil) -> LampMessage { LampMessage(kind: .status, resource: resource) }
    public static func add(_ resource: String, _ change: ResourceChange) -> LampMessage {
        LampMessage(kind: .addResource, resource: resource, change: change)
    }
    public static func edit(_ resource: String, _ change: ResourceChange) -> LampMessage {
        LampMessage(kind: .editResource, resource: resource, change: change)
    }
    public static func remove(_ resource: String) -> LampMessage { LampMessage(kind: .removeResource, resource: resource) }
}

/// The app's answer to one `LampMessage`, with the same `id`.
public struct LampReply: Codable, Sendable, Equatable {
    public var id: Int
    /// For `request`.
    public var outcome: RequestOutcome?
    /// For a message about one resource: that resource after the message.
    public var status: ResourceStatus?
    /// For `status` without a resource, and with `unknownResource`: every resource, in list order.
    public var statuses: [ResourceStatus]?
    /// What happened to the session's holds and places in line since its last call.
    public var notices: [ResourceNotice]?
    /// The message named a resource that is not on the list. `statuses` has the list.
    public var unknownResource: String?
    /// The message named the resource by a short name it had earlier, before it was changed
    /// while the app ran. `status` has its short name now. Left out otherwise.
    public var formerKey: String?
    /// For `addResource`, `editResource`, and `removeResource` that went through: the resource
    /// as added or changed, or as it was before it was taken off.
    public var changed: Resource?
    /// For the same messages, refused: why, and nothing changed.
    public var refusal: ListRefusal?
    public var error: String?

    public init(
        id: Int, outcome: RequestOutcome? = nil, status: ResourceStatus? = nil, statuses: [ResourceStatus]? = nil,
        notices: [ResourceNotice]? = nil, unknownResource: String? = nil, changed: Resource? = nil,
        refusal: ListRefusal? = nil, error: String? = nil
    ) {
        self.id = id
        self.outcome = outcome
        self.status = status
        self.statuses = statuses
        self.notices = notices
        self.unknownResource = unknownResource
        self.changed = changed
        self.refusal = refusal
        self.error = error
    }
}

/// Turns messages into lines and back. Both ends use this, so the format has one definition.
public enum LampWire {
    public static func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // JSON escapes newlines inside strings, so the output is one line.
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(type, from: Data(line.utf8))
    }
}
