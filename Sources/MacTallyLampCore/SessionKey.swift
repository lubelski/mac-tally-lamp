import Darwin
import Foundation

/// The key that ties an agent's connections into one session: its MCP server, each
/// `mac-tally-lamp-ctl` run, and anything else it starts. Holds belong to the session, so an
/// agent that holds the screen through one connection and sound through another shows as one
/// session everywhere.
///
/// The key comes from, in order:
/// 1. An explicit key: `mac-tally-lamp-ctl --session <key>`, or `TALLY_LAMP_SESSION` in the
///    environment of either the command or the MCP server.
/// 2. The harness's session id. Claude Code sets `CLAUDE_CODE_SESSION_ID` in the environment of
///    both its shell and the MCP servers it starts.
/// 3. The nearest ancestor process that is not a shell, by its process id. An MCP server's is
///    the agent that started it, and a command run from an agent's shell has the same one.
public enum SessionKey {
    /// The environment variable that names the session explicitly.
    public static let environmentVariable = "TALLY_LAMP_SESSION"
    /// The variable Claude Code sets in its shell and in the MCP servers it starts.
    public static let claudeCodeVariable = "CLAUDE_CODE_SESSION_ID"
    /// Process names taken as shells, which a command's own process is skipped past.
    public static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "mksh", "tcsh", "csh", "fish", "nu", "elvish", "xonsh"]

    /// One process: its parent and its name, as `ancestry` reads them.
    public struct Process: Equatable, Sendable {
        public var parent: Int32
        public var name: String
        public init(parent: Int32, name: String) {
            self.parent = parent
            self.name = name
        }
    }

    /// The session key for a process, from an explicit key, the environment, or the processes
    /// above it. `startingAt` is the process's parent. `lookUp` reads a process, nil when it is
    /// gone.
    public static func resolve(
        explicit: String?, environment: [String: String], startingAt parent: Int32,
        lookUp: (Int32) -> Process? = SessionKey.process
    ) -> String {
        for candidate in [explicit, environment[environmentVariable], environment[claudeCodeVariable]] {
            if let key = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { return key }
        }
        return "process-\(nearestNonShell(from: parent, lookUp: lookUp))"
    }

    /// The first process from `pid` upward whose name is not a shell's. Stops at launchd, and
    /// gives `pid` itself when it cannot read further.
    public static func nearestNonShell(from pid: Int32, lookUp: (Int32) -> Process? = SessionKey.process) -> Int32 {
        var current = pid
        for _ in 0..<64 {
            guard current > 1, let process = lookUp(current) else { return current }
            if !isShell(process.name) { return current }
            current = process.parent
        }
        return current
    }

    /// Whether a process name is a shell's: `zsh`, `-zsh` for a login shell, or `/bin/zsh`.
    public static func isShell(_ name: String) -> Bool {
        var name = (name as NSString).lastPathComponent
        if name.hasPrefix("-") { name.removeFirst() }
        return shells.contains(name)
    }

    /// Reads a process's parent and name from the kernel. Nil when it is gone.
    public static func process(_ pid: Int32) -> Process? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return Process(parent: info.kp_eproc.e_ppid, name: name)
    }
}
