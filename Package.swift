// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "mac-tally-lamp",
    platforms: [.macOS(.v27)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        // The list of resources, who holds and waits for each, the messages between the app and
        // its helpers, and the local socket they travel over. No UI. Every rule lives here and
        // is tested.
        .target(name: "MacTallyLampCore"),
        // The MCP server that agents start: JSON-RPC over stdin and stdout, its four tools, and
        // the sentences they answer with. It talks to the running app through the socket. No UI.
        .target(name: "MacTallyLampMCP", dependencies: ["MacTallyLampCore"]),
        // `mac-tally-lamp-ctl`'s arguments, and holding a resource while a command runs. No UI.
        .target(name: "MacTallyLampCtl", dependencies: ["MacTallyLampCore", "MacTallyLampMCP"]),
        // The app: the menu bar item, the lamp, and Settings.
        .executableTarget(
            name: "mac-tally-lamp",
            dependencies: ["MacTallyLampCore", .product(name: "Sparkle", package: "Sparkle")]
        ),
        // The MCP helper. `scripts/bundle.sh` puts it in the app bundle next to the app.
        .executableTarget(name: "mac-tally-lamp-mcp", dependencies: ["MacTallyLampMCP"]),
        // The command for scripts. `scripts/bundle.sh` puts it in the app bundle next to the app.
        .executableTarget(name: "mac-tally-lamp-ctl", dependencies: ["MacTallyLampCtl"]),
        .testTarget(name: "MacTallyLampCoreTests", dependencies: ["MacTallyLampCore"]),
        .testTarget(
            name: "MacTallyLampMCPTests", dependencies: ["MacTallyLampMCP", "MacTallyLampCore", "MacTallyLampCtl"]),
    ]
)
