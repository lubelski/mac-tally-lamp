import Foundation

/// One agent session: every connection with the same session key, numbered in the order the
/// sessions first connect. Holds and places in line belong to the session.
public struct SessionID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: Int
    public init(_ rawValue: Int) { self.rawValue = rawValue }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var description: String { "#\(rawValue)" }
}

/// One connection to the app: an MCP server or a `mac-tally-lamp-ctl` run. Several can belong
/// to one session. Each lets go only of what it asked for itself.
public struct ConnectionID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: Int
    public init(_ rawValue: Int) { self.rawValue = rawValue }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var description: String { "connection \(rawValue)" }
}

/// An agent session's hold on one resource.
public struct AgentHold: Sendable, Equatable {
    public let session: SessionID
    /// The session's connections that asked for it. The hold ends when the last of them lets
    /// go or ends.
    public var connections: Set<ConnectionID>
    /// What the agent said it will do with the resource.
    public var purpose: String
    public let since: Date
    /// Its last `request` for the resource.
    public var renewedAt: Date
    /// The person at the Mac turned on Do Not Disturb while the agent held it, and is next in
    /// line. The agent keeps the resource until it lets go, or the person takes it.
    public var askedToFinish: Bool

    public init(
        session: SessionID, connections: Set<ConnectionID>, purpose: String, since: Date, renewedAt: Date,
        askedToFinish: Bool = false
    ) {
        self.session = session
        self.connections = connections
        self.purpose = purpose
        self.since = since
        self.renewedAt = renewedAt
        self.askedToFinish = askedToFinish
    }
}

/// Who holds a one-at-a-time resource, or the first of a shared one's holders.
public enum Holder: Sendable, Equatable {
    /// The person at the Mac, with Do Not Disturb on. They keep it until they turn it off.
    case `operator`(since: Date)
    /// An agent session.
    case agent(AgentHold)
}

/// An agent session waiting for a resource, through one or more of its connections.
public struct Waiter: Sendable, Equatable {
    public let session: SessionID
    public var connections: Set<ConnectionID>
    public var purpose: String
    public let since: Date
}

/// Something that happened to an agent's hold or place in line without its asking. The agent
/// hears it once, on its next call.
public enum Notice: String, Codable, Sendable, Equatable {
    /// The person at the Mac took the resource from the agent.
    case takenByOperator
    /// The person at the Mac ended the agent's turn, and the next in line got the resource.
    case skippedByOperator
    /// The person at the Mac took the agent out of the line.
    case removedByOperator
    /// Others were waiting and the agent did not renew in time.
    case holdLapsed
    /// The person at the Mac turned on Do Not Disturb and asks the agent to finish. The agent
    /// still holds the resource.
    case askedToFinish
    /// The resource was taken off the list, in Settings or from outside the app. An agent cannot
    /// take off one that someone else holds or waits for.
    case resourceRemoved
}

/// A notice about one resource, by its short name.
public struct ResourceNotice: Codable, Sendable, Equatable {
    public var resource: String
    public var notice: Notice

    public init(resource: String, notice: Notice) {
        self.resource = resource
        self.notice = notice
    }
}

/// What `request` did.
public enum RequestOutcome: String, Codable, Sendable, Equatable {
    /// The resource was free, and now the session holds it.
    case granted
    /// The session already held it. Its hold limit starts over.
    case renewed
    /// Someone else holds it, and the session is in line.
    case waiting
    /// Someone else holds it, and the session asked not to wait.
    case busy
}


/// Who holds one resource and who waits for it.
public struct ResourceTurn: Sendable, Equatable {
    /// When the person at the Mac took it with Do Not Disturb. Nil while they do not hold it.
    public fileprivate(set) var personSince: Date?
    /// The agent sessions that hold it, in the order they got it. At most one for a one-at-a-time
    /// resource, unless it was shared when they got it.
    public fileprivate(set) var holds: [AgentHold] = []
    /// The agents in line, in order, behind the person at the Mac when they wait too.
    public fileprivate(set) var waiting: [Waiter] = []
    /// When the person at the Mac joined the front of the line, by turning on Do Not Disturb
    /// while agents held the resource. Nil while they are not waiting.
    public fileprivate(set) var personWaitingSince: Date?

