import Foundation
import Testing
@testable import MacTallyLampCore

/// The service over a real socket: two helpers connect, one gets the screen, and the other gets
/// it when the first one's connection closes.
@MainActor
@Suite(.serialized) struct LampServiceTests {
    /// A short socket path in the temporary folder. macOS allows about 100 bytes.
    func socketPath() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "mtl-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
            .appending(path: "lamp.sock")
    }

    /// A helper's end of the socket, used off the main actor so the service can answer.
    actor Helper {
        let client: LineSocketClient
        var nextID = 1

        init(path: String) throws {
            client = try LineSocketClient(path: path, timeout: 5)
        }

        func send(_ message: LampMessage) throws -> LampReply {
            var message = message
            message.id = nextID
            nextID += 1
            try client.send(LampWire.encode(message))
            return try LampWire.decode(LampReply.self, from: client.readLine())
        }

        func close() { client.close() }
    }

    /// Waits for the main queue to deliver what the socket received.
    func settle(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition())
    }

    @Test func everythingPassesOnWhenAHelperGoesAway() async throws {
        let socket = socketPath()
        let service = LampService()
        service.start(socket: socket)
        defer {
            service.stop()
            try? FileManager.default.removeItem(at: socket.deletingLastPathComponent())
        }
        #expect(service.serving == .serving(path: socket.path))

        let web = try Helper(path: socket.path)
        let docs = try Helper(path: socket.path)
        _ = try await web.send(.hello(AgentIdentity(name: "acme-web")))
        _ = try await docs.send(.hello(AgentIdentity(name: "docs-site")))

        let first = try await web.send(.request(screen, purpose: "check Settings", wait: true))
        #expect(first.outcome == .granted)
        _ = try await web.send(.request(browser, purpose: "open the docs", wait: true))
        let second = try await docs.send(.request(screen, purpose: "screenshot", wait: true))
        #expect(second.outcome == .waiting)
        #expect(second.status?.yourPosition == 1)
        #expect(second.status?.holder?.name == "acme-web")

        await web.close()
        try await settle { service.claims.sessions.count == 1 }
        let after = try await docs.send(.status(screen))
        #expect(after.status?.youHold == true)
        #expect(service.claims.turn(browser).isIdle)
    }

    @Test func aSecondCopyDoesNotTakeTheSocket() async throws {
        let socket = socketPath()
        let first = LampService()
        first.start(socket: socket)
        defer {
            first.stop()
            try? FileManager.default.removeItem(at: socket.deletingLastPathComponent())
        }
        let second = LampService()
        second.start(socket: socket)
        defer { second.stop() }
        guard case .failed = second.serving else {
            Issue.record("the second copy should not serve, but is \(second.serving)")
            return
        }
        #expect(first.serving == .serving(path: socket.path))
    }

    @Test func aLeftoverSocketFileIsReplaced() async throws {
        let socket = socketPath()
        try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: socket)
        let service = LampService()
        service.start(socket: socket)
        defer {
            service.stop()
            try? FileManager.default.removeItem(at: socket.deletingLastPathComponent())
        }
        #expect(service.serving == .serving(path: socket.path))
        let helper = try Helper(path: socket.path)
        let reply = try await helper.send(.status())
        #expect(reply.statuses?.map(\.resource.key) == Resource.defaults.map(\.key))
        #expect(reply.statuses?.allSatisfy { $0.holder == nil } == true)
    }

    @Test func aNoticeArrivesWithTheNextReply() {
        let service = LampService()
        let web = service.connect(AgentIdentity(name: "acme-web"))
        _ = service.handle(.request(screen, purpose: "a", wait: true), from: web)
        service.setDoNotDisturb(true, for: screen)
        let asked = service.handle(.status(browser), from: web)
        #expect(asked.notices == [ResourceNotice(resource: screen, notice: .askedToFinish)])
        service.takeNow(screen)
        let taken = service.handle(.status(screen), from: web)
        #expect(taken.notices == [ResourceNotice(resource: screen, notice: .takenByOperator)])
        #expect(taken.status?.holder?.isOperator == true)
        #expect(service.handle(.status(), from: web).notices == nil)
    }

    @Test func aResourceNotOnTheListIsAnErrorThatGivesTheList() {
        let service = LampService()
        let web = service.connect(AgentIdentity(name: "acme-web"))
        for message in [LampMessage.request("printer", purpose: "a", wait: true), .leave("printer"), .status("printer")] {
            let reply = service.handle(message, from: web)
            #expect(reply.unknownResource == "printer")
            #expect(reply.outcome == nil)
            #expect(reply.statuses?.map(\.resource.key) == Resource.defaults.map(\.key))
        }
        #expect(service.claims.isIdle)
    }

    @Test func theNamePeopleSeeWorksToo() {
        let service = LampService()
        let web = service.connect(AgentIdentity(name: "acme-web"))
        let reply = service.handle(.request("Pixel phone", purpose: "install", wait: true), from: web)
        #expect(reply.outcome == .granted)
        #expect(reply.status?.resource.key == phone)
    }

    @Test func aListChangeReachesTheAgents() {
        let service = LampService()
        let web = service.connect(AgentIdentity(name: "acme-web"))
        _ = service.handle(.request(browser, purpose: "a", wait: true), from: web)
        service.setResources(Resource.defaults.filter { $0.key != browser })
        let reply = service.handle(.status(), from: web)
        #expect(reply.notices == [ResourceNotice(resource: browser, notice: .resourceRemoved)])
        #expect(reply.statuses?.count == Resource.defaults.count - 1)
    }

    @Test func aLapsedHoldIsNoticedOnTheNextMessage() {
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let service = LampService(clock: { clock.now })
        let web = service.connect(AgentIdentity(name: "acme-web"))
        let docs = service.connect(AgentIdentity(name: "docs-site"))
        _ = service.handle(.request(screen, purpose: "a", wait: true), from: web)
        _ = service.handle(.request(screen, purpose: "b", wait: true), from: docs)
        clock.now = clock.now.addingTimeInterval(11 * 60)
        #expect(service.handle(.status(screen), from: docs).status?.youHold == true)
        #expect(service.handle(.status(), from: web).notices == [ResourceNotice(resource: screen, notice: .holdLapsed)])
    }
}

/// A clock a test moves by hand.
final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
