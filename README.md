# mac-tally-lamp

<img src="docs/icon.png" width="128" alt="The Tally Lamp icon: a white display with a round lamp above it, on red">

A tally lamp for a Mac that agents share. Agents, scripts, and the person at the Mac take turns with the things only one of them can use at a time: the screen, keyboard, and mouse, and others such as sound, a browser an agent drives, or a phone plugged in for testing. A resource can also be shared, so that several use it at once and the person at the Mac can see how many do. The name comes from a broadcast tally light, which tells a studio which camera is live.

- The app keeps a list of resources. Screen, Sound, Browser, Pixel phone, and E-reader are written on first run. The person at the Mac edits the list in Settings, and agents and scripts through the running app, which saves each change at once and keeps every hold.
- An agent asks for a resource through MCP before it uses it, and gives it back when it is done. When someone else holds it, the agent waits in line. A script does the same with `mac-tally-lamp-ctl`.
- The menu bar shows a badge for each resource an agent holds, in the order of the Resources list: a small rounded shape in the resource's colour (red, orange, or white) holding the resource's symbol. Settings, General, "Menu bar shows" adds the name of the session that holds it. A shared resource held by more than one session shows how many instead, underlined once that is past its advised number. It is a small hollow ring while no agent holds anything, and what the person holds through Do Not Disturb makes no badge.
- Clicking it opens a panel with one line per resource, saying who has it, and a Do Not Disturb switch for the person at the Mac. On while the resource is free, they hold it. On while an agent holds it, the agent is asked to finish and the person is next in line, and Take now takes it at once.

It is cooperative. It tells agents whose turn it is, and nothing stops an agent that does not ask.

<img src="docs/panel.png" width="320" alt="The panel: Screen held by acme-web (wt-02) for 4 minutes with docs-site waiting, Browser held by docs-site, Pixel phone held by phone-sync, Sound and E-reader free, each with its Do Not Disturb switch off">

## Connecting an agent

The app carries an MCP server, `mac-tally-lamp-mcp`, in its bundle. Each agent session starts its own copy, which talks to the running app. Add it once per agent. For Claude Code, at user scope so every project gets it:

```sh
claude mcp add --scope user tally-lamp -- ~/Applications/mac-tally-lamp.app/Contents/MacOS/mac-tally-lamp-mcp
```

Settings, Agents shows this command with the app's real path, and the entry for other agents' `mcpServers` settings.

| Tool | What it does |
|---|---|
| `list_resources` | Lists the resources by the short name to pass, with what holding each covers, how long an agent keeps it while others wait, and who has it. |
| `request_resource` | Gets a resource, or waits in line for it, up to `wait_seconds` (300 unless the agent says). Calling it again while holding renews the hold. A name that is not on the list is an error that gives the names that are. |
| `release_resource` | Gives a resource back, or leaves its line. |
| `resource_status` | Says who holds a resource and who is waiting, or every resource when none is named. Changes nothing. |
| `add_resource` | Adds a resource, such as a virtual machine slot. The person sees it at once, with the agent's name. |
| `edit_resource` | Changes the fields given and keeps the rest. |
| `remove_resource` | Takes a resource off the list. |

The person at the Mac wins: an agent cannot remove a resource, or change its short name, while someone else holds it or waits for it, and the answer says who. Settings, Resources shows which agent or script last changed each resource, and when. A list changed outside the app, such as with `defaults write`, is picked up without a restart.

A session holds or waits for each resource on its own, and can wait for two at once with two calls. Its name, from its folder or the `name` it gives, is the same for all of them.

An agent is one session however it connects: its MCP server and every `mac-tally-lamp-ctl` it runs share a session key. The key is, in order, `--session <key>` on the command or `TALLY_LAMP_SESSION` in the environment, then `CLAUDE_CODE_SESSION_ID`, which Claude Code sets for its shell and its MCP servers, then the nearest process above that is not a shell. Asking for a resource the session already holds through another connection renews the hold. Each connection lets go only of what it asked for, so a `hold` that ends leaves the agent's own hold in place.

A resource is one at a time, the default, or shared, set in its edit sheet. A shared one goes at once to every session that asks, with no line. It may have an advised number: past it, the answer says how many hold it and that this is over the number, and still grants it. Do Not Disturb on a shared resource asks every holder to finish and makes new requests wait, Take now takes it from all of them, and turning it off gives it to everyone waiting at once. When an agent connects, the server gives it the list of resources, with what each covers and its hold limit, and the rules: ask before using a resource, give it back right away, never use one someone else holds, and finish soon when the person at the Mac asks. Settings, Guidance shows that text.

