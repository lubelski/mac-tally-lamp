import Foundation
import Testing
@testable import MacTallyLampCore

/// One session for every connection with one session key: an agent's MCP server and the
/// commands it runs.
@Suite struct StableSessionTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    /// acme-web's MCP server and a command it runs, with one key, and docs-site on its own.
    func agentAndItsCommand() -> (ResourceClaims, mcp: ConnectionID, command: ConnectionID, docs: ConnectionID) {
        var claims = ResourceClaims()
        let mcp = claims.connect(AgentIdentity(name: "acme-web", client: "claude-code 2.1.0", folder: "/Users/rchen/dev/acme-web", session: "k1"))
        let command = claims.connect(AgentIdentity(name: "acme-web", client: "mac-tally-lamp-ctl", folder: "/Users/rchen/dev/acme-web", session: "k1"))
        let docs = claims.connect(AgentIdentity(name: "docs-site", session: "k2"))
        return (claims, mcp, command, docs)
    }

    @Test func connectionsWithOneKeyAreOneSession() {
        var (claims, mcp, command, docs) = agentAndItsCommand()
        #expect(claims.session(of: mcp) == claims.session(of: command))
        #expect(claims.session(of: mcp) != claims.session(of: docs))
        #expect(claims.sessions.count == 2)
        #expect(claims.connections(of: claims[mcp]) == [mcp, command])
        #expect(claims.clients(of: claims[mcp]) == "claude-code 2.1.0, mac-tally-lamp-ctl")
        // Holding the screen through one and sound through the other is one session, not two.
        claims.request(mcp, resource: screen, purpose: "click", wait: true, now: at(0))
        claims.request(command, resource: "sound", purpose: "play", wait: true, now: at(1))
        #expect(claims.held(by: claims[mcp]) == [screen, "sound"])
        #expect(claims.displayName(of: claims[mcp]) == "acme-web")
        #expect(claims.status(of: "sound", for: mcp)?.youHold == true)
    }

    @Test func askingForWhatTheSessionHoldsElsewhereIsARenewal() {
        var (claims, mcp, command, _) = agentAndItsCommand()
        claims.request(mcp, resource: screen, purpose: "click", wait: true, now: at(0))
        let outcome = claims.request(command, resource: screen, purpose: "", wait: false, now: at(3))
        #expect(outcome == .renewed)
        #expect(claims.turn(screen).holds.count == 1)
        #expect(claims.turn(screen).holds[0].connections == [mcp, command])
        #expect(claims.turn(screen).holds[0].renewedAt == at(3))
        #expect(claims.turn(screen).waiting.isEmpty)
    }

    @Test func eachConnectionLetsGoOnlyOfWhatItAskedFor() {
        var (claims, mcp, command, docs) = agentAndItsCommand()
        claims.request(mcp, resource: screen, purpose: "click", wait: true, now: at(0))
        claims.request(command, resource: screen, purpose: "", wait: true, now: at(1))
        claims.request(command, resource: "sound", purpose: "", wait: true, now: at(1))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(2))

        // The command ends: it lets go of sound, which only it asked for, and the screen stays,
        // since the MCP server asked for it too.
        claims.disconnect(command, now: at(3))
        #expect(claims.turn("sound").isIdle)
        #expect(claims.turn(screen).holdingSession == claims[mcp])
        #expect(claims.turn(screen).holds[0].connections == [mcp])
        // Releasing through a connection that never asked changes nothing.
        let second = claims.connect(AgentIdentity(name: "acme-web", session: "k1"))
        claims.leave(second, resource: screen, now: at(4))
        #expect(claims.turn(screen).holdingSession == claims[mcp])
        #expect(claims.status(of: screen, for: second)?.yourHold?.isThroughAnotherConnection == true)
        #expect(claims.status(of: screen, for: mcp)?.yourHold?.isThroughAnotherConnection == false)
        // The MCP server lets go, and the next in line gets it.
        claims.leave(mcp, resource: screen, now: at(5))
        #expect(claims.turn(screen).holdingSession == claims[docs])
    }

    @Test func aConnectionThatEndsLeavesOnlyItsOwnPlaceInLine() {
        var (claims, mcp, command, docs) = agentAndItsCommand()
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(0))
        claims.request(mcp, resource: screen, purpose: "a", wait: true, now: at(1))
        do { let value = claims.request(command, resource: screen, purpose: "", wait: true, now: at(2)); #expect(value == .waiting) }
        // One place in line for the session, held by both connections.
        #expect(claims.turn(screen).waiting.count == 1)
        claims.disconnect(command, now: at(3))
        #expect(claims.turn(screen).position(of: claims[mcp]) == 1)
        claims.leave(docs, resource: screen, now: at(4))
        #expect(claims.turn(screen).holdingSession == claims[mcp])
        #expect(claims.turn(screen).holds[0].connections == [mcp])
    }

    @Test func notWaitingThroughANewConnectionDoesNotJoinTheSessionsPlace() {
        var (claims, mcp, command, docs) = agentAndItsCommand()
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(0))
        claims.request(mcp, resource: screen, purpose: "a", wait: true, now: at(1))
        do { let value = claims.request(command, resource: screen, purpose: "", wait: false, now: at(2)); #expect(value == .busy) }
        #expect(claims.turn(screen).waiting[0].connections == [mcp])
    }

    @Test func theSessionEndsWithItsLastConnection() {
        var (claims, mcp, command, _) = agentAndItsCommand()
        let session = claims[mcp]
        claims.disconnect(mcp, now: at(0))
        #expect(claims.sessions[session] != nil)
        claims.disconnect(command, now: at(1))
        #expect(claims.sessions[session] == nil)
        // The key starts a new session later.
        let again = claims.connect(AgentIdentity(name: "acme-web", session: "k1"))
        #expect(claims[again] != session)
    }

    @Test func aNameTheAgentGaveOutlastsACommandWithoutOne() {
        var (claims, mcp, _, _) = agentAndItsCommand()
        claims.identify(mcp, as: AgentIdentity(name: "release checker", folder: "/Users/rchen/dev/acme-web", session: "k1"))
        let later = claims.connect(AgentIdentity(name: "acme-web", folder: "/Users/rchen/dev/acme-web", session: "k1"))
        #expect(claims.displayName(of: claims[later]) == "release checker")
        // A command that names itself renames the session while it runs.
        let named = claims.connect(AgentIdentity(name: "nightly build", folder: "/Users/rchen/dev/acme-web", session: "k1"))
        #expect(claims.displayName(of: claims[mcp]) == "nightly build")
        claims.disconnect(named, now: at(0))
        #expect(claims.displayName(of: claims[mcp]) == "release checker")
    }

    @Test func connectionsWithoutAKeyAreSessionsOfTheirOwn() {
        var claims = ResourceClaims()
        let first = claims.connect(AgentIdentity(name: "acme-web"))
        let second = claims.connect(AgentIdentity(name: "acme-web"))
        #expect(claims[first] != claims[second])
        claims.request(first, resource: screen, purpose: "", wait: true, now: at(0))
        do { let value = claims.request(second, resource: screen, purpose: "", wait: false, now: at(0)); #expect(value == .busy) }
    }

    @Test func aHelloWithAKeyMovesTheConnectionIntoThatSession() {
        var (claims, mcp, _, _) = agentAndItsCommand()
        let late = claims.connect(AgentIdentity(name: "agent"))
        #expect(claims[late] != claims[mcp])
        claims.identify(late, as: AgentIdentity(name: "acme-web", session: "k1"), now: at(0))
        #expect(claims[late] == claims[mcp])
        #expect(claims.sessions.count == 2)
    }
}

