import AppKit
import Foundation
import Testing
@testable import MacTallyLampCore

let screen = Resource.screenKey
let browser = "browser"
let phone = "pixel-phone"

extension ResourceClaims {
    /// The session a connection belongs to, for tests. A connection that has ended belongs to
    /// none, which no resource is held or waited for by.
    subscript(_ connection: ConnectionID) -> SessionID { session(of: connection) ?? SessionID(-1) }
}

/// The rules for one resource. They are the screen's rules from before, run on `screen`.
@Suite struct ResourceClaimsTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    /// Claims on the default resources with three agents connected: web, docs, and api.
    func three() -> (ResourceClaims, ConnectionID, ConnectionID, ConnectionID) {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        let api = claims.connect(AgentIdentity(name: "acme-api"))
        return (claims, web, docs, api)
    }

    @Test func aFreeResourceGoesToTheFirstToAsk() {
        var (claims, web, _, _) = three()
        do { let value = claims.request(web, resource: screen, purpose: "check Settings", wait: true, now: at(0)); #expect(value == .granted) }
        #expect(claims.turn(screen).holder == .agent(AgentHold(session: claims[web], connections: [web], purpose: "check Settings", since: at(0), renewedAt: at(0))))
    }

    @Test func othersWaitInTheOrderTheyAsked() {
        var (claims, web, docs, api) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        do { let value = claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1)); #expect(value == .waiting) }
        do { let value = claims.request(api, resource: screen, purpose: "c", wait: true, now: at(2)); #expect(value == .waiting) }
        #expect(claims.turn(screen).position(of: claims[docs]) == 1)
        #expect(claims.turn(screen).position(of: claims[api]) == 2)
        #expect(claims.turn(screen).position(of: claims[web]) == nil)
    }

    @Test func askingWithoutWaitingDoesNotJoinTheLine() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        do { let value = claims.request(docs, resource: screen, purpose: "b", wait: false, now: at(1)); #expect(value == .busy) }
        #expect(claims.turn(screen).waiting.isEmpty)
    }

    @Test func askingAgainWhileWaitingKeepsTheSamePlace() {
        var (claims, web, docs, api) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.request(api, resource: screen, purpose: "c", wait: true, now: at(2))
        do { let value = claims.request(docs, resource: screen, purpose: "b, again", wait: false, now: at(3)); #expect(value == .waiting) }
        #expect(claims.turn(screen).position(of: claims[docs]) == 1)
        #expect(claims.turn(screen).waiting.first?.purpose == "b, again")
    }

    @Test func lettingGoHandsTheResourceToTheFirstInLine() {
        var (claims, web, docs, api) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.request(api, resource: screen, purpose: "c", wait: true, now: at(2))
        claims.leave(web, resource: screen, now: at(5))
        #expect(claims.turn(screen).holder == .agent(AgentHold(session: claims[docs], connections: [docs], purpose: "b", since: at(5), renewedAt: at(5))))
        #expect(claims.turn(screen).waiting.map(\.session) == [claims[api]])
    }

    @Test func disconnectingWhileHoldingHandsTheResourceOn() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.disconnect(web, now: at(2))
        #expect(claims.turn(screen).holdingSession == claims[docs])
        #expect(claims.connections[web] == nil)
    }

    @Test func disconnectingWhileWaitingLeavesTheLine() {
        var (claims, web, docs, api) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.request(api, resource: screen, purpose: "c", wait: true, now: at(2))
        claims.disconnect(docs, now: at(3))
        #expect(claims.turn(screen).waiting.map(\.session) == [claims[api]])
        #expect(claims.turn(screen).holdingSession == claims[web])
    }

    @Test func leavingTheLineIsNotLettingGo() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.leave(docs, resource: screen, now: at(2))
        #expect(claims.turn(screen).holdingSession == claims[web])
        #expect(claims.turn(screen).waiting.isEmpty)
    }

    @Test func askingWhileHoldingRenewsAndKeepsTheStart() {
        var (claims, web, _, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        do { let value = claims.request(web, resource: screen, purpose: "", wait: true, now: at(4)); #expect(value == .renewed) }
        #expect(claims.turn(screen).holder == .agent(AgentHold(session: claims[web], connections: [web], purpose: "a", since: at(0), renewedAt: at(4))))
    }

    @Test func skippingTheHolderHandsTheResourceOn() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.skipHolder(screen, now: at(2))
        #expect(claims.turn(screen).holdingSession == claims[docs])
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: screen, notice: .skippedByOperator)])
    }

    @Test func removingFromTheLineTellsTheAgent() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.removeFromLine(claims[docs], resource: screen)
        #expect(claims.turn(screen).waiting.isEmpty)
        #expect(claims.takeNotices(for: docs) == [ResourceNotice(resource: screen, notice: .removedByOperator)])
    }

    @Test func aHoldDoesNotLapseWhileNobodyWaits() {
        var (claims, web, _, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        #expect(claims.holdEnds(screen) == nil)
        do { let value = claims.expireHolds(now: at(120)); #expect(!value) }
        #expect(claims.turn(screen).holdingSession == claims[web])
    }

    @Test func aHoldLapsesTheLimitAfterSomeoneStartsWaiting() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        // web has held it alone for 30 minutes. Its time runs from when docs starts waiting.
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(30))
        #expect(claims.holdEnds(screen) == at(40))
        do { let value = claims.expireHolds(now: at(39)); #expect(!value) }
        do { let value = claims.expireHolds(now: at(40)); #expect(value) }
        #expect(claims.turn(screen).holdingSession == claims[docs])
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: screen, notice: .holdLapsed)])
    }

    @Test func renewingPushesTheLapseBack() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(8))
        #expect(claims.holdEnds(screen) == at(18))
        do { let value = claims.expireHolds(now: at(12)); #expect(!value) }
    }

    @Test func eachResourceHasItsOwnLimit() {
        var (claims, web, docs, _) = three()
        var list = Resource.defaults
        list[0].holdLimitMinutes = 3
        claims.setResources(list, now: at(0))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        #expect(claims.holdEnds(screen) == at(4))
    }

    @Test func aResourceWithNoLimitNeverLapses() {
        var (claims, web, docs, _) = three()
        claims.request(web, resource: phone, purpose: "install the build", wait: true, now: at(0))
        claims.request(docs, resource: phone, purpose: "b", wait: true, now: at(1))
        #expect(claims.holdEnds(phone) == nil)
        do { let value = claims.expireHolds(now: at(600)); #expect(!value) }
        #expect(claims.turn(phone).holdingSession == claims[web])
    }

    @Test func unknownSessionsAndResourcesChangeNothing() {
        var (claims, web, _, _) = three()
        do { let value = claims.request(ConnectionID(99), resource: screen, purpose: "a", wait: true, now: at(0)); #expect(value == .busy) }
        do { let value = claims.request(web, resource: "printer", purpose: "a", wait: true, now: at(0)); #expect(value == .busy) }
        #expect(claims.isIdle)
    }

    @Test func twinsAreToldApartByNumber() {
        var claims = ResourceClaims()
        let first = claims.connect(AgentIdentity(name: "acme-web"))
        let second = claims.connect(AgentIdentity(name: "acme-web"))
        let other = claims.connect(AgentIdentity(name: "docs-site"))
        #expect(claims.displayName(of: claims[first]) == "acme-web #1")
        #expect(claims.displayName(of: claims[second]) == "acme-web #2")
        #expect(claims.displayName(of: claims[other]) == "docs-site")
    }

    @Test func statusIsFromTheAskersPointOfView() {
        var (claims, web, docs, api) = three()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.request(api, resource: screen, purpose: "", wait: true, now: at(2))
        let fromDocs = claims.status(of: screen, for: docs)!
        #expect(!fromDocs.youHold)
        #expect(fromDocs.yourPosition == 1)
        #expect(fromDocs.holder?.name == "acme-web")
        #expect(fromDocs.waiting.map(\.purpose) == ["b", nil])
        #expect(fromDocs.resource.name == "Screen")
        #expect(claims.status(of: screen, for: web)!.youHold)
        #expect(claims.status(of: screen, for: nil)!.waiting.allSatisfy { !$0.isYou })
        #expect(claims.status(of: "printer", for: web) == nil)
    }

    @Test func anUpdateWaitsWhileAnyoneHoldsOrWaits() {
        var (claims, web, _, _) = three()
        #expect(AppUpdates.mayRelaunch(claims))
        claims.request(web, resource: phone, purpose: "a", wait: true, now: at(0))
        #expect(!AppUpdates.mayRelaunch(claims))
        claims.leave(web, resource: phone, now: at(1))
        #expect(AppUpdates.mayRelaunch(claims))
        claims.setDoNotDisturb(true, for: screen, now: at(2))
        #expect(!AppUpdates.mayRelaunch(claims))
    }
}

/// More than one resource: each its own holder and line, and one session across several.
@Suite struct SeveralResourcesTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    @Test func eachResourceHasItsOwnHolderAndLine() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        do { let value = claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0)); #expect(value == .granted) }
        do { let value = claims.request(docs, resource: browser, purpose: "b", wait: true, now: at(0)); #expect(value == .granted) }
        do { let value = claims.request(docs, resource: screen, purpose: "c", wait: true, now: at(1)); #expect(value == .waiting) }
        #expect(claims.held(by: claims[web]) == [screen])
        #expect(claims.held(by: claims[docs]) == [browser])
        #expect(claims.waitedFor(by: claims[docs]) == [screen])
    }

    @Test func aSessionThatEndsLetsGoOfEverything() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: phone, purpose: "b", wait: true, now: at(0))
        claims.request(web, resource: phone, purpose: "a", wait: true, now: at(1))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.disconnect(web, now: at(2))
        #expect(claims.held(by: claims[web]).isEmpty)
        #expect(claims.waitedFor(by: claims[web]).isEmpty)
        #expect(claims.turn(browser).holder == nil)
        #expect(claims.turn(screen).holdingSession == claims[docs])
        #expect(claims.turn(phone).waiting.isEmpty)
    }

    @Test func lettingGoOfOneKeepsTheOthers() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        claims.leave(web, resource: screen, now: at(1))
        #expect(claims.held(by: claims[web]) == [browser])
    }

    @Test func theLoudestAgentHoldColoursTheMenuBar() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        #expect(claims.loudestAgentHold == nil)
        claims.request(web, resource: phone, purpose: "a", wait: true, now: at(0))
        #expect(claims.loudestAgentHold == .white)
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        #expect(claims.loudestAgentHold == .orange)
        // What the person at the Mac holds does not count.
        claims.setDoNotDisturb(true, for: screen, now: at(1))
        #expect(claims.loudestAgentHold == .orange)
    }

    @Test func agentsMayNameAResourceLoosely() {
        let claims = ResourceClaims()
        #expect(claims.resolve("screen")?.key == screen)
        #expect(claims.resolve(" Pixel Phone ")?.key == phone)
        #expect(claims.resolve("PIXEL-PHONE")?.key == phone)
        #expect(claims.resolve("printer") == nil)
    }

    @Test func aResourceTakenOffTheListTellsItsHolderAndLine() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: browser, purpose: "b", wait: true, now: at(1))
        claims.setResources(Resource.defaults.filter { $0.key != browser }, now: at(2))
        #expect(claims.resource(browser) == nil)
        #expect(claims.turn(browser).isIdle)
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: browser, notice: .resourceRemoved)])
        #expect(claims.takeNotices(for: docs) == [ResourceNotice(resource: browser, notice: .resourceRemoved)])
    }

    @Test func repeatedShortNamesKeepTheFirst() {
        let claims = ResourceClaims(resources: Resource.defaults + [Resource.defaults[0]])
        #expect(claims.resources.count == Resource.defaults.count)
    }
}

