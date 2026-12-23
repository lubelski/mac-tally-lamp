import Foundation
import Testing
@testable import MacTallyLampCore
@testable import MacTallyLampMCP

let screen = Resource.screenKey
let browser = "browser"
let phone = "pixel-phone"

/// Stands in for the socket: passes each message straight to a service, as one session.
extension ResourceClaims {
    /// The session a connection belongs to, for tests.
    subscript(_ connection: ConnectionID) -> SessionID { session(of: connection) ?? SessionID(-1) }
}

struct ServiceLamp: LampConnecting {
    let service: LampService
    let session: ConnectionID

    func send(_ message: LampMessage) async throws -> LampReply {
        await MainActor.run { service.handle(message, from: session) }
    }

    func setClient(_ client: String?) async {
        await MainActor.run {
            var identity = service.claims.connections[session]?.identity ?? AgentIdentity(name: "agent")
            identity.client = client
            _ = service.handle(.hello(identity), from: session)
        }
    }

    func setName(_ name: String) async {
        await MainActor.run {
            var identity = service.claims.connections[session]?.identity ?? AgentIdentity(name: "agent")
            identity.name = name
            _ = service.handle(.hello(identity), from: session)
        }
    }
}

/// A lamp that is never there.
struct MissingLamp: LampConnecting {
    func send(_ message: LampMessage) async throws -> LampReply { throw LampUnavailable("Tally Lamp is not running.") }
    func setClient(_ client: String?) async {}
    func setName(_ name: String) async {}
}

/// Collects what the server writes to stdout.
final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [JSONValue] = []

    func append(_ line: String) {
        lock.withLock { lines.append(try! JSONValue.parse(line)) }
    }

    var all: [JSONValue] { lock.withLock { lines } }

    /// The response to request `id`, waiting up to five seconds for it.
    func response(_ id: Int) async throws -> JSONValue {
        for _ in 0..<500 {
            if let found = all.first(where: { $0["id"] == .number(Double(id)) }) { return found }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("no response to request \(id)")
        return .null
    }
}

@MainActor
@Suite struct MCPServerTests {
    let service = LampService()
    let lines = Lines()

    func server(as name: String = "acme-web", lamp: LampConnecting? = nil) -> (MCPServer, ConnectionID) {
        let session = service.connect(AgentIdentity(name: name))
        let server = MCPServer(
            lamp: lamp ?? ServiceLamp(service: service, session: session), version: "1.0",
            output: { [lines] in lines.append($0) }, pollInterval: .milliseconds(10),
            resources: { [list = service.claims.resources] in list })
        return (server, session)
    }

    func call(_ server: MCPServer, id: Int, tool: String, _ arguments: JSONValue = [:]) async throws -> (text: String, isError: Bool) {
        let request: JSONValue = [
            "jsonrpc": "2.0", "id": .number(Double(id)), "method": "tools/call",
            "params": ["name": .string(tool), "arguments": arguments],
        ]
        await server.receive(request.line())
        let response = try await lines.response(id)
        return (response["result"]?["content"]?.firstText ?? "", response["result"]?["isError"] == .bool(true))
    }

    /// `docs-site` holds the resource.
    func docsHolds(_ resource: String, purpose: String = "screenshot") -> ConnectionID {
        let other = service.connect(AgentIdentity(name: "docs-site"))
        _ = service.handle(.request(resource, purpose: purpose, wait: true), from: other)
        return other
    }

    @Test func initializeAgreesOnAVersionAndTellsTheRules() async throws {
        let (server, session) = server()
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code","version":"2.1.0"}}}"#)
        let response = try await lines.response(1)
        #expect(response["result"]?["protocolVersion"] == "2025-06-18")
        #expect(response["result"]?["serverInfo"]?["name"] == "mac-tally-lamp")
        let instructions = response["result"]?["instructions"]?.string ?? ""
        for tool in ["list_resources", "request_resource", "release_resource", "`screen`"] {
            #expect(instructions.contains(tool))
        }
        #expect(instructions == AgentGuidance.text(resources: service.claims.resources))
        #expect(service.claims.sessions[service.claims[session]]?.client == "claude-code 2.1.0")

        await server.receive(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)
        #expect(try await lines.response(2)["result"]?["protocolVersion"] == .string(MCPServer.protocolVersions[0]))
    }

