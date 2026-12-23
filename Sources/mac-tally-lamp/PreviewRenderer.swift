import AppKit
import MacTallyLampCore
import SwiftUI

/// `--render-previews <folder>`: draws each key view offscreen with sample sessions, writes PNG
/// files, and exits. It never shows a window, never takes focus, never opens the socket, and
/// never reads or writes the real data folder or preferences. The sessions, folders, and people
/// in it are stand-ins.
///
/// The menu bar item's panel is a window the system makes for `MenuBarExtra`, which cannot be
/// drawn offscreen, so its content view is drawn alone. The same goes for the edit sheet.
@MainActor
enum PreviewRenderer {
    static let argument = "--render-previews"

    static func render(to folder: URL) {
        let app = NSApplication.shared
        // No Dock icon, no menu bar, and no activation.
        app.setActivationPolicy(.prohibited)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            print("Could not create \(folder.path): \(error.localizedDescription)")
            exit(1)
        }

        let suite = "dev.lubelski.mac-tally-lamp.preview"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        var written: [URL] = []
        func save(_ name: String, _ image: NSBitmapImageRep?) {
            guard let image, let data = image.representation(using: .png, properties: [:]) else {
                print("Could not render \(name)")
                return
            }
            let url = folder.appending(path: "\(name).png")
            do {
                try data.write(to: url)
                written.append(url)
            } catch {
                print("Could not write \(url.path): \(error.localizedDescription)")
            }
        }
        let looks: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]
        let now = Sample.at(14)

        // The menu bar item in each state, for each choice of what it shows, on a light and a
        // dark menu bar.
        for (look, appearance) in looks {
            save("menu-bar-\(look)", fitted(
                MenuBarStrip(), width: MenuBarStrip.width, now: now, defaults: defaults, appearance: appearance))
        }

        // The panel the item opens, in each state.
        for (name, service) in Sample.panelStates() {
            for (look, appearance) in looks {
                save("panel-\(name)-\(look)", fitted(
                    ResourcePanel(service: service, updater: .unavailable(), showsUpdatesForPreview: true),
                    width: ResourcePanel.width, now: now, defaults: defaults,
                    appearance: appearance))
            }
        }

        // Settings, each section, with the agents at work, one of which added a resource and
        // changed another.
        let service = Sample.agentsAtWorkChangingTheList()
        let controller = LampController(
            service: service, dataFolder: Sample.dataFolder, executablesFolder: Sample.executablesFolder,
            updater: .unavailable(), store: nil)
        for section in SettingsSection.allCases {
            defaults.set(section.rawValue, forKey: SettingsRootView.selectedSectionKey)
            for (look, appearance) in looks {
                save("settings-\(section.rawValue)-\(look)", window(
                    SettingsRootView(controller: controller),
                    size: SettingsRootView.size, now: now, defaults: defaults, appearance: appearance))
            }
        }

        // The sheet behind Edit…, for Browser, for the shared Agent browser, for a new resource
        // being named, and for Duplicate.
        let browser = service.claims.resource("browser")!
        let agentBrowser = service.claims.resource(Sample.agentBrowser.key)!
        let named = Resource(key: "", name: "Studio speakers", covers: "", shows: .red, holdLimitMinutes: 10)
        for (name, edit) in [
            ("browser", ResourceEdit(resource: browser, replacing: browser.key)),
            ("shared", ResourceEdit(resource: agentBrowser, replacing: agentBrowser.key)),
            ("new", ResourceEdit(resource: named, replacing: nil)),
            ("duplicate", ResourceEdit(resource: browser.duplicate(in: service.claims.resources), replacing: nil)),
        ] {
            for (look, appearance) in looks {
                save("settings-resources-sheet-\(name)-\(look)", fitted(
                    ResourceEditSheet(edit: edit, list: service.claims.resources, done: { _ in }, cancel: {}),
                    width: ResourceEditSheet.width, now: now, defaults: defaults, appearance: appearance))
            }
        }

        // General as a release build shows it, with the Updates group.
        let detailWidth = SettingsRootView.size.width - SettingsRootView.sidebarWidth
        save("settings-general-release-build", window(
            GeneralSettingsView(service: service, updater: .unavailable(), showsUpdatesForPreview: true)
                .frame(width: detailWidth),
            size: CGSize(width: detailWidth, height: 420), now: now, defaults: defaults))

        // Guidance as one long page, since the pane scrolls.
        for (look, appearance) in looks {
            save("settings-guidance-whole-page-\(look)", fitted(
                GuidanceSettingsView(service: service, scrolls: false), width: detailWidth, now: now, defaults: defaults,
                appearance: appearance))
        }

        for url in written { print(url.path) }
    }

    /// A view at a fixed width, as tall as it needs.
    private static func fitted(
        _ view: some View, width: CGFloat, now: Date, defaults: UserDefaults, appearance: NSAppearance.Name
    ) -> NSBitmapImageRep? {
        let probe = NSHostingView(rootView: view.frame(width: width).environment(\.frozenNow, now).defaultAppStorage(defaults))
        let height = ceil(probe.fittingSize.height)
        return window(view, size: CGSize(width: width, height: height), now: now, defaults: defaults, appearance: appearance)
    }

    /// A view drawn in a window that is never put on screen.
    private static func window(
        _ view: some View, size: CGSize, now: Date, defaults: UserDefaults, appearance: NSAppearance.Name = .aqua,
        background: Bool = true
    ) -> NSBitmapImageRep? {
        let root = view
            .environment(\.frozenNow, now)
            .environment(\.isRenderingPreview, true)
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height)
            // A real window draws its background behind the content. This one is never on
            // screen, so draw it here, or areas without a background come out transparent.
            .background(background ? Color(nsColor: .windowBackgroundColor) : .clear)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        // Give SwiftUI a moment to lay out and fill the lists. The window stays off screen.
        for _ in 0..<5 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.contentView = nil
        return rep
    }
}

