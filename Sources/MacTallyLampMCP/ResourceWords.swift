import Foundation
import MacTallyLampCore

/// The sentences the tools and the command answer with. An agent reads them, so they say plainly
/// who holds each resource and what the agent should do next. Resources go by their short
/// names, in backticks, since that is what an agent passes.
public enum ResourceWords {
    /// Who holds one resource, who waits, and when a hold lapses.
    public static func status(_ status: ResourceStatus, now: Date) -> String {
        let it = label(status.resource)
        var sentences: [String] = []
        let agents = status.agentHolders
        if agents.count > 1 {
            let names = agents.map { party in party.isYou ? "you" + purpose(party) : party.name + purpose(party) }
            sentences.append("\(it) is shared, and \(agents.count) sessions hold it: \(names.joined(separator: ", ")).")
            if let advised = status.resource.advisedHolders, status.isOverAdvised {
                sentences.append("That is over the \(advised) advised for it.")
            }
            if agents.contains(where: \.isAskedToFinish) {
                sentences.append(status.yourHold?.isAskedToFinish == true
                    ? "The person at the Mac has asked every holder to finish with it, you included, and is next in line. Wrap up and call release_resource soon."
                    : "The person at the Mac has asked them to finish.")
            }
        } else if let holder = status.holder {
            let length = TimeFormat.duration(now.timeIntervalSince(holder.since))
            if holder.isYou {
                sentences.append("You hold \(it)\(purpose(holder)), and have for \(length).")
            } else if holder.isOperator {
                sentences.append("\(capitalized(holder.name)) holds \(it) with Do Not Disturb on, and has for \(length).")
            } else {
                sentences.append("\(holder.name) holds \(it)\(purpose(holder)), and has for \(length).")
            }
            if holder.isAskedToFinish {
                sentences.append(holder.isYou
                    ? "The person at the Mac has asked you to finish with it, and is next in line. Wrap up and call release_resource soon."
                    : "The person at the Mac has asked it to finish.")
            }
        } else {
            sentences.append("\(it) is free.")
        }
        if status.yourHold?.isThroughAnotherConnection == true {
            sentences.append(throughAnother)
        }
        sentences.append(line(status))
        if let ends = status.holdEnds, let holder = status.holder {
            let left = TimeFormat.duration(ends.timeIntervalSince(now))
            if holder.isYou {
                sentences.append("Others are waiting, so your hold lapses in \(left) unless you call request_resource again to renew it.")
            } else {
                sentences.append("Others are waiting, so its hold lapses in \(left) unless it renews.")
            }
        }
        return sentences.joined(separator: " ")
    }

    /// Every resource, one line each.
    public static func statuses(_ statuses: [ResourceStatus], now: Date) -> String {
        guard !statuses.isEmpty else { return emptyList }
        return statuses.map { status($0, now: now) }.joined(separator: "\n")
    }

    /// The list, with what each resource covers, how long an agent keeps it, and who has it.
    public static func list(_ statuses: [ResourceStatus], now: Date) -> String {
        guard !statuses.isEmpty else { return emptyList }
        let rows = statuses.map { status in
            let resource = status.resource
            let keeps = resource.holdLimit.map {
                "While others wait, an agent keeps it for \(TimeFormat.duration($0)) after it last asked."
            } ?? "An agent keeps it until it lets go."
            let shared = AgentGuidance.sharing(resource).map { $0 + " " } ?? ""
            return "- \(label(resource)) (\(resource.name)): \(resource.covers) \(shared)\(keeps) Now: \(summary(status))"
        }
        return "The resources on this Mac now, by the short name to pass. The person at the Mac and agents can change the list, so this can differ from the one in your instructions:\n"
            + rows.joined(separator: "\n")
            + "\nCall request_resource with the short name before you use one."
    }

    public static func granted(_ status: ResourceStatus, waited: TimeInterval?, now: Date) -> String {
        var text = "You hold \(label(status.resource))"
        if let waited, waited >= 1 { text += ", after waiting \(TimeFormat.duration(waited))" }
        text += ". Use it, then call release_resource right away, even if the work fails."
        return text + sharedNote(status) + " " + line(status) + lapse(status, now: now)
    }

    /// For a shared resource held by more than one session: how many hold it, and whether that
    /// is over its advised number. Empty otherwise. Starts with a space.
    public static func sharedNote(_ status: ResourceStatus) -> String {
        let count = status.agentHolders.count
        guard count > 1 else { return "" }
        var text = " \(label(status.resource)) is shared: \(count) sessions hold it now\(status.youHold ? ", you among them" : "")."
        if let advised = status.resource.advisedHolders, status.isOverAdvised {
            text += " That is over the \(advised) advised for it. You still have it."
        }
        return text
    }

