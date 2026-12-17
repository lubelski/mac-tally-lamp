# Decided

What the app does and why. The first choices were made when the app was scaffolded on 2026-11-24, from the owner's brief: a lamp in the menu bar with a larger display for when an agent takes the screen, agents reaching it through MCP to see who has the screen and to queue, and the person at the Mac able to claim it. The owner agreed the move to a list of resources on 2026-12-10 (see `planned.md`), and its rules, tools, and command are built. Lines marked "Chosen in building" are the builder's reading where the agreed design was silent, and the owner has not reviewed them. Moving one to `planned.md` reopens it.

## Resources

**The app keeps a list of resources.** Each has a name people see, a short name agents pass (`screen`, `pixel-phone`), one line that tells agents what holding it covers, how it shows (red, orange, or white), and how long an agent keeps it while others wait (a number of minutes, or no limit). A Mac that agents share has more than one thing only one party can use at a time, and the app is one place to say who is using which.

**Five are seeded on first run, as ordinary rows:** Screen and Sound (red, 10 minutes), Browser (orange, 10 minutes), Pixel phone and E-reader (white, no limit). They are stored with the app's other preferences, as JSON under `Resources`. Any of them can be edited or deleted, and a deleted one can be added back.

**Only the person changes the list.** Agents read it. Asking for a name that is not on the list is an error whose text gives the names that are. Chosen in building: an agent may also give a short name in another case, or the name people see ("Pixel phone"), and it means that resource.

**Every resource is one at a time.** Each has its own holder and its own line, with the same rules: first come first served, and when the holder lets go, the first in line gets it.

**A session can hold or wait for more than one resource.** It holds and waits for each on its own. A session that ends lets go of everything it held and leaves every line.

**Chosen in building: a resource taken off the list drops its holder and its line,** and each agent in them hears it on its next call.

## How agents reach the app

**A stdio MCP server inside the app bundle, one copy per agent session, talking to the app over a Unix socket.** The agent's client starts `mac-tally-lamp-mcp`, which holds one socket connection to the app for the session's life. When the session ends, crash included, the connection closes and the app drops everything the session held and its place in every line. A shared HTTP server would need leases and heartbeats to notice a dead agent, and could not tell sessions apart.

**Four MCP tools:** `list_resources`, `request_resource`, `release_resource`, and `resource_status`. `request_resource` takes the resource, waits inside the call, and renews the hold when called again while holding. `resource_status` with no resource reports all of them. They replaced the three screen tools with no transition, since no copy of the app was installed anywhere.

**An agent is named after its working folder**, with the worktree after it: `acme-web (wt-03)`. Two sessions with the same name get their numbers. Chosen in building: a session has one name across every resource, and the `name` that `request_resource` takes renames it for all of them, since the name says who the session is, not what it does.

**A command for scripts, beside the MCP helper in the bundle:** `mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command>` gets the resource, runs the command, and lets go when the command exits, with the command's exit code. A hold lasts only as long as its connection to the app, so a command that claimed and exited would hold nothing. That is why it wraps the work. `mac-tally-lamp-ctl status` prints who holds and waits for what. Chosen in building:
- `--wait` defaults to 300 seconds, as `request_resource` does, with no upper limit.
- Its own exit codes come from `sysexits.h`: 64 for wrong arguments or a resource not on the list, 69 when the app is not running, 75 when the resource was not free in time. 127 means the command could not start, as in a shell, and a command ended by a signal exits with 128 plus the signal.
- `hold` starts the app in the background when it is not running, as the MCP helper does. `status` only reads, so it never does.
- The command runs in the same process group, so it keeps the terminal and its input. The wrapper ignores Control-C, which the terminal sends the command too, and passes on a terminate or hang-up, so it is still there to let go.
- While the command runs, the wrapper asks the app every 5 seconds for news and prints it to standard error, such as being asked to finish. It does not stop the command.

**The MCP server starts the app in the background, once per session,** if nothing answers on the socket. If the person quits the app later, that session leaves it quit.

**No MCP SDK.** The server needs `initialize`, `ping`, `tools/list`, `tools/call`, cancellation, and progress, about 600 lines with the JSON type and the tool texts. The recipes allow no dependency but Sparkle unless truly needed.

## The rules

**An agent's hold lapses only while others wait.** It lasts the resource's hold limit, counted from the later of the agent's last `request_resource` and the moment the first in line started waiting. A resource with no limit never lapses. With nobody waiting, an agent keeps a resource until it lets go or its session ends. Chosen in building: the person at the Mac waiting first in line counts as someone waiting, so a hold limit still ends the turn of an agent that was asked to finish and does not.