    @Test func theInstructionsCarryTheListAsTheAppHasIt() async throws {
        let list = service.claims.resources.filter { $0.key != "e-reader" }
            + [Resource(key: "studio-speakers", name: "Studio speakers", covers: "The speakers in the studio.", shows: .red, holdLimitMinutes: 5)]
        let session = service.connect(AgentIdentity(name: "acme-web"))
        let server = MCPServer(
            lamp: ServiceLamp(service: service, session: session), version: "1.0",
            output: { [lines] in lines.append($0) }, resources: { list })
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
        let instructions = try await lines.response(1)["result"]?["instructions"]?.string ?? ""
        #expect(instructions.contains("- `studio-speakers` (Studio speakers): The speakers in the studio. While others wait, an agent keeps it for 5 min."))
        #expect(instructions.contains("- `pixel-phone` (Pixel phone): The Android phone plugged in for testing: installing, launching, and driving apps on it. No limit: an agent keeps it until it lets go."))
        #expect(!instructions.contains("e-reader"))
        // The rules no longer send the agent to list_resources first.
        #expect(!instructions.contains("Call list_resources to see them"))
    }

    @Test func listsTheFourTools() async throws {
        let (server, _) = server()
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        guard case .array(let tools) = try await lines.response(1)["result"]?["tools"] else {
            Issue.record("no tools")
            return
        }
        #expect(tools.compactMap { $0["name"]?.string } == [
            "list_resources", "request_resource", "release_resource", "resource_status",
            "add_resource", "edit_resource", "remove_resource",
        ])
        #expect(tools[4]["inputSchema"]?["required"] == ["resource", "name", "covers"])
        #expect(tools[5]["inputSchema"]?["required"] == ["resource"])
        #expect(tools[5]["inputSchema"]?["properties"]?["new_short_name"] != nil)
        #expect(tools[4]["inputSchema"]?["properties"]?["new_short_name"] == nil)
        #expect(tools[6]["annotations"]?["destructiveHint"] == true)
        let request = tools[1]
        #expect(request["inputSchema"]?["required"] == ["resource", "purpose"])
        #expect(tools[2]["inputSchema"]?["required"] == ["resource"])
        #expect(tools[3]["inputSchema"]?["required"] == nil)
        #expect(tools[0]["annotations"]?["readOnlyHint"] == true)
        #expect(tools[3]["annotations"]?["readOnlyHint"] == true)
    }

    @Test func unknownMethodsAreErrors() async throws {
        let (server, _) = server()
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"resources/list"}"#)
        #expect(try await lines.response(1)["error"]?["code"] == .number(-32601))
    }

    @Test func listingGivesEachResourceWithWhatItCovers() async throws {
        _ = docsHolds(browser, purpose: "open the docs")
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "list_resources")
        #expect(!result.isError)
        let lines = result.text.split(separator: "\n").map(String.init)
        #expect(lines.first == "The resources on this Mac now, by the short name to pass. The person at the Mac and agents can change the list, so this can differ from the one in your instructions:")
        #expect(lines[1].hasPrefix("- `screen` (Screen): The screen, keyboard, and mouse"))
        #expect(lines[1].hasSuffix("While others wait, an agent keeps it for 10 min after it last asked. Now: Free."))
        #expect(lines[3].hasSuffix("Now: docs-site holds it."))
        #expect(lines[4].hasPrefix("- `pixel-phone` (Pixel phone):"))
        #expect(lines[4].contains("An agent keeps it until it lets go."))
        #expect(lines.last == "Call request_resource with the short name before you use one.")
    }

    @Test func aFreeResourceIsGrantedAtOnce() async throws {
        let (server, session) = server()
        let result = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check Settings"])
        #expect(result.text.hasPrefix("You hold `screen`. Use it, then call release_resource right away"))
        #expect(!result.isError)
        #expect(service.claims.turn(screen).holdingSession == service.claims[session])
    }

    @Test func askingAgainRenews() async throws {
        let (server, _) = server()
        _ = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check Settings"])
        let result = try await call(server, id: 2, tool: "request_resource", ["resource": "screen", "purpose": "check Settings"])
        #expect(result.text.hasPrefix("You still hold `screen`, and your time starts over."))
    }

    @Test func aResourceNotOnTheListIsAnErrorThatNamesTheOthers() async throws {
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "request_resource", ["resource": "printer", "purpose": "print"])
        #expect(result.isError)
        #expect(result.text == "There is no resource named \u{201C}printer\u{201D}. The list may have changed since you connected. The resources now are `screen`, `sound`, `browser`, `pixel-phone`, `e-reader`. Call list_resources for a fresh copy with what each covers.")
        let status = try await call(server, id: 2, tool: "resource_status", ["resource": "printer"])
        #expect(status.isError)
        let release = try await call(server, id: 3, tool: "release_resource", ["resource": "printer"])
        #expect(release.isError)
    }

    @Test func leavingOutTheResourceIsAnError() async throws {
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "request_resource", ["purpose": "check"])
        #expect(result.isError)
        #expect(result.text.hasPrefix("Say which resource, by its short name. The resources are `screen`"))
    }

    @Test func aWaitingAgentGetsTheResourceWhenItIsLetGo() async throws {
        let other = docsHolds(screen)
        let (server, session) = server()

        let request: JSONValue = [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": "request_resource", "arguments": ["resource": "screen", "purpose": "check Settings", "wait_seconds": 30]],
        ]
        await server.receive(request.line())
        try await Task.sleep(for: .milliseconds(100))
        #expect(service.claims.turn(screen).position(of: service.claims[session]) == 1)
        service.disconnect(other)

        let text = try await lines.response(1)["result"]?["content"]?.firstText ?? ""
        // The wait was under a second, which the answer leaves out.
        #expect(text.hasPrefix("You hold `screen`. Use it"))
        #expect(service.claims.turn(screen).holdingSession == service.claims[session])
    }

    @Test func oneSessionWaitsForTwoResourcesAtOnce() async throws {
        let other = docsHolds(screen)
        _ = service.handle(.request(browser, purpose: "b", wait: true), from: other)
        let (server, session) = server()
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"request_resource","arguments":{"resource":"screen","purpose":"check"}}}"#)
        await server.receive(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"request_resource","arguments":{"resource":"browser","purpose":"check"}}}"#)
        try await Task.sleep(for: .milliseconds(100))
        #expect(service.claims.waitedFor(by: service.claims[session]) == [screen, browser])

        // The browser comes first. The screen's call keeps waiting.
        _ = service.handle(.leave(browser), from: other)
        let browserText = try await lines.response(2)["result"]?["content"]?.firstText ?? ""
        #expect(browserText.hasPrefix("You hold `browser`."))
        #expect(service.claims.waitedFor(by: service.claims[session]) == [screen])

        service.disconnect(other)
        let screenText = try await lines.response(1)["result"]?["content"]?.firstText ?? ""
        #expect(screenText.hasPrefix("You hold `screen`."))
        #expect(service.claims.held(by: service.claims[session]) == [screen, browser])
    }

    @Test func notWaitingLeavesTheAgentOutOfLine() async throws {
        _ = docsHolds(screen)
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check", "wait_seconds": 0])
        #expect(result.text.hasPrefix("docs-site holds `screen` (\u{201C}screenshot\u{201D})"))
        #expect(result.text.contains("you are not in line"))
        #expect(service.claims.turn(screen).waiting.isEmpty)
    }

    @Test func waitingTooLongLeavesTheLine() async throws {
        _ = docsHolds(screen)
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check", "wait_seconds": 1])
        #expect(result.text.hasPrefix("You waited 1 s and did not get `screen`."))
        #expect(result.text.contains("docs-site holds `screen`"))
        #expect(service.claims.turn(screen).waiting.isEmpty)
    }

    @Test func aCancelledWaitLeavesTheLineAndGetsNoAnswer() async throws {
        _ = docsHolds(screen)
        let (server, session) = server()
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"request_resource","arguments":{"resource":"screen","purpose":"check"}}}"#)
        try await Task.sleep(for: .milliseconds(100))
        #expect(service.claims.turn(screen).position(of: service.claims[session]) == 1)

        await server.receive(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#)
        await server.finishRunning()
        #expect(service.claims.turn(screen).position(of: service.claims[session]) == nil)
        #expect(lines.all.allSatisfy { $0["id"] != .number(1) })
    }

    @Test func removedFromTheLineSaysSo() async throws {
        _ = docsHolds(screen)
        let (server, session) = server()
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"request_resource","arguments":{"resource":"screen","purpose":"check"}}}"#)
        try await Task.sleep(for: .milliseconds(100))
        service.removeFromLine(service.claims[session], resource: screen)
        let text = try await lines.response(1)["result"]?["content"]?.firstText ?? ""
        #expect(text.hasPrefix("The person at the Mac took you out of the line for `screen`."))
        #expect(text.contains("You are out of the line for `screen`"))
    }

    @Test func askedToFinishIsHeardOnTheNextCall() async throws {
        let (server, _) = server()
        _ = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check"])
        service.setDoNotDisturb(true, for: screen)
        let result = try await call(server, id: 2, tool: "resource_status", ["resource": "sound"])
        #expect(result.text.hasPrefix("The person at the Mac turned on Do Not Disturb for `screen`, and asks you to finish with it. You still hold it. `sound` is free."))
        let status = try await call(server, id: 3, tool: "resource_status", ["resource": "screen"])
        #expect(status.text.contains("The person at the Mac has asked you to finish with it, and is next in line. Wrap up and call release_resource soon."))
        #expect(status.text.contains("Waiting, in order: 1. the person at the Mac."))
    }

    @Test func takenIsHeardOnTheNextCall() async throws {
        let (server, _) = server()
        _ = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check"])
        service.setDoNotDisturb(true, for: screen)
        service.takeNow(screen)
        let result = try await call(server, id: 2, tool: "release_resource", ["resource": "screen"])
        #expect(result.text.hasPrefix("The person at the Mac took `screen` from you. You did not hold `screen`"))
        #expect(result.text.contains("The person at the Mac holds `screen` with Do Not Disturb on"))
    }

    @Test func releasingSaysWhoHasItNext() async throws {
        let (server, _) = server()
        _ = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check"])
        let other = docsHolds(screen)
        let result = try await call(server, id: 2, tool: "release_resource", ["resource": "screen"])
        #expect(result.text == "You let go of `screen`. docs-site holds it now.")
        #expect(service.claims.turn(screen).holdingSession == service.claims[other])
    }

    @Test func releasingOneKeepsTheOthers() async throws {
        let (server, session) = server()
        _ = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check"])
        _ = try await call(server, id: 2, tool: "request_resource", ["resource": "sound", "purpose": "play the chime"])
        let result = try await call(server, id: 3, tool: "release_resource", ["resource": "sound"])
        #expect(result.text == "You let go of `sound`. It is free.")
        #expect(service.claims.held(by: service.claims[session]) == [screen])
    }

    @Test func aGivenNameIsShownForEveryResource() async throws {
        let (server, session) = server()
        _ = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check", "name": "release checker"])
        _ = try await call(server, id: 2, tool: "request_resource", ["resource": "browser", "purpose": "check"])
        #expect(service.claims.displayName(of: service.claims[session]) == "release checker")
        #expect(service.claims.status(of: browser, for: nil)?.holder?.name == "release checker")
    }

    @Test func statusDescribesTheLine() async throws {
        _ = docsHolds(screen)
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "resource_status", ["resource": "screen"])
        #expect(result.text.hasPrefix("docs-site holds `screen` (\u{201C}screenshot\u{201D}), and has for"))
        #expect(result.text.hasSuffix("Nobody is waiting."))
    }

    @Test func statusWithoutAResourceGivesEveryOne() async throws {
        _ = docsHolds(screen)
        let (server, _) = server()
        let result = try await call(server, id: 1, tool: "resource_status")
        let lines = result.text.split(separator: "\n")
        #expect(lines.count == Resource.defaults.count)
        #expect(lines[0].hasPrefix("docs-site holds `screen`"))
        #expect(lines[1] == "`sound` is free. Nobody is waiting.")
    }

    @Test func withoutTheAppTheAgentIsToldToAsk() async throws {
        let (server, _) = server(lamp: MissingLamp())
        let result = try await call(server, id: 1, tool: "request_resource", ["resource": "screen", "purpose": "check"])
        #expect(result.isError)
        #expect(result.text.contains("ask the person at the Mac"))
    }
}

