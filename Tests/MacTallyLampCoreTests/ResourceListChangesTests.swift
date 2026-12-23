import Foundation
import Testing
@testable import MacTallyLampCore

/// Agents and scripts change the list through the running app, and the person at the Mac wins.
@Suite struct ResourceListChangesTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func two() -> (ResourceClaims, ConnectionID, ConnectionID) {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web (wt-02)"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        return (claims, web, docs)
    }

    let vm = ResourceChange(name: "Mac VM 1", covers: "The macOS virtual machine in slot 1.")

    @Test func anAgentAddsAResourceWithItsNameAndTheDefaults() throws {
        var (claims, web, _) = two()
        let added = try claims.addResource("mac-vm-1", vm, by: web, now: at(0)).get()
        #expect(claims.resources.last == added)
        #expect(added.shows == .white)
        #expect(added.holdLimitMinutes == ResourceLimits.defaultHoldLimitMinutes)
        #expect(added.symbol == Resource.fallbackSymbol)
        #expect(added.lastChange == ResourceChangeRecord(by: "acme-web (wt-02)", at: at(0), added: true))
        #expect(claims.resolve("mac-vm-1") == added)
    }

    @Test func addingChecksTheShortNameAndTheFields() {
        var (claims, web, _) = two()
        func reason(_ key: String, _ change: ResourceChange) -> ListRefusal.Reason? {
            if case .failure(let refusal) = claims.addResource(key, change, by: web, now: at(0)) { return refusal.reason }
            return nil
        }
        #expect(reason("Mac VM", vm) == .invalidShortName)
        #expect(reason("mac--vm", vm) == .invalidShortName)
        #expect(reason("-vm", vm) == .invalidShortName)
        #expect(reason(String(repeating: "a", count: 33), vm) == .invalidShortName)
        #expect(reason("screen", vm) == .shortNameTaken)
        #expect(reason("mac-vm-1", ResourceChange(covers: "x")) == .missingName)
        #expect(reason("mac-vm-1", ResourceChange(name: "  ", covers: "x")) == .missingName)
        #expect(reason("mac-vm-1", ResourceChange(name: "Mac VM 1")) == .missingCovers)
        var long = vm
        long.name = String(repeating: "n", count: 41)
        #expect(reason("mac-vm-1", long) == .tooLong)
        var symbol = vm
        symbol.symbol = "not.a.symbol"
        #expect(reason("mac-vm-1", symbol) == .unknownSymbol)
        var limit = vm
        limit.holdLimitMinutes = 2000
        #expect(reason("mac-vm-1", limit) == .invalidHoldLimit)
        var advised = vm
        advised.advisedHolders = 4
        #expect(reason("mac-vm-1", advised) == .invalidAdvisedHolders)
        advised.shared = true
        #expect(reason("mac-vm-1", advised) == nil)
        #expect(claims.resource("mac-vm-1")?.advisedHolders == 4)
        #expect(claims.resources.count == Resource.defaults.count + 1)
    }

    @Test func theListHasALimit() {
        var (claims, web, _) = two()
        for number in claims.resources.count..<ResourceLimits.listSize {
            _ = claims.addResource("slot-\(number)", vm, by: web, now: at(0))
        }
        #expect(claims.resources.count == ResourceLimits.listSize)
        guard case .failure(let refusal) = claims.addResource("one-more", vm, by: web, now: at(0)) else {
            Issue.record("added past the limit")
            return
        }
        #expect(refusal.reason == .listFull)
    }

    @Test func anEditChangesOnlyTheFieldsGivenAndKeepsTheHolds() throws {
        var (claims, web, docs) = two()
        claims.request(docs, resource: browser, purpose: "check the docs", wait: true, now: at(0))
        let edited = try claims.editResource(
            browser, ResourceChange(covers: "Chrome, driven through its extension.", holdLimitMinutes: 0), by: web, now: at(1)).get()
        #expect(edited.name == "Browser")
        #expect(edited.covers == "Chrome, driven through its extension.")
        #expect(edited.holdLimitMinutes == nil)
        #expect(edited.lastChange == ResourceChangeRecord(by: "acme-web (wt-02)", at: at(1)))
        #expect(claims.turn(browser).holdingSession == claims[docs])
        #expect(claims.takeNotices(for: docs).isEmpty)
    }

    @Test func anEditWithNothingInItIsRefusedAndOneThatChangesNothingIsNotRecorded() throws {
        var (claims, web, _) = two()
        guard case .failure(let refusal) = claims.editResource(browser, ResourceChange(), by: web, now: at(0)) else {
            Issue.record("an empty edit went through")
            return
        }
        #expect(refusal.reason == .nothingToChange)
        let same = try claims.editResource(browser, ResourceChange(name: "Browser"), by: web, now: at(0)).get()
        #expect(same.lastChange == nil)
    }

    @Test func aNewShortNameIsRefusedWhileSomeoneElseHoldsOrWaits() {
        var (claims, web, docs) = two()
        claims.request(docs, resource: browser, purpose: "check the docs", wait: true, now: at(0))
        guard case .failure(let refusal) = claims.editResource(browser, ResourceChange(key: "chrome"), by: web, now: at(1)) else {
            Issue.record("renamed while held")
            return
        }
        #expect(refusal == ListRefusal(.inUse, detail: browser, holders: ["docs-site"], waiting: []))
        #expect(claims.resource(browser) != nil)

        // Waiting counts too.
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(1))
        guard case .failure(let waiting) = claims.editResource(browser, ResourceChange(key: "chrome"), by: docs, now: at(2)) else {
            Issue.record("renamed while someone waits")
            return
        }
        #expect(waiting.waiting == ["acme-web (wt-02)"])
    }

    @Test func theSessionsOwnHoldCarriesOverToTheNewShortName() throws {
        var (claims, web, _) = two()
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        _ = try claims.editResource(browser, ResourceChange(key: "chrome"), by: web, now: at(1)).get()
        #expect(claims.resource(browser) == nil)
        #expect(claims.turn("chrome").holdingSession == claims[web])
        #expect(claims.resolve(browser)?.key == "chrome")
        claims.leave(web, resource: "chrome", now: at(2))
        #expect(claims.turn("chrome").isIdle)
    }

    @Test func thePersonAtTheMacIsSomeoneElse() {
        var (claims, web, _) = two()
        claims.setDoNotDisturb(true, for: screen, now: at(0))
        guard case .failure(let refusal) = claims.removeResource(screen, by: web, now: at(1)) else {
            Issue.record("removed what the person holds")
            return
        }
        #expect(refusal.holders == [ResourceStatus.operatorName])
    }

    @Test func removingIsRefusedWhileSomeoneElseHoldsItAndQuietForOnesOwnHold() throws {
        var (claims, web, docs) = two()
        claims.request(docs, resource: phone, purpose: "sync", wait: true, now: at(0))
        guard case .failure(let refusal) = claims.removeResource(phone, by: web, now: at(1)) else {
            Issue.record("removed what another holds")
            return
        }
        #expect(refusal.reason == .inUse)
        #expect(refusal.holders == ["docs-site"])

        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(1))
        let removed = try claims.removeResource(browser, by: web, now: at(2)).get()
        #expect(removed.key == browser)
        #expect(claims.resource(browser) == nil)
        #expect(claims.takeNotices(for: web).isEmpty)
    }

    @Test func thePersonsNewShortNameCarriesTheHoldersAndLineOver() {
        var (claims, web, docs) = two()
        claims.request(web, resource: browser, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: browser, purpose: "b", wait: true, now: at(1))
        var list = claims.resources
        list[2].key = "chrome"
        claims.setResources(list, renamed: [browser: "chrome"], now: at(2))
        #expect(claims.turn("chrome").holdingSession == claims[web])
        #expect(claims.turn("chrome").position(of: claims[docs]) == 1)
        #expect(claims.takeNotices(for: web).isEmpty)
        #expect(claims.resolve("browser")?.key == "chrome")

        // Changed again, the first short name still reaches it, and a new resource that takes
        // the first short name is itself.
        list[2].key = "web-browser"
        claims.setResources(list, renamed: ["chrome": "web-browser"], now: at(3))
        #expect(claims.resolve("browser")?.key == "web-browser")
        let fresh = Resource(key: browser, name: "Other browser", covers: "x", shows: .white, holdLimitMinutes: nil)
        claims.setResources(list + [fresh], now: at(4))
        #expect(claims.resolve("browser") == fresh)
        #expect(claims.formerKeys[browser] == nil)
    }

    @Test func aRecordSurvivesTheStoreAndAnOlderListReadsWithoutOne() throws {
        let record = ResourceChangeRecord(by: "acme-web (wt-02)", at: at(0), added: true)
        var resource = Resource.defaults[2]
        resource.lastChange = record
        let data = try JSONEncoder().encode([resource])
        #expect(ResourceStore.decode(data) == [resource])
        let older = #"[{"key":"printer","name":"Printer","covers":"x","shows":"white"}]"#
        #expect(ResourceStore.decode(Data(older.utf8))?.first?.lastChange == nil)
        // Over the wire too, with its own date format.
        let line = try LampWire.encode(resource)
        #expect(try LampWire.decode(Resource.self, from: line) == resource)
    }

    @Test func aListWrittenAsAStringIsRead() throws {
        let suite = "dev.lubelski.mac-tally-lamp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(#"[{"key":"mac-vm-1","name":"Mac VM 1","covers":"x","shows":"white"}]"#, forKey: ResourceStore.key)
        #expect(ResourceStore.stored(defaults)?.map(\.key) == ["mac-vm-1"])
        #expect(ResourceStore.load(defaults).map(\.key) == ["mac-vm-1"])
    }

    @Test func aReasonFromANewerAppReadsAsOther() throws {
        let refusal = try LampWire.decode(ListRefusal.self, from: #"{"reason":"somethingNew"}"#)
        #expect(refusal.reason == .other)
    }
}

