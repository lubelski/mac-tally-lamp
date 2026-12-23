import Foundation

/// What an agent reads when it connects: the MCP server sends it as its instructions, and
/// Settings, Guidance shows it. Both build it here, so the pane shows exactly what agents get.
///
/// It has three parts: a paragraph about sharing, the resources on this Mac as the Resources
/// list has them, and the rules. Only the middle part changes, with the list.
public enum AgentGuidance {
    /// The opening paragraph.
    public static let about = "This Mac has things several agents and the person at the Mac take turns with. Most can be used by one party at a time, and a shared one by several at once. Tally Lamp keeps track of who is using each one."

    public static let resourcesHeading = "Resources on this Mac, by the short name you pass:"

    /// Said in place of the list when it is empty.
    public static let emptyList = "The person at the Mac has listed no resources, so there is nothing to ask for. Ask them before you use the screen or anything else shared."

    public static let rulesHeading = "Rules:"

    public static let rules: [String] = [
        "Call request_resource with the short name before you use a resource. Its answer says who holds it now. For `screen`, that is before anything that takes the screen or focus: clicking, typing, opening, activating, or moving apps and windows, and driving the interface with tools such as computer use or Peekaboo. Reading files, running commands that open nothing, and capturing the whole screen do not need it.",
        "Use a resource only while you hold it. Call release_resource as soon as you finish, even if the work failed.",
        "When someone else holds a one-at-a-time resource, wait in line or do other work first. Never use one someone else holds.",
        "A shared resource goes to every agent that asks, at once. Still request it before you use it and release it after, so the person at the Mac sees how many use it. Past its advised number the answer says how many hold it, and you still get it.",
        "While others wait, your hold lapses after the resource's limit. During long work, call request_resource again to renew it.",
        "When the person at the Mac asks you to finish with a resource, wrap up and release it soon. They can take it from you.",
        "Waiting for one resource while you hold another can leave two agents each waiting for the other. If a wait runs long, let go of what you hold and ask again later.",
        "When something agents take turns with is missing from the list, add it with add_resource. Change one with edit_resource, or take one that is gone off with remove_resource. The person at the Mac sees each change with your name. You cannot remove a resource, or change its short name, while someone else holds it or waits for it.",
        "The list above is as it was when you connected. The person at the Mac and other agents can change it, so call list_resources for a fresh copy with who holds each now.",
    ]

    /// How long an agent keeps a resource while others wait, as a sentence.
    public static func holdLimit(_ resource: Resource) -> String {
        guard let limit = resource.holdLimit else { return "No limit: an agent keeps it until it lets go." }
        return "While others wait, an agent keeps it for \(TimeFormat.duration(limit))."
    }

    /// Whether several agents may hold it, as a sentence. Nil for a one-at-a-time resource, the
    /// usual kind.
    public static func sharing(_ resource: Resource) -> String? {
        guard resource.shared else { return nil }
        guard let advised = resource.advisedHolders else { return "Shared: several agents may hold it at once." }
        return "Shared: several agents may hold it at once, and \(advised) at a time is advised."
    }

    /// One resource's line, after its short name: what holding it covers, whether it is shared,
    /// then its hold limit.
    public static func entry(_ resource: Resource) -> String {
        let covers = resource.covers.trimmingCharacters(in: .whitespacesAndNewlines)
        return [covers.isEmpty ? nil : covers, sharing(resource), holdLimit(resource)].compactMap(\.self).joined(separator: " ")
    }

    /// The resources part, as the server sends it.
    public static func resourcesText(_ resources: [Resource]) -> String {
        guard !resources.isEmpty else { return emptyList }
        let rows = resources.map { "- `\($0.key)` (\($0.name)): \(entry($0))" }
        return ([resourcesHeading] + rows).joined(separator: "\n")
    }

    /// The rules part, as the server sends it.
    public static var rulesText: String {
        ([rulesHeading] + rules.map { "- \($0)" }).joined(separator: "\n")
    }

    /// The whole text, as the server sends it.
    public static func text(resources: [Resource]) -> String {
        [about, resourcesText(resources), rulesText].joined(separator: "\n\n")
    }
}
