import Foundation
import MacTallyLampCore
import MacTallyLampMCP

/// What `mac-tally-lamp-ctl` was asked to do, read from its arguments.
public struct ControlInvocation: Equatable, Sendable {
    public enum Command: Equatable, Sendable {
        /// Hold a resource while a command runs.
        case hold(HoldOptions)
        /// Print the resources, with what each covers and who has it.
        case list
        /// Print who holds and waits for one resource, or every one when nil.
        case status(String?)
        /// Print what an agent reads when it connects.
        case guidance
        /// Add a resource with this short name.
        case addResource(String, ResourceChange)
        /// Change some fields of the resource with this name.
        case editResource(String, ResourceChange)
        /// Take the resource with this name off the list.
        case removeResource(String)
        case help
    }

    public var command: Command
    /// The folder after `--data-folder`, for an app started with the same one.
    public var dataFolder: URL?
    /// The session key after `--session`, which joins this run to that session.
    public var session: String?
    /// For the `resource` verbs: how to show the session, after `--as`. `hold` keeps its own in
    /// `HoldOptions`.
    public var name: String?

    public init(command: Command, dataFolder: URL? = nil, session: String? = nil, name: String? = nil) {
        self.command = command
        self.dataFolder = dataFolder
        self.session = session
        self.name = name
    }
}

public struct HoldOptions: Equatable, Sendable {
    /// The resource's short name.
    public var resource: String
    /// How to show the holder, in place of the working folder's name.
    public var name: String?
    /// What the command does with the resource. The person at the Mac sees it.
    public var purpose: String
    /// How long to wait in line, in seconds. 0 asks without waiting.
    public var wait: Int
    /// The command and its arguments.
    public var command: [String]

    public init(resource: String, name: String? = nil, purpose: String = "", wait: Int = ControlArguments.defaultWait, command: [String]) {
        self.resource = resource
        self.name = name
        self.purpose = purpose
        self.wait = wait
        self.command = command
    }
}

/// The arguments were wrong. The message says how.
public struct UsageError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The exit codes `mac-tally-lamp-ctl` uses for itself, from `sysexits.h`. Otherwise `hold`
/// exits with its command's code.
public enum ControlExit {
    /// The arguments were wrong, or the resource is not on the list.
    public static let usage: Int32 = 64
    /// Tally Lamp is not running, or could not be reached.
    public static let unavailable: Int32 = 69
    /// The resource was not free in time, so the command did not run. For a change to the
    /// list, someone else holds the resource or waits for it, so it cannot change now.
    public static let notHeld: Int32 = 75
    /// A change to the list was not valid, such as a short name that is taken.
    public static let invalid: Int32 = 65
    /// The command could not be started, as a shell says when it is not found.
    public static let cannotRun: Int32 = 127
}

/// Reads `mac-tally-lamp-ctl`'s arguments.
public enum ControlArguments {
    /// How long `hold` waits in line when not told, the same as `request_resource`.
    public static let defaultWait = 300

    /// The option that names the session explicitly.
    public static let sessionArgument = "--session"

    /// The usage text. Each verb's line comes from `Affordances`, as the MCP tools do.
    public static var usage: String {
        func line(_ verb: String, _ text: String) -> String {
            "  " + verb.padding(toLength: 17, withPad: " ", startingAt: 0) + text
        }
        let verbs = Affordances.all.compactMap { affordance -> String? in
            switch affordance.command {
            case .verb(let verb): line(verb, affordance.summary)
            case .partOf(let verb, let because): line("", "\(verb) also \(affordance.summary.prefix(1).lowercased() + affordance.summary.dropFirst().dropLast()): \(because).")
            }
        }
        return """
            Usage:
              mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command> [<argument> ...]
              mac-tally-lamp-ctl list
              mac-tally-lamp-ctl status [<resource>]
              mac-tally-lamp-ctl guidance
              mac-tally-lamp-ctl resource add <short-name> --name <text> --covers <text> [<field> ...]
              mac-tally-lamp-ctl resource edit <short-name> [--short-name <new>] [<field> ...]
              mac-tally-lamp-ctl resource remove <short-name>

            \(verbs.joined(separator: "\n"))

            hold runs the command once it holds the resource, and exits with the command's code.
              --as        How to show the session. Defaults to the working folder's name.
              --purpose   What the command does with the resource. The person at the Mac sees it.
              --wait      How long to wait in line, in seconds. Defaults to 300. 0 does not wait.

            resource add and resource edit take these fields. edit changes only those given.
              --name <text>          The name people see, such as "Mac VM 1".
              --covers <text>        One line telling agents what holding it covers.
              --shows <colour>       red, orange, or white. White for a new one unless told.
              --hold-limit <minutes> How long an agent keeps it while others wait, or none. 10 for a new one.
              --symbol <name>        The SF Symbols name its menu bar badge shows.
              --shared               Several may hold it at once. --one-at-a-time undoes it.
              --advised <number>     For a shared one, how many should hold it at once, or none.
              --as <name>            How to show who made the change. Defaults to the working folder's name.
            A resource someone else holds or waits for cannot be removed or get a new short name.

            Every verb takes:
              --session <key>      The session to belong to. Defaults to $\(SessionKey.environmentVariable), then
                                   $\(SessionKey.claudeCodeVariable), then the nearest process above that is not a shell.
              --data-folder <path> Reach an app started with the same folder.
            Exit codes of its own: 64 wrong arguments or no such resource, 65 a change that is not valid,
            69 Tally Lamp not running, 75 the resource was not free in time, or is in use so it cannot
            change, 127 the command could not be started.
            """
    }