## Scripts

`mac-tally-lamp-ctl` sits next to the MCP server in the bundle. A hold lasts only as long as its connection to the app, so the command wraps the work rather than claiming and exiting:

```sh
mac-tally-lamp-ctl hold pixel-phone --purpose "install the nightly build" -- adb install app.apk
mac-tally-lamp-ctl status
```

The command offers what the MCP tools do, from one table in `Affordances.swift`: `list` for `list_resources`, `hold` for `request_resource` and `release_resource`, `status [<resource>]` for `resource_status`, `guidance` for the text the server sends when an agent connects, and `resource add|edit|remove` for the three tools that change the list. Every verb takes `--session <key>`.

```sh
mac-tally-lamp-ctl resource add mac-vm-1 --name "Mac VM 1" --covers "The macOS virtual machine in slot 1." --hold-limit none
mac-tally-lamp-ctl resource edit mac-vm-1 --shows orange
mac-tally-lamp-ctl resource remove mac-vm-1
```

`hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command>` gets the resource, waiting in line up to `--wait` seconds (300 unless told, 0 for not at all), runs the command, and lets go when it exits, with the command's exit code. Its own codes are 64 for wrong arguments or a resource not on the list, 69 when Tally Lamp is not running, 75 when the resource was not free in time, and 127 when the command could not start. While the command runs, it prints to standard error when the person at the Mac asks it to finish or takes the resource, and the command keeps running. Like the MCP server, `hold` starts the app in the background when it is not running. `list`, `status`, and `guidance` never do.

## Running it

- `scripts/bundle.sh --install` builds the app, moves it to `~/Applications`, and launches it. An agent's MCP server also starts the app in the background if it is not running.
- The menu bar item grows by one badge as an agent takes a resource and shrinks as it lets go. The item grows from its left edge, so the badges to the right of a new one stay where they were. A ring with a stroke through it means agents cannot reach the app, because its socket failed.
- Settings, Resources lists the resources as plain rows. Each row's ellipsis menu has Edit…, Duplicate, and Remove, and Edit… opens a sheet with every field: the name, the short name agents pass, the line that tells them what it covers, its colour, its menu bar badge's symbol, one at a time or shared with an advised number, and its hold limit. Nothing changes until Save. Add Resource, above the list, makes a new resource or adds back one of the five defaults. Settings, General has Do Not Disturb for every resource, which turns every switch on and, when turned off, puts each back as it was.
- Settings, Guidance shows, read-only, the whole text an agent reads when it connects: a paragraph about sharing, the resources written from the list, and the rules.
- The panel has Check for Updates… under Settings…. Only a release build can update itself, so in any other build it is turned off.
- While others wait, an agent keeps a resource for its hold limit after it last asked, then the next in line gets it. The screen, sound, and browser have 10 minutes, and the phone and e-reader have no limit. With nobody waiting, an agent keeps it until it lets go.
- The app keeps the list of resources with its preferences, checks it every two seconds for a change made outside the app, and keeps its socket, which the MCP servers and the command connect to, in `~/Library/Application Support/mac-tally-lamp/`. Who holds what lives in memory, so quitting the app clears it.

## Working in this repo