/// The person at the Mac, through each resource's Do Not Disturb switch.
@Suite struct DoNotDisturbTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func two() -> (ResourceClaims, ConnectionID, ConnectionID) {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        return (claims, web, docs)
    }

    @Test func onWhileFreeThePersonHoldsItAndAgentsWait() {
        var (claims, web, docs) = two()
        claims.setDoNotDisturb(true, for: screen, now: at(0))
        #expect(claims.turn(screen).holder == .operator(since: at(0)))
        #expect(claims.turn(screen).doNotDisturb)
        do { let value = claims.request(web, resource: screen, purpose: "a", wait: true, now: at(1)); #expect(value == .waiting) }
        do { let value = claims.request(docs, resource: screen, purpose: "b", wait: false, now: at(1)); #expect(value == .busy) }
        // The person's hold never lapses.
        #expect(claims.holdEnds(screen) == nil)
        do { let value = claims.expireHolds(now: at(600)); #expect(!value) }
        #expect(claims.turn(screen).holder == .operator(since: at(0)))
    }

    @Test func offLetsGoAndTheNextAgentGetsIt() {
        var (claims, web, _) = two()
        claims.setDoNotDisturb(true, for: screen, now: at(0))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(1))
        claims.setDoNotDisturb(false, for: screen, now: at(9))
        #expect(claims.turn(screen).holdingSession == claims[web])
        #expect(!claims.turn(screen).doNotDisturb)
    }

    @Test func onWhileAnAgentHoldsItAsksTheAgentToFinish() {
        var (claims, web, docs) = two()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.setDoNotDisturb(true, for: screen, now: at(2))
        // The agent keeps it, and is asked to finish.
        #expect(claims.turn(screen).holdingSession == claims[web])
        #expect(claims.turn(screen).agentHold?.askedToFinish == true)
        #expect(claims.turn(screen).doNotDisturb)
        // The person is first in line, and the agents already waiting keep their order behind.
        let status = claims.status(of: screen, for: docs)!
        #expect(status.waiting.map(\.isOperator) == [true, false])
        #expect(status.yourPosition == 2)
        #expect(claims.turn(screen).position(of: claims[docs]) == 2)
        #expect(status.holder?.isAskedToFinish == true)
        // The agent hears it on its next call, once.
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: screen, notice: .askedToFinish)])
        #expect(claims.takeNotices(for: web).isEmpty)
        // When the agent lets go, the person gets it before anyone else.
        claims.leave(web, resource: screen, now: at(3))
        #expect(claims.turn(screen).holder == .operator(since: at(3)))
        #expect(claims.turn(screen).waiting.map(\.session) == [claims[docs]])
    }

    @Test func takeNowEndsTheAgentsHoldAtOnce() {
        var (claims, web, docs) = two()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.setDoNotDisturb(true, for: screen, now: at(2))
        claims.takeNow(screen, now: at(3))
        #expect(claims.turn(screen).holder == .operator(since: at(3)))
        #expect(claims.turn(screen).waiting.map(\.session) == [claims[docs]])
        // Losing it says more than having been asked to finish, so the agent hears only that.
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: screen, notice: .takenByOperator)])
        // It is not put back in line. It asks again if it still wants the resource.
        #expect(claims.turn(screen).position(of: claims[web]) == nil)
    }

    @Test func offWhileWaitingLeavesTheLineAndWithdrawsTheAsk() {
        var (claims, web, _) = two()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.setDoNotDisturb(true, for: screen, now: at(1))
        claims.setDoNotDisturb(false, for: screen, now: at(2))
        #expect(claims.turn(screen).holdingSession == claims[web])
        #expect(claims.turn(screen).agentHold?.askedToFinish == false)
        #expect(!claims.turn(screen).doNotDisturb)
        // It had not heard yet, so it does not hear it now.
        #expect(claims.takeNotices(for: web).isEmpty)
    }

    @Test func thePersonWaitingCountsForTheLapse() {
        var (claims, web, _) = two()
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.setDoNotDisturb(true, for: screen, now: at(5))
        #expect(claims.holdEnds(screen) == at(15))
        claims.expireHolds(now: at(15))
        #expect(claims.turn(screen).holder == .operator(since: at(15)))
        #expect(claims.takeNotices(for: web) == [ResourceNotice(resource: screen, notice: .holdLapsed)])
    }

    @Test func forEveryResourceTurnsEachOnAndPutsEachBack() {
        var (claims, web, _) = two()
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        claims.setDoNotDisturb(true, for: phone, now: at(1))
        #expect(!claims.doNotDisturbForAll)

        claims.setDoNotDisturbForAll(true, now: at(2))
        #expect(claims.doNotDisturbForAll)
        #expect(claims.resources.allSatisfy { claims.turn($0.key).doNotDisturb })
        #expect(claims.turn(screen).holder == .operator(since: at(2)))
        #expect(claims.turn(browser).agentHold?.askedToFinish == true)
        #expect(claims.turn(phone).holder == .operator(since: at(1)), "already on, so unchanged")

        claims.setDoNotDisturbForAll(false, now: at(3))
        #expect(!claims.doNotDisturbForAll)
        #expect(!claims.turn(screen).doNotDisturb)
        #expect(!claims.turn(browser).doNotDisturb)
        #expect(claims.turn(browser).holdingSession == claims[web])
        // The phone's switch was on before, so it stays on.
        #expect(claims.turn(phone).holder == .operator(since: at(1)))
    }

    @Test func turningOneSwitchOffForgetsWhatToPutBack() {
        var (claims, _, _) = two()
        claims.setDoNotDisturb(true, for: phone, now: at(0))
        claims.setDoNotDisturbForAll(true, now: at(1))
        claims.setDoNotDisturb(false, for: screen, now: at(2))
        #expect(!claims.doNotDisturbForAll)
        // Turned on again, it remembers the switches as they are now: all on but the screen.
        claims.setDoNotDisturbForAll(true, now: at(3))
        claims.setDoNotDisturbForAll(false, now: at(4))
        #expect(!claims.turn(screen).doNotDisturb)
        #expect(claims.turn(browser).doNotDisturb)
        #expect(claims.turn(phone).doNotDisturb)
    }
}

