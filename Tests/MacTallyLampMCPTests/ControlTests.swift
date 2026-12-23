import Foundation
import Testing
@testable import MacTallyLampCore
@testable import MacTallyLampCtl
@testable import MacTallyLampMCP

@Suite struct ControlArgumentsTests {
    @Test func holdTakesItsOptionsAndTheCommandAfterTheDashes() throws {
        let parsed = try ControlArguments.parse([
            "hold", "pixel-phone", "--as", "release checker", "--purpose", "install the build", "--wait", "60",
            "--", "adb", "install", "--wait", "app.apk",
        ])
        #expect(parsed == ControlInvocation(command: .hold(HoldOptions(
            resource: "pixel-phone", name: "release checker", purpose: "install the build", wait: 60,
            command: ["adb", "install", "--wait", "app.apk"]))))
    }

    @Test func holdWaitsFiveMinutesUnlessTold() throws {
        let parsed = try ControlArguments.parse(["hold", "screen", "--", "make", "test"])
        #expect(parsed.command == .hold(HoldOptions(resource: "screen", wait: 300, command: ["make", "test"])))
    }

    @Test func theDataFolderMayComeFirstOrAmongTheOptions() throws {
        let first = try ControlArguments.parse(["--data-folder", "/tmp/a", "status"])
        #expect(first.command == .status(nil))
        #expect(first.dataFolder?.path == "/tmp/a")
        let among = try ControlArguments.parse(["hold", "screen", "--data-folder", "/tmp/b", "--", "true"])
        #expect(among.dataFolder?.path == "/tmp/b")
        // After the dashes it belongs to the command.
        let after = try ControlArguments.parse(["hold", "screen", "--", "tool", "--data-folder", "/tmp/c"])
        #expect(after.dataFolder == nil)
        #expect(after.command == .hold(HoldOptions(resource: "screen", command: ["tool", "--data-folder", "/tmp/c"])))
    }

    @Test func nothingOrHelpPrintsTheUsage() throws {
        #expect(try ControlArguments.parse([]).command == .help)
        #expect(try ControlArguments.parse(["--help"]).command == .help)
    }

    @Test(arguments: [
        ["hold"],
        ["hold", "--as", "x", "--", "true"],
        ["hold", "screen"],
        ["hold", "screen", "--"],
        ["hold", "screen", "--wait", "soon", "--", "true"],
        ["hold", "screen", "--wait", "-1", "--", "true"],
        ["hold", "screen", "--purpose"],
        ["hold", "screen", "make", "test"],
        ["status", "screen", "sound"],
        ["claim", "screen"],
    ])
    func wrongArgumentsSayHow(arguments: [String]) {
        #expect(throws: UsageError.self) { try ControlArguments.parse(arguments) }
    }
}

@MainActor
@Suite struct ResourceHoldTests {
    let service = LampService()

    func lamp(as name: String = "acme-web") -> (ServiceLamp, ConnectionID) {
        let session = service.connect(AgentIdentity(name: name, client: "mac-tally-lamp-ctl"))
        return (ServiceLamp(service: service, session: session), session)
    }

    @Test func aFreeResourceIsHeldAndLetGo() async throws {
        let (lamp, session) = lamp()
        let options = HoldOptions(resource: "Pixel phone", name: "nightly build", purpose: "install", command: ["true"])
        let acquired = try await ResourceHold.acquire(options, lamp: lamp, report: { _ in })
        #expect(acquired == .held(phone))
        #expect(service.claims.turn(phone).holdingSession == service.claims[session])
        #expect(service.claims.displayName(of: service.claims[session]) == "nightly build")
        await ResourceHold.release(phone, lamp: lamp)
        #expect(service.claims.turn(phone).isIdle)
    }

    @Test func notWaitingDoesNotRunTheCommand() async throws {
        let other = service.connect(AgentIdentity(name: "docs-site"))
        _ = service.handle(.request(screen, purpose: "screenshot", wait: true), from: other)
        let (lamp, _) = lamp()
        let acquired = try await ResourceHold.acquire(
            HoldOptions(resource: "screen", wait: 0, command: ["true"]), lamp: lamp, report: { _ in })
        guard case .notHeld(let reason, let code) = acquired else {
            Issue.record("should not hold, but \(acquired)")
            return
        }
        #expect(code == ControlExit.notHeld)
        #expect(reason.hasPrefix("docs-site holds `screen`"))
        #expect(reason.hasSuffix("Not waiting, so the command did not run."))
        #expect(service.claims.turn(screen).waiting.isEmpty)
    }

