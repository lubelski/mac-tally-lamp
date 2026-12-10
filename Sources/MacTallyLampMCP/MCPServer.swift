import Foundation
import MacTallyLampCore

/// The MCP server an agent starts: JSON-RPC 2.0, one message per line, over stdin and stdout.
///
/// It offers four tools, `list_resources`, `request_resource`, `release_resource`, and
/// `resource_status`, and passes each to the running app over `lamp`. Each request runs as its
/// own task, so an agent waiting for one resource does not hold up its other calls, including a
/// wait for another resource, and a cancelled call stops waiting and leaves that line.
///
/// The session is one connection to the app, with one name, however many resources it holds or
/// waits for. A `name` given to `request_resource` renames the session for all of them.
public actor MCPServer {
    public typealias Output = @Sendable (String) -> Void

    /// The protocol versions this server speaks, newest first.
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// How long `request_resource` waits when the agent does not say, and the most it may ask for.
    public static let defaultWait = 300
    public static let longestWait = 1800

    private let lamp: LampConnecting
    private let version: String
    private let output: Output
    private let pollInterval: Duration
    private let progressInterval: TimeInterval
    private let clock: @Sendable () -> Date
    private var running: [JSONValue: Task<Void, Never>] = [:]

    public init(
        lamp: LampConnecting, version: String, output: @escaping Output,
        pollInterval: Duration = .seconds(1), progressInterval: TimeInterval = 10,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.lamp = lamp
        self.version = version
        self.output = output
        self.pollInterval = pollInterval
        self.progressInterval = progressInterval
        self.clock = clock
    }

    /// Handles one line from the client.
    public func receive(_ line: String) {
        guard let message = try? JSONValue.parse(line), case .object = message else {
            send(["jsonrpc": "2.0", "id": .null, "error": ["code": -32700, "message": "Parse error"]])
            return
        }
        guard let method = message["method"]?.string else { return } // A response to us. We send no requests.
        let params = message["params"] ?? [:]
        guard let id = message["id"], id != .null else {
            notified(method, params: params)
            return
        }
        running[id] = Task { await self.respond(to: method, params: params, id: id) }
    }

    /// Waits for every request in progress, for tests.
    public func finishRunning() async {
        while let task = running.values.first {
            await task.value
        }
    }

    // MARK: Requests

    private func respond(to method: String, params: JSONValue, id: JSONValue) async {
        defer { running[id] = nil }
        let result: JSONValue
        switch method {
        case "initialize":
            result = await initialize(params)
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": .array(Self.tools)]
        case "tools/call":
            guard let called = await callTool(params) else { return } // Cancelled: no answer.
            result = called
        default:
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": .string("Method not found: \(method)")]])
            return
        }
        guard !Task.isCancelled else { return }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func notified(_ method: String, params: JSONValue) {
        if method == "notifications/cancelled", let id = params["requestId"] {
            running[id]?.cancel()
        }
    }

    private func initialize(_ params: JSONValue) async -> JSONValue {
        if let info = params["clientInfo"], let name = info["name"]?.string {
            await lamp.setClient([name, info["version"]?.string].compactMap(\.self).joined(separator: " "))
        }
        let asked = params["protocolVersion"]?.string ?? ""
        let chosen = Self.protocolVersions.contains(asked) ? asked : Self.protocolVersions[0]
        return [
            "protocolVersion": .string(chosen),
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "mac-tally-lamp", "title": "Tally Lamp", "version": .string(version)],
            "instructions": .string(Self.instructions),
        ]
    }

    // MARK: Tools

    /// What the agent reads about the server as a whole, when it connects.
    public static let instructions = """
        This Mac has things only one party can use at a time, shared by several agents and the person at the Mac: its screen, keyboard, and mouse, and others such as sound, a browser, or a phone plugged in for testing. Tally Lamp keeps track of whose turn each one is.
        - Call list_resources to see them, by the short name you pass, with what holding each covers.
        - Call request_resource before you use one. For `screen`, that is before anything that takes the screen or focus: clicking, typing, opening, activating, or moving apps and windows, and driving the interface with tools such as computer use or Peekaboo. Reading files, running commands that open nothing, and capturing the whole screen do not need it.
        - Use a resource only while you hold it. Call release_resource as soon as you finish, even if the work failed.
        - When someone else holds it, wait in line or do other work first. Never use a resource someone else holds.
        - While others wait, your hold may lapse after a while. During long work, call request_resource again to renew it.
        - When the person at the Mac asks you to finish with a resource, wrap up and release it soon. They can take it from you.
        - Waiting for one resource while you hold another can leave two agents each waiting for the other. If a wait runs long, let go of what you hold and ask again later.
        """

    static let tools: [JSONValue] = [
        [
            "name": "list_resources",
            "title": "List the resources",
            "description": "List the things on this Mac that only one party can use at a time, such as the screen, sound, or a phone plugged in for testing: the short name to pass for each, what holding it covers, how long you keep it while others wait, and who has it now. Changes nothing.",
            "inputSchema": ["type": "object", "properties": [:]],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "request_resource",
            "title": "Request a resource",
            "description": "Ask for a resource before you use it. For `screen`, that is before you click, type, open or bring forward an app or window, or do anything else that takes focus. If the resource is free you get it at once. If someone else holds it, you wait in line for up to wait_seconds. Calling it while you hold the resource renews your hold. Call release_resource as soon as you finish.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "resource": [
                        "type": "string",
                        "description": "The resource's short name, such as \"screen\". list_resources gives them all.",
                    ],
                    "purpose": [
                        "type": "string",
                        "description": "What you will do with it, in a few words, such as \"check that the Settings window draws\". The person at the Mac sees it.",
                    ],
                    "wait_seconds": [
                        "type": "integer", "minimum": 0, "maximum": .number(Double(longestWait)),
                        "default": .number(Double(defaultWait)),
                        "description": "How long to wait in line when someone else holds it. 0 asks without waiting.",
                    ],
                    "name": [
                        "type": "string",
                        "description": "How to show you, for every resource. Leave it out to be shown by your project folder's name.",
                    ],
                ],
                "required": ["resource", "purpose"],
            ],
        ],
        [
            "name": "release_resource",
            "title": "Release a resource",
            "description": "Give a resource back, or leave its line if you are waiting. Call it as soon as you finish with the resource, even if your work failed.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "resource": ["type": "string", "description": "The resource's short name, such as \"screen\"."],
                ],
                "required": ["resource"],
            ],
        ],
        [
            "name": "resource_status",
            "title": "Resource status",
            "description": "See who holds a resource, who is waiting for it, and whether you hold it. Leave out the resource to see every one. Changes nothing.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "resource": [
                        "type": "string", "description": "The resource's short name, such as \"screen\". Leave it out for all of them.",
                    ],
                ],
            ],
            "annotations": ["readOnlyHint": true],
        ],
    ]

    /// The result of `tools/call`, or nil when the call was cancelled.
    private func callTool(_ params: JSONValue) async -> JSONValue? {
        let arguments = params["arguments"] ?? [:]
        let resource = arguments["resource"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch params["name"]?.string {
            case "list_resources":
                let reply = try await lamp.send(.status())
                return Self.text(ResourceWords.prefix(reply.notices) + ResourceWords.list(reply.statuses ?? [], now: clock()))
            case "request_resource":
                guard let resource, !resource.isEmpty else { return try await noResourceNamed() }
                return try await requestResource(resource, arguments, progressToken: params["_meta"]?["progressToken"])
            case "release_resource":
                guard let resource, !resource.isEmpty else { return try await noResourceNamed() }
                return try await releaseResource(resource)
            case "resource_status":
                if let resource, !resource.isEmpty {
                    let reply = try await lamp.send(.status(resource))
                    if let unknown = Self.unknown(reply) { return unknown }
                    return Self.text(ResourceWords.prefix(reply.notices) + Self.words(reply) { ResourceWords.status($0, now: self.clock()) })
                }
                let reply = try await lamp.send(.status())
                return Self.text(ResourceWords.prefix(reply.notices) + ResourceWords.statuses(reply.statuses ?? [], now: clock()))
            default:
                return Self.text("There is no tool named \(params["name"]?.string ?? "(none)").", isError: true)
            }
        } catch let error as LampUnavailable {
            return Self.text(ResourceWords.unavailable(error), isError: true)
        } catch {
            return Self.text("Tally Lamp failed: \(error.localizedDescription)", isError: true)
        }
    }

    /// Asks for a resource, and waits in line for it when the agent asked to. Nil when the call
    /// was cancelled while it waited.
    private func requestResource(_ name: String, _ arguments: JSONValue, progressToken: JSONValue?) async throws -> JSONValue? {
        if let given = arguments["name"]?.string { await lamp.setName(given) }
        let purpose = arguments["purpose"]?.string ?? ""
        let wait = min(max(arguments["wait_seconds"]?.int ?? Self.defaultWait, 0), Self.longestWait)
        let started = clock()

        let first = try await lamp.send(.request(name, purpose: purpose, wait: wait > 0))
        if let unknown = Self.unknown(first) { return unknown }
        guard var status = first.status else { return Self.text(first.error ?? "Tally Lamp did not answer.", isError: true) }
        // Ask by the short name from here on, in case the agent gave the name people see.
        let key = status.resource.key
        var notices = ResourceWords.prefix(first.notices)
        switch first.outcome {
        case .granted: return Self.text(notices + ResourceWords.granted(status, waited: nil, now: clock()))
        case .renewed: return Self.text(notices + ResourceWords.renewed(status, now: clock()))
        case .busy, nil: return Self.text(notices + ResourceWords.busy(status, now: clock()))
        case .waiting: break
        }

        let deadline = started.addingTimeInterval(TimeInterval(wait))
        var lastProgress = started
        while true {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                // Cancelled. Leave the line, or let go if the resource came in the meantime,
                // since nobody will use it.
                _ = try? await lamp.send(.leave(key))
                return nil
            }
            let reply = try await lamp.send(.status(key))
            notices += ResourceWords.prefix(reply.notices)
            if let unknown = Self.unknown(reply, before: notices) { return unknown }
            status = reply.status ?? status
            let now = clock()
            if status.youHold {
                return Self.text(notices + ResourceWords.granted(status, waited: now.timeIntervalSince(started), now: now))
            }
            if status.yourPosition == nil {
                return Self.text(notices + ResourceWords.leftLine(status, now: now))
            }
            if now >= deadline {
                let left = try await lamp.send(.leave(key))
                return Self.text(notices + ResourceWords.prefix(left.notices)
                    + ResourceWords.timedOut(left.status ?? status, waited: now.timeIntervalSince(started), now: now))
            }
            if let progressToken, now.timeIntervalSince(lastProgress) >= progressInterval {
                lastProgress = now
                send([
                    "jsonrpc": "2.0", "method": "notifications/progress",
                    "params": [
                        "progressToken": progressToken,
                        "progress": .number(now.timeIntervalSince(started).rounded()),
                        "total": .number(Double(wait)),
                        "message": .string(ResourceWords.waitingProgress(status)),
                    ],
                ])
            }
        }
    }

    private func releaseResource(_ name: String) async throws -> JSONValue {
        let before = try await lamp.send(.status(name))
        if let unknown = Self.unknown(before) { return unknown }
        guard let was = before.status else { return Self.text(before.error ?? "Tally Lamp did not answer.", isError: true) }
        let after = try await lamp.send(.leave(was.resource.key))
        let notices = ResourceWords.prefix(before.notices) + ResourceWords.prefix(after.notices)
        return Self.text(notices + ResourceWords.released(before: was, after: after.status ?? was, now: clock()))
    }

    private func noResourceNamed() async throws -> JSONValue {
        let reply = try await lamp.send(.status())
        return Self.text(
            ResourceWords.prefix(reply.notices) + ResourceWords.noResourceNamed(list: reply.statuses ?? []), isError: true)
    }

    // MARK: Output

    private func send(_ message: JSONValue) {
        output(message.line())
    }

    static func text(_ text: String, isError: Bool = false) -> JSONValue {
        ["content": [["type": "text", "text": .string(text)]], "isError": .bool(isError)]
    }

    /// The error result for a reply about a resource not on the list, or nil.
    private static func unknown(_ reply: LampReply, before notices: String? = nil) -> JSONValue? {
        guard let name = reply.unknownResource else { return nil }
        let prefix = notices ?? ResourceWords.prefix(reply.notices)
        return text(prefix + ResourceWords.unknownResource(name, list: reply.statuses ?? []), isError: true)
    }

    /// The words for a reply about one resource, or its error.
    private static func words(_ reply: LampReply, _ make: (ResourceStatus) -> String) -> String {
        guard let status = reply.status else { return reply.error ?? "Tally Lamp did not answer." }
        return make(status)
    }
}