/// Where a session key comes from.
@Suite struct SessionKeyTests {
    /// zsh (40) under claude (30) under a login zsh (20) under login (10).
    let tree: [Int32: SessionKey.Process] = [
        40: .init(parent: 30, name: "zsh"),
        30: .init(parent: 20, name: "claude"),
        20: .init(parent: 10, name: "-zsh"),
        10: .init(parent: 1, name: "login"),
    ]

    @Test func anExplicitKeyComesFirstThenTheVariableThenTheHarness() {
        let env = [SessionKey.environmentVariable: "mine", SessionKey.claudeCodeVariable: "abc"]
        #expect(SessionKey.resolve(explicit: "given", environment: env, startingAt: 40, lookUp: { tree[$0] }) == "given")
        #expect(SessionKey.resolve(explicit: nil, environment: env, startingAt: 40, lookUp: { tree[$0] }) == "mine")
        #expect(SessionKey.resolve(
            explicit: " ", environment: [SessionKey.claudeCodeVariable: "abc"], startingAt: 40, lookUp: { tree[$0] }) == "abc")
    }

    @Test func otherwiseTheNearestProcessAboveThatIsNotAShell() {
        #expect(SessionKey.resolve(explicit: nil, environment: [:], startingAt: 40, lookUp: { tree[$0] }) == "process-30")
        // An MCP server's parent is the agent itself.
        #expect(SessionKey.resolve(explicit: nil, environment: [:], startingAt: 30, lookUp: { tree[$0] }) == "process-30")
        #expect(SessionKey.nearestNonShell(from: 20, lookUp: { tree[$0] }) == 10)
    }

    @Test func shellsAreKnownByAnyOfTheirNames() {
        #expect(SessionKey.isShell("zsh"))
        #expect(SessionKey.isShell("-bash"))
        #expect(SessionKey.isShell("/bin/sh"))
        #expect(!SessionKey.isShell("claude"))
        #expect(!SessionKey.isShell("node"))
    }

    @Test func thisProcessCanBeRead() {
        #expect(SessionKey.process(getpid())?.parent == getppid())
    }
}