    /// A whole number of minutes or holders, or `none`, which is 0.
    static func number(after option: String, value text: String) throws -> Int {
        if text.lowercased() == "none" { return 0 }
        guard let number = Int(text), number >= 0 else {
            throw UsageError("\(option) needs a whole number or none, not \(text).")
        }
        return number
    }

    /// Reads the arguments after the executable's own path.
    public static func parse(_ arguments: [String]) throws -> ControlInvocation {
        var rest = arguments[...]
        var dataFolder: URL?
        var session: String?

        func value(after option: String) throws -> String {
            guard let value = rest.popFirst(), value != "--" else { throw UsageError("\(option) needs a value.") }
            return value
        }
        /// Reads an option every verb takes. False when `option` is not one.
        func readShared(_ option: String) throws -> Bool {
            switch option {
            case AppPaths.dataFolderArgument:
                let path = try value(after: option)
                dataFolder = URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
            case sessionArgument:
                let key = try value(after: option).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { throw UsageError("\(option) needs a value.") }
                session = key
            default:
                return false
            }
            return true
        }
        func invocation(_ command: ControlInvocation.Command) -> ControlInvocation {
            ControlInvocation(command: command, dataFolder: dataFolder, session: session)
        }

        while let first = rest.first, first == AppPaths.dataFolderArgument || first == sessionArgument {
            rest.removeFirst()
            _ = try readShared(first)
        }
        guard let verb = rest.popFirst() else { return invocation(.help) }

        switch verb {
        case "help", "--help", "-h":
            return invocation(.help)

        case Affordances.list.verb, Affordances.guidance.verb:
            while let option = rest.popFirst() {
                guard try readShared(option) else { throw UsageError("\(verb) takes no \(option).") }
            }
            return invocation(verb == Affordances.list.verb ? .list : .guidance)

        case Affordances.status.verb:
            var resource: String?
            while let option = rest.popFirst() {
                if try readShared(option) { continue }
                guard resource == nil, !option.hasPrefix("-") else { throw UsageError("status takes no \(option).") }
                resource = option
            }
            return invocation(.status(resource))

        case Affordances.request.verb:
            guard let resource = rest.popFirst(), !resource.hasPrefix("-") else {
                throw UsageError("hold needs a resource, such as: hold screen -- <command>")
            }
            var options = HoldOptions(resource: resource, command: [])
            while let option = rest.popFirst() {
                switch option {
                case "--":
                    options.command = Array(rest)
                    rest = []
                case "--as":
                    options.name = try value(after: option)
                case "--purpose":
                    options.purpose = try value(after: option)
                case "--wait":
                    let text = try value(after: option)
                    guard let seconds = Int(text), seconds >= 0 else {
                        throw UsageError("--wait needs a whole number of seconds, not \(text).")
                    }
                    options.wait = seconds
                default:
                    guard try readShared(option) else {
                        throw UsageError("hold does not know \(option). Put the command after --.")
                    }
                }
            }
            guard !options.command.isEmpty else {
                throw UsageError("hold needs a command after --, such as: hold \(resource) -- make test")
            }
            return invocation(.hold(options))

        case "resource":
            guard let action = rest.popFirst() else {
                throw UsageError("resource needs add, edit, or remove, such as: resource add mac-vm-1 --name \"Mac VM 1\" --covers \"...\"")
            }
            let full = "resource \(action)"
            guard [Affordances.add.verb, Affordances.edit.verb, Affordances.remove.verb].contains(full) else {
                throw UsageError("There is no command \(full). resource takes add, edit, or remove.")
            }
            guard let resource = rest.popFirst(), !resource.hasPrefix("-") else {
                throw UsageError("\(full) needs a resource's short name, such as: \(full) mac-vm-1")
            }
            var change = ResourceChange()
            var name: String?
            while let option = rest.popFirst() {
                if try readShared(option) { continue }
                if action == "remove", option != "--as" {
                    throw UsageError("resource remove takes no \(option).")
                }
                switch option {
                case "--as": name = try value(after: option)
                case "--name": change.name = try value(after: option)
                case "--covers": change.covers = try value(after: option)
                case "--symbol": change.symbol = try value(after: option)
                case "--shared": change.shared = true
                case "--one-at-a-time": change.shared = false
                case "--short-name" where action == "edit": change.key = try value(after: option)
                case "--shows":
                    let text = try value(after: option)
                    guard let look = ResourceLook(rawValue: text.lowercased()) else {
                        throw UsageError("--shows takes red, orange, or white, not \(text).")
                    }
                    change.shows = look
                case "--hold-limit":
                    change.holdLimitMinutes = try number(after: option, value: try value(after: option))
                case "--advised":
                    change.advisedHolders = try number(after: option, value: try value(after: option))
                default:
                    throw UsageError("\(full) does not know \(option).")
                }
            }
            let command: ControlInvocation.Command = switch action {
            case "add": .addResource(resource, change)
            case "edit": .editResource(resource, change)
            default: .removeResource(resource)
            }
            var made = invocation(command)
            made.name = name
            return made

        default:
            throw UsageError("There is no command \(verb).")
        }
    }
}
