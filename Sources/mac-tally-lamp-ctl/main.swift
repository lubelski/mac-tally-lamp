import Foundation
import MacTallyLampCore
import MacTallyLampCtl
import MacTallyLampMCP

// The command for scripts, next to the MCP helper in the app bundle. It reaches the running
// Tally Lamp app over the same socket.
//
//   mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command>
//   mac-tally-lamp-ctl list
//   mac-tally-lamp-ctl status [<resource>]
//   mac-tally-lamp-ctl guidance
//
// The verbs match the MCP tools, from one table, `Affordances`. Every run joins its session by
// key (see `SessionKey`), so a script an agent runs and the agent's MCP server are one session.
//
// `hold` keeps its connection open while the command runs, since a hold lasts only as long as
// the connection. `ControlArguments.usage` has the rest.

func say(_ line: String) {
    FileHandle.standardError.write(Data("mac-tally-lamp-ctl: \(line)\n".utf8))
}

let invocation: ControlInvocation
do {
    invocation = try ControlArguments.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    say(error.localizedDescription)
    FileHandle.standardError.write(Data((ControlArguments.usage + "\n").utf8))
    exit(ControlExit.usage)
}

let dataFolder = invocation.dataFolder ?? AppPaths.dataFolder(arguments: [])
let socket = AppPaths.socket(in: dataFolder)
let folder = FileManager.default.currentDirectoryPath
let executable = Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])
let app = AppLauncher.containingApp(of: executable)
let sessionKey = SessionKey.resolve(
    explicit: invocation.session, environment: ProcessInfo.processInfo.environment, startingAt: getppid())
let identity = AgentIdentity(
    name: AgentIdentity.name(forFolder: folder), client: "mac-tally-lamp-ctl", folder: folder, processID: getppid(),
    session: sessionKey)

/// Sends one message without starting the app, since it only reads.
func read(_ message: LampMessage) async -> LampReply {
    let lamp = LampConnection(socketPath: socket.path, identity: identity, launchApp: nil)
    do {
        return try await lamp.send(message)
    } catch {
        say(error.localizedDescription)
        exit(ControlExit.unavailable)
    }
}

switch invocation.command {
case .help:
    print(ControlArguments.usage)
    exit(0)

case .guidance:
    // The list as the app last saved it, read from its preferences, as the MCP server reads it
    // for its instructions. It never starts the app.
    print(AgentGuidance.text(resources: ResourceStore.appList()))
    exit(0)

case .list:
    let reply = await read(.status())
    print(ResourceWords.list(reply.statuses ?? [], now: Date()))
    exit(0)

case .status(let resource):
    let reply = await read(.status(resource))
    if let unknown = reply.unknownResource {
        say(ResourceWords.unknownResource(unknown, list: reply.statuses ?? []))
        exit(ControlExit.usage)
    }
    if let status = reply.status {
        print(ResourceWords.status(status, now: Date()))
    } else {
        print(ResourceWords.statuses(reply.statuses ?? [], now: Date()))
    }
    exit(0)

case .hold(let options):
    // Starts the app in the background when it is not running, as the MCP helper does.
    let lamp = LampConnection(socketPath: socket.path, identity: identity, launchApp: {
        guard let app else { return false }
        return AppLauncher.launch(app, arguments: invocation.dataFolder.map { [AppPaths.dataFolderArgument, $0.path] } ?? [])
    })
    let acquired: ResourceHold.Acquired
    do {
        acquired = try await ResourceHold.acquire(options, lamp: lamp, report: say)
    } catch {
        say(error.localizedDescription + " The command did not run.")
        exit(ControlExit.unavailable)
    }
    switch acquired {
    case .notHeld(let reason, let code):
        say(reason)
        exit(code)
    case .held(let key):
        let watching = Task { await ResourceHold.watch(key, lamp: lamp, report: say) }
        let code = await ChildCommand.run(options.command)
        watching.cancel()
        await ResourceHold.release(key, lamp: lamp)
        exit(code)
    }
}