/// The menu bar item in each state, for each choice of what it shows, at its real size on a
/// stand-in menu bar, with a copy at twice the size under each.
private struct MenuBarStrip: View {
    static let width: CGFloat = 1270

    /// Sound held by docs-site, the browser by acme-web, and the phone by PxOS, as in the design.
    /// Then the shared Agent browser held by 1, 3, 9, and 10 sessions between sound and the
    /// phone, past its advised 8 at 9 and 10.
    static let marks: [(String, MenuBarMark)] = {
        func badge(_ key: String, _ holder: String, count: Int = 1) -> MenuBarBadge {
            let resource = (Resource.defaults + [Sample.agentBrowser]).first { $0.key == key }!
            return MenuBarBadge(
                key: key, symbol: resource.symbol, look: resource.shows, holder: holder, count: count,
                overAdvised: resource.isOverAdvised(count))
        }
        func shared(_ count: Int) -> MenuBarMark {
            .held([badge("sound", "docs-site"), badge(Sample.agentBrowser.key, "acme-web (wt-02)", count: count), badge("pixel-phone", "PxOS")])
        }
        return [
            ("Nothing held", .nothingHeld),
            ("One held", .held([badge("sound", "docs-site")])),
            ("Three held", .held([
                badge("sound", "docs-site"), badge("browser", "acme-web (wt-02)"), badge("pixel-phone", "PxOS"),
            ])),
            ("Shared, held by 1", shared(1)),
            ("Shared, held by 3", shared(3)),
            ("Shared, by 9, over 8", shared(9)),
            ("Shared, by 10, over 8", shared(10)),
            ("Cannot reach", .unreachable),
        ]
    }()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
            GridRow {
                Text("")
                ForEach(MenuBarShows.allCases) { shows in
                    Text("Menu bar shows: \(shows.title.lowercased())").font(.headline)
                }
            }
            ForEach(Self.marks, id: \.0) { name, mark in
                GridRow(alignment: .top) {
                    Text(name).font(.caption).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
                    ForEach(MenuBarShows.allCases) { shows in
                        cell(MenuBarDot.image(mark, shows: shows))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(scheme == .dark ? Color(white: 0.1) : Color(white: 0.96))
    }

    private func cell(_ image: NSImage) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            // Real size, on a menu bar strip, with stand-in items to its right.
            HStack(spacing: 10) {
                Image(nsImage: image)
                Image(systemName: "wifi").font(.system(size: 13))
                Text("Tue 4:12 PM").font(.system(size: 13))
            }
            .padding(.horizontal, 10)
            .frame(width: 540, height: 24, alignment: .trailing)
            .background(bar)
            // Twice as large.
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: image.size.width * 2, height: image.size.height * 2)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(width: 540, alignment: .trailing)
                .background(bar)
        }
    }

    private var bar: Color { scheme == .dark ? Color(white: 0.16) : Color(white: 0.88) }
}