@Suite struct ResourceListTests {
    @Test func theFiveDefaults() {
        let list = Resource.defaults
        #expect(list.map(\.key) == ["screen", "sound", "browser", "pixel-phone", "e-reader"])
        #expect(list.map(\.name) == ["Screen", "Sound", "Browser", "Pixel phone", "E-reader"])
        #expect(list.map(\.shows) == [.red, .red, .orange, .white, .white])
        #expect(list.map(\.holdLimitMinutes) == [10, 10, 10, nil, nil])
        #expect(list.allSatisfy { Resource.isValidKey($0.key) && !$0.covers.isEmpty })
    }

    @Test func aDeletedDefaultCanBeAddedBack() {
        let list = Resource.defaults.filter { $0.key != "sound" }
        #expect(Resource.missingDefaults(from: list).map(\.key) == ["sound"])
        #expect(Resource.missingDefaults(from: Resource.defaults).isEmpty)
    }

    @Test(arguments: [
        ("screen", true), ("pixel-phone", true), ("e-reader", true), ("tv2", true),
        ("", false), ("Screen", false), ("pixel phone", false), ("-x", false), ("x-", false), ("a--b", false),
    ])
    func shortNames(key: String, valid: Bool) {
        #expect(Resource.isValidKey(key) == valid)
    }

