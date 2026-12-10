import Foundation

/// One connected agent session. The app numbers them in the order they connect.
public struct SessionID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: Int
    public init(_ rawValue: Int) { self.rawValue = rawValue }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var description: String { "#\(rawValue)" }
}

/// An agent session's hold on one resource.
public struct AgentHold: Sendable, Equatable {
    public let session: SessionID
    /// What the agent said it will do with the resource.
    public var purpose: String
    public let since: Date
    /// Its last `request` for the resource.
    public var renewedAt: Date
    /// The person at the Mac turned on Do Not Disturb while the agent held it, and is next in
    /// line. The agent keeps the resource until it lets go, or the person takes it.
    public var askedToFinish: Bool

    public init(session: SessionID, purpose: String, since: Date, renewedAt: Date, askedToFinish: Bool = false) {
        self.session = session
        self.purpose = purpose
        self.since = since
        self.renewedAt = renewedAt
        self.askedToFinish = askedToFinish
    }
}

/// Who holds a resource.
public enum Holder: Sendable, Equatable {
    /// The person at the Mac, with Do Not Disturb on. They keep it until they turn it off.
    case `operator`(since: Date)
    /// An agent session.
    case agent(AgentHold)
}

/// An agent session waiting for a resource.
public struct Waiter: Sendable, Equatable {
    public let session: SessionID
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
    /// The person at the Mac took the resource off the list.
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
    public fileprivate(set) var holder: Holder?
    /// The agents in line, in order, behind the person at the Mac when they wait too.
    public fileprivate(set) var waiting: [Waiter] = []
    /// When the person at the Mac joined the front of the line, by turning on Do Not Disturb
    /// while an agent held the resource. Nil while they are not waiting.
    public fileprivate(set) var personWaitingSince: Date?

    public init() {}

    /// The resource's Do Not Disturb switch: on while the person at the Mac holds it or is
    /// next in line for it.
    public var doNotDisturb: Bool {
        if case .operator = holder { return true }
        return personWaitingSince != nil
    }

    public var holdingSession: SessionID? {
        if case .agent(let hold) = holder { return hold.session }
        return nil
    }

    public var agentHold: AgentHold? {
        if case .agent(let hold) = holder { return hold }
        return nil
    }

    /// Nobody holds it or waits for it.
    public var isIdle: Bool { holder == nil && waiting.isEmpty && personWaitingSince == nil }

    /// The session's place in line, from 1, counting the person at the Mac when they wait
    /// first. Nil when it is not waiting.
    public func position(of session: SessionID) -> Int? {
        guard let index = waiting.firstIndex(where: { $0.session == session }) else { return nil }
        return index + 1 + (personWaitingSince == nil ? 0 : 1)
    }

    /// When the holding agent's hold lapses under `limit`: `limit` after the later of its last
    /// renewal and the moment the first in line started waiting. Nil while nobody waits, while
    /// the person at the Mac holds it, or with no limit.
    func holdEnds(limit: TimeInterval?) -> Date? {
        guard let limit, let hold = agentHold else { return nil }
        guard let firstWaited = personWaitingSince ?? waiting.first?.since else { return nil }
        return max(hold.renewedAt, firstWaited).addingTimeInterval(limit)
    }
}

