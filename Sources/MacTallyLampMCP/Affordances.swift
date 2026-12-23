import Foundation

/// One thing an agent or a script can do with Tally Lamp, and how the MCP server and
/// `mac-tally-lamp-ctl` each offer it. The MCP tools and the command's verbs are both read from
/// `Affordances.all`, and a test fails when either offers something the table does not, so the
/// two keep the same affordances.
public struct Affordance: Sendable, Equatable {
    /// How the MCP server offers it.
    public enum MCPForm: Sendable, Equatable {
        /// A tool by this name.
        case tool(String)
        /// The server's instructions, which an agent reads when it connects.
        case instructions
    }

    /// How `mac-tally-lamp-ctl` offers it.
    public enum CommandForm: Sendable, Equatable {
        /// A verb by this name.
        case verb(String)
        /// Part of another verb, for the reason given.
        case partOf(String, because: String)
    }

    /// What it does, in a few words.
    public var summary: String
    public var mcp: MCPForm
    public var command: CommandForm

    /// The MCP tool's name, when it is one.
    public var toolName: String? {
        if case .tool(let name) = mcp { return name }
        return nil
    }

    /// The command's verb, when it is one of its own. A verb may be two words, such as
    /// `resource add`.
    public var verb: String? {
        if case .verb(let name) = command { return name }
        return nil
    }
}

/// The affordances, in the order the command's usage lists them.
public enum Affordances {
    public static let list = Affordance(
        summary: "Lists the resources by short name: what each covers, whether it is shared, its hold limit, and who has it now.",
        mcp: .tool("list_resources"), command: .verb("list"))

    public static let request = Affordance(
        summary: "Gets a resource, waiting in line while someone else holds a one-at-a-time one.",
        mcp: .tool("request_resource"), command: .verb("hold"))

    public static let release = Affordance(
        summary: "Gives a resource back, or leaves its line.",
        mcp: .tool("release_resource"),
        command: .partOf("hold", because: "a hold lasts only as long as its connection, so hold lets go when its command exits"))

    public static let status = Affordance(
        summary: "Says who holds and waits for one resource, or every one. Changes nothing.",
        mcp: .tool("resource_status"), command: .verb("status"))

    public static let guidance = Affordance(
        summary: "Prints what an agent reads when it connects: the resources and the rules.",
        mcp: .instructions, command: .verb("guidance"))

    public static let add = Affordance(
        summary: "Adds a resource to the list, which the person at the Mac sees at once with who added it.",
        mcp: .tool("add_resource"), command: .verb("resource add"))

    public static let edit = Affordance(
        summary: "Changes some fields of a resource and keeps the rest. Its short name cannot change while someone else holds it or waits for it.",
        mcp: .tool("edit_resource"), command: .verb("resource edit"))

    public static let remove = Affordance(
        summary: "Takes a resource off the list, unless someone else holds it or waits for it.",
        mcp: .tool("remove_resource"), command: .verb("resource remove"))

    public static let all: [Affordance] = [list, request, release, status, guidance, add, edit, remove]

    /// The MCP tools' names, in table order.
    public static var toolNames: [String] { all.compactMap(\.toolName) }

    /// The command's verbs, in table order.
    public static var verbs: [String] { all.compactMap(\.verb) }
}