    public static func renewed(_ status: ResourceStatus, now: Date) -> String {
        var text = "You still hold \(label(status.resource)), and your time starts over."
        if status.holder?.isAskedToFinish == true {
            text += " The person at the Mac has asked you to finish with it, and is next in line. Wrap up and call release_resource soon."
        }
        return text + sharedNote(status) + " " + line(status) + lapse(status, now: now)
    }

    /// Someone else holds the resource, and the agent asked not to wait.
    public static func busy(_ status: ResourceStatus, now: Date) -> String {
        Self.status(status, now: now)
            + " You did not ask to wait, so you are not in line. Do not use \(label(status.resource)). Call request_resource with wait_seconds when you need it, or do other work first."
    }

    public static func timedOut(_ status: ResourceStatus, waited: TimeInterval, now: Date) -> String {
        "You waited \(TimeFormat.duration(waited)) and did not get \(label(status.resource)). "
            + Self.status(status, now: now)
            + " You are out of the line now. Do not use it. Call request_resource again to wait longer, or do other work first."
    }

    /// The agent was waiting and is not any more, without getting the resource.
    public static func leftLine(_ status: ResourceStatus, now: Date) -> String {
        "You are out of the line for \(label(status.resource)), and do not hold it. " + Self.status(status, now: now)
            + " Do not use it. Call request_resource again when you need it."
    }

    public static func released(before: ResourceStatus, after: ResourceStatus, now: Date) -> String {
        let it = label(after.resource)
        if before.yourHold?.isThroughAnotherConnection == true {
            return "Your session holds \(it) through another of its connections, not this one, so this changed nothing. "
                + "That connection lets go of it when it ends or releases it."
        }
        if before.youHold {
            if after.youHold {
                return "You let go of \(it) here, but your session still holds it through another of its connections, which lets go of it when it ends or releases it."
            }
            let others = after.agentHolders
            if others.count > 1 {
                return "You let go of \(it). \(others.count) sessions still hold it."
            }
            if let next = after.holder {
                let stays = before.allHolders.contains { $0.name == next.name && !$0.isYou }
                return "You let go of \(it). \(capitalized(next.name)) \(stays ? "still holds" : "holds") it now."
            }
            return "You let go of \(it). It is free."
        }
        if before.yourPosition != nil {
            return "You left the line for \(it). " + status(after, now: now)
        }
        return "You did not hold \(it) or have a place in line for it. " + status(after, now: now)
    }

    /// What progress notifications say while an agent waits.
    public static func waitingProgress(_ status: ResourceStatus) -> String {
        let place = status.yourPosition.map { "Number \($0) in line for \(label(status.resource))." }
            ?? "In line for \(label(status.resource))."
        guard let holder = status.holder else { return place }
        return place + " \(capitalized(holder.name)) holds it."
    }

    /// The agent named a resource that is not on the list.
    public static func unknownResource(_ name: String, list: [ResourceStatus]) -> String {
        let asked = "There is no resource named \u{201C}\(name)\u{201D}. The list may have changed since you connected."
        guard !list.isEmpty else { return asked + " " + emptyList }
        let names = list.map { label($0.resource) }.joined(separator: ", ")
        return asked + " The resources now are \(names). Call list_resources for a fresh copy with what each covers."
    }

    /// The agent called a tool that needs a resource without naming one.
    public static func noResourceNamed(list: [ResourceStatus]) -> String {
        let asked = "Say which resource, by its short name."
        guard !list.isEmpty else { return asked + " " + emptyList }
        let names = list.map { label($0.resource) }.joined(separator: ", ")
        return asked + " The resources are \(names). Call list_resources to see what each covers."
    }

    public static func unavailable(_ error: LampUnavailable) -> String {
        "\(error.reason) Nobody is keeping track of who uses this Mac's screen and its other shared resources, so ask the person at the Mac before you use them."
    }

    /// What happened to the agent's hold or place in line, told once.
    public static func notice(_ notice: ResourceNotice) -> String {
        let it = "`\(notice.resource)`"
        return switch notice.notice {
        case .takenByOperator: "The person at the Mac took \(it) from you."
        case .skippedByOperator: "The person at the Mac ended your turn with \(it)."
        case .removedByOperator: "The person at the Mac took you out of the line for \(it)."
        case .holdLapsed: "Your hold on \(it) lapsed: others were waiting and you did not renew it in time."
        case .askedToFinish: "The person at the Mac turned on Do Not Disturb for \(it), and asks you to finish with it. You still hold it."
        case .resourceRemoved: "\(it) was taken off the list of resources. You no longer hold it or wait for it."
        }
    }

