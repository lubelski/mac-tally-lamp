import Foundation
import MacTallyLampCore
import MacTallyLampMCP

/// `mac-tally-lamp-ctl hold`: gets a resource, waiting in line for it as `request_resource`
/// does, keeps it while the command runs, and lets go when the command exits.
///
/// A hold lasts only as long as the connection to the app, so the command is run inside the
/// hold rather than claiming and exiting, which would hold nothing.
public enum ResourceHold {
    /// How `acquire` ended.
    public enum Acquired: Equatable, Sendable {
        /// The session holds the resource, by this short name.
        case held(String)
        /// It does not, for the reason given. The command must not run.
        case notHeld(String, exitCode: Int32)
    }

    /// Asks for the resource, and waits in line for up to `options.wait` seconds. Throws
    /// `LampUnavailable` when the app cannot be reached. `report` prints a line for the person
    /// running the command.
    public static func acquire(
        _ options: HoldOptions, lamp: LampConnecting, pollInterval: Duration = .seconds(1),
        clock: @escaping @Sendable () -> Date = { Date() }, report: @Sendable (String) -> Void
    ) async throws -> Acquired {
        if let name = options.name { await lamp.setName(name) }
        let started = clock()
        let first = try await lamp.send(.request(options.resource, purpose: options.purpose, wait: options.wait > 0))
        if let notices = first.notices { notices.forEach { report(ResourceWords.notice($0)) } }
        if let unknown = first.unknownResource {
            return .notHeld(ResourceWords.unknownResource(unknown, list: first.statuses ?? []), exitCode: ControlExit.usage)
        }
        guard var status = first.status else {
            return .notHeld(first.error ?? "Tally Lamp did not answer.", exitCode: ControlExit.unavailable)
        }
        let key = status.resource.key
        switch first.outcome {
        case .granted, .renewed:
            reportShared(status, report)
            return .held(key)
        case .busy, nil:
            return .notHeld(
                ResourceWords.status(status, now: clock()) + " Not waiting, so the command did not run.",
                exitCode: ControlExit.notHeld)
        case .waiting:
            report(ResourceWords.waitingProgress(status))
        }

        let deadline = started.addingTimeInterval(TimeInterval(options.wait))
        while true {
            try await Task.sleep(for: pollInterval)
            let reply = try await lamp.send(.status(key))
            if let notices = reply.notices { notices.forEach { report(ResourceWords.notice($0)) } }
            if let unknown = reply.unknownResource {
                return .notHeld(ResourceWords.unknownResource(unknown, list: reply.statuses ?? []), exitCode: ControlExit.usage)
            }
            status = reply.status ?? status
            let now = clock()
            if status.youHold {
                reportShared(status, report)
                return .held(key)
            }
            if status.yourPosition == nil {
                return .notHeld(
                    "Out of the line for \(ResourceWords.label(status.resource)). "
                        + ResourceWords.status(status, now: now) + " The command did not run.",
                    exitCode: ControlExit.notHeld)
            }
            if now >= deadline {
                let left = try await lamp.send(.leave(key))
                return .notHeld(
                    "Waited \(TimeFormat.duration(now.timeIntervalSince(started))) and did not get \(ResourceWords.label(status.resource)). "
                        + ResourceWords.status(left.status ?? status, now: now) + " The command did not run.",
                    exitCode: ControlExit.notHeld)
            }
        }
    }

    /// Says how many hold a shared resource, and whether that is over its advised number.
    private static func reportShared(_ status: ResourceStatus, _ report: (String) -> Void) {
        let note = ResourceWords.sharedNote(status).trimmingCharacters(in: .whitespaces)
        if !note.isEmpty { report(note) }
    }

    /// While the command runs, asks the app every `interval` for news, and reports what
    /// happened to the hold: the person at the Mac asking to finish, or taking the resource.
    /// The command keeps running either way: the hold is cooperative. Ends when cancelled.
    public static func watch(
        _ key: String, lamp: LampConnecting, interval: Duration = .seconds(5), report: @Sendable (String) -> Void
    ) async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: interval)
                let reply = try await lamp.send(.status(key))
                if let notices = reply.notices { notices.forEach { report(ResourceWords.notice($0)) } }
            } catch {
                return
            }
        }
    }

    /// Lets go of the resource. Closing the connection would too, but this says so at once.
    public static func release(_ key: String, lamp: LampConnecting) async {
        _ = try? await lamp.send(.leave(key))
    }
}

/// Runs a command as a child in the same process group, so it gets the terminal, Control-C,
/// and its input as if it were run without the wrapper. Foundation's `Process` puts the child in
/// a group of its own, which stops it the moment it reads from the terminal.
public enum ChildCommand {
    /// Starts `command`, found on `PATH` when it has no slash, and waits for it. Returns its exit
    /// code, or 128 plus the signal that ended it, as a shell reports it. Returns
    /// `ControlExit.cannotRun` when it could not be started, after printing why.
    ///
    /// While it runs, this process ignores Control-C and Control-\, which the terminal also
    /// sends the command, and passes on a terminate or hang-up sent to it alone, so it is still
    /// here to let go of the resource when the command ends.
    public static func run(_ command: [String]) async -> Int32 {
        guard let program = command.first else { return ControlExit.cannotRun }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The child starts with the usual handling of every signal this process changes below.
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGINT, SIGQUIT, SIGTERM, SIGHUP] { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var empty = sigset_t()
        sigemptyset(&empty)
        posix_spawnattr_setsigmask(&attributes, &empty)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let previous = [SIGINT, SIGQUIT, SIGTERM, SIGHUP].map { ($0, signal($0, SIG_IGN)) }
        defer { for (number, handler) in previous { signal(number, handler) } }

        var argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let failed = posix_spawnp(&pid, program, nil, &attributes, &argv, environ)
        guard failed == 0 else {
            FileHandle.standardError.write(Data("mac-tally-lamp-ctl: cannot run \(program): \(String(cString: strerror(failed)))\n".utf8))
            return ControlExit.cannotRun
        }

        let child = pid
        let forwarded = [SIGTERM, SIGHUP].map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { kill(child, number) }
            source.resume()
            return source
        }
        defer { forwarded.forEach { $0.cancel() } }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var status: Int32 = 0
                while waitpid(child, &status, 0) == -1 && errno == EINTR {}
                continuation.resume(returning: exitCode(fromWaitStatus: status))
            }
        }
    }

    /// The exit code a shell reports for a `waitpid` status.
    static func exitCode(fromWaitStatus status: Int32) -> Int32 {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }
}