/// Resources several sessions hold at once.
@Suite struct SharedResourceTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    static let agentBrowser = Resource(
        key: "agent-browser", name: "Agent browser", covers: "The headless browser.", shows: .orange,
        holdLimitMinutes: 10, symbol: "macwindow", shared: true, advisedHolders: 2)

    func three() -> (ResourceClaims, ConnectionID, ConnectionID, ConnectionID) {
        var claims = ResourceClaims(resources: Resource.defaults + [Self.agentBrowser])
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        let pxos = claims.connect(AgentIdentity(name: "PxOS"))
        return (claims, web, docs, pxos)
    }

    let key = agentBrowser.key

    @Test func everyRequestIsGrantedAtOncePastTheAdvisedNumber() {
        var (claims, web, docs, pxos) = three()
        for (index, connection) in [web, docs, pxos].enumerated() {
            let outcome = claims.request(connection, resource: key, purpose: "", wait: false, now: at(Double(index)))
            #expect(outcome == .granted)
        }
        #expect(claims.turn(key).holdingSessions == [claims[web], claims[docs], claims[pxos]])
        #expect(claims.turn(key).waiting.isEmpty)
        let status = claims.status(of: key, for: pxos)!
        #expect(status.youHold)
        #expect(status.holder?.name == "PxOS", "a helper that reads only holder sees its own hold")
        #expect(status.agentHolders.count == 3)
        #expect(status.isOverAdvised)
        // Two is the advised number, so two is not over it.
        claims.leave(pxos, resource: key, now: at(4))
        #expect(!claims.status(of: key, for: nil)!.isOverAdvised)
    }

    @Test func theMenuBarCountsTheHolders() {
        var (claims, web, docs, pxos) = three()
        claims.request(web, resource: key, purpose: "", wait: true, now: at(0))
        #expect(MenuBarMark(claims, socketFailed: false) == .held([
            MenuBarBadge(key: key, symbol: "macwindow", look: .orange, holder: "acme-web", count: 1, overAdvised: false),
        ]))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(0))
        claims.request(pxos, resource: key, purpose: "", wait: true, now: at(0))
        guard case .held(let badges) = MenuBarMark(claims, socketFailed: false) else {
            Issue.record("no badges")
            return
        }
        #expect(badges[0].count == 3)
        #expect(badges[0].showsCount)
        #expect(badges[0].overAdvised)
        #expect(MenuBarMark.description(claims, socketFailed: false) == "Tally Lamp: agents hold Agent browser (3 sessions)")
    }

    @Test func doNotDisturbAsksEveryHolderToFinishAndNewRequestsWait() {
        var (claims, web, docs, pxos) = three()
        claims.request(web, resource: key, purpose: "", wait: true, now: at(0))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(1))
        claims.setDoNotDisturb(true, for: key, now: at(2))
        #expect(claims.turn(key).holds.allSatisfy { $0.askedToFinish })
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: key, notice: .askedToFinish)])
        #expect(claims.takeNotices(for: docs) == [ResourceNotice(resource: key, notice: .askedToFinish)])
        do { let value = claims.request(pxos, resource: key, purpose: "", wait: true, now: at(3)); #expect(value == .waiting) }
        #expect(claims.turn(key).position(of: claims[pxos]) == 2, "behind the person at the Mac")
        // The person gets it when the last holder lets go.
        claims.leave(web, resource: key, now: at(4))
        #expect(claims.turn(key).personSince == nil)
        claims.leave(docs, resource: key, now: at(5))
        #expect(claims.turn(key).holder == .operator(since: at(5)))
    }

    @Test func doNotDisturbOffGivesItToEveryoneWaitingAtOnce() {
        var (claims, web, docs, pxos) = three()
        claims.setDoNotDisturb(true, for: key, now: at(0))
        claims.request(web, resource: key, purpose: "", wait: true, now: at(1))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(2))
        claims.request(pxos, resource: key, purpose: "", wait: true, now: at(3))
        #expect(claims.turn(key).waiting.count == 3)
        claims.setDoNotDisturb(false, for: key, now: at(4))
        #expect(claims.turn(key).holdingSessions == [claims[web], claims[docs], claims[pxos]])
        #expect(claims.turn(key).waiting.isEmpty)
    }

    @Test func doNotDisturbOffOverHoldersLetsTheLineIn() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: key, purpose: "", wait: true, now: at(0))
        claims.setDoNotDisturb(true, for: key, now: at(1))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(2))
        claims.setDoNotDisturb(false, for: key, now: at(3))
        #expect(claims.turn(key).holdingSessions == [claims[web], claims[docs]])
        #expect(!claims.turn(key).holds[0].askedToFinish)
    }

    @Test func takeNowTakesItFromEveryHolder() {
        var (claims, web, docs, pxos) = three()
        claims.request(web, resource: key, purpose: "", wait: true, now: at(0))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(1))
        claims.setDoNotDisturb(true, for: key, now: at(2))
        claims.request(pxos, resource: key, purpose: "", wait: true, now: at(3))
        claims.takeNow(key, now: at(4))
        #expect(claims.turn(key).holder == .operator(since: at(4)))
        #expect(claims.turn(key).holds.isEmpty)
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: key, notice: .takenByOperator)])
        #expect(claims.takeNotices(for: docs) == [ResourceNotice(resource: key, notice: .takenByOperator)])
        #expect(claims.turn(key).position(of: claims[pxos]) == 1, "the line keeps its order")
    }

    @Test func eachHoldLapsesOnItsOwnWhileThePersonWaits() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: key, purpose: "", wait: true, now: at(0))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(1))
        claims.setDoNotDisturb(true, for: key, now: at(2))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(8))
        #expect(claims.holdEnds(key, for: claims[web]) == at(12))
        #expect(claims.holdEnds(key, for: claims[docs]) == at(18))
        claims.expireHolds(now: at(12))
        #expect(claims.turn(key).holdingSessions == [claims[docs]])
        claims.expireHolds(now: at(18))
        #expect(claims.turn(key).holder == .operator(since: at(18)))
    }

    @Test func becomingSharedLetsTheLineIn() {
        var (claims, web, docs, pxos) = three()
        claims.request(web, resource: screen, purpose: "", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "", wait: true, now: at(1))
        claims.request(pxos, resource: screen, purpose: "", wait: true, now: at(2))
        var list = claims.resources
        list[0].shared = true
        claims.setResources(list, now: at(3))
        #expect(claims.turn(screen).holdingSessions == [claims[web], claims[docs], claims[pxos]])
    }

    @Test func becomingOneAtATimeKeepsTheHoldersAndLinesUpTheRest() {
        var (claims, web, docs, pxos) = three()
        claims.request(web, resource: key, purpose: "", wait: true, now: at(0))
        claims.request(docs, resource: key, purpose: "", wait: true, now: at(1))
        var list = claims.resources
        list[list.count - 1].shared = false
        claims.setResources(list, now: at(2))
        do { let value = claims.request(pxos, resource: key, purpose: "", wait: true, now: at(3)); #expect(value == .waiting) }
        claims.leave(web, resource: key, now: at(4))
        #expect(claims.turn(key).holdingSessions == [claims[docs]])
        claims.leave(docs, resource: key, now: at(5))
        #expect(claims.turn(key).holdingSessions == [claims[pxos]])
    }
}

