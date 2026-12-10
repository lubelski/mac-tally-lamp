import AppKit
import MacTallyLampCore
import SwiftUI

// Until the new menu panel is built, the menu bar item and its menu show only the `screen`
// resource, with Do Not Disturb behind the old Claim, Release, and Take items.

/// The menu bar icon: a bulb, lit while an agent has the screen, a person while you have it,
/// and the number waiting beside it. A slashed bulb means agents cannot reach the app.
struct MenuBarLabel: View {
    let service: LampService

    var body: some View {
        let screen = service.claims.status(of: Resource.screenKey, for: nil)
        HStack(spacing: 3) {
            Image(systemName: Self.symbol(screen, serving: service.serving))
            if let screen, !screen.waiting.isEmpty {
                Text("\(screen.waiting.count)").monospacedDigit()
            }
        }
        .accessibilityLabel(Self.description(screen, serving: service.serving))
        .help(Self.description(screen, serving: service.serving))
    }

    static func symbol(_ screen: ResourceStatus?, serving: LampService.Serving) -> String {
        if case .failed = serving { return "lightbulb.slash" }
        guard let holder = screen?.holder else { return "lightbulb" }
        return holder.isOperator ? "person.fill" : "lightbulb.max.fill"
    }

    static func description(_ screen: ResourceStatus?, serving: LampService.Serving) -> String {
        if case .failed = serving { return "Tally Lamp: agents cannot reach it" }
        guard let screen else { return "Tally Lamp" }
        let waiting = screen.waiting.isEmpty ? "" : ", \(screen.waiting.count) waiting"
        guard let holder = screen.holder else { return "Tally Lamp: the screen is free" }
        if holder.isOperator { return "Tally Lamp: you have the screen\(waiting)" }
        return "Tally Lamp: \(holder.name) has the screen\(waiting)"
    }
}

/// The menu bar item's menu: who has the screen, who waits, and the controls for the person
/// at the Mac.
struct MenuBarMenu: View {
    let controller: LampController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let service = controller.service
        let claims = service.claims
        let now = service.now
        let screen = Resource.screenKey
        let turn = claims.turn(screen)

        if claims.resource(screen) == nil {
            Text("The screen is not on the list of resources")
        } else {
            switch turn.holder {
            case nil:
                Text("The screen is free")
            case .operator(let since):
                Text("You have the screen")
                Text("For \(TimeFormat.duration(now.timeIntervalSince(since)))")
            case .agent(let hold):
                Text("\(claims.displayName(of: hold.session)) has the screen")
                Text(hold.purpose.isEmpty
                    ? "For \(TimeFormat.duration(now.timeIntervalSince(hold.since)))"
                    : "\(hold.purpose) · \(TimeFormat.duration(now.timeIntervalSince(hold.since)))")
                if hold.askedToFinish { Text("Asked to finish. You are next.") }
            }

            if !turn.waiting.isEmpty {
                Divider()
                Text("Waiting")
                ForEach(Array(turn.waiting.enumerated()), id: \.element.session) { index, waiter in
                    Menu("\(index + 1). \(claims.displayName(of: waiter.session))") {
                        if !waiter.purpose.isEmpty { Text(waiter.purpose) }
                        Text("Waiting \(TimeFormat.duration(now.timeIntervalSince(waiter.since)))")
                        Divider()
                        Button("Remove from Line") { service.removeFromLine(waiter.session, resource: screen) }
                    }
                }
            }

            Divider()
            switch turn.holder {
            case nil:
                Button("Claim the Screen") { service.setDoNotDisturb(true, for: screen) }
            case .operator:
                Button("Release the Screen") { service.setDoNotDisturb(false, for: screen) }
            case .agent(let hold):
                if hold.askedToFinish {
                    Button("Stop Waiting for the Screen") { service.setDoNotDisturb(false, for: screen) }
                }
                Button("Take the Screen") { service.takeNow(screen) }
                Button("End \(claims.displayName(of: hold.session))’s Turn") { service.skipHolder(screen) }
            }
        }

        if case .failed(let reason) = service.serving {
            Divider()
            Text("Agents cannot reach Tally Lamp")
            Text(reason)
        }

        Divider()
        if controller.updater.isAvailable {
            Button("Check for Updates…") {
                NSApp.activate()
                controller.updater.checkForUpdates()
            }
            .disabled(!controller.updater.canCheck)
        }
        Button("Settings…") {
            // A menu bar app is not active, and Settings would open behind the app in front.
            // The person asked for the window, so bring the app forward.
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Tally Lamp") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