/// The sentences on their own, where a tool call would be slow to set up.
@Suite struct ResourceWordsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let sound = Resource.defaults[1]

    @Test func aHoldThatLapsesSaysWhen() {
        let status = ResourceStatus(
            resource: sound,
            holder: .init(name: "acme-web", isOperator: false, purpose: "play the chime", since: now.addingTimeInterval(-120), isYou: true),
            waiting: [.init(name: "docs-site", isOperator: false, purpose: nil, since: now.addingTimeInterval(-60), isYou: false)],
            holdEnds: now.addingTimeInterval(540), doNotDisturb: false)
        #expect(ResourceWords.status(status, now: now) == "You hold `sound` (\u{201C}play the chime\u{201D}), and have for 2 min. Waiting, in order: 1. docs-site. Others are waiting, so your hold lapses in 9 min unless you call request_resource again to renew it.")
        #expect(ResourceWords.waitingProgress(status) == "In line for `sound`. acme-web holds it.")
    }

    @Test func everyNoticeNamesItsResource() {
        for notice in [Notice.takenByOperator, .skippedByOperator, .removedByOperator, .holdLapsed, .askedToFinish, .resourceRemoved] {
            #expect(ResourceWords.notice(ResourceNotice(resource: "e-reader", notice: notice)).contains("`e-reader`"))
        }
    }

    @Test func anEmptyListSaysToAsk() {
        #expect(ResourceWords.list([], now: now).contains("Ask them before you use the screen"))
        #expect(ResourceWords.unknownResource("screen", list: []).hasPrefix("There is no resource named \u{201C}screen\u{201D}. The list may have changed since you connected. The person at the Mac has listed no resources"))
    }
}

@Suite struct AppLauncherTests {
    @Test func findsTheAppAroundTheHelper() {
        let helper = URL(filePath: "/Users/rchen/Applications/mac-tally-lamp.app/Contents/MacOS/mac-tally-lamp-mcp")
        #expect(AppLauncher.containingApp(of: helper)?.path == "/Users/rchen/Applications/mac-tally-lamp.app")
        #expect(AppLauncher.containingApp(of: URL(filePath: "/tmp/build/debug/mac-tally-lamp-mcp")) == nil)
    }
}

extension JSONValue {
    /// The text of the first item in a tool result's `content`.
    var firstText: String? {
        if case .array(let items) = self { return items.first?["text"]?.string }
        return nil
    }
}