/// Stand-in sessions for previews. No real people, folders, or projects.
@MainActor
enum Sample {
    static let dataFolder = URL(filePath: "/Users/rchen/Library/Application Support/mac-tally-lamp", directoryHint: .isDirectory)
    static let executablesFolder = URL(filePath: "/Users/rchen/Applications/mac-tally-lamp.app/Contents/MacOS", directoryHint: .isDirectory)

    /// 2 PM today, plus `minutes`.
    static func at(_ minutes: Double) -> Date {
        Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!.addingTimeInterval(minutes * 60)
    }

    /// A shared resource agents may hold several at a time, with 8 advised.
    nonisolated static let agentBrowser = Resource(
        key: "agent-browser", name: "Agent browser",
        covers: "The headless browser agents drive from the command line. Several may use it at once.",
        shows: .orange, holdLimitMinutes: nil, symbol: "macwindow", shared: true, advisedHolders: 8)

    /// The five defaults with the shared Agent browser after Browser.
    static let resources: [Resource] = {
        var list = Resource.defaults
        list.insert(agentBrowser, at: 3)
        return list
    }()

    static func panelStates() -> [(String, LampService)] {
        [
            ("agents-at-work", agentsAtWork()),
            ("shared-over-advised", sharedOverAdvised()),
            ("on-a-call", onACall()),
            ("asked-to-finish", wantingWhatAnAgentHas()),
            ("nothing-held", made { _, _ in }),
        ]
    }

    /// acme-web has the screen with docs-site waiting for it, docs-site has the browser, and a
    /// script syncing the phone has the phone. acme-web, docs-site, and PxOS share the Agent
    /// browser, acme-web through a command it runs, which joins its session.
    static func agentsAtWork() -> LampService {
        made { service, clock in
            let web = connect(service, "acme-web (wt-02)", "claude-code 2.1.0", "/Users/rchen/dev/acme-web/.wt/wt-02", session: "acme-web-session")
            let webScript = connect(service, "acme-web (wt-02)", "mac-tally-lamp-ctl", "/Users/rchen/dev/acme-web/.wt/wt-02", session: "acme-web-session")
            let docs = connect(service, "docs-site", "codex 0.9.2", "/Users/rchen/dev/docs-site")
            let sync = connect(service, "phone-sync", "mac-tally-lamp-ctl", "/Users/rchen/dev/phone-sync")
            let pxos = connect(service, "PxOS", "claude-code 2.1.0", "/Users/rchen/dev/pxos")
            _ = connect(service, "acme-api", "claude-code 2.1.0", "/Users/rchen/dev/acme-api")
            clock.now = at(-46)
            _ = service.handle(.request("pixel-phone", purpose: "sync the test library", wait: true), from: sync)
            clock.now = at(2)
            _ = service.handle(.request("browser", purpose: "check the docs build", wait: true), from: docs)
            clock.now = at(4)
            _ = service.handle(.request(agentBrowser.key, purpose: "read the release notes", wait: true), from: pxos)
            clock.now = at(6)
            _ = service.handle(.request(agentBrowser.key, purpose: "crawl the docs for dead links", wait: true), from: docs)
            clock.now = at(9)
            _ = service.handle(.request(agentBrowser.key, purpose: "log in to the staging site", wait: true), from: webScript)
            clock.now = at(10)
            _ = service.handle(.request("screen", purpose: "check that the Settings window draws", wait: true), from: web)
            clock.now = at(12)
            _ = service.handle(.request("screen", purpose: "screenshot the landing page", wait: true), from: docs)
        }
    }