/// The saved list and the words around a shared resource.
@Suite struct SharedResourceListTests {
    @Test func aListSavedBeforeSharedResourcesIsOneAtATime() throws {
        let old = #"[{"key":"agent-browser","name":"Agent browser","covers":"The headless browser.","shows":"orange","symbol":"globe"}]"#
        let list = try JSONDecoder().decode([Resource].self, from: Data(old.utf8))
        #expect(list[0].shared == false)
        #expect(list[0].advisedHolders == nil)
        #expect(list[0].holdLimitMinutes == nil)
    }

    @Test func sharedAndItsNumberAreSaved() throws {
        let resource = SharedResourceTests.agentBrowser
        let decoded = try JSONDecoder().decode(Resource.self, from: JSONEncoder().encode(resource))
        #expect(decoded == resource)
        var single = resource
        single.shared = false
        let json = String(decoding: try JSONEncoder().encode(single), as: UTF8.self)
        #expect(!json.contains("advisedHolders"), "one at a time keeps no advised number")
    }

    @Test func theGuidanceSaysWhichAreSharedAndTheirNumber() {
        var none = SharedResourceTests.agentBrowser
        none.advisedHolders = nil
        #expect(AgentGuidance.entry(SharedResourceTests.agentBrowser)
            == "The headless browser. Shared: several agents may hold it at once, and 2 at a time is advised. While others wait, an agent keeps it for 10 min.")
        #expect(AgentGuidance.entry(none).contains("Shared: several agents may hold it at once. "))
        #expect(AgentGuidance.sharing(Resource.defaults[0]) == nil)
        #expect(AgentGuidance.rules.contains { $0.hasPrefix("A shared resource goes to every agent that asks") })
    }

    @Test func theSettingsRowSaysShared() {
        var resource = SharedResourceTests.agentBrowser
        resource.holdLimitMinutes = nil
        #expect(resource.settingsDetail == "agent-browser · shared, 2 advised · no hold limit")
        resource.advisedHolders = nil
        #expect(resource.settingsDetail == "agent-browser · shared · no hold limit")
    }

    @Test func advisedNumbersOnOfferKeepAnOddOne() {
        #expect(Resource.advisedHoldersChoices(keeping: 7) == [nil, 2, 3, 4, 5, 7, 8, 10, 15, 20])
        #expect(Resource.advisedHoldersChoices(keeping: nil) == Resource.advisedHoldersChoices)
    }

    @Test func thePanelCountsAndListsTheHolders() {
        var claims = ResourceClaims(resources: [SharedResourceTests.agentBrowser])
        let names = ["acme-web", "docs-site", "PxOS"]
        for name in names {
            let connection = claims.connect(AgentIdentity(name: name))
            claims.request(connection, resource: "agent-browser", purpose: "", wait: true, now: Date(timeIntervalSince1970: 0))
        }
        let status = claims.status(of: "agent-browser", for: nil)!
        #expect(PanelText.statusLine(status, now: Date(timeIntervalSince1970: 60)) == "3 hold it · over the 2 advised")
        #expect(PanelText.holdersLine(status) == "acme-web, docs-site, PxOS")
    }
}