    @Test func theFirstRunWritesTheDefaultsAsOrdinaryRows() throws {
        let suite = "dev.lubelski.mac-tally-lamp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(defaults.data(forKey: ResourceStore.key) == nil)
        #expect(ResourceStore.load(defaults) == Resource.defaults)
        #expect(defaults.data(forKey: ResourceStore.key) != nil)

        var edited = Resource.defaults.filter { $0.key != "e-reader" }
        edited[0].holdLimitMinutes = nil
        ResourceStore.save(edited, to: defaults)
        #expect(ResourceStore.load(defaults) == edited)
    }

    @Test func aListSavedBeforeSymbolsGetsThem() throws {
        // A list as an earlier version wrote it, with no symbol on any resource.
        let old = Data("""
            [{"key":"screen","name":"Screen","covers":"a","shows":"red","holdLimitMinutes":10},
             {"key":"pixel-phone","name":"Pixel phone","covers":"b","shows":"white"},
             {"key":"studio-speakers","name":"Studio speakers","covers":"c","shows":"orange","holdLimitMinutes":5}]
            """.utf8)
        let list = try JSONDecoder().decode([Resource].self, from: old)
        #expect(list.map(\.symbol) == ["display", "smartphone", Resource.fallbackSymbol])
        #expect(list[1].holdLimitMinutes == nil)
    }

