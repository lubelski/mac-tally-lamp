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
        return "The resources on this Mac, by the short name to pass:\n" + rows.joined(separator: "\n")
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
        let asked = "There is no resource named \u{201C}\(name)\u{201D}."
        guard !list.isEmpty else { return asked + " " + emptyList }
        let names = list.map { label($0.resource) }.joined(separator: ", ")
        return asked + " The resources are \(names). Call list_resources to see what each covers."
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
        case .resourceRemoved: "The person at the Mac took \(it) off the list. You no longer hold it or wait for it."
        }
    }

    /// The notices as sentences to put before an answer, each followed by a space.
    public static func prefix(_ notices: [ResourceNotice]?) -> String {
        (notices ?? []).map { notice($0) + " " }.joined()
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