**Waiting happens inside the `request_resource` call.** The call waits up to `wait_seconds` (300 by default, 1800 at most) and polls the app once a second. It sends a progress notification every 10 seconds when the client asks for them. An agent that is not inside that call is never in line, so a resource never goes to an agent that is not there to take it. A cancelled call leaves that line. Chosen in building: this still fits a session that waits for two resources, because each call runs on its own, so an agent waits for two with two calls at once. The risk of two agents each holding what the other waits for is open in `planned.md`, and the server's instructions tell agents to let go of what they hold when a wait runs long.

**It is cooperative.** It tells agents whose turn it is. Nothing stops an agent that does not ask.

## Do Not Disturb

This is how the person at the Mac takes part. It replaced claiming and taking the screen. The switches are in the panel, one per resource, and Do Not Disturb for every resource is in Settings, General.

**Each resource has a Do Not Disturb switch.** On while the resource is free: the person holds it, and agents that ask wait in line. Their hold never lapses.

**On while an agent holds it:** the agent keeps it and is asked to finish. It hears that on its next call, whichever tool it calls. The person goes to the front of the line and gets the resource when the agent lets go. Agents already waiting keep their order behind the person.

**"Take now"** ends the agent's hold at once, and the agent hears why on its next call. It is not put back in line, so an agent that had finished never gets the resource back without asking.

**Off:** the person lets go, or leaves the line, and the next agent in line gets the resource. Chosen in building: an agent asked to finish is no longer asked, and if it had not heard yet, it does not hear it.

**Do Not Disturb for every resource** turns every switch on. Turning it off puts each one back as it was. Chosen in building: the switch reads as on only while every resource's switch is on. Turning any one switch off by hand forgets what to put back, since the person has started choosing switch by switch.

## What the person sees

**The menu bar item is a badge per resource an agent holds** (2026-12-16, replacing the one dot). In the order of the Resources list, each badge is a small rounded shape filled with the resource's colour, holding the resource's symbol in white. A white badge has a dark edge, symbol, and name, so it reads on a light and a dark menu bar. With no agent holding anything it is the small hollow ring, as before, and what the person holds through Do Not Disturb makes no badge. A ring with a stroke through it still means the socket failed, and it shows alone. There is no one-dot mode and no fallback when the menu bar runs short of room: the owner's words, "if 3 things have claim, we can still keep it pretty small with 3 icons". The ring and the failed-socket mark are template images, drawn in the menu bar's own ink. Badges are not, so they keep their colour.

**Each resource has a symbol,** an SF Symbols name, for its badge. The shipped defaults: Screen `display`, Sound `speaker.wave.2.fill`, Browser `globe`, Pixel phone `smartphone`, E-reader `book.closed`. A list saved before symbols gets those by short name, and any other resource, or a new one, gets the fallback, `circle.fill`. Choosing a symbol in Settings comes with the rebuilt edit sheet.

**Settings, General, "Menu bar shows":** the resource (its symbol alone, the default), or the resource and who holds it (its symbol and the holding session's name, the name the panel shows, which an agent sets with `request_resource`'s `name`). Stored with the app's preferences as `MenuBarShows`. Text badges, Proposed C in the design, are not built.

Chosen in building:
- Every symbol sits in a slot of one width, 14 points, so with "the resource" every badge is 20 points wide whatever its symbol. Badges are 16 points high with a 4-point corner radius, 3 points apart.
- The item grows from its left edge, as status items do, so a badge coming or going moves only the badges to its left, and the items to the item's left. Nothing to its right moves.
- A holder's name is drawn in 11-point semibold and cut short with an ellipsis past 120 points.
- Pixel phone's symbol is `smartphone`, not `iphone`, since the phone is an Android phone.
- The badges are drawn as one image, which the menu bar label shows as it is, rather than as SwiftUI views in the label.

**The menu is a panel, built from the system's own controls,** because a standard menu cannot hold a switch on each line. It is SwiftUI's window-style menu bar extra. One line per resource: its dot, filled in its colour while an agent holds it and hollow otherwise, its name, a line saying who has it, for how long, and how many wait, and its switch. The switches sit under one "Do Not Disturb" heading. Below them: Settings and Quit, drawn as menu items. Chosen in building:
- The status line reads "Free", "acme-web (wt-02) · 4 min · docs-site is waiting" (or "· 2 waiting"), "Do Not Disturb since 2:02 PM", or "Asked acme-web (wt-02) to finish · 20 s ago". It stays on one line and is cut short before the switch.
- "Take now", with "Ends its turn without waiting", shows under a line only while its switch is on over an agent's hold. It is added below the line, so the line's name, status, and switch keep their place, and the lines below move down.
- In the panel, white is drawn in the text colour, so it shows on a light panel too.

**The panel is a view, so the render script draws it.** The window the system puts it in cannot be drawn offscreen, so the script draws the view alone, in four states: agents at work, on a call, asked to finish, and nothing held.

**The floating lamp card is gone,** with its panel, its renders, and its picture in the README. The panel says who has the screen.

