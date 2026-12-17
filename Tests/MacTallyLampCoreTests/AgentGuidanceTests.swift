import Foundation
import Testing
@testable import MacTallyLampCore

@Suite struct AgentGuidanceTests {
    @Test func theTextIsItsThreePartsInOrder() {
        let text = AgentGuidance.text(resources: Resource.defaults)
        #expect(text == [AgentGuidance.about, AgentGuidance.resourcesText(Resource.defaults), AgentGuidance.rulesText].joined(separator: "\n\n"))
        #expect(text.hasPrefix(AgentGuidance.about + "\n\n" + AgentGuidance.resourcesHeading + "\n- `screen` (Screen): The screen, keyboard, and mouse"))
        #expect(text.hasSuffix(AgentGuidance.rules.last!))
    }

    @Test func eachResourceSaysWhatItCoversAndItsLimit() {
        let lines = AgentGuidance.resourcesText(Resource.defaults).split(separator: "\n").map(String.init)
        #expect(lines.count == 6)
        #expect(lines[3] == "- `browser` (Browser): The shared browser window agents drive, such as Chrome through its extension: opening tabs, clicking, and typing in it. While others wait, an agent keeps it for 10 min.")
        #expect(lines[5].hasSuffix("No limit: an agent keeps it until it lets go."))
    }

    @Test func aResourceWithNoLineSaysOnlyItsLimit() {
        let bare = Resource(key: "printer", name: "Printer", covers: "  ", shows: .white, holdLimitMinutes: 60)
        #expect(AgentGuidance.entry(bare) == "While others wait, an agent keeps it for 1 h.")
    }

    @Test func anEmptyListSaysToAsk() {
        #expect(AgentGuidance.resourcesText([]) == AgentGuidance.emptyList)
    }

    @Test func theRulesAskFirstWithoutListingFirst() {
        #expect(AgentGuidance.rules.first!.hasPrefix("Call request_resource"))
        #expect(AgentGuidance.rules.first!.contains("Its answer says who holds it now."))
        #expect(AgentGuidance.rulesText.split(separator: "\n").count == AgentGuidance.rules.count + 1)
    }

    @Test func theStoredListIsReadWithoutWritingTheDefaults() throws {
        let suite = "dev.lubelski.mac-tally-lamp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(ResourceStore.stored(defaults) == nil)
        #expect(defaults.data(forKey: ResourceStore.key) == nil)
        let list = [Resource.defaults[1]]
        ResourceStore.save(list, to: defaults)
        #expect(ResourceStore.stored(defaults) == list)
    }
}