/// The list of resources, who holds each one and who waits, and the rules that move them.
///
/// Every resource is one at a time, with its own holder and its own line, and the same rules:
/// - A free resource goes to the first session that asks.
/// - Anyone else who asks to wait joins the end of the line.
/// - When the holder lets go, disconnects, or loses it, the first in line gets it at once.
/// - An agent's hold lapses after the resource's hold limit, counted from its last renewal,
///   but only while someone waits, and never sooner than the limit after the first of them
///   started waiting. With no limit, it never lapses.
/// - Nobody waits while nobody holds the resource.
/// - A session that ends lets go of everything it held and leaves every line.
///
/// The person at the Mac takes part through each resource's Do Not Disturb switch:
/// - On while the resource is free: the person holds it, and never lapses.
/// - On while an agent holds it: the agent keeps it and is asked to finish, and the person goes
///   to the front of the line. "Take now" then ends the agent's hold at once.
/// - Off: the person lets go, or leaves the line.
/// - Do Not Disturb for every resource turns every switch on, and turning it off puts each one
///   back as it was.
public struct ResourceClaims: Sendable, Equatable {
    public private(set) var sessions: [SessionID: AgentIdentity] = [:]
    public private(set) var resources: [Resource]
    public private(set) var turns: [String: ResourceTurn] = [:]
    private var notices: [SessionID: [ResourceNotice]] = [:]
    /// Each switch as it was when Do Not Disturb for every resource was turned on. Nil while it
    /// is off.
    private var beforeAll: [String: Bool]?
    private var nextID = 1

    public init(resources: [Resource] = Resource.defaults) {
        self.resources = Self.unique(resources)
    }

    // MARK: The list

    /// The resource with this exact short name.
    public func resource(_ key: String) -> Resource? {
        resources.first { $0.key == key }
    }

