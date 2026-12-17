import AppKit
import MacTallyLampCore
import SwiftUI

/// What the menu bar item opens: one line per resource with a Do Not Disturb switch, then
/// Settings, Check for Updates, and Quit.
///
/// A panel rather than a menu, because a standard menu cannot hold a switch on each line. The
/// shape is the app's own. What is inside it is the system's: switches, a button, and text.
struct ResourcePanel: View {
    static let width: CGFloat = 320
    static let sideInset: CGFloat = 14

    let service: LampService
    /// Checks for updates. A build that cannot update itself shows the item turned off.
    let updater: AppUpdater
    /// Shows Check for Updates as a release build would, for `--render-previews`.
    var showsUpdatesForPreview = false
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Ticking { now in
            VStack(alignment: .leading, spacing: 0) {
                header
                if case .failed(let reason) = service.serving {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Agents cannot reach Tally Lamp")
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Self.sideInset)
                    .padding(.bottom, 6)
                }
                let statuses = service.claims.statuses(for: nil)
                if statuses.isEmpty {
                    Text("No resources. Add them in Settings.")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Self.sideInset)
                        .padding(.vertical, 4)
                }
                ForEach(statuses, id: \.resource.key) { status in
                    ResourceLine(status: status, now: now, service: service)
                }
                Divider()
                    .padding(.horizontal, Self.sideInset)
                    .padding(.vertical, 6)
                PanelMenuItem(title: "Settings…", shortcut: "⌘,") {
                    dismiss()
                    // A menu bar app is not active, and Settings would open behind the app in
                    // front. The person asked for the window, so bring the app forward.
                    NSApp.activate()
                    openSettings()
                }
                .keyboardShortcut(",")
                PanelMenuItem(title: "Check for Updates…", shortcut: "") {
                    dismiss()
                    // Sparkle's window comes forward only if the app is active.
                    NSApp.activate()
                    updater.checkForUpdates()
                }
                .disabled(!(updater.isAvailable || showsUpdatesForPreview))
                PanelMenuItem(title: "Quit Tally Lamp", shortcut: "⌘Q") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .padding(.bottom, 6)
            .frame(width: Self.width)
        }
    }

    private var header: some View {
        HStack {
            Text("Resources")
            Spacer()
            Text("Do Not Disturb")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, Self.sideInset)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

/// One resource: its dot, name, who has it, and its switch. "Take now" shows under the line
/// while the switch is on over an agent's hold. It adds to the bottom of the line, so the
/// name, the status, and the switch stay where they were.
struct ResourceLine: View {
    let status: ResourceStatus
    let now: Date
    let service: LampService

    private var agentHolds: Bool { !status.agentHolders.isEmpty }
    private var key: String { status.resource.key }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        ResourceDot(look: status.resource.shows, filled: agentHolds)
                        Text(status.resource.name).lineLimit(1)
                    }
                    Text(PanelText.statusLine(status, now: now))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, ResourceDot.diameter + 8)
                    if let holders = PanelText.holdersLine(status) {
                        // A shared resource held by several: who they are, under the count.
                        Text(holders)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .padding(.leading, ResourceDot.diameter + 8)
                    }
                }
                // A long status line stops before the switch rather than running under it.
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(isOn: Binding(
                    get: { status.doNotDisturb },
                    set: { service.setDoNotDisturb($0, for: key) }
                )) {
                    Text("Do Not Disturb for \(status.resource.name)")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }
            if status.holder?.isAskedToFinish == true {
                HStack(spacing: 8) {
                    Button("Take now") { service.takeNow(key) }
                        .controlSize(.small)
                    Text(status.agentHolders.count > 1 ? "Ends every turn without waiting" : "Ends its turn without waiting")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.leading, ResourceDot.diameter + 8)
            }
        }
        .padding(.horizontal, ResourcePanel.sideInset)
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
    }
}

/// A resource's dot: filled in its colour while an agent holds it, a hollow ring otherwise.
struct ResourceDot: View {
    static let diameter: CGFloat = 8

    let look: ResourceLook
    let filled: Bool

    var body: some View {
        Group {
            if filled {
                Circle().fill(Color(nsColor: MenuBarDot.color(look)))
            } else {
                Circle().strokeBorder(.secondary, lineWidth: 1.5)
            }
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .accessibilityHidden(true)
    }
}

/// A line at the foot of the panel that acts like a menu item: the title, its shortcut on the
/// right, and the selection colour under the pointer.
struct PanelMenuItem: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(hovering ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .foregroundStyle(hovering ? AnyShapeStyle(.white) : isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(hovering ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear)))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, ResourcePanel.sideInset - 8)
        .onHover { hovering = $0 && isEnabled }
    }
}
