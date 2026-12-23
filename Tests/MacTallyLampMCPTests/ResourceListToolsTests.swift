import Foundation
import Testing
@testable import MacTallyLampCore
@testable import MacTallyLampCtl
@testable import MacTallyLampMCP

/// The MCP tools that change the list, and the words agents read about it.
@MainActor
@Suite struct ResourceListToolsTests {
    let service = LampService()
    let lines = Lines()

    func server(as name: String = "acme-web (wt-02)") -> (MCPServer, ConnectionID) {
        let session = service.connect(AgentIdentity(name: name))
        let server = MCPServer(
            lamp: ServiceLamp(service: service, session: session), version: "1.0",
            output: { [lines] in lines.append($0) }, pollInterval: .milliseconds(10))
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

    @Test func anAgentAddsAResourceAndOthersSeeItInTheList() async throws {
        let (web, _) = server()
        let added = try await call(web, id: 1, tool: "add_resource", [
            "resource": "mac-vm-1", "name": "Mac VM 1", "covers": "The macOS virtual machine in slot 1.",
            "hold_limit_minutes": 0, "shows": "Orange",
        ])
        #expect(!added.isError)
        #expect(added.text.hasPrefix("Added `mac-vm-1` (Mac VM 1) to the list: The macOS virtual machine in slot 1. No limit: an agent keeps it until it lets go."))
        #expect(added.text.contains("request it before you use it"))
        let resource = try #require(service.claims.resource("mac-vm-1"))
        #expect(resource.shows == .orange)
        #expect(resource.lastChange?.by == "acme-web (wt-02)")

        let (docs, _) = server(as: "docs-site")
        let list = try await call(docs, id: 2, tool: "list_resources")
        #expect(list.text.contains("- `mac-vm-1` (Mac VM 1):"))
    }

    @Test func anEditGivesTheResourceAsItIsNow() async throws {
        let (web, _) = server()
        let edited = try await call(web, id: 1, tool: "edit_resource", ["resource": "browser", "covers": "Chrome, through its extension."])
        #expect(!edited.isError)
        #expect(edited.text == "Saved. `browser` (Browser) is now: Chrome, through its extension. While others wait, an agent keeps it for 10 min. Holds and lines on it are as they were.")

        let renamed = try await call(web, id: 2, tool: "edit_resource", ["resource": "pixel-phone", "new_short_name": "android-phone"])
        #expect(renamed.text.contains("Its short name is now `android-phone`. The old one, `pixel-phone`, reaches it until Tally Lamp restarts, but pass the new one from now on."))

        let request = try await call(web, id: 3, tool: "request_resource", ["resource": "pixel-phone", "purpose": "a"])
        #expect(request.text.hasPrefix("`pixel-phone` is now called `android-phone`. Pass that from now on. You hold `android-phone`."))
        let release = try await call(web, id: 4, tool: "release_resource", ["resource": "pixel-phone"])
        #expect(release.text.hasSuffix("You let go of `android-phone`. It is free."))
        // The name people see still reaches a resource, and is no former short name.
        let byName = try await call(web, id: 5, tool: "resource_status", ["resource": "Pixel phone"])
        #expect(byName.text == "`android-phone` is free. Nobody is waiting.")
    }

    @Test func removingWhatSomeoneElseHoldsSaysWhoAndWhatToDo() async throws {
        let (web, _) = server()
        let docs = service.connect(AgentIdentity(name: "docs-site"))
        let api = service.connect(AgentIdentity(name: "acme-api"))
        _ = service.handle(.request(phone, purpose: "sync", wait: true), from: docs)
        _ = service.handle(.request(phone, purpose: "test", wait: true), from: api)
        let result = try await call(web, id: 1, tool: "remove_resource", ["resource": .string(phone)])
        #expect(result.isError)
        #expect(result.text == "Nothing changed: docs-site holds it, and acme-api is waiting for it, so you cannot take `pixel-phone` off the list now. Ask whoever holds it to release it, or try again once it is free. Other fields can be changed while it is held. The person at the Mac can still change it in Settings.")
        #expect(service.claims.resource(phone) != nil)

        let rename = try await call(web, id: 2, tool: "edit_resource", ["resource": .string(phone), "new_short_name": "android"])
        #expect(rename.text.hasPrefix("Nothing changed: docs-site holds it, and acme-api is waiting for it, so you cannot change its short name now."))
    }

    @Test func removingAFreeResourceTakesItOff() async throws {
        let (web, _) = server()
        let result = try await call(web, id: 1, tool: "remove_resource", ["resource": "e-reader"])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Took `e-reader` (E-reader) off the list."))
        #expect(service.claims.resource("e-reader") == nil)
        let again = try await call(web, id: 2, tool: "remove_resource", ["resource": "e-reader"])
        #expect(again.isError)
        #expect(again.text.hasPrefix("There is no resource named \u{201C}e-reader\u{201D}. The list may have changed since you connected."))
    }

    @Test func badFieldsAreRefusedInTheToolsOwnTerms() async throws {
        let (web, _) = server()
        let bad = try await call(web, id: 1, tool: "add_resource", ["resource": "Mac VM", "name": "Mac VM", "covers": "x"])
        #expect(bad.isError)
        #expect(bad.text.hasPrefix("Nothing changed: \u{201C}Mac VM\u{201D} cannot be a short name."))
        let limit = try await call(web, id: 2, tool: "edit_resource", ["resource": "screen", "hold_limit_minutes": -1])
        #expect(limit.text == "Nothing changed: hold_limit_minutes takes 0 for no limit, or 1 to 1440 minutes, not -1.")
        let empty = try await call(web, id: 3, tool: "edit_resource", ["resource": "screen"])
        #expect(empty.text.contains("new_short_name, name, covers, shows, hold_limit_minutes, symbol, shared, advised_holders"))
    }

    @Test func anAppThatCannotReadTheMessageIsAnOlderApp() async throws {
        struct OldLamp: LampConnecting {
            func send(_ message: LampMessage) async throws -> LampReply { LampReply(id: 0, error: "Could not read the message") }
            func setClient(_ client: String?) async {}
            func setName(_ name: String) async {}
        }
        let server = MCPServer(lamp: OldLamp(), version: "1.0", output: { [lines] in lines.append($0) })
        let result = try await call(server, id: 1, tool: "remove_resource", ["resource": "screen"])
        #expect(result.isError)
        #expect(result.text == ResourceWords.appCannotChangeList)
    }

    @Test func theGuidanceSaysAgentsMayChangeTheList() {
        let text = AgentGuidance.rulesText
        #expect(text.contains("add_resource"))
        #expect(text.contains("You cannot remove a resource, or change its short name, while someone else holds it or waits for it."))
        #expect(text.contains("The person at the Mac and other agents can change it"))
    }

    @Test func everyRefusalHasWordsInBothVocabularies() {
        let reasons: [ListRefusal.Reason] = [
            .inUse, .invalidShortName, .shortNameTaken, .missingName, .missingCovers, .tooLong, .unknownSymbol,
            .invalidHoldLimit, .invalidAdvisedHolders, .listFull, .nothingToChange, .other,
        ]
        for reason in reasons {
            let refusal = ListRefusal(reason, detail: "x", holders: ["docs-site"])
            let mcp = ResourceWords.refused(refusal, fields: .mcp)
            let command = ResourceWords.refused(refusal, fields: .command)
            #expect(mcp.hasPrefix("Nothing changed:"))
            #expect(command.hasPrefix("Nothing changed:"))
        }
        #expect(ResourceWords.refused(ListRefusal(.invalidHoldLimit, detail: "2000"), fields: .command)
            == "Nothing changed: --hold-limit takes none for no limit, or 1 to 1440 minutes, not 2000.")
    }
}

