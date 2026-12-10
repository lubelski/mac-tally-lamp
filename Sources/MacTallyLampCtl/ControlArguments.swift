import Foundation
import MacTallyLampCore

/// What `mac-tally-lamp-ctl` was asked to do, read from its arguments.
public struct ControlInvocation: Equatable, Sendable {
    public enum Command: Equatable, Sendable {
        /// Hold a resource while a command runs.
        case hold(HoldOptions)
        /// Print who holds and waits for each resource.
        case status
        case help
    }

    public var command: Command
    /// The folder after `--data-folder`, for an app started with the same one.
    public var dataFolder: URL?

    public init(command: Command, dataFolder: URL? = nil) {
        self.command = command
        self.dataFolder = dataFolder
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
    /// The resource was not free in time, so the command did not run.
    public static let notHeld: Int32 = 75
    /// The command could not be started, as a shell says when it is not found.
    public static let cannotRun: Int32 = 127
}

/// Reads `mac-tally-lamp-ctl`'s arguments.
public enum ControlArguments {
    /// How long `hold` waits in line when not told, the same as `request_resource`.
    public static let defaultWait = 300

    public static let usage = """
        Usage:
          mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command> [<argument> ...]
          mac-tally-lamp-ctl status

        hold     Gets the resource from Tally Lamp, waiting in line for it if someone else holds it,
                 runs the command, and lets go when the command exits. Exits with the command's code.
                 --as        How to show the holder. Defaults to the working folder's name.
                 --purpose   What the command does with the resource. The person at the Mac sees it.
                 --wait      How long to wait in line, in seconds. Defaults to 300. 0 does not wait.
        status   Prints who holds and waits for each resource.

        Both take --data-folder <path> to reach an app started with the same folder.
        Exit codes of its own: 64 wrong arguments or no such resource, 69 Tally Lamp not running,
        75 the resource was not free in time, 127 the command could not be started.
        """

    /// Reads the arguments after the executable's own path.
    public static func parse(_ arguments: [String]) throws -> ControlInvocation {
        var rest = arguments[...]
        var dataFolder: URL?

        func value(after option: String) throws -> String {
            guard let value = rest.popFirst(), value != "--" else { throw UsageError("\(option) needs a value.") }
            return value
        }
        func readDataFolder() throws {
            let path = try value(after: AppPaths.dataFolderArgument)
            dataFolder = URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        }

        while rest.first == AppPaths.dataFolderArgument {
            rest.removeFirst()
            try readDataFolder()
        }
        guard let verb = rest.popFirst() else { return ControlInvocation(command: .help, dataFolder: dataFolder) }

        switch verb {
        case "help", "--help", "-h":
            return ControlInvocation(command: .help, dataFolder: dataFolder)

        case "status":
            while let option = rest.popFirst() {
                guard option == AppPaths.dataFolderArgument else { throw UsageError("status takes no \(option).") }
                try readDataFolder()
            }
            return ControlInvocation(command: .status, dataFolder: dataFolder)

        case "hold":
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
                case AppPaths.dataFolderArgument:
                    try readDataFolder()
                default:
                    throw UsageError("hold does not know \(option). Put the command after --.")
                }
            }
            guard !options.command.isEmpty else {
                throw UsageError("hold needs a command after --, such as: hold \(resource) -- make test")
            }
            return ControlInvocation(command: .hold(options), dataFolder: dataFolder)

        default:
            throw UsageError("There is no command \(verb).")
        }
    }
}
