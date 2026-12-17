import AppKit
import MacTallyLampCore
import SwiftUI

/// The app's scenes: the menu bar item with its panel, and Settings. Started from `main.swift`,
/// which handles `--render-previews` first.
struct MacTallyLampApp: App {
    @State private var controller = LampController.live()

    var body: some Scene {
        MenuBarExtra {
            ResourcePanel(service: controller.service, updater: controller.updater)
        } label: {
            MenuBarLabel(service: controller.service)
        }
        // A panel, not a menu, so each line can hold a switch.
        .menuBarExtraStyle(.window)

        Settings {
            SettingsRootView(controller: controller)
        }
    }
}

/// Owns the running parts: the claims and their socket, the stored list, and the updater.
@MainActor
@Observable
final class LampController {
    let service: LampService
    let updater: AppUpdater
    let dataFolder: URL
    /// The folder holding the MCP helper and the command, for the instructions in Settings.
    let executablesFolder: URL
    /// Where the list of resources is kept. Nil for previews, which keep it in memory only.
    @ObservationIgnored private let store: UserDefaults?

    init(service: LampService, dataFolder: URL, executablesFolder: URL, updater: AppUpdater, store: UserDefaults?) {
        self.service = service
        self.dataFolder = dataFolder
        self.executablesFolder = executablesFolder
        self.updater = updater
        self.store = store
    }

    /// The app as it runs: serving the socket in the data folder, with the list from its
    /// preferences.
    static func live() -> LampController {
        let service = LampService(resources: ResourceStore.load())
        let controller = LampController(
            service: service,
            dataFolder: AppPaths.dataFolder(),
            executablesFolder: executablesFolder(in: Bundle.main),
            updater: AppUpdater(claims: { service.claims }),
            store: .standard)
        service.onChange = { [weak controller] in controller?.changed() }
        service.start(socket: AppPaths.socket(in: controller.dataFolder))
        // Remove the socket file on the way out, so a helper does not find a dead one.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { service.stop() }
        }
        return controller
    }

    /// `Contents/MacOS` inside this app's bundle. Outside a bundle, such as in a preview, where
    /// a copy installed in `~/Applications` would have it.
    static func executablesFolder(in bundle: Bundle) -> URL {
        let app = bundle.bundleURL.pathExtension == "app"
            ? bundle.bundleURL
            : URL.homeDirectory.appending(path: "Applications/mac-tally-lamp.app", directoryHint: .isDirectory)
        return app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
    }

    /// The MCP helper agents start.
    var helperPath: String { executablesFolder.appending(path: AppPaths.helperName).path }
    /// The command scripts run.
    var commandPath: String { executablesFolder.appending(path: AppPaths.commandName).path }

    /// Replaces the list of resources, as the person edits it in Settings, and keeps it.
    func setResources(_ resources: [Resource]) {
        service.setResources(resources)
        if let store { ResourceStore.save(service.claims.resources, to: store) }
    }

    private func changed() {
        updater.installPendingUpdate()
    }
}