    /// The agents at work, where acme-web added a slot for a virtual machine and docs-site
    /// changed what Agent browser covers, so Settings, Resources shows who changed each.
    static func agentsAtWorkChangingTheList() -> LampService {
        let service = agentsAtWork()
        let web = service.claims.connections.first { $0.value.identity.client == "claude-code 2.1.0" && $0.value.identity.name == "acme-web (wt-02)" }!.key
        let docs = service.claims.connections.first { $0.value.identity.name == "docs-site" }!.key
        _ = service.handle(.add("mac-vm-1", ResourceChange(
            name: "Mac VM 1", covers: "The macOS virtual machine in slot 1: starting it, installing apps on it, and driving its screen.",
            holdLimitMinutes: 0, symbol: "desktopcomputer")), from: web)
        _ = service.handle(.edit(agentBrowser.key, ResourceChange(
            covers: "The headless browser agents drive from the command line, each with its own session.")), from: docs)
        return service
    }

    /// Ten sessions share the Agent browser, two past its advised 8.
    static func sharedOverAdvised() -> LampService {
        made { service, clock in
            let names = [
                "acme-web (wt-02)", "acme-web (wt-03)", "docs-site", "PxOS", "phone-sync", "acme-api",
                "docs-site (wt-01)", "acme-web (wt-04)", "acme-api (wt-02)", "PxOS (wt-05)",
            ]
            for (index, name) in names.enumerated() {
                let session = connect(service, name, "claude-code 2.1.0", "/Users/rchen/dev/\(name)")
                clock.now = at(Double(index))
                _ = service.handle(.request(agentBrowser.key, purpose: "", wait: true), from: session)
            }
        }
    }

    /// The person is on a call, with Do Not Disturb on the screen and sound. The phone's sync
    /// carries on.
    static func onACall() -> LampService {
        made { service, clock in
            let sync = connect(service, "phone-sync", "mac-tally-lamp-ctl", "/Users/rchen/dev/phone-sync")
            clock.now = at(-46)
            _ = service.handle(.request("pixel-phone", purpose: "sync the test library", wait: true), from: sync)
            clock.now = at(2)
            service.setDoNotDisturb(true, for: "screen")
            service.setDoNotDisturb(true, for: "sound")
        }
    }

    /// The person switched Do Not Disturb on over acme-web's hold of the screen 20 seconds ago.
    static func wantingWhatAnAgentHas() -> LampService {
        made { service, clock in
            let web = connect(service, "acme-web (wt-02)", "claude-code 2.1.0", "/Users/rchen/dev/acme-web/.wt/wt-02")
            let docs = connect(service, "docs-site", "codex 0.9.2", "/Users/rchen/dev/docs-site")
            let sync = connect(service, "phone-sync", "mac-tally-lamp-ctl", "/Users/rchen/dev/phone-sync")
            clock.now = at(-46)
            _ = service.handle(.request("pixel-phone", purpose: "sync the test library", wait: true), from: sync)
            clock.now = at(2)
            _ = service.handle(.request("browser", purpose: "check the docs build", wait: true), from: docs)
            clock.now = at(10)
            _ = service.handle(.request("screen", purpose: "check that the Settings window draws", wait: true), from: web)
            clock.now = at(14 - 20.0 / 60)
            service.setDoNotDisturb(true, for: "screen")
        }
    }

    private static func made(_ build: (LampService, Clock) -> Void) -> LampService {
        let clock = Clock(at(0))
        let service = LampService(resources: resources, clock: { clock.now })
        build(service, clock)
        clock.now = at(14)
        return service
    }

    private static func connect(
        _ service: LampService, _ name: String, _ client: String, _ folder: String, session: String? = nil
    ) -> ConnectionID {
        service.connect(AgentIdentity(name: name, client: client, folder: folder, session: session))
    }

    /// A clock the sample moves by hand.
    final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }
}