    @Test func itWaitsInLineAndSaysSo() async throws {
        let other = service.connect(AgentIdentity(name: "docs-site"))
        _ = service.handle(.request(screen, purpose: "screenshot", wait: true), from: other)
        let (lamp, session) = lamp()
        let reported = Reported()
        let service = service
        _ = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(100))
            service.disconnect(other)
        }
        let acquired = try await ResourceHold.acquire(
            HoldOptions(resource: "screen", wait: 30, command: ["true"]), lamp: lamp, pollInterval: .milliseconds(10),
            report: { reported.add($0) })
        #expect(acquired == .held(screen))
        #expect(service.claims.turn(screen).holdingSession == service.claims[session])
        #expect(reported.all == ["Number 1 in line for `screen`. docs-site holds it."])
    }

    @Test func waitingTooLongLeavesTheLine() async throws {
        let other = service.connect(AgentIdentity(name: "docs-site"))
        _ = service.handle(.request(screen, purpose: "screenshot", wait: true), from: other)
        let (lamp, _) = lamp()
        let acquired = try await ResourceHold.acquire(
            HoldOptions(resource: "screen", wait: 1, command: ["true"]), lamp: lamp, pollInterval: .milliseconds(50),
            report: { _ in })
        guard case .notHeld(let reason, let code) = acquired else {
            Issue.record("should not hold, but \(acquired)")
            return
        }
        #expect(code == ControlExit.notHeld)
        #expect(reason.hasPrefix("Waited 1 s and did not get `screen`."))
        #expect(service.claims.turn(screen).waiting.isEmpty)
    }

    @Test func aResourceNotOnTheListIsAUsageError() async throws {
        let (lamp, _) = lamp()
        let acquired = try await ResourceHold.acquire(
            HoldOptions(resource: "printer", command: ["true"]), lamp: lamp, report: { _ in })
        guard case .notHeld(let reason, let code) = acquired else {
            Issue.record("should not hold, but \(acquired)")
            return
        }
        #expect(code == ControlExit.usage)
        #expect(reason.hasPrefix("There is no resource named \u{201C}printer\u{201D}."))
    }

    @Test func withoutTheAppItThrows() async throws {
        await #expect(throws: LampUnavailable.self) {
            try await ResourceHold.acquire(HoldOptions(resource: "screen", command: ["true"]), lamp: MissingLamp(), report: { _ in })
        }
    }

    @Test func theWatchReportsBeingAskedToFinish() async throws {
        let (lamp, _) = lamp()
        _ = try await ResourceHold.acquire(HoldOptions(resource: "screen", command: ["true"]), lamp: lamp, report: { _ in })
        service.setDoNotDisturb(true, for: screen)
        let reported = Reported()
        let watching = Task { await ResourceHold.watch(screen, lamp: lamp, interval: .milliseconds(10), report: { reported.add($0) }) }
        for _ in 0..<100 where reported.all.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        watching.cancel()
        await watching.value
        #expect(reported.all == [ResourceWords.notice(ResourceNotice(resource: screen, notice: .askedToFinish))])
        #expect(service.claims.turn(screen).agentHold != nil, "the hold is cooperative, so the command keeps it")
    }
}

/// Runs real child processes, which open no window and take no focus.
@Suite(.serialized) struct ChildCommandTests {
    @Test func theCommandsExitCodeComesBack() async {
        #expect(await ChildCommand.run(["true"]) == 0)
        #expect(await ChildCommand.run(["/bin/sh", "-c", "exit 3"]) == 3)
    }

    @Test func aSignalComesBackAsAShellSaysIt() async {
        #expect(await ChildCommand.run(["/bin/sh", "-c", "kill -TERM $$"]) == 128 + SIGTERM)
    }

    @Test func aCommandThatIsNotThereCannotRun() async {
        #expect(await ChildCommand.run(["mac-tally-lamp-no-such-command"]) == ControlExit.cannotRun)
    }

