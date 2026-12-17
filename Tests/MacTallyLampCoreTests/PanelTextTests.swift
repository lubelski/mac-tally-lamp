import AppKit
import Foundation
import Testing
@testable import MacTallyLampCore

/// The words in the menu panel and Settings, and what the menu bar item shows.
@Suite struct PanelTextTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
    /// A fixed clock face, so the test does not depend on where it runs.
    let time: Date.FormatStyle = {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: "UTC")!
        style.locale = Locale(identifier: "en_US")
        return style
    }()

    func line(_ claims: ResourceClaims, _ key: String, now: Date) -> String {
        PanelText.statusLine(claims.status(of: key, for: nil)!, now: now, timeFormat: time)
    }

    @Test func aFreeResourceSaysSo() {
        #expect(line(ResourceClaims(), screen, now: at(0)) == "Free")
    }

    @Test func anAgentsHoldSaysWhoForHowLongAndWhoWaits() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web (wt-02)"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        let api = claims.connect(AgentIdentity(name: "acme-api"))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        #expect(line(claims, screen, now: at(4)) == "acme-web (wt-02) · 4 min")
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        #expect(line(claims, screen, now: at(4)) == "acme-web (wt-02) · 4 min · docs-site is waiting")
        claims.request(api, resource: screen, purpose: "c", wait: true, now: at(2))
        #expect(line(claims, screen, now: at(4)) == "acme-web (wt-02) · 4 min · 2 waiting")
    }

    @Test func doNotDisturbSaysSince() {
        var claims = ResourceClaims()
        // 1_800_000_000 is 8:00 AM UTC. The clock face may put a narrow space before AM.
        claims.setDoNotDisturb(true, for: screen, now: at(2))
        let text = line(claims, screen, now: at(14)).replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(text == "Do Not Disturb since 8:02 AM")
    }

    @Test func askedToFinishSaysHowLongAgo() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        let docs = claims.connect(AgentIdentity(name: "docs-site"))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: at(0))
        claims.request(docs, resource: screen, purpose: "b", wait: true, now: at(1))
        claims.setDoNotDisturb(true, for: screen, now: at(10))
        // The person is first in line, but is not counted among those waiting.
        #expect(line(claims, screen, now: at(10 + 20.0 / 60)) == "Asked acme-web to finish · 20 s ago · docs-site is waiting")
    }

    @Test func sessionsSayWhatTheyHaveAndWaitFor() {
        #expect(PanelText.sessionRole(holds: [], waitsFor: []) == "Connected")
        #expect(PanelText.sessionRole(holds: ["Screen"], waitsFor: []) == "Has Screen")
        #expect(PanelText.sessionRole(holds: ["Browser"], waitsFor: ["Screen"]) == "Has Browser · waiting for Screen")
        #expect(PanelText.sessionRole(holds: [], waitsFor: ["Screen", "Sound"]) == "Waiting for Screen, Sound")
    }

    @Test func holdLimits() {
        #expect(PanelText.holdLimit(nil) == "No limit")
        #expect(PanelText.holdLimit(1) == "1 minute")
        #expect(PanelText.holdLimit(10) == "10 minutes")
        #expect(Resource.holdLimitChoices.contains(10) && Resource.holdLimitChoices.contains(nil))
    }
}

@Suite struct ResourceEditingTests {
    @Test(arguments: [
        ("Pixel phone", "pixel-phone"), ("E-reader", "e-reader"), ("Studio  speakers!", "studio-speakers"),
        ("Café TV", "cafe-tv"), ("  ", ""), ("4K monitor", "4k-monitor"),
    ])
    func shortNamesComeFromTheName(name: String, key: String) {
        #expect(Resource.suggestedKey(for: name) == key)
        #expect(key.isEmpty || Resource.isValidKey(key))
    }

    @Test func aResourceNeedsANameAndAFreeValidShortName() {
        let list = Resource.defaults
        var browser = list[2]
        #expect(browser.problem(in: list, replacing: "browser") == nil, "keeping its own short name is fine")
        browser.key = "screen"
        #expect(browser.problem(in: list, replacing: "browser") == "Another resource already has the short name screen.")
        browser.key = "Web Browser"
        #expect(browser.problem(in: list, replacing: "browser")?.hasPrefix("The short name takes") == true)
        browser.key = "web-browser"
        browser.name = " "
        #expect(browser.problem(in: list, replacing: "browser") == "Give it a name.")
        let fresh = Resource(key: "browser", name: "Browser", covers: "", shows: .orange, holdLimitMinutes: 10)
        #expect(fresh.problem(in: list, replacing: nil) != nil, "a new one may not take a short name in use")
    }
}

