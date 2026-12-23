import Foundation
import MacTallyLampCore

/// The MCP server an agent starts: JSON-RPC 2.0, one message per line, over stdin and stdout.
///
/// It offers tools to take turns, `list_resources`, `request_resource`, `release_resource`, and
/// `resource_status`, and to change the list, `add_resource`, `edit_resource`, and
/// `remove_resource`, and passes each to the running app over `lamp`. Each request runs as its
/// own task, so an agent waiting for one resource does not hold up its other calls, including a
/// wait for another resource, and a cancelled call stops waiting and leaves that line.
///
/// The server is one connection to the app. It joins the agent's session by its session key, so
/// the commands the agent runs with `mac-tally-lamp-ctl` are the same session. The session has
/// one name, however many resources it holds or waits for. A `name` given to `request_resource`
/// renames the session for all of them.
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
    /// The list of resources, read when an agent connects, for the instructions.
    private let resources: @Sendable () -> [Resource]
    private var running: [JSONValue: Task<Void, Never>] = [:]

    public init(
        lamp: LampConnecting, version: String, output: @escaping Output,
        pollInterval: Duration = .seconds(1), progressInterval: TimeInterval = 10,
        clock: @escaping @Sendable () -> Date = { Date() },
        resources: @escaping @Sendable () -> [Resource] = { Resource.defaults }
    ) {
        self.resources = resources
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
            "instructions": .string(Self.instructions(resources: resources())),
        ]
    }

    // MARK: Tools

    /// What the agent reads about the server as a whole, when it connects, with the list of
    /// resources compiled in. Settings, Guidance shows the same text.
    public static func instructions(resources: [Resource]) -> String {
        AgentGuidance.text(resources: resources)
    }

    static let tools: [JSONValue] = [
        [
            "name": .string(Affordances.list.toolName!),
            "title": "List the resources",
            "description": "List the things on this Mac that parties take turns with, such as the screen, sound, or a phone plugged in for testing: the short name to pass for each, what holding it covers, whether several may hold it at once, how long you keep it while others wait, and who has it now. The instructions gave the list as it was when you connected; this is a fresh copy. Changes nothing.",
            "inputSchema": ["type": "object", "properties": [:]],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": .string(Affordances.request.toolName!),
            "title": "Request a resource",
            "description": "Ask for a resource before you use it. For `screen`, that is before you click, type, open or bring forward an app or window, or do anything else that takes focus. If the resource is free, or shared, you get it at once. If someone else holds a one-at-a-time resource, you wait in line for up to wait_seconds. Calling it while you hold the resource renews your hold, also when your session holds it through another connection, such as a mac-tally-lamp-ctl hold. Call release_resource as soon as you finish.",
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
            "name": .string(Affordances.release.toolName!),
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
            "name": .string(Affordances.status.toolName!),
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
        [
            "name": .string(Affordances.add.toolName!),
            "title": "Add a resource",
            "description": "Add something on this Mac that parties should take turns with, such as a virtual machine slot or a device plugged in for testing, when it is not on the list yet. The person at the Mac sees it at once in the panel and Settings, with your session's name. Adding it does not give it to you: call request_resource before you use it.",
            "inputSchema": [
                "type": "object",
                "properties": fieldProperties(adding: true),
                "required": ["resource", "name", "covers"],
            ],
        ],
        [
            "name": .string(Affordances.edit.toolName!),
            "title": "Edit a resource",
            "description": "Change some fields of a resource on the list and keep the rest. Pass only what changes. Holds and lines stay as they are. You cannot change its short name while someone else holds it or waits for it. The person at the Mac sees the change at once, with your session's name.",
            "inputSchema": [
                "type": "object",
                "properties": fieldProperties(adding: false),
                "required": ["resource"],
            ],
        ],
        [
            "name": .string(Affordances.remove.toolName!),
            "title": "Remove a resource",
            "description": "Take a resource off the list, such as a virtual machine slot that is gone. Refused while someone else holds it or waits for it; the answer says who. If you hold it yourself, your hold ends with it.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "resource": ["type": "string", "description": "The resource's short name, such as \"mac-vm-2\"."],
                ],
                "required": ["resource"],
            ],
            "annotations": ["destructiveHint": true],
        ],
    ]

    /// The arguments of `add_resource` and `edit_resource`.
    static func fieldProperties(adding: Bool) -> JSONValue {
        var properties: [String: JSONValue] = [
            "resource": [
                "type": "string",
                "description": .string(adding
                    ? "The short name agents will pass: lower-case letters and digits, with single hyphens between words, up to \(ResourceLimits.shortNameLength) characters, such as \"mac-vm-1\"."
                    : "The short name of the resource to change, such as \"mac-vm-1\"."),
            ],
            "name": [
                "type": "string", "maxLength": .number(Double(ResourceLimits.nameLength)),
                "description": "The name people see, such as \"Mac VM 1\".",
            ],
            "covers": [
                "type": "string", "maxLength": .number(Double(ResourceLimits.coversLength)),
                "description": "One line telling agents what holding it covers, such as \"The macOS virtual machine in slot 1: starting it, installing apps on it, and driving its screen.\"",
            ],
            "shows": [
                "type": "string", "enum": .array(ResourceLook.allCases.map { .string($0.rawValue) }),
                "description": .string("Its colour in the menu bar while an agent holds it: red for the loudest, then orange, then white.\(adding ? " White unless you say." : "")"),
            ],
            "hold_limit_minutes": [
                "type": "integer", "minimum": 0, "maximum": .number(Double(ResourceLimits.holdLimitMinutes.upperBound)),
                "description": .string("How long an agent keeps it while others wait, in minutes. 0 is no limit.\(adding ? " \(ResourceLimits.defaultHoldLimitMinutes) unless you say." : "")"),
            ],
            "symbol": [
                "type": "string", "enum": .array(Resource.symbolChoices.map { .string($0) }),
                "description": "The SF Symbols name its menu bar badge shows.",
            ],
            "shared": [
                "type": "boolean",
                "description": .string("True when several agents may hold it at once.\(adding ? " One at a time unless you say." : "")"),
            ],
            "advised_holders": [
                "type": "integer", "minimum": 0, "maximum": .number(Double(ResourceLimits.advisedHolders.upperBound)),
                "description": "For a shared resource, how many should hold it at once. Advice, not a limit. 0 is no number.",
            ],
        ]
        if !adding {
            properties["new_short_name"] = [
                "type": "string",
                "description": "A new short name. Refused while someone else holds it or waits for it.",
            ]
        }
        return .object(properties)
    }

    /// The result of `tools/call`, or nil when the call was cancelled.
    private func callTool(_ params: JSONValue) async -> JSONValue? {
        let arguments = params["arguments"] ?? [:]
        let resource = arguments["resource"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch params["name"]?.string {
            case Affordances.list.toolName:
                let reply = try await lamp.send(.status())
                return Self.text(ResourceWords.prefix(reply.notices) + ResourceWords.list(reply.statuses ?? [], now: clock()))
            case Affordances.request.toolName:
                guard let resource, !resource.isEmpty else { return try await noResourceNamed() }
                return try await requestResource(resource, arguments, progressToken: params["_meta"]?["progressToken"])
            case Affordances.release.toolName:
                guard let resource, !resource.isEmpty else { return try await noResourceNamed() }
                return try await releaseResource(resource)
            case Affordances.status.toolName:
                if let resource, !resource.isEmpty {
                    let reply = try await lamp.send(.status(resource))
                    if let unknown = Self.unknown(reply) { return unknown }
                    return Self.text(ResourceWords.prefix(reply.notices) + Self.words(reply) {
                        ResourceWords.renamedNote(reply, $0.resource) + ResourceWords.status($0, now: self.clock())
                    })
                }
                let reply = try await lamp.send(.status())
                return Self.text(ResourceWords.prefix(reply.notices) + ResourceWords.statuses(reply.statuses ?? [], now: clock()))
            case Affordances.add.toolName:
                guard let resource, !resource.isEmpty else {
                    return Self.text(ResourceWords.refused(ListRefusal(.invalidShortName, detail: ""), fields: .mcp), isError: true)
                }
                return try await changeList(.add(resource, Self.change(arguments)))
            case Affordances.edit.toolName:
                guard let resource, !resource.isEmpty else { return try await noResourceNamed() }
                return try await changeList(.edit(resource, Self.change(arguments)))
            case Affordances.remove.toolName:
                guard let resource, !resource.isEmpty else { return try await noResourceNamed() }
                return try await changeList(.remove(resource))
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
        var notices = ResourceWords.prefix(first.notices) + ResourceWords.renamedNote(first, status.resource)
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
            + ResourceWords.renamedNote(before, was.resource)
        return Self.text(notices + ResourceWords.released(before: was, after: after.status ?? was, now: clock()))
    }

    /// Adds, changes, or removes a resource, and says what happened.
    private func changeList(_ message: LampMessage) async throws -> JSONValue {
        let reply = try await lamp.send(message)
        if let unknown = Self.unknown(reply) { return unknown }
        let notices = ResourceWords.prefix(reply.notices) + (reply.status.map { ResourceWords.renamedNote(reply, $0.resource) } ?? "")
        if let refusal = reply.refusal {
            return Self.text(
                notices + ResourceWords.refused(refusal, removing: message.kind == .removeResource, fields: .mcp), isError: true)
        }
        guard let changed = reply.changed else {
            if reply.error != nil, reply.id == 0 { return Self.text(ResourceWords.appCannotChangeList, isError: true) }
            return Self.text(reply.error ?? "Tally Lamp did not answer.", isError: true)
        }
        let words = switch message.kind {
        case .addResource: ResourceWords.added(changed)
        case .editResource: ResourceWords.edited(changed, renamedFrom: message.change?.key == nil ? nil : (reply.formerKey ?? message.resource))
        default: ResourceWords.removed(changed)
        }
        return Self.text(notices + words)
    }

    /// The fields an agent gave to `add_resource` or `edit_resource`. A value of the wrong type
    /// is left out, as if not given.
    static func change(_ arguments: JSONValue) -> ResourceChange {
        ResourceChange(
            key: arguments["new_short_name"]?.string,
            name: arguments["name"]?.string,
            covers: arguments["covers"]?.string,
            shows: arguments["shows"]?.string.flatMap { ResourceLook(rawValue: $0.lowercased()) },
            holdLimitMinutes: arguments["hold_limit_minutes"]?.int,
            symbol: arguments["symbol"]?.string,
            shared: arguments["shared"]?.boolValue,
            advisedHolders: arguments["advised_holders"]?.int)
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