    @Test func aSymbolIsSavedAndReadBack() throws {
        var resource = Resource(key: "studio-speakers", name: "Studio speakers", covers: "", shows: .red, holdLimitMinutes: 10)
        #expect(resource.symbol == Resource.fallbackSymbol)
        resource.symbol = "hifispeaker.fill"
        let read = try JSONDecoder().decode(Resource.self, from: JSONEncoder().encode(resource))
        #expect(read == resource)
    }

    @Test func eachDefaultHasItsOwnSymbol() {
        let symbols = Resource.defaults.map(\.symbol)
        #expect(Set(symbols).count == symbols.count)
        #expect(!symbols.contains(Resource.fallbackSymbol))
        #expect(Resource.defaultSymbol(forKey: "browser") == "globe")
        #expect(Resource.defaultSymbol(forKey: "not-a-default") == Resource.fallbackSymbol)
    }

    @Test func everySymbolShippedExists() {
        for symbol in Resource.defaults.map(\.symbol) + [Resource.fallbackSymbol] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
        }
    }

    @Test func theLoudestLookSortsFirst() {
        #expect([ResourceLook.white, .red, .orange].min() == .red)
    }
}

@Suite struct AgentIdentityTests {
    @Test(arguments: [
        ("/Users/rchen/dev/acme-web", "acme-web"),
        ("/Users/rchen/dev/acme-web/.wt/wt-03", "acme-web (wt-03)"),
        ("/Users/rchen/dev/acme-web/.wt/wt-03/Sources", "acme-web (wt-03)"),
        ("/Users/rchen/dev/tau/.claude/worktrees/fix-x", "tau (fix-x)"),
        ("/Users/rchen/dev/acme-web/Sources/", "Sources"),
        ("/", "agent"),
        ("", "agent"),
    ])
    func namesComeFromTheFolder(folder: String, name: String) {
        #expect(AgentIdentity.name(forFolder: folder) == name)
    }