/// The service saves every change to the list, whoever made it, and takes one made outside it.
@MainActor
@Suite struct LampServiceListTests {
    @Test func everyChangeToTheListIsHandedOnToKeep() {
        let service = LampService()
        var kept: [[Resource]] = []
        service.onListChange = { kept.append($0) }
        let web = service.connect(AgentIdentity(name: "acme-web"))

        let added = service.handle(.add("mac-vm-1", ResourceChange(name: "Mac VM 1", covers: "Slot 1.")), from: web)
        #expect(added.changed?.key == "mac-vm-1")
        #expect(added.status?.resource.key == "mac-vm-1")
        #expect(kept.count == 1)

        let refused = service.handle(.add("mac-vm-1", ResourceChange(name: "Mac VM 1", covers: "Slot 1.")), from: web)
        #expect(refused.refusal?.reason == .shortNameTaken)
        #expect(kept.count == 1)

        _ = service.handle(.edit("mac-vm-1", ResourceChange(shows: .orange)), from: web)
        #expect(kept.last?.last?.shows == .orange)

        _ = service.handle(.request("sound", purpose: "", wait: true), from: web)
        #expect(kept.count == 2)

        let removed = service.handle(.remove("mac-vm-1"), from: web)
        #expect(removed.changed?.key == "mac-vm-1")
        #expect(kept.count == 3)

        service.setResources(service.claims.resources.filter { $0.key != "e-reader" })
        #expect(kept.count == 4)

        // A list read back from the store is not written again.
        service.reloadResources(Resource.defaults)
        #expect(kept.count == 4)
        #expect(service.claims.resources == Resource.defaults)
    }

    @Test func anEditOrRemovalOfAnUnknownNameNamesTheList() {
        let service = LampService()
        let web = service.connect(AgentIdentity(name: "acme-web"))
        let reply = service.handle(.remove("printer"), from: web)
        #expect(reply.unknownResource == "printer")
        #expect(reply.statuses?.count == Resource.defaults.count)
    }

    @Test func aRefusalCarriesTheResourcesStatus() {
        let service = LampService()
        let web = service.connect(AgentIdentity(name: "acme-web"))
        let docs = service.connect(AgentIdentity(name: "docs-site"))
        _ = service.handle(.request(screen, purpose: "", wait: true), from: docs)
        let reply = service.handle(.remove(screen), from: web)
        #expect(reply.refusal?.reason == .inUse)
        #expect(reply.status?.holder?.name == "docs-site")
        #expect(service.claims.resource(screen) != nil)
    }

    @Test func aMessageKindTheAppDoesNotKnowIsAnErrorWithIDZero() throws {
        // What an app from before these kinds answers, which the helper takes as the answer.
        #expect(throws: (any Error).self) {
            try LampWire.decode(LampMessage.self, from: #"{"id":3,"kind":"somethingNewer"}"#)
        }
    }
}