@Suite struct ResourceVerbArgumentsTests {
    @Test func addParsesEveryField() throws {
        let invocation = try ControlArguments.parse([
            "resource", "add", "mac-vm-1", "--name", "Mac VM 1", "--covers", "Slot 1.", "--shows", "red",
            "--hold-limit", "none", "--symbol", "server.rack", "--shared", "--advised", "3", "--as", "vm-setup",
            "--session", "abc",
        ])
        #expect(invocation.command == .addResource("mac-vm-1", ResourceChange(
            name: "Mac VM 1", covers: "Slot 1.", shows: .red, holdLimitMinutes: 0, symbol: "server.rack", shared: true,
            advisedHolders: 3)))
        #expect(invocation.name == "vm-setup")
        #expect(invocation.session == "abc")
    }

    @Test func editTakesANewShortNameAndRemoveTakesNoFields() throws {
        #expect(try ControlArguments.parse(["resource", "edit", "browser", "--short-name", "chrome", "--one-at-a-time"]).command
            == .editResource("browser", ResourceChange(key: "chrome", shared: false)))
        #expect(try ControlArguments.parse(["resource", "remove", "e-reader"]).command == .removeResource("e-reader"))
        #expect(throws: UsageError.self) { try ControlArguments.parse(["resource", "remove", "e-reader", "--name", "x"]) }
        #expect(throws: UsageError.self) { try ControlArguments.parse(["resource", "add", "x", "--short-name", "y"]) }
        #expect(throws: UsageError.self) { try ControlArguments.parse(["resource", "add"]) }
        #expect(throws: UsageError.self) { try ControlArguments.parse(["resource", "rename", "x"]) }
        #expect(throws: UsageError.self) { try ControlArguments.parse(["resource", "edit", "x", "--shows", "blue"]) }
        #expect(throws: UsageError.self) { try ControlArguments.parse(["resource", "edit", "x", "--hold-limit", "soon"]) }
    }
}