    public init() {}

    /// The person at the Mac, or the first agent that holds it.
    public var holder: Holder? {
        if let personSince { return .operator(since: personSince) }
        return holds.first.map(Holder.agent)
    }

    /// The resource's Do Not Disturb switch: on while the person at the Mac holds it or is
    /// next in line for it.
    public var doNotDisturb: Bool { personSince != nil || personWaitingSince != nil }

    /// The first session that holds it.
    public var holdingSession: SessionID? { holds.first?.session }

    /// Every session that holds it, in the order they got it.
    public var holdingSessions: [SessionID] { holds.map(\.session) }

    public var agentHold: AgentHold? { holds.first }

    public func hold(of session: SessionID) -> AgentHold? {
        holds.first { $0.session == session }
    }

    /// Nobody holds it or waits for it.
    public var isIdle: Bool { personSince == nil && holds.isEmpty && waiting.isEmpty && personWaitingSince == nil }

    /// The session's place in line, from 1, counting the person at the Mac when they wait
    /// first. Nil when it is not waiting.
    public func position(of session: SessionID) -> Int? {
        guard let index = waiting.firstIndex(where: { $0.session == session }) else { return nil }
        return index + 1 + (personWaitingSince == nil ? 0 : 1)
    }

    /// When `hold` lapses under `limit`: `limit` after the later of its last renewal and the
    /// moment the first in line started waiting. Nil while nobody waits, or with no limit.
    func holdEnds(_ hold: AgentHold, limit: TimeInterval?) -> Date? {
        guard let limit else { return nil }
        guard let firstWaited = personWaitingSince ?? waiting.first?.since else { return nil }
        return max(hold.renewedAt, firstWaited).addingTimeInterval(limit)
    }
}

/// The list of resources, who holds each one and who waits, and the rules that move them.
///
/// Holds and places in line belong to sessions. A session is every connection with one
/// session key (see `SessionKey`), such as an agent's MCP server and the commands it runs:
/// - Asking for a resource the session already holds, through any of its connections, renews
///   the hold, and that connection holds it too. It is not a second holder or a wait.
/// - Each connection lets go only of what it asked for itself. The session's hold ends when the
///   last connection that asked lets go or ends. A connection that ends leaves only its own
///   places in line.
///
/// A one-at-a-time resource, the default, has one holder and a line:
/// - A free resource goes to the first session that asks.
/// - Anyone else who asks to wait joins the end of the line.
/// - When the holder lets go, disconnects, or loses it, the first in line gets it at once.
/// - An agent's hold lapses after the resource's hold limit, counted from its last renewal,
///   but only while someone waits, and never sooner than the limit after the first of them
///   started waiting. With no limit, it never lapses.
/// - Nobody waits while nobody holds the resource.
///
/// A shared resource goes at once to every session that asks, however many hold it. Its
/// advised number is advice: a request past it is still granted. Sessions wait for it only
/// while the person at the Mac has Do Not Disturb on.
///
/// The person at the Mac takes part through each resource's Do Not Disturb switch:
/// - On while the resource is free: the person holds it, and never lapses.
/// - On while agents hold it: they keep it and are asked to finish, and the person goes to the
///   front of the line, getting it when the last holder lets go. "Take now" then ends every
///   agent's hold at once.
/// - Off: the person lets go, or leaves the line. On a shared resource everyone waiting gets it
///   at once.
/// - Do Not Disturb for every resource turns every switch on, and turning it off puts each one
///   back as it was.
public struct ResourceClaims: Sendable, Equatable {
    /// One connection: the session it belongs to, who it says it is, and when it last said so.
    public struct Connection: Sendable, Equatable {
        public var session: SessionID
        public var identity: AgentIdentity
        fileprivate var said: Int
    }