    @Test func theCommandSharesTheProcessGroup() async throws {
        // `ps` prints the child's group and this test's group. They match, so a terminal treats
        // the command as in the foreground.
        let folder = FileManager.default.temporaryDirectory.appending(path: "mtl-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "groups").path
        let code = await ChildCommand.run(["/bin/sh", "-c", "ps -o pgid= -p $$ > '\(output)'"])
        #expect(code == 0)
        let child = try String(contentsOfFile: output, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(child == String(getpgrp()))
    }
}

/// Collects reported lines from any task.
final class Reported: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}

/// The command's way to the app over a real socket in the temporary folder, as it runs.
@MainActor
@Suite(.serialized) struct ControlOverTheSocketTests {
    @Test func aHoldOverTheSocketLastsAsLongAsTheConnection() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mtl-\(UUID().uuidString.prefix(8))")
        let socket = AppPaths.socket(in: folder)
        let service = LampService()
        service.start(socket: socket)
        defer {
            service.stop()
            try? FileManager.default.removeItem(at: folder)
        }

        let lamp = LampConnection(
            socketPath: socket.path, identity: AgentIdentity(name: "acme-web", client: "mac-tally-lamp-ctl"), launchApp: nil)
        let acquired = try await ResourceHold.acquire(
            HoldOptions(resource: "sound", purpose: "play the chime", command: ["true"]), lamp: lamp, report: { _ in })
        #expect(acquired == .held("sound"))
        #expect(service.claims.status(of: "sound", for: nil)?.holder?.name == "acme-web")
        #expect(service.claims.status(of: "sound", for: nil)?.holder?.client == "mac-tally-lamp-ctl")

        await ResourceHold.release("sound", lamp: lamp)
        #expect(service.claims.turn("sound").isIdle)
    }

    @Test func aResourceAddedOverTheSocketIsOnTheListWithWhoAddedIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mtl-\(UUID().uuidString.prefix(8))")
        let socket = AppPaths.socket(in: folder)
        let service = LampService()
        var kept: [Resource]?
        service.onListChange = { kept = $0 }
        service.start(socket: socket)
        defer {
            service.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let lamp = LampConnection(
            socketPath: socket.path, identity: AgentIdentity(name: "vm-setup", client: "mac-tally-lamp-ctl"), launchApp: nil)
        let reply = try await lamp.send(.add("mac-vm-1", ResourceChange(name: "Mac VM 1", covers: "Slot 1.", holdLimitMinutes: 0)))
        #expect(reply.changed?.key == "mac-vm-1")
        #expect(reply.changed?.lastChange?.by == "vm-setup")
        try await Task.sleep(for: .milliseconds(50))
        #expect(service.claims.resource("mac-vm-1")?.holdLimitMinutes == nil)
        #expect(kept?.last?.key == "mac-vm-1")
    }

    @Test func anOlderAppThatCannotReadAMessageAnswersInsteadOfHanging() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mtl-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let socket = AppPaths.socket(in: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Answers as an app from before the list could change: hello is fine, a new kind is not.
        final class Box: @unchecked Sendable { var server: LineSocketServer? }
        let box = Box()
        box.server = try LineSocketServer(path: socket.path, handlers: .init(
            opened: { _ in },
            line: { id, line in
                let reply = line.contains("\"hello\"")
                    ? #"{"id":\#((try? LampWire.decode(LampMessage.self, from: line).id) ?? 0)}"#
                    : #"{"id":0,"error":"Could not read the message"}"#
                box.server?.send(reply, to: id)
            },
            closed: { _ in }))
        defer { box.server?.close() }
        let lamp = LampConnection(socketPath: socket.path, identity: AgentIdentity(name: "acme-web"), launchApp: nil)
        let reply = try await lamp.send(LampMessage(kind: .removeResource, resource: "screen"))
        #expect(reply.id == 0)
        #expect(reply.error != nil)
    }

    @Test func statusNeverStartsTheApp() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mtl-\(UUID().uuidString.prefix(8))")
        let lamp = LampConnection(
            socketPath: AppPaths.socket(in: folder).path, identity: AgentIdentity(name: "acme-web"), launchApp: nil)
        await #expect(throws: LampUnavailable("Tally Lamp is not running.")) { try await lamp.send(.status()) }
    }
}
