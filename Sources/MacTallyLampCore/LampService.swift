import Foundation
import Observation

/// The running app's state: the resources, who holds and waits for each, and the socket agents
/// and scripts reach it on.
///
/// Every change happens on the main actor. Lines from the socket arrive on its own queue and
/// are passed to the main queue in order, so a connection's messages and its closing are
/// handled in the order they happened.
@MainActor
@Observable
public final class LampService {
    public enum Serving: Equatable, Sendable {
        case stopped
        case serving(path: String)
        case failed(String)
    }

    public private(set) var claims: ResourceClaims
    public private(set) var serving: Serving = .stopped

    /// Called after every change, for what cannot observe: the lamp's panel, the updater.
    @ObservationIgnored public var onChange: (() -> Void)?

    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private var server: LineSocketServer?
    /// Each socket connection's connection in the claims, once it has said who it is.
    @ObservationIgnored private var connections: [LineSocketServer.ConnectionID: ConnectionID] = [:]
    @ObservationIgnored private var timer: Timer?

    public init(resources: [Resource] = Resource.defaults, clock: @escaping @Sendable () -> Date = { Date() }) {
        claims = ResourceClaims(resources: resources)
        self.clock = clock
    }

    public var now: Date { clock() }

    // MARK: Serving

    /// Listens on `socket`, and checks every few seconds for a hold that has lapsed.
    public func start(socket: URL) {
        guard server == nil else { return }
        do {
            try FileManager.default.createDirectory(
                at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
            server = try LineSocketServer(path: socket.path, handlers: .init(
                opened: { _ in },
                line: { id, line in DispatchQueue.main.async { MainActor.assumeIsolated { self.received(line, on: id) } } },
                closed: { id in DispatchQueue.main.async { MainActor.assumeIsolated { self.closed(id) } } }))
            serving = .serving(path: socket.path)
        } catch {
            serving = .failed(error.localizedDescription)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { self.tick() }
        }
        changed()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        server?.close()
        server = nil
        serving = .stopped
    }

    /// The first message on a connection joins it to its session: a `hello` by the session key
    /// it gives, and anything else as a session of its own, as a helper that never says who it
    /// is would be.
    private func received(_ line: String, on id: LineSocketServer.ConnectionID) {
        let reply: LampReply
        do {
            let message = try LampWire.decode(LampMessage.self, from: line)
            let connection: ConnectionID
            if let known = connections[id] {
                connection = known
            } else {
                let identity = message.kind == .hello ? message.identity : nil
                connection = claims.connect(identity ?? AgentIdentity(name: AgentIdentity.unnamed))
                connections[id] = connection
            }
            reply = handle(message, from: connection)
        } catch {
            reply = LampReply(id: 0, error: "Could not read the message: \(error.localizedDescription)")
        }
        if let text = try? LampWire.encode(reply) { server?.send(text, to: id) }
    }

    private func closed(_ id: LineSocketServer.ConnectionID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        claims.disconnect(connection, now: now)
        changed()
    }

    // MARK: Messages

    /// Answers one message from a connection. Called for each line from the socket, and by
    /// tests.
    public func handle(_ message: LampMessage, from session: ConnectionID) -> LampReply {
        defer { changed() }
        claims.expireHolds(now: now)
        var reply = LampReply(id: message.id)

        // Every kind but `hello` may name a resource. One not on the list is an error.
        var resource: Resource?
        if message.kind != .hello, let name = message.resource {
            resource = claims.resolve(name)
            if resource == nil {
                reply.unknownResource = name
                reply.statuses = claims.statuses(for: session)
                reply.notices = notices(for: session)
                return reply
            }
        }

        switch message.kind {
        case .hello:
            if let identity = message.identity { claims.identify(session, as: identity, now: now) }
        case .request, .leave:
            guard let resource else {
                reply.error = "The \(message.kind.rawValue) message needs a resource."
                return reply
            }
            if message.kind == .request {
                reply.outcome = claims.request(
                    session, resource: resource.key, purpose: message.purpose ?? "", wait: message.wait ?? true, now: now)
            } else {
                claims.leave(session, resource: resource.key, now: now)
            }
            reply.status = claims.status(of: resource.key, for: session)
        case .status:
            if let resource {
                reply.status = claims.status(of: resource.key, for: session)
            } else {
                reply.statuses = claims.statuses(for: session)
            }
        }
        reply.notices = notices(for: session)
        return reply
    }

    private func notices(for session: ConnectionID) -> [ResourceNotice]? {
        let taken = claims.takeNotices(for: session)
        return taken.isEmpty ? nil : taken
    }

    /// Adds a connection, joining its session by key, for tests and previews.
    public func connect(_ identity: AgentIdentity) -> ConnectionID {
        let session = claims.connect(identity)
        changed()
        return session
    }

    /// Closes a connection, for tests and previews.
    public func disconnect(_ session: ConnectionID) {
        claims.disconnect(session, now: now)
        changed()
    }

    // MARK: The list

    /// Replaces the list of resources, as the person at the Mac edits it in Settings.
    public func setResources(_ resources: [Resource]) {
        claims.setResources(resources, now: now)
        changed()
    }

    // MARK: The person at the Mac

    public func setDoNotDisturb(_ on: Bool, for resource: String) {
        claims.setDoNotDisturb(on, for: resource, now: now)
        changed()
    }

    public func takeNow(_ resource: String) {
        claims.takeNow(resource, now: now)
        changed()
    }

    public func setDoNotDisturbForAll(_ on: Bool) {
        claims.setDoNotDisturbForAll(on, now: now)
        changed()
    }

    public func skipHolder(_ resource: String) {
        claims.skipHolder(resource, now: now)
        changed()
    }

    public func removeFromLine(_ session: SessionID, resource: String) {
        claims.removeFromLine(session, resource: resource)
        changed()
    }

    // MARK: Time

    public func tick() {
        if claims.expireHolds(now: now) { changed() }
    }

    private func changed() {
        onChange?()
    }
}