@Suite struct ResourceRowTests {
    @Test func theGreyLineGivesTheShortNameAndTheLimit() {
        #expect(Resource.defaults[2].settingsDetail == "browser · an agent keeps it 10 minutes while others wait")
        #expect(Resource.defaults[3].settingsDetail == "pixel-phone · no hold limit")
    }

    @Test func theBadgeSymbolsOnOfferExistAndKeepAnOddOne() {
        let choices = Resource.symbolChoices
        #expect(Set(choices).count == choices.count)
        #expect(Array(choices.prefix(6)) == ["display", "speaker.wave.2.fill", "globe", "smartphone", "book.closed", "circle.fill"])
        for symbol in choices {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
        }
        #expect(Resource.symbolChoices(keeping: "globe") == choices)
        #expect(Resource.symbolChoices(keeping: "star.fill").last == "star.fill")
    }

        @Test func aDuplicateGetsAFreshShortName() {
        var list = Resource.defaults
        let first = list[2].duplicate(in: list)
        #expect(first.name == "Browser copy")
        #expect(first.key == "browser-copy")
        #expect(first.covers == list[2].covers)
        #expect(first.problem(in: list, replacing: nil) == nil)
        list.append(first)
        #expect(list[2].duplicate(in: list).key == "browser-copy-2")
    }
}

@Suite struct MenuBarMarkTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aBadgePerAgentHoldInListOrder() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web (wt-02)"))
        let pxos = claims.connect(AgentIdentity(name: "PxOS"))
        #expect(MenuBarMark(claims, socketFailed: false) == .nothingHeld)
        #expect(MenuBarMark.description(claims, socketFailed: false) == "Tally Lamp: no agent holds anything")
        claims.request(pxos, resource: "pixel-phone", purpose: "a", wait: true, now: now)
        claims.request(web, resource: "browser", purpose: "a", wait: true, now: now)
        #expect(MenuBarMark(claims, socketFailed: false) == .held([
            MenuBarBadge(key: "browser", symbol: "globe", look: .orange, holder: "acme-web (wt-02)"),
            MenuBarBadge(key: "pixel-phone", symbol: "smartphone", look: .white, holder: "PxOS"),
        ]))
        #expect(MenuBarMark.description(claims, socketFailed: false) == "Tally Lamp: agents hold Browser, Pixel phone")
    }

    @Test func aRenamedSessionsBadgeCarriesItsNewName() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: now)
        claims.identify(web, as: AgentIdentity(name: "PxOS"))
        guard case .held(let badges) = MenuBarMark(claims, socketFailed: false) else {
            Issue.record("expected a badge")
            return
        }
        #expect(badges.map(\.holder) == ["PxOS"])
    }

    @Test func whatThePersonHoldsMakesNoBadge() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        claims.setDoNotDisturb(true, for: screen, now: now)
        claims.request(web, resource: "sound", purpose: "a", wait: true, now: now)
        guard case .held(let badges) = MenuBarMark(claims, socketFailed: false) else {
            Issue.record("expected a badge")
            return
        }
        #expect(badges.map(\.key) == ["sound"])
    }

    @Test func whatThePersonHoldsDoesNotColourIt() {
        var claims = ResourceClaims()
        claims.setDoNotDisturbForAll(true, now: now)
        #expect(MenuBarMark(claims, socketFailed: false) == .nothingHeld)
    }

    @Test func aFailedSocketHasItsOwnMark() {
        var claims = ResourceClaims()
        let web = claims.connect(AgentIdentity(name: "acme-web"))
        claims.request(web, resource: screen, purpose: "a", wait: true, now: now)
        #expect(MenuBarMark(claims, socketFailed: true) == .unreachable)
        #expect(MenuBarMark.description(claims, socketFailed: true) == "Tally Lamp: agents cannot reach it")
    }
}