    /// The notices as sentences to put before an answer, each followed by a space.
    public static func prefix(_ notices: [ResourceNotice]?) -> String {
        (notices ?? []).map { notice($0) + " " }.joined()
    }

    // MARK: Changing the list

    /// What the words call each field an agent or a script can set: the MCP tools' argument
    /// names, or the command's options.
    public enum ChangeFields: Sendable {
        case mcp
        case command

        func newShortName() -> String { self == .mcp ? "new_short_name" : "--short-name" }
        func name() -> String { self == .mcp ? "name" : "--name" }
        func covers() -> String { self == .mcp ? "covers" : "--covers" }
        func holdLimit() -> String { self == .mcp ? "hold_limit_minutes" : "--hold-limit" }
        func symbol() -> String { self == .mcp ? "symbol" : "--symbol" }
        func shared() -> String { self == .mcp ? "shared" : "--shared" }
        func advised() -> String { self == .mcp ? "advised_holders" : "--advised" }
        func noneValue() -> String { self == .mcp ? "0" : "none" }
        func listCall() -> String { self == .mcp ? "list_resources" : "mac-tally-lamp-ctl list" }
        func editCall() -> String { self == .mcp ? "edit_resource" : "mac-tally-lamp-ctl resource edit" }
        func all() -> String {
            [newShortName(), name(), covers(), "shows", holdLimit(), symbol(), shared(), advised()]
                .map { self == .mcp ? $0 : ($0.hasPrefix("--") ? $0 : "--" + $0) }
                .joined(separator: ", ")
        }
    }

    /// The resource was added.
    public static func added(_ resource: Resource) -> String {
        "Added \(label(resource)) (\(resource.name)) to the list: \(AgentGuidance.entry(resource)) "
            + "The person at the Mac sees it in Settings and the panel now, with your name beside it. "
            + "Agents that connect from now on find it in their instructions, and agents already connected see it in list_resources. "
            + "Like any other, request it before you use it."
    }

    /// The resource was changed. `asked` is the name the agent gave for it.
    public static func edited(_ resource: Resource, asked: String) -> String {
        var text = "Saved. \(label(resource)) (\(resource.name)) is now: \(AgentGuidance.entry(resource))"
        if asked.caseInsensitiveCompare(resource.key) != .orderedSame,
           asked.caseInsensitiveCompare(resource.name) != .orderedSame {
            text += " Its short name is now \(label(resource)). The old one, `\(asked)`, reaches it until Tally Lamp restarts, but pass the new one from now on."
        }
        return text + " Holds and lines on it are as they were."
    }

    /// The resource was taken off the list.
    public static func removed(_ resource: Resource) -> String {
        "Took \(label(resource)) (\(resource.name)) off the list. If you held it or waited for it, you no longer do. "
            + "The person at the Mac can add it back in Settings."
    }

    /// Why a change to the list was refused. `action` says what was asked, such as "remove".
    public static func refused(_ refusal: ListRefusal, removing: Bool = false, fields: ChangeFields) -> String {
        let detail = refusal.detail ?? ""
        switch refusal.reason {
        case .inUse:
            let it = "`\(detail)`"
            var who: [String] = []
            if let holders = refusal.holders, !holders.isEmpty {
                who.append("\(capitalized(holders.joined(separator: " and "))) \(holders.count > 1 ? "hold" : "holds") it")
            }
            if let waiting = refusal.waiting, !waiting.isEmpty {
                who.append("\(waiting.joined(separator: " and ")) \(waiting.count > 1 ? "are" : "is") waiting for it")
            }
            let what = removing ? "take \(it) off the list" : "change its short name"
            return "Nothing changed: \(who.joined(separator: ", and ")), so you cannot \(what) now. "
                + "Ask whoever holds it to release it, or try again once it is free. Other fields can be changed while it is held. "
                + "The person at the Mac can still change it in Settings."
        case .invalidShortName:
            return "Nothing changed: \u{201C}\(detail)\u{201D} cannot be a short name. Use lower-case letters and digits, with single hyphens between words, up to \(ResourceLimits.shortNameLength) characters, such as `mac-vm-1`."
        case .shortNameTaken:
            return "Nothing changed: another resource already has the short name `\(detail)`. Pick another, or call \(fields.editCall()) to change that one."
        case .missingName:
            return "Nothing changed: a resource needs a name people see, such as \u{201C}Mac VM 1\u{201D}. Pass \(fields.name())."
        case .missingCovers:
            return "Nothing changed: a resource needs \(fields.covers()), one line telling agents what holding it covers, such as \u{201C}The macOS virtual machine in slot 1: starting it, installing apps on it, and driving its screen.\u{201D}"
        case .tooLong:
            let limit = detail == "name" ? ResourceLimits.nameLength : ResourceLimits.coversLength
            let field = detail == "name" ? fields.name() : fields.covers()
            return "Nothing changed: \(field) is too long. It takes at most \(limit) characters."
        case .unknownSymbol:
            return "Nothing changed: \u{201C}\(detail)\u{201D} is not a symbol Tally Lamp offers. Use one of: \(Resource.symbolChoices.joined(separator: ", "))."
        case .invalidHoldLimit:
            return "Nothing changed: \(fields.holdLimit()) takes \(fields.noneValue()) for no limit, or \(ResourceLimits.holdLimitMinutes.lowerBound) to \(ResourceLimits.holdLimitMinutes.upperBound) minutes, not \(detail)."
        case .invalidAdvisedHolders:
            return "Nothing changed: \(fields.advised()) is for a shared resource only (set \(fields.shared()) too), and takes \(fields.noneValue()) for no number, or \(ResourceLimits.advisedHolders.lowerBound) to \(ResourceLimits.advisedHolders.upperBound)."
        case .listFull:
            return "Nothing changed: the list already has \(ResourceLimits.listSize) resources, the most it holds. Ask the person at the Mac which to take off."
        case .nothingToChange:
            return "Nothing changed: say what to change, with any of \(fields.all())."
        case .other:
            return "Nothing changed: Tally Lamp refused the change\(detail.isEmpty ? "" : " to `\(detail)`"). Call \(fields.listCall()) to see the list as it is now."
        }
    }