- `swift build` and `swift test` build the code and run the tests. The socket tests listen in the temporary folder, never the real one.
- Run only the bundle, not `swift run`. The bundle has the `Info.plist` that keeps the app out of the Dock, and the MCP server and the command next to the app. `scripts/bundle.sh` without flags builds `build/mac-tally-lamp.app` and launches nothing.
- `scripts/render-previews.sh` draws the menu bar item in each state for both choices of "Menu bar shows" (`menu-bar-light.png`, `menu-bar-dark.png`), the panel in each state, every Settings section, Guidance again as one whole page since the pane scrolls, and the edit sheet for an existing, a new, and a duplicated resource, to `build/previews`, light and dark, without opening a window. Pass another folder to draw there. The panel and the sheet live in windows the system makes, which cannot be drawn offscreen, so their content views are drawn alone. Offscreen windows are never key, so a switch that is on draws grey, not in the accent colour.
- To render `main` for before pictures, add a detached worktree at `origin/main` and run its script with this worktree's `build/previews-before` as the folder, then remove that worktree. An open menu cannot be drawn offscreen, so the renders show the Resources rows with their menus closed.
- `scripts/render-icon.sh` redraws the icon from `AppIconDrawing.swift`. `scripts/render-icon.sh 2` draws the other design.
- Where things live:
  - `Sources/MacTallyLampCore`: `Resource.swift` is the list and its five defaults. `ResourceClaims.swift` holds every rule: sessions and their connections, holders, shared resources, lines, lapses, and Do Not Disturb. `SessionKey.swift` works out the key that ties a session's connections together. `LampService.swift` runs them on the main actor and answers the socket. `LampWire.swift` is the message format. `Preferences.swift` stores the list.
  - `Sources/MacTallyLampCore/AgentGuidance.swift`: the text an agent reads when it connects. The MCP server sends it and Settings, Guidance shows it, so change it there.
  - `Sources/MacTallyLampMCP`: `Affordances.swift` is the table the tools and the command's verbs come from, and `ParityAndSharingTests` fails when they drift apart. `MCPServer.swift` is the seven tools. `ResourceWords.swift` is every sentence the tools answer with, with tests in `Tests/MacTallyLampMCPTests`. The helper reads the list for its instructions from the app's preferences, through `ResourceStore.appList()`, so connecting never starts the app.
  - `Sources/MacTallyLampCtl` and `Sources/mac-tally-lamp-ctl`: the command's arguments, and holding a resource around a child process.
  - `Sources/MacTallyLampCore/PanelText.swift`: the panel's status lines, the session roles in Settings, and which badges the menu bar shows, with tests. Each resource's symbol is `Resource.symbol`, an SF Symbols name. To check a symbol name exists on this macOS, `NSImage(systemSymbolName:accessibilityDescription:)` returns nil for one that does not. A test does that for every symbol shipped. `MenuBarDot.swift` draws the badges as one image, which the menu bar label shows as it is.
  - `Sources/mac-tally-lamp`: `MenuBarDot.swift` draws the item, `ResourcePanel.swift` is the panel, `SettingsWindow.swift`, `ResourcesSettings.swift`, and `GuidanceSettings.swift` are Settings, and `PreviewRenderer.swift` draws them all offscreen.
- In the claims, a `ConnectionID` is one socket connection and a `SessionID` is every connection with one key. Tests call `claims.connect`, which returns a connection, and compare sessions with `claims.session(of:)`. The test targets add `claims[connection]` as a short form.
- To see the session key a process would get, `ps eww -o command= -p <pid>` shows a running MCP helper's environment. Claude Code's subagents run in the same process as the session that started them, so they share its `CLAUDE_CODE_SESSION_ID` and are one session with it.
- Changes to the list: `ResourceListChanges.swift` in the core has the agent's add, edit, and remove with their checks, as an extension of `ResourceClaims`, and `ResourceClaims.setResources` carries holders over to a new short name. `LampService.onListChange` is the one place a change is handed on to be saved, and `LampController` in `MacTallyLampApp.swift` saves it and watches the store. The refusals' words are in `ResourceWords.refused`, in the MCP tools' terms or the command's.
- A new message kind reaches an app from before it as an unreadable line, which the app answers with id 0. `LampConnection` takes that as the answer, so test a new kind against an old app's reply as `ControlOverTheSocketTests` does.
- A `--render-previews` run draws Settings from `Sample.agentsAtWorkChangingTheList()`, the panel's sample plus one resource an agent added and one it changed.
- A debug `mac-tally-lamp-ctl` from `swift build` sits outside a bundle, so it cannot start the app. With `--data-folder` pointing at an empty folder, it shows its errors and exit codes without touching anything.
- [AGENTS.md](AGENTS.md) has the rules for changing this repo, and [planning/](planning/decided.md) records what is decided and what is open.

## Releases and updates

A release build updates itself with [Sparkle](https://sparkle-project.org). It installs an update when nobody holds or waits for any resource, since a relaunch clears every hold and line.

```sh
scripts/release.sh --check          # say whether this Mac can release now, and change nothing
scripts/release.sh 0.1.0 --dry-run  # build the files into build/release and publish nothing
scripts/release.sh 0.1.0            # build, sign, notarize, and publish v0.1.0 from main
```

A release is a GitHub Release with the zipped app and `appcast.xml`. The notarization login and the Sparkle signing key are shared with the other Mac apps. The public key is in `scripts/sparkle-public-key.txt`.

## License

MIT. See [LICENSE](LICENSE).
