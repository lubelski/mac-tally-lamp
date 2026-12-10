import Foundation
import MacTallyLampCore
import MacTallyLampCtl
import MacTallyLampMCP

// The command for scripts, next to the MCP helper in the app bundle. It reaches the running
// Tally Lamp app over the same socket.
//
//   mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command>
//   mac-tally-lamp-ctl status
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
let identity = AgentIdentity(
    name: AgentIdentity.name(forFolder: folder), client: "mac-tally-lamp-ctl", folder: folder, processID: getppid())

switch invocation.command {
case .help:
    print(ControlArguments.usage)
    exit(0)

case .status:
    // Only reads, so it never starts the app.
    let lamp = LampConnection(socketPath: socket.path, identity: identity, launchApp: nil)
    do {
        let reply = try await lamp.send(.status())
        print(ResourceWords.statuses(reply.statuses ?? [], now: Date()))
        exit(0)
    } catch {
        say(error.localizedDescription)
        exit(ControlExit.unavailable)
    }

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
