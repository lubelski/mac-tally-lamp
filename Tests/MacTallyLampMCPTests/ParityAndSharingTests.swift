import Foundation
import Testing
@testable import MacTallyLampCore
@testable import MacTallyLampCtl
@testable import MacTallyLampMCP

/// The MCP tools and `mac-tally-lamp-ctl` offer the same affordances, from one table.
@MainActor
@Suite struct AffordanceParityTests {
    @Test func theMCPToolsAreTheTablesTools() async throws {
        let lines = Lines()
        let server = MCPServer(lamp: MissingLamp(), version: "1.0", output: { lines.append($0) })
        await server.receive(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        guard case .array(let tools) = try await lines.response(1)["result"]?["tools"] else {
            Issue.record("no tools")
            return
        }
        #expect(tools.compactMap { $0["name"]?.string } == Affordances.toolNames)
    }

    @Test func everyAffordanceIsOnBothSidesOrSaysWhereItIs() throws {
        for affordance in Affordances.all {
            switch affordance.command {
            case .verb(let verb):
                // Each verb parses on its own, as `hold` does with its resource and command.
                // and the `resource` verbs with a short name.
                let words = verb.split(separator: " ").map(String.init)
                let arguments = verb == "hold" ? [verb, "screen", "--", "true"]
                    : words.first == "resource" ? words + ["mac-vm-1"] : words
                #expect(throws: Never.self) { try ControlArguments.parse(arguments) }
                #expect(ControlArguments.usage.contains("  \(verb) "), "usage lists \(verb)")
            case .partOf(let verb, let because):
                #expect(Affordances.verbs.contains(verb), "\(verb) is a verb of its own")
                #expect(!because.isEmpty)
                #expect(ControlArguments.usage.contains(because))
            }
            switch affordance.mcp {
            case .tool(let name): #expect(!name.isEmpty)
            case .instructions: #expect(affordance.verb != nil, "what only the instructions carry, the command prints")
            }
            #expect(ControlArguments.usage.contains(String(affordance.summary.dropFirst().dropLast())))
        }
    }

    @Test func theCommandHasNoVerbTheTableLacks() {
        for verb in ["claim", "release", "request", "bulk"] {
            #expect(throws: UsageError.self) { try ControlArguments.parse([verb, "screen"]) }
        }
    }
}

@Suite struct NewVerbArgumentsTests {
    @Test func listStatusAndGuidanceParse() throws {
        #expect(try ControlArguments.parse(["list"]).command == .list)
        #expect(try ControlArguments.parse(["guidance"]).command == .guidance)
        #expect(try ControlArguments.parse(["status"]).command == .status(nil))
        #expect(try ControlArguments.parse(["status", "screen"]).command == .status("screen"))
    }

    @Test func theSessionMayComeFirstOrAmongTheOptions() throws {
        let first = try ControlArguments.parse(["--session", "abc", "list"])
        #expect(first.session == "abc")
        let among = try ControlArguments.parse(["hold", "screen", "--session", "def", "--", "true"])
        #expect(among.session == "def")
        let status = try ControlArguments.parse(["status", "--session", "ghi", "sound"])
        #expect(status == ControlInvocation(command: .status("sound"), session: "ghi"))
        #expect(throws: UsageError.self) { try ControlArguments.parse(["list", "--session"]) }
        #expect(throws: UsageError.self) { try ControlArguments.parse(["list", "screen"]) }
    }
}

/// An agent's MCP server and its command as one session, and shared resources, in the words
/// agents read.
@MainActor
@Suite struct SessionAndSharingWordsTests {
    static let agentBrowser = Resource(
        key: "agent-browser", name: "Agent browser", covers: "The headless browser.", shows: .orange,
        holdLimitMinutes: nil, symbol: "macwindow", shared: true, advisedHolders: 2)
    let service = LampService(resources: Resource.defaults + [agentBrowser])
    let lines = Lines()

    func server(_ connection: ConnectionID) -> MCPServer {
        MCPServer(
            lamp: ServiceLamp(service: service, session: connection), version: "1.0",
            output: { [lines] in lines.append($0) }, pollInterval: .milliseconds(10))
    }

    func call(_ server: MCPServer, id: Int, tool: String, _ arguments: JSONValue = [:]) async throws -> String {
        let request: JSONValue = [
            "jsonrpc": "2.0", "id": .number(Double(id)), "method": "tools/call",
            "params": ["name": .string(tool), "arguments": arguments],
        ]
        await server.receive(request.line())
        return try await lines.response(id)["result"]?["content"]?.firstText ?? ""
    }