    /// The resource an agent means by `name`: its short name, or else its short name or the name
    /// people see in any case.
    public func resolve(_ name: String) -> Resource? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = resource(name) { return exact }
        return resources.first {
            $0.key.caseInsensitiveCompare(name) == .orderedSame || $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    public func turn(_ key: String) -> ResourceTurn {
        turns[key] ?? ResourceTurn()
    }

    /// Replaces the list, as the person at the Mac edits it. A resource that goes off the list
    /// drops its holder and line, and the agents in them are told. Short names must be unique,
    /// and only the first of a repeated one is kept.
    public mutating func setResources(_ list: [Resource], now: Date) {
        let list = Self.unique(list)
        let kept = Set(list.map(\.key))
        for key in turns.keys where !kept.contains(key) {
            let turn = turn(key)
            if let session = turn.holdingSession { notify(session, key, .resourceRemoved) }
            for waiter in turn.waiting { notify(waiter.session, key, .resourceRemoved) }
            turns[key] = nil
            beforeAll?[key] = nil
        }
        resources = list
        if !doNotDisturbForAll { beforeAll = nil }
    }

    // MARK: Sessions

    public mutating func connect(_ identity: AgentIdentity) -> SessionID {
        let session = SessionID(nextID)
        nextID += 1
        sessions[session] = identity
        return session
    }

    public mutating func identify(_ session: SessionID, as identity: AgentIdentity) {
        guard sessions[session] != nil else { return }
        sessions[session] = identity
    }

    /// The session is gone: its helper quit, or the agent ended. It lets go of everything it
    /// held and leaves every line.
    public mutating func disconnect(_ session: SessionID, now: Date) {
        leaveAll(session, now: now)
        sessions[session] = nil
        notices[session] = nil
    }

    // MARK: Agents

    /// A session asks for a resource. Unknown sessions and resources get `.busy` and change
    /// nothing.
    @discardableResult
    public mutating func request(
        _ session: SessionID, resource key: String, purpose: String, wait: Bool, now: Date
    ) -> RequestOutcome {
        guard sessions[session] != nil, resource(key) != nil else { return .busy }
        let purpose = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        var turn = turn(key)
        defer { turns[key] = turn }
        switch turn.holder {
        case .agent(var hold) where hold.session == session:
            if !purpose.isEmpty { hold.purpose = purpose }
            hold.renewedAt = now
            turn.holder = .agent(hold)
            return .renewed
        case nil:
            turn.holder = .agent(AgentHold(session: session, purpose: purpose, since: now, renewedAt: now))
            return .granted
        default:
            if let index = turn.waiting.firstIndex(where: { $0.session == session }) {
                if !purpose.isEmpty { turn.waiting[index].purpose = purpose }
                return .waiting
            }
            guard wait else { return .busy }
            turn.waiting.append(Waiter(session: session, purpose: purpose, since: now))
            return .waiting
        }
    }

    /// The session lets go of a resource, or stops waiting for it.
    public mutating func leave(_ session: SessionID, resource key: String, now: Date) {
        guard var turn = turns[key] else { return }
        turn.waiting.removeAll { $0.session == session }
        if turn.holdingSession == session {
            turn.holder = nil
            promote(&turn, now: now)
        }
        turns[key] = turn
    }

    /// The session lets go of everything and leaves every line.
    public mutating func leaveAll(_ session: SessionID, now: Date) {
        for key in turns.keys { leave(session, resource: key, now: now) }
    }

    // MARK: The person at the Mac

    /// Turns one resource's Do Not Disturb switch on or off.
    ///
    /// On while it is free: the person holds it. On while an agent holds it: the agent is asked
    /// to finish, and the person goes to the front of the line. Off: the person lets go, or
    /// leaves the line, and the agent is no longer asked to finish.
    public mutating func setDoNotDisturb(_ on: Bool, for key: String, now: Date) {
        // Turning one switch off turns Do Not Disturb for every resource off, so there is
        // nothing left to put back.
        if !on { beforeAll = nil }
        apply(on, to: key, now: now)
    }

    /// Ends the holding agent's hold at once, and gives the resource to the person at the Mac.
    /// Offered once the agent has been asked to finish. The agents in line keep their order.
    public mutating func takeNow(_ key: String, now: Date) {
        guard resource(key) != nil else { return }
        var turn = turn(key)
        defer { turns[key] = turn }
        if case .operator = turn.holder { return }
        if let session = turn.holdingSession { notify(session, key, .takenByOperator) }
        turn.holder = .operator(since: now)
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

    /// Ends the holding agent's turn. The next in line gets the resource.
    public mutating func skipHolder(_ key: String, now: Date) {
        guard var turn = turns[key], let session = turn.holdingSession else { return }
        notify(session, key, .skippedByOperator)
        turn.holder = nil
        promote(&turn, now: now)
        turns[key] = turn
    }

    public mutating func removeFromLine(_ session: SessionID, resource key: String) {
        guard var turn = turns[key], turn.waiting.contains(where: { $0.session == session }) else { return }
        turn.waiting.removeAll { $0.session == session }
        turns[key] = turn
        notify(session, key, .removedByOperator)
    }

    // MARK: Time

    /// When the holding agent's hold on the resource lapses. Nil while nobody waits, while the
    /// person at the Mac holds it, or when the resource has no limit.
    public func holdEnds(_ key: String) -> Date? {
        turn(key).holdEnds(limit: resource(key)?.holdLimit)
    }

    /// Ends every agent's hold that has lapsed. Returns whether any did.
    @discardableResult
    public mutating func expireHolds(now: Date) -> Bool {
        var expired = false
        for resource in resources {
            guard let ends = holdEnds(resource.key), now >= ends, var turn = turns[resource.key],
                  let session = turn.holdingSession else { continue }
            notify(session, resource.key, .holdLapsed)
            turn.holder = nil
            promote(&turn, now: now)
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

    /// What happened to the session's holds and places in line since its last call, once.
    /// Taking them clears them.
    public mutating func takeNotices(for session: SessionID) -> [ResourceNotice] {
        notices.removeValue(forKey: session) ?? []
    }

    /// Nobody holds or waits for anything, so restarting the app would cut nobody off.
    public var isIdle: Bool { turns.values.allSatisfy(\.isIdle) }

    /// The short names of the resources the session holds, in list order.
    public func held(by session: SessionID) -> [String] {
        resources.map(\.key).filter { turn($0).holdingSession == session }
    }

    /// The short names of the resources the session waits for, in list order.
    public func waitedFor(by session: SessionID) -> [String] {
        resources.map(\.key).filter { turn($0).position(of: session) != nil }
    }

    /// The loudest look among the resources an agent holds. Nil while no agent holds anything.
    /// What the person at the Mac holds does not count.
    public var loudestAgentHold: ResourceLook? {
        resources.filter { turn($0.key).holdingSession != nil }.map(\.shows).min()
    }

    /// One resource as a session sees it, or as the person at the Mac sees it when `session` is
    /// nil. Nil for a resource not on the list.
    public func status(of key: String, for session: SessionID?) -> ResourceStatus? {
        guard let resource = resource(key) else { return nil }
        let turn = turn(key)
        let holder: ResourceStatus.Party? = switch turn.holder {
        case nil: nil
        case .operator(let since): .person(since: since)
        case .agent(let hold):
            ResourceStatus.Party(
                name: displayName(of: hold.session), isOperator: false,
                purpose: hold.purpose.isEmpty ? nil : hold.purpose, since: hold.since,
                isYou: hold.session == session, client: sessions[hold.session]?.client,
                askedToFinish: hold.askedToFinish ? true : nil)
        }
        let person = turn.personWaitingSince.map { [ResourceStatus.Party.person(since: $0)] } ?? []
        let agents = turn.waiting.map {
            ResourceStatus.Party(
                name: displayName(of: $0.session), isOperator: false, purpose: $0.purpose.isEmpty ? nil : $0.purpose,
                since: $0.since, isYou: $0.session == session, client: sessions[$0.session]?.client)
        }
        return ResourceStatus(
            resource: resource, holder: holder, waiting: person + agents, holdEnds: holdEnds(key),
            doNotDisturb: turn.doNotDisturb)
    }

    /// Every resource, in list order, as `status(of:for:)` sees it.
    public func statuses(for session: SessionID?) -> [ResourceStatus] {
        resources.compactMap { status(of: $0.key, for: session) }
    }

    // MARK: Private

    private mutating func apply(_ on: Bool, to key: String, now: Date) {
        guard resource(key) != nil else { return }
        var turn = turn(key)
        defer { turns[key] = turn }
        switch (on, turn.holder) {
        case (true, nil):
            turn.holder = .operator(since: now)
        case (true, .agent(var hold)):
            guard turn.personWaitingSince == nil else { return }
            turn.personWaitingSince = now
            hold.askedToFinish = true
            turn.holder = .agent(hold)
            notify(hold.session, key, .askedToFinish)
        case (true, .operator):
            return
        case (false, .operator):
            turn.holder = nil
            promote(&turn, now: now)
        case (false, .agent(var hold)):
            guard turn.personWaitingSince != nil else { return }
            turn.personWaitingSince = nil
            hold.askedToFinish = false
            turn.holder = .agent(hold)
            // An agent that has not heard yet that it was asked to finish need not hear it now.
            notices[hold.session]?.removeAll { $0 == ResourceNotice(resource: key, notice: .askedToFinish) }
        case (false, nil):
            return
        }
    }

    /// Gives a free resource to the first in line: the person at the Mac when they wait, then
    /// the agents in order.
    private func promote(_ turn: inout ResourceTurn, now: Date) {
        guard turn.holder == nil else { return }
        if turn.personWaitingSince != nil {
            turn.holder = .operator(since: now)
            turn.personWaitingSince = nil
        } else if !turn.waiting.isEmpty {
            let next = turn.waiting.removeFirst()
            turn.holder = .agent(AgentHold(session: next.session, purpose: next.purpose, since: now, renewedAt: now))
        }
    }

    private mutating func notify(_ session: SessionID, _ key: String, _ notice: Notice) {
        var list = notices[session] ?? []
        // Losing the resource says more than having been asked to finish with it.
        if notice != .askedToFinish {
            list.removeAll { $0 == ResourceNotice(resource: key, notice: .askedToFinish) }
        }
        list.append(ResourceNotice(resource: key, notice: notice))
        notices[session] = list
    }

    private static func unique(_ list: [Resource]) -> [Resource] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.key).inserted }
    }
}