**Settings** keeps its sidebar and the standard title bar, with the app's name centred across the full width. Its sections: General, Resources, Agents, Guidance, Experiments, Debugging.
- **General:** open at login, what the menu bar shows, Do Not Disturb for every resource with its one line, updates.
- **Resources:** the list as plain rows: each resource's colour, its name, and a grey line with its short name and how long an agent keeps it while others wait. Each row ends in an ellipsis menu with Edit…, Duplicate, and Remove. Nothing is edited in the list itself. A labelled Add Resource button above it holds New Resource… and Add back a default, listing the five with those already present turned off. Edit…, Duplicate, and New Resource… open one sheet with every field: Name, Short name agents pass, Tell agents, Shows as, Menu bar badge, and An agent keeps it, with "while others wait". Nothing changes until Save. The owner chose the row menu and the sheet over an inspector beside the list on 2026-12-16, replacing a table edited in place, since a cramped table with the add buttons off elsewhere was hard to use. Chosen in building:
  - It is SwiftUI's bordered list. The same three items are on each row's context menu, and double-clicking a row opens Edit….
  - Duplicate opens the sheet on a copy named "Browser copy", with a short name nothing else has (`browser-copy`, then `browser-copy-2`). Nothing is added until Save.
  - The grey line reads "browser · an agent keeps it 10 minutes while others wait", or "pixel-phone · no hold limit".
  - Menu bar badge is a pop-up of system symbols, each shown as itself with its name: the five defaults' symbols, the plain circle new resources get, and fifteen common devices and apps (keyboard, microphone, headphones, camera, video, printer, TV, laptop, desktop, iPad, external drive, server, processor, terminal, game controller). A symbol set some other way stays on offer.
  - Hold limits on offer are 5, 10, 15, 30, and 60 minutes, and no limit. A value set some other way stays on offer.
  - For a new resource, the short name follows the name ("Studio speakers" makes `studio-speakers`) until the person types one. Save stays off while the name is empty, or the short name is not lower-case letters, digits, and hyphens, or is taken, and the sheet says which.
  - Remove takes a resource off at once, with no confirmation, as before. Changing a resource's short name takes the old one off the list. Either way its holder and line are told on their next call.
- **Agents:** one page, with a section each for Claude Code, Other agents, and Shell, stacked top to bottom, each showing what to copy with a Copy button. Shell shows `mac-tally-lamp-ctl hold <resource> -- <command>` with the command's real path. Then Connected now, saying what each session has and waits for, such as "Has Browser · waiting for Screen". The one hold limit that was here is gone, since each resource has its own. Chosen in building, then changed: the three were first tabs in a segmented control, and became sections on one page so every way of connecting shows at once (2026-12-16).

- **Guidance:** between Agents and Experiments, read-only. It shows the whole text an agent reads when it connects, in three parts: About sharing, Resources on this Mac (tagged "Written from Resources"), and Rules. The owner chose read-only for this version on 2026-12-16. A Default/Custom switch that would make About sharing and the rules editable waits (see `planned.md`). Chosen in building:
  - The text comes from `AgentGuidance` in the core library, which the MCP server sends as its instructions, so the pane and the server cannot drift. The pane lays the same words out as headings, rows, and bullets.
  - Each resource shows its short name and colour, then what holding it covers and its hold limit. The name people see, which the server's text gives in brackets, is left out, as drawn.
  - One grey line closes it: "Written by Tally Lamp. It can be viewed here, not edited."

**The panel has Check for Updates…** between Settings… and Quit Tally Lamp, asked for by the owner on 2026-12-16. It calls the same Sparkle updater as Settings, General. Chosen in building: a build that cannot update itself, such as one from `scripts/bundle.sh` alone, shows the item turned off rather than hiding it, so the items below never move.

## What agents read when they connect

**The server's instructions carry the list.** Each resource by its short name, with the name people see, what holding it covers, and its hold limit, so an agent knows the list without calling `list_resources`. The owner asked for the list to be compiled in on 2026-12-16. The rules no longer tell the agent to call `list_resources` first, and their substance is otherwise unchanged. `list_resources` stays as a tool for a fresh copy with who holds each now. `request_resource`'s answer says who holds the resource when someone else does, so the status is checked at the moment of claiming. Chosen in building:
  - The helper reads the list from the app's preferences when an agent connects (initialize), not over the socket. Asking the app would start it, and would show every agent session as connected before it asks for anything. The list there is the one the app last saved, which it does on every change. Without a stored list, the five defaults, which the app writes on first run.
  - The instructions are read once per session. A change to the list reaches a session through `list_resources` and the answers to its calls, not through new instructions.
  - A last rule says the list is as it was when the agent connected and that `list_resources` gives a fresh copy.

## Running

**Claims live in memory only.** A restart clears every hold, line, and Do Not Disturb switch, and the MCP servers connect again at their next call.

**Updates wait until nobody holds or waits for any resource**, then install and relaunch. A relaunch would clear them.

## Experiments

None yet.