    /// Each session, as people see it: the identity of the connection that last named it.
    public private(set) var sessions: [SessionID: AgentIdentity] = [:]
    public private(set) var connections: [ConnectionID: Connection] = [:]
    public private(set) var resources: [Resource]
    public private(set) var turns: [String: ResourceTurn] = [:]
    /// Short names that were changed while the app ran, each to the short name it has now, so
    /// an agent that holds a resource under its old short name can still renew and release it.
    /// Kept in memory only, like the holds.
    public private(set) var formerKeys: [String: String] = [:]
    private var notices: [ConnectionID: [ResourceNotice]] = [:]
    /// The session for each session key in use.
    private var keyed: [String: SessionID] = [:]
    /// Each switch as it was when Do Not Disturb for every resource was turned on. Nil while it
    /// is off.
    private var beforeAll: [String: Bool]?
    private var nextSession = 1
    private var nextConnection = 1
    private var nextSaid = 1

    public init(resources: [Resource] = Resource.defaults) {
        self.resources = Self.unique(resources)
    }

    // MARK: The list

    /// The resource with this exact short name.
    public func resource(_ key: String) -> Resource? {
        resources.first { $0.key == key }
    }

    /// The resource an agent means by `name`: its short name, or else its short name or the name
    /// people see in any case, or else a short name it had earlier while the app ran.
    public func resolve(_ name: String) -> Resource? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return resolveCurrent(name) ?? formerKeys[name.lowercased()].flatMap(resource)
    }

    /// Whether `name` reaches a resource only as a short name it had earlier.
    public func isFormerKey(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return resolveCurrent(name) == nil && formerKeys[name.lowercased()].flatMap(resource) != nil
    }

    private func resolveCurrent(_ name: String) -> Resource? {
        if let exact = resource(name) { return exact }
        return resources.first {
            $0.key.caseInsensitiveCompare(name) == .orderedSame || $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    public func turn(_ key: String) -> ResourceTurn {
        turns[key] ?? ResourceTurn()
    }

    /// Replaces the list, as the person at the Mac edits it, or as an agent's change leaves it.
    /// A resource that goes off the list drops its holders and line, and the agents in them are
    /// told, except those of `quiet`, the session that took it off itself. One that becomes
    /// shared goes to everyone in its line. Short names must be unique, and only the first of a
    /// repeated one is kept.
    ///
    /// `renamed` maps a short name to the one it changed to. Its holders and line carry over to
    /// the new short name, and the old one keeps reaching it while the app runs.
    public mutating func setResources(
        _ list: [Resource], renamed: [String: String] = [:], quiet: SessionID? = nil, now: Date
    ) {
        let list = Self.unique(list)
        let kept = Set(list.map(\.key))
        for (old, new) in renamed where old != new && kept.contains(new) && !kept.contains(old) {
            if turns[new] == nil, let turn = turns.removeValue(forKey: old) { turns[new] = turn }
            if beforeAll?[new] == nil, let was = beforeAll?.removeValue(forKey: old) { beforeAll?[new] = was }
            for (former, current) in formerKeys where current == old { formerKeys[former] = new }
            formerKeys[old] = new
        }
        for key in turns.keys where !kept.contains(key) {
            let turn = turn(key)
            for hold in turn.holds where hold.session != quiet { notify(hold.connections, key, .resourceRemoved) }
            for waiter in turn.waiting where waiter.session != quiet { notify(waiter.connections, key, .resourceRemoved) }
            turns[key] = nil
            beforeAll?[key] = nil
        }
        // A short name back on the list is itself again, and one whose resource went is gone.
        formerKeys = formerKeys.filter { !kept.contains($0.key) && kept.contains($0.value) }
        resources = list
        for resource in list {
            guard var turn = turns[resource.key] else { continue }
            promote(&turn, resource, now: now)
            turns[resource.key] = turn
        }
        if !doNotDisturbForAll { beforeAll = nil }
    }

    // MARK: Sessions

    /// A connection opens, saying who it is. It joins the session with its session key, or
    /// starts one. A connection without a key is a session of its own.
    public mutating func connect(_ identity: AgentIdentity) -> ConnectionID {
        let connection = ConnectionID(nextConnection)
        nextConnection += 1
        let session = session(forKey: identity.session)
        connections[connection] = Connection(session: session, identity: identity, said: takeSaid())
        refreshIdentity(of: session)
        return connection
    }

    /// The connection says who it is again, as when the agent gives itself a name, which
    /// renames the whole session. A different session key moves the connection to that session,
    /// letting go of what it held in the old one.
    public mutating func identify(_ connection: ConnectionID, as identity: AgentIdentity, now: Date = Date()) {
        guard var record = connections[connection] else { return }
        let old = record.session
        if keyOf(old) != identity.session || (identity.session == nil && self.connections(of: old).count > 1) {
            leaveAll(connection, now: now)
            record.session = session(forKey: identity.session)
        }
        record.identity = identity
        record.said = takeSaid()
        connections[connection] = record
        if record.session != old { dropIfEmpty(old) }
        refreshIdentity(of: record.session)
    }

    /// The connection is gone: its helper quit, or the command ended. It lets go of what it
    /// asked for and leaves its places in line. The session goes with its last connection.
    public mutating func disconnect(_ connection: ConnectionID, now: Date) {
        guard let record = connections[connection] else { return }
        leaveAll(connection, now: now)
        connections[connection] = nil
        notices[connection] = nil
        dropIfEmpty(record.session)
        refreshIdentity(of: record.session)
    }

    /// The session a connection belongs to.
    public func session(of connection: ConnectionID) -> SessionID? {
        connections[connection]?.session
    }

    /// The session's connections, oldest first.
    public func connections(of session: SessionID) -> [ConnectionID] {
        connections.filter { $0.value.session == session }.keys.sorted()
    }

    /// The MCP clients and commands the session's connections are, oldest first, each once:
    /// "claude-code 2.1.0, mac-tally-lamp-ctl".
    public func clients(of session: SessionID) -> String? {
        var seen: [String] = []
        for connection in connections(of: session) {
            if let client = connections[connection]?.identity.client, !seen.contains(client) { seen.append(client) }
        }
        return seen.isEmpty ? nil : seen.joined(separator: ", ")
    }

    // MARK: Agents

    /// A connection asks for a resource for its session. Unknown connections and resources get
    /// `.busy` and change nothing.
    @discardableResult
    public mutating func request(
        _ connection: ConnectionID, resource key: String, purpose: String, wait: Bool, now: Date
    ) -> RequestOutcome {
        guard let session = session(of: connection), let resource = resource(key) else { return .busy }
        let purpose = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        var turn = turn(key)
        defer { turns[key] = turn }

        if let index = turn.holds.firstIndex(where: { $0.session == session }) {
            turn.holds[index].connections.insert(connection)
            if !purpose.isEmpty { turn.holds[index].purpose = purpose }
            turn.holds[index].renewedAt = now
            return .renewed
        }
        if Self.grantsAtOnce(turn, resource) {
            turn.holds.append(AgentHold(session: session, connections: [connection], purpose: purpose, since: now, renewedAt: now))
            return .granted
        }
        if let index = turn.waiting.firstIndex(where: { $0.session == session }) {
            if !turn.waiting[index].connections.contains(connection) {
                guard wait else { return .busy }
                turn.waiting[index].connections.insert(connection)
            }
            if !purpose.isEmpty { turn.waiting[index].purpose = purpose }
            return .waiting
        }
        guard wait else { return .busy }
        turn.waiting.append(Waiter(session: session, connections: [connection], purpose: purpose, since: now))
        return .waiting
    }

    /// The connection lets go of a resource, or stops waiting for it. Its session keeps a hold
    /// another of its connections asked for.
    public mutating func leave(_ connection: ConnectionID, resource key: String, now: Date) {
        guard var turn = turns[key] else { return }
        for index in turn.waiting.indices { turn.waiting[index].connections.remove(connection) }
        turn.waiting.removeAll { $0.connections.isEmpty }
        for index in turn.holds.indices { turn.holds[index].connections.remove(connection) }
        turn.holds.removeAll { $0.connections.isEmpty }
        if let resource = resource(key) { promote(&turn, resource, now: now) }
        turns[key] = turn
    }

    /// The connection lets go of everything it asked for and leaves every line.
    public mutating func leaveAll(_ connection: ConnectionID, now: Date) {
        for key in turns.keys { leave(connection, resource: key, now: now) }
    }

    // MARK: The person at the Mac

    /// Turns one resource's Do Not Disturb switch on or off.
    ///
    /// On while it is free: the person holds it. On while agents hold it: they are asked to
    /// finish, and the person goes to the front of the line. Off: the person lets go, or leaves
    /// the line, and the agents are no longer asked to finish.
    public mutating func setDoNotDisturb(_ on: Bool, for key: String, now: Date) {
        // Turning one switch off turns Do Not Disturb for every resource off, so there is
        // nothing left to put back.
        if !on { beforeAll = nil }
        apply(on, to: key, now: now)
    }

    /// Ends every agent's hold at once, and gives the resource to the person at the Mac.
    /// Offered once the agents have been asked to finish. The agents in line keep their order.
    public mutating func takeNow(_ key: String, now: Date) {
        guard resource(key) != nil else { return }
        var turn = turn(key)
        defer { turns[key] = turn }
        if turn.personSince != nil { return }
        for hold in turn.holds { notify(hold.connections, key, .takenByOperator) }
        turn.holds = []
        turn.personSince = now
        turn.personWaitingSince = nil
    }

    /// Whether every resource's Do Not Disturb switch is on.
    public var doNotDisturbForAll: Bool {
        !resources.isEmpty && resources.allSatisfy { turn($0.key).doNotDisturb }
    }

    /// On: turns every resource's switch on, remembering how each was. Off: puts each back, so
    /// a switch that was on before stays on.
    public mutating func setDoNotDisturbForAll(_ on: Bool, now: Date) {
        if on {
            if beforeAll == nil {
                beforeAll = Dictionary(uniqueKeysWithValues: resources.map { ($0.key, turn($0.key).doNotDisturb) })
            }
            for resource in resources { apply(true, to: resource.key, now: now) }
        } else {
            let before = beforeAll ?? [:]
            beforeAll = nil
            for resource in resources where before[resource.key] != true {
                apply(false, to: resource.key, now: now)
            }
        }
    }

    /// Ends every agent's turn with the resource. The next in line gets it.
    public mutating func skipHolder(_ key: String, now: Date) {
        guard var turn = turns[key], let resource = resource(key), !turn.holds.isEmpty else { return }
        for hold in turn.holds { notify(hold.connections, key, .skippedByOperator) }
        turn.holds = []
        promote(&turn, resource, now: now)
        turns[key] = turn
    }

    public mutating func removeFromLine(_ session: SessionID, resource key: String) {
        guard var turn = turns[key], let waiter = turn.waiting.first(where: { $0.session == session }) else { return }
        turn.waiting.removeAll { $0.session == session }
        turns[key] = turn
        notify(waiter.connections, key, .removedByOperator)
    }

    // MARK: Time

    /// When the first agent hold on the resource lapses. Nil while nobody waits, while the
    /// person at the Mac holds it, or when the resource has no limit.
    public func holdEnds(_ key: String) -> Date? {
        let turn = turn(key)
        let limit = resource(key)?.holdLimit
        return turn.holds.compactMap { turn.holdEnds($0, limit: limit) }.min()
    }

    /// When the session's hold on the resource lapses, as `holdEnds(_:)` has it.
    public func holdEnds(_ key: String, for session: SessionID) -> Date? {
        let turn = turn(key)
        guard let hold = turn.hold(of: session) else { return nil }
        return turn.holdEnds(hold, limit: resource(key)?.holdLimit)
    }

    /// Ends every agent's hold that has lapsed. Returns whether any did.
    @discardableResult
    public mutating func expireHolds(now: Date) -> Bool {
        var expired = false
        for resource in resources {
            guard var turn = turns[resource.key] else { continue }
            let lapsed = turn.holds.filter { turn.holdEnds($0, limit: resource.holdLimit).map { now >= $0 } ?? false }
            guard !lapsed.isEmpty else { continue }
            for hold in lapsed { notify(hold.connections, resource.key, .holdLapsed) }
            turn.holds.removeAll { hold in lapsed.contains { $0.session == hold.session } }
            promote(&turn, resource, now: now)
            turns[resource.key] = turn
            expired = true
        }
        return expired
    }

    // MARK: Reading

    /// The session's name as people see it. Two sessions with the same name get their numbers.
    public func displayName(of session: SessionID) -> String {
        let name = sessions[session]?.name ?? AgentIdentity.unnamed
        let twins = sessions.values.filter { $0.name == name }.count
        return twins > 1 ? "\(name) \(session)" : name
    }

    /// What happened to the connection's holds and places in line since its last call, once.
    /// Taking them clears them.
    public mutating func takeNotices(for connection: ConnectionID) -> [ResourceNotice] {
        notices.removeValue(forKey: connection) ?? []
    }

    /// Nobody holds or waits for anything, so restarting the app would cut nobody off.
    public var isIdle: Bool { turns.values.allSatisfy(\.isIdle) }

    /// The short names of the resources the session holds, in list order.
    public func held(by session: SessionID) -> [String] {
        resources.map(\.key).filter { turn($0).hold(of: session) != nil }
    }

    /// The short names of the resources the session waits for, in list order.
    public func waitedFor(by session: SessionID) -> [String] {
        resources.map(\.key).filter { turn($0).position(of: session) != nil }
    }

    /// The loudest look among the resources an agent holds. Nil while no agent holds anything.
    /// What the person at the Mac holds does not count.
    public var loudestAgentHold: ResourceLook? {
        resources.filter { !turn($0.key).holds.isEmpty }.map(\.shows).min()
    }

    /// One resource as a connection sees it, or as the person at the Mac sees it when
    /// `connection` is nil. "You" is the connection's session. Nil for a resource not on the
    /// list.
    public func status(of key: String, for connection: ConnectionID?) -> ResourceStatus? {
        guard let resource = resource(key) else { return nil }
        let viewer = connection.flatMap { session(of: $0) }
        let turn = turn(key)
        let holders: [ResourceStatus.Party]
        if let personSince = turn.personSince {
            holders = [.person(since: personSince)]
        } else {
            holders = turn.holds.map { hold in
                let isYou = hold.session == viewer
                return ResourceStatus.Party(
                    name: displayName(of: hold.session), isOperator: false,
                    purpose: hold.purpose.isEmpty ? nil : hold.purpose, since: hold.since,
                    isYou: isYou, client: clients(of: hold.session),
                    askedToFinish: hold.askedToFinish ? true : nil,
                    throughAnotherConnection: isYou && !hold.connections.contains(connection!) ? true : nil)
            }
        }
        let person = turn.personWaitingSince.map { [ResourceStatus.Party.person(since: $0)] } ?? []
        let agents = turn.waiting.map {
            ResourceStatus.Party(
                name: displayName(of: $0.session), isOperator: false, purpose: $0.purpose.isEmpty ? nil : $0.purpose,
                since: $0.since, isYou: $0.session == viewer, client: clients(of: $0.session))
        }
        // `holder` is the viewer's own hold when it has one, so a helper that reads only
        // `holder` still sees it holds a shared resource.
        let holder = holders.first(where: \.isYou) ?? holders.first
        let ends = viewer.flatMap { holdEnds(key, for: $0) } ?? holdEnds(key)
        return ResourceStatus(
            resource: resource, holder: holder, holders: holders.isEmpty ? nil : holders, waiting: person + agents,
            holdEnds: ends, doNotDisturb: turn.doNotDisturb)
    }

    /// Every resource, in list order, as `status(of:for:)` sees it.
    public func statuses(for connection: ConnectionID?) -> [ResourceStatus] {
        resources.compactMap { status(of: $0.key, for: connection) }
    }

    // MARK: Private

    private mutating func apply(_ on: Bool, to key: String, now: Date) {
        guard let resource = resource(key) else { return }
        var turn = turn(key)
        defer { turns[key] = turn }
        if on {
            guard turn.personSince == nil, turn.personWaitingSince == nil else { return }
            if turn.holds.isEmpty {
                turn.personSince = now
                return
            }
            turn.personWaitingSince = now
            for index in turn.holds.indices {
                turn.holds[index].askedToFinish = true
                notify(turn.holds[index].connections, key, .askedToFinish)
            }
        } else if turn.personSince != nil {
            turn.personSince = nil
            promote(&turn, resource, now: now)
        } else if turn.personWaitingSince != nil {
            turn.personWaitingSince = nil
            for index in turn.holds.indices {
                turn.holds[index].askedToFinish = false
                // An agent that has not heard yet that it was asked to finish need not hear it now.
                for connection in turn.holds[index].connections {
                    notices[connection]?.removeAll { $0 == ResourceNotice(resource: key, notice: .askedToFinish) }
                }
            }
            promote(&turn, resource, now: now)
        }
    }

    /// Whether a request gets the resource at once: nobody holds it, or it is shared, and the
    /// person at the Mac neither holds it nor waits for it.
    private static func grantsAtOnce(_ turn: ResourceTurn, _ resource: Resource) -> Bool {
        guard turn.personSince == nil, turn.personWaitingSince == nil else { return false }
        return resource.shared || (turn.holds.isEmpty && turn.waiting.isEmpty)
    }

    /// Gives a free resource to the first in line: the person at the Mac when they wait, then
    /// the agents in order. A shared resource goes to every agent in line at once.
    private func promote(_ turn: inout ResourceTurn, _ resource: Resource, now: Date) {
        guard turn.personSince == nil else { return }
        if turn.personWaitingSince != nil {
            guard turn.holds.isEmpty else { return }
            turn.personSince = now
            turn.personWaitingSince = nil
            return
        }
        if resource.shared {
            for next in turn.waiting {
                turn.holds.append(AgentHold(
                    session: next.session, connections: next.connections, purpose: next.purpose, since: now, renewedAt: now))
            }
            turn.waiting = []
        } else if turn.holds.isEmpty, !turn.waiting.isEmpty {
            let next = turn.waiting.removeFirst()
            turn.holds = [AgentHold(
                session: next.session, connections: next.connections, purpose: next.purpose, since: now, renewedAt: now)]
        }
    }

    private mutating func notify(_ connections: Set<ConnectionID>, _ key: String, _ notice: Notice) {
        for connection in connections {
            var list = notices[connection] ?? []
            // Losing the resource says more than having been asked to finish with it.
            if notice != .askedToFinish {
                list.removeAll { $0 == ResourceNotice(resource: key, notice: .askedToFinish) }
            }
            list.append(ResourceNotice(resource: key, notice: notice))
            notices[connection] = list
        }
    }

    private mutating func session(forKey key: String?) -> SessionID {
        if let key, let existing = keyed[key] { return existing }
        let session = SessionID(nextSession)
        nextSession += 1
        if let key { keyed[key] = session }
        return session
    }

    private func keyOf(_ session: SessionID) -> String? {
        keyed.first { $0.value == session }?.key
    }

    private mutating func takeSaid() -> Int {
        defer { nextSaid += 1 }
        return nextSaid
    }

    /// Forgets a session with no connections left.
    private mutating func dropIfEmpty(_ session: SessionID) {
        guard !connections.values.contains(where: { $0.session == session }) else { return }
        sessions[session] = nil
        if let key = keyOf(session) { keyed[key] = nil }
    }

    /// The session's identity is the one its connections last gave, preferring a name an agent
    /// chose over one made from its folder, so a command run with no name of its own does not
    /// undo the name an agent gave itself.
    private mutating func refreshIdentity(of session: SessionID) {
        let mine = connections.values.filter { $0.session == session }.sorted { $0.said > $1.said }
        guard let latest = mine.first else {
            sessions[session] = nil
            return
        }
        let chosen = mine.first { $0.identity.name != AgentIdentity.name(forFolder: $0.identity.folder) } ?? latest
        sessions[session] = chosen.identity
    }

    private static func unique(_ list: [Resource]) -> [Resource] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.key).inserted }
    }
}