    /// The app could not read a message to change the list, as an app from before agents could
    /// change it cannot.
    public static let appCannotChangeList = "Nothing changed: the running Tally Lamp is older than this helper and cannot change the list for agents. Ask the person at the Mac to update it (Check for Updates in its menu) or to make the change in Settings, Resources."

    /// The agent passed a short name the resource had earlier, before it was changed. Empty
    /// otherwise. Ends with a space.
    public static func renamedNote(asked: String, _ resource: Resource) -> String {
        let asked = asked.trimmingCharacters(in: .whitespacesAndNewlines)
        guard asked.caseInsensitiveCompare(resource.key) != .orderedSame,
              asked.caseInsensitiveCompare(resource.name) != .orderedSame else { return "" }
        return "`\(asked)` is now called \(label(resource)). Pass that from now on. "
    }

    // MARK: Pieces

    static let emptyList = AgentGuidance.emptyList

    /// How the answers name a resource: its short name, in backticks.
    public static func label(_ resource: Resource) -> String {
        "`\(resource.key)`"
    }

    private static func line(_ status: ResourceStatus) -> String {
        guard !status.waiting.isEmpty else { return "Nobody is waiting." }
        let names = status.waiting.enumerated().map { index, party in
            "\(index + 1). \(party.isYou ? "you" : party.name)\(purpose(party))"
        }
        return "Waiting, in order: \(names.joined(separator: ", "))."
    }

    static let throughAnother = "Your session holds it through another of its connections, such as a mac-tally-lamp-ctl hold, which lets go of it when it ends."

    /// "Free.", "You hold it.", "acme-web holds it, 2 waiting.", or "3 sessions hold it, you
    /// among them, over the 2 advised."
    private static func summary(_ status: ResourceStatus) -> String {
        let waiting = status.waiting.isEmpty ? "" : ", \(status.waiting.count) waiting"
        let agents = status.agentHolders
        if agents.count > 1 {
            var text = "\(agents.count) sessions hold it"
            if status.youHold { text += ", you among them" }
            if let advised = status.resource.advisedHolders, status.isOverAdvised { text += ", over the \(advised) advised" }
            return text + waiting + "."
        }
        guard let holder = status.holder else { return "Free." }
        if holder.isYou { return "You hold it\(waiting)." }
        return "\(capitalized(holder.name)) holds it\(waiting)."
    }

    private static func lapse(_ status: ResourceStatus, now: Date) -> String {
        guard status.youHold, let ends = status.holdEnds else { return "" }
        return " Your hold lapses in \(TimeFormat.duration(ends.timeIntervalSince(now))) unless you call request_resource again to renew it."
    }

    private static func purpose(_ party: ResourceStatus.Party) -> String {
        guard let purpose = party.purpose, !purpose.isEmpty else { return "" }
        return " (\u{201C}\(purpose)\u{201D})"
    }

    private static func capitalized(_ name: String) -> String {
        guard let first = name.first, first.isLowercase, name == ResourceStatus.operatorName else { return name }
        return first.uppercased() + name.dropFirst()
    }
}