    @Test func noFolderIsAnAgent() {
        #expect(AgentIdentity.name(forFolder: nil) == "agent")
    }
}

@Suite struct TimeFormatTests {
    @Test(arguments: [
        (0, "0 s"), (44.6, "45 s"), (60, "1 min"), (59 * 60 + 59, "59 min"), (3600, "1 h"), (3900, "1 h 5 min"), (-5, "0 s"),
    ] as [(Double, String)])
    func durations(seconds: Double, text: String) {
        #expect(TimeFormat.duration(seconds) == text)
    }
}

@Suite struct LampWireTests {
    @Test func messagesSurviveTheTrip() throws {
        let hello = LampMessage(
            id: 7, kind: .hello,
            identity: AgentIdentity(name: "acme-web", client: "claude-code 2.1.0", folder: "/tmp/a", processID: 42))
        let line = try LampWire.encode(hello)
        #expect(!line.contains("\n"))
        #expect(try LampWire.decode(LampMessage.self, from: line) == hello)
        for message in [LampMessage.request(screen, purpose: "a", wait: false), .leave(browser), .status(), .status(phone)] {
            #expect(try LampWire.decode(LampMessage.self, from: LampWire.encode(message)) == message)
        }
    }

    @Test func theRequestLineNamesTheResource() throws {
        var request = LampMessage.request(phone, purpose: "install", wait: true)
        request.id = 2
        #expect(try LampWire.encode(request) == #"{"id":2,"kind":"request","purpose":"install","resource":"pixel-phone","wait":true}"#)
        #expect(try LampWire.encode(LampMessage.status()) == #"{"id":0,"kind":"status"}"#)
    }

    @Test func repliesSurviveTheTrip() throws {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        claims.request(web, resource: screen, purpose: "two\nlines", wait: true, now: now)
        claims.setDoNotDisturb(true, for: screen, now: now)
        let reply = LampReply(
            id: 3, outcome: .granted, status: claims.status(of: screen, for: web), statuses: claims.statuses(for: web),
            notices: [ResourceNotice(resource: screen, notice: .askedToFinish)], unknownResource: "printer")
        let line = try LampWire.encode(reply)
        #expect(!line.contains("\n"))
        #expect(try LampWire.decode(LampReply.self, from: line) == reply)
    }

    @Test func aPartyLeavesOutWhatIsNotSet() throws {
        let party = ResourceStatus.Party(name: "acme-web", isOperator: false, purpose: nil, since: Date(timeIntervalSince1970: 0), isYou: true)
        #expect(try LampWire.encode(party) == #"{"isOperator":false,"isYou":true,"name":"acme-web","since":0}"#)
    }
}