    @Test func pastTheAdvisedNumberTheAgentIsToldAndStillGetsIt() async throws {
        for name in ["docs-site", "PxOS"] {
            let other = service.connect(AgentIdentity(name: name))
            _ = service.handle(.request("agent-browser", purpose: "", wait: true), from: other)
        }
        let mine = service.connect(AgentIdentity(name: "acme-web"))
        let text = try await call(server(mine), id: 1, tool: "request_resource", ["resource": "agent-browser", "purpose": "read docs", "wait_seconds": 0])
        #expect(text.hasPrefix("You hold `agent-browser`."))
        #expect(text.contains("`agent-browser` is shared: 3 sessions hold it now, you among them. That is over the 2 advised for it. You still have it."))
        let status = try await call(server(mine), id: 2, tool: "resource_status", ["resource": "agent-browser"])
        #expect(status.hasPrefix("`agent-browser` is shared, and 3 sessions hold it: docs-site, PxOS, you (\u{201C}read docs\u{201D}). That is over the 2 advised for it."))
        let list = try await call(server(mine), id: 3, tool: "list_resources")
        #expect(list.contains("Shared: several agents may hold it at once, and 2 at a time is advised."))
        #expect(list.contains("Now: 3 sessions hold it, you among them, over the 2 advised."))
    }

    @Test func theCommandSaysWhenItIsPastTheAdvisedNumber() async throws {
        for name in ["docs-site", "PxOS"] {
            let other = service.connect(AgentIdentity(name: name))
            _ = service.handle(.request("agent-browser", purpose: "", wait: true), from: other)
        }
        let mine = service.connect(AgentIdentity(name: "acme-web", client: "mac-tally-lamp-ctl"))
        let reported = Reported()
        let acquired = try await ResourceHold.acquire(
            HoldOptions(resource: "agent-browser", wait: 0, command: ["true"]),
            lamp: ServiceLamp(service: service, session: mine), report: { reported.add($0) })
        #expect(acquired == .held("agent-browser"))
        #expect(reported.all == ["`agent-browser` is shared: 3 sessions hold it now, you among them. That is over the 2 advised for it. You still have it."])
    }

    @Test func aReleaseThroughTheOtherConnectionSaysTheHoldStays() async throws {
        let mcp = service.connect(AgentIdentity(name: "acme-web", session: "k1"))
        let command = service.connect(AgentIdentity(name: "acme-web", client: "mac-tally-lamp-ctl", session: "k1"))
        _ = service.handle(.request(screen, purpose: "run the UI tests", wait: true), from: command)

        // The MCP server asks for what the command holds: a renewal, not a wait.
        let renewed = try await call(server(mcp), id: 1, tool: "request_resource", ["resource": "screen", "purpose": "click", "wait_seconds": 0])
        #expect(renewed.hasPrefix("You still hold `screen`, and your time starts over."))
        #expect(service.claims.turn(screen).holds.count == 1)

        // It lets go, and the command still holds it for the session.
        let released = try await call(server(mcp), id: 2, tool: "release_resource", ["resource": "screen"])
        #expect(released.hasPrefix("You let go of `screen` here, but your session still holds it through another of its connections"))
        #expect(service.claims.turn(screen).holdingSession == service.claims[mcp])

        // Releasing again changes nothing, and says why.
        let again = try await call(server(mcp), id: 3, tool: "release_resource", ["resource": "screen"])
        #expect(again.hasPrefix("Your session holds `screen` through another of its connections, not this one, so this changed nothing."))

        // The command ends, and the screen is free.
        service.disconnect(command)
        #expect(service.claims.turn(screen).isIdle)
    }
}

/// A connection over the real socket joins its session by the key in its first hello.
@MainActor
@Suite(.serialized) struct SessionOverTheSocketTests {
    @Test func twoConnectionsWithOneKeyAreOneSession() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mtl-\(UUID().uuidString.prefix(8))")
        let socket = AppPaths.socket(in: folder)
        let service = LampService()
        service.start(socket: socket)
        defer {
            service.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let mcp = LampConnection(
            socketPath: socket.path, identity: AgentIdentity(name: "acme-web", client: "claude-code 2.1.0", session: "k1"), launchApp: nil)
        let command = LampConnection(
            socketPath: socket.path, identity: AgentIdentity(name: "acme-web", client: "mac-tally-lamp-ctl", session: "k1"), launchApp: nil)
        let first = try await mcp.send(.request("screen", purpose: "click", wait: false))
        #expect(first.outcome == .granted)
        let second = try await command.send(.request("screen", purpose: "", wait: false))
        #expect(second.outcome == .renewed)
        for _ in 0..<100 where service.claims.connections.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(service.claims.sessions.count == 1)
        #expect(service.claims.connections.count == 2)
    }
}
