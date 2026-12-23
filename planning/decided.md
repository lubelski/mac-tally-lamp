# Decided

What the app does and why. The first choices were made when the app was scaffolded on 2026-11-24, from the owner's brief: a lamp in the menu bar with a larger display for when an agent takes the screen, agents reaching it through MCP to see who has the screen and to queue, and the person at the Mac able to claim it. The owner agreed the move to a list of resources on 2026-12-10 (see `planned.md`), and its rules, tools, and command are built. Lines marked "Chosen in building" are the builder's reading where the agreed design was silent, and the owner has not reviewed them. Moving one to `planned.md` reopens it.

## Resources

**The app keeps a list of resources.** Each has a name people see, a short name agents pass (`screen`, `pixel-phone`), one line that tells agents what holding it covers, how it shows (red, orange, or white), and how long an agent keeps it while others wait (a number of minutes, or no limit). A Mac that agents share has more than one thing only one party can use at a time, and the app is one place to say who is using which.

**Five are seeded on first run, as ordinary rows:** Screen and Sound (red, 10 minutes), Browser (orange, 10 minutes), Pixel phone and E-reader (white, no limit). They are stored with the app's other preferences, as JSON under `Resources`. Any of them can be edited or deleted, and a deleted one can be added back.

**The person, agents, and scripts all change the list, through the running app** (2026-12-23, replacing "only the person changes the list"). The owner's words: "let's get holistic management of the resource list working for both humans and agents". It came from adding two virtual machine slots, which took a `defaults write` and an app restart, and a restart drops every hold. Not behind an Experiments switch, since the owner asked for it directly.
- The running app is the one place the list changes. Settings, the MCP tools `add_resource`, `edit_resource`, and `remove_resource`, and `mac-tally-lamp-ctl resource add|edit|remove` all go through the claims. Each change is saved at once and shows in Settings and the panel at once. Holds and lines on the other resources are untouched.
- The person at the Mac wins. An agent's or a script's removal of a resource someone else holds or waits for is refused, and so is a new short name for it then. The answer says who holds it and who waits, and to ask the holder to release it or try again once it is free. The person counts as someone else, by their Do Not Disturb switch. Settings refuses nothing.
- Settings, Resources shows under a row who last added or changed it and when, when that was an agent or a script: "Added by acme-web (wt-02) at 2:14 PM", or "on Dec 22 at 2:14 PM" for an earlier day. It is stored with the resource as an optional `lastChange`.
- A list changed outside the app, such as by `defaults write`, is picked up without a restart.
- Asking for a name that is not on the list is an error whose text gives the names there are now, and says the list may have changed since the agent connected. Chosen in building: an agent may also give a short name in another case, or the name people see ("Pixel phone"), and it means that resource.

Chosen in building, for changes to the list:
- An agent or a script may change any other field while someone holds the resource: what it covers, its name, colour, symbol, hold limit, and one at a time or shared. These keep the list accurate, and the rules for a field the person changes apply as before, such as a resource made shared going to everyone in its line.
- The session's own hold does not block its change. A session that holds a resource alone may remove it, and its hold ends without a notice, since it asked. It may give it a new short name, and its hold carries over.
- Checks on what an agent or a script sets: a short name of lower-case letters and digits with single hyphens between, at most 32 characters, not taken; a name at most 40 characters and a line at most 400, neither blank; a symbol from the ones the edit sheet offers; a hold limit of 1 to 1440 minutes, or none; an advised number of 1 to 99, or none, for a shared resource only; at most 40 resources. A new resource needs a name and a line, and is white, one at a time, with a 10-minute hold limit and the plain circle unless told, as New Resource… in Settings is.
- An edit that changes nothing is not recorded. An edit with no fields is refused.
- In Settings, a resource the person saves with a change, or adds, loses its line about who last changed it, since the last change is the person's.
- A new short name, from the person or an agent, carries the resource's holders and line over, rather than taking the old one off the list as it did before. The old short name still reaches the resource until the app quits, so an agent that holds it under the old one can renew and release it, and the answers tell it the new one. A short name reused by another resource is that resource's. A resource the person takes off the list in Settings still drops its holders and line, who hear "`x` was taken off the list" on their next call.
- The app checks the stored list every two seconds and takes it when it changed outside the app. A list that cannot be read is left alone and the app keeps the one it has. A short name changed outside the app reads as one resource taken off and another added, since nothing says it was renamed. A list written as a JSON string, as `defaults write dev.lubelski.mac-tally-lamp Resources '[...]'` leaves it, is read as well as the data the app writes.
- The message format gained three kinds, `addResource`, `editResource`, and `removeResource`, and optional fields: `change` on a message, and `changed`, `refusal`, and `formerKey` on a reply. An app from before answers a new kind with an error and id 0, which a new helper takes as the answer, saying the app is older and to update it or use Settings. A refusal reason a helper does not know reads as `other`.
- The command's own exit codes for these verbs: 64 for wrong arguments or a resource not on the list, 65 for a change that is not valid, 69 when the app is not running, and 75 when someone else holds or waits for the resource. They never start the app.

**A resource is one at a time or shared** (2026-12-16; before then every resource was one at a time). One at a time, the default, has its own holder and its own line: first come first served, and when the holder lets go, the first in line gets it. A shared resource goes at once to every session that asks, whatever the count, with no line. The owner's words: agent-browser "is not a singleton, and agents may use it as needed, but I'd be nice if they notified the screen that it is in use", and on a number: "advisory / we-trust-people-to-play-nice is fine for now".
- A shared resource has an optional advised number. Past it, the answer to the agent, from the MCP tools and the command, says how many hold it and that this is over the number, and still grants it. That this is what "advisory" means is the builder's reading.
- Do Not Disturb on a shared resource: new requests wait in line as for a one-at-a-time resource, and every holder is asked to finish. The person gets it when the last holder lets go. Take now takes it from all of them. When Do Not Disturb goes off, everyone waiting gets it at once.
- A list saved before shared resources decodes as one at a time. No shipped default is shared, and the owner's own resources stay one at a time until he changes them in Settings.
- Chosen in building: a resource changed to shared gives it at once to everyone in its line. One changed back to one at a time keeps its holders until they let go, and new requests wait.
- Chosen in building: while the person waits, each holder's hold limit runs on its own, counted as for a one-at-a-time hold.

**A session can hold or wait for more than one resource.** It holds and waits for each on its own.

**One session per agent, however it connects** (2026-12-16). Holds and places in line belong to a session key, not a connection. The owner's words: "more imporant than bulk is that the session can use a stable identifier". The key comes from, in order: `--session <key>` on the command or `TALLY_LAMP_SESSION` in the environment, then the harness's session id (`CLAUDE_CODE_SESSION_ID`, which Claude Code sets in both its shell and the MCP servers it starts), then the nearest ancestor process that is not a shell, by its process id. Connections with one key show as one session in the menu bar, the panel, Settings, and the answers. Asking for a resource the session holds through another connection renews the hold, and is not a second holder or a wait. Each connection lets go only of what it asked for: a connection that ends drops only its own holds and its own places in line, and the session's hold ends when the last connection that asked for it lets go. Chosen in building:
- A hold remembers every connection of the session that asked for it, and a place in line likewise. A release through a connection that never asked changes nothing, and the answer says the session holds it through another connection.
- Asking without waiting through a new connection, while the session waits through another, does not join that place in line.
- A connection joins its session with its first message, the `hello` every helper sends first. A helper from before keys sends none, so each of its connections is a session of its own, as before.
- The session shows the name its connections last gave, preferring a name an agent chose over one made from its folder, so a `hold` without `--as` does not undo `request_resource`'s `name`. A `hold --as` renames the session while it runs. Settings, Agents lists each session's clients and how many connections it has.
- The session goes when its last connection ends. The same key later starts a new session.
- Shells skipped on the way up: sh, bash, zsh, dash, ksh, mksh, tcsh, csh, fish, nu, elvish, xonsh, by name.

**Chosen in building: a resource taken off the list drops its holder and its line,** and each agent in them hears it on its next call. An agent cannot take off one that someone else holds or waits for (see above).

## How agents reach the app

**A stdio MCP server inside the app bundle, one copy per agent session, talking to the app over a Unix socket.** The agent's client starts `mac-tally-lamp-mcp`, which holds one socket connection to the app for the session's life. When the session ends, crash included, the connection closes and the app drops everything that connection asked for and its places in every line. Commands the agent runs connect on their own and join the same session by its key (see Resources). A shared HTTP server would need leases and heartbeats to notice a dead agent, and could not tell sessions apart.

**Seven MCP tools:** `list_resources`, `request_resource`, `release_resource`, and `resource_status` to take turns, and `add_resource`, `edit_resource`, and `remove_resource` to change the list (2026-12-23). `edit_resource` takes only the fields that change, with `new_short_name` for a new short name, and 0 for "none" in `hold_limit_minutes` and `advised_holders`. The first four: No bulk request: the owner put a stable session ahead of it, and it is not built. `request_resource` takes the resource, waits inside the call, and renews the hold when called again while holding. `resource_status` with no resource reports all of them. They replaced the three screen tools with no transition, since no copy of the app was installed anywhere.

**An agent is named after its working folder**, with the worktree after it: `acme-web (wt-03)`. Two sessions with the same name get their numbers. Chosen in building: a session has one name across every resource, and the `name` that `request_resource` takes renames it for all of them, since the name says who the session is, not what it does.

**A command for scripts, beside the MCP helper in the bundle:** `mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command>` gets the resource, runs the command, and lets go when the command exits, with the command's exit code. A hold lasts only as long as its connection to the app, so a command that claimed and exited would hold nothing. That is why it wraps the work. `mac-tally-lamp-ctl status` prints who holds and waits for what.

**The command matches the MCP tools' affordances** (2026-12-16): the owner's words, "we should keep the CLI and MCP in sync in terms of affordances". `list` matches `list_resources`, `hold` matches `request_resource` and, by ending, `release_resource`, `status [<resource>]` matches `resource_status`, `guidance` prints the instructions an agent reads when it connects, and `resource add`, `resource edit`, and `resource remove` match the three tools that change the list, with options for the fields (`--name`, `--covers`, `--shows`, `--hold-limit`, `--symbol`, `--shared` or `--one-at-a-time`, `--advised`, and `--short-name` for an edit). One table, `Affordances`, lists each with its MCP form and its command form, the MCP tools' names and the command's verbs and usage are read from it, and a test fails when the tools or the verbs drift from it. Chosen in building: `guidance` reads the list from the app's preferences, as the MCP server does, so it works with the app quit. `list`, `status`, and `guidance` never start the app.

Chosen in building, for `hold`:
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

**A shared resource held by more than one session shows how many beside its symbol** (2026-12-16), in place of a name when the menu bar shows who holds it. Still one badge per resource. Chosen in building:
- The count sits in a slot two digits wide, in digits of one width, so 2 through 99 keep one badge width and the count going from 9 to 10 moves nothing. Going from one holder to two widens the badge once, by the slot, and three digits widen it again.
- Past the advised number, the count is underlined: a one-point line under the digits, in the badge's ink, taking no room.
- VoiceOver and the tooltip say "Agent browser (3 sessions)".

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
- A shared resource held by more than one session reads "3 hold it", with "· over the 2 advised" past its number, and a second grey line lists the sessions, up to two lines, cut short after. Asked to finish, it reads "Asked 3 to finish · 20 s ago". Take now's note reads "Ends every turn without waiting".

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
  - "Agents hold it" is two radio buttons, One at a time and Shared, then "Advised number", a pop-up of None, 2, 3, 4, 5, 8, 10, 15, and 20 at once, kept on offer when set some other way. The advised number's row is always there, turned off for one at a time, so the sheet keeps its height. The grey line under a row adds "shared" or "shared, 8 advised".
  - For a new resource, the short name follows the name ("Studio speakers" makes `studio-speakers`) until the person types one. Save stays off while the name is empty, or the short name is not lower-case letters, digits, and hyphens, or is taken, and the sheet says which.
  - Remove takes a resource off at once, with no confirmation, as before, and its holder and line are told on their next call. Changing a resource's short name keeps its holder and line, under the new short name (2026-12-23, see Resources).
  - A row whose last change was an agent's or a script's has a third grey line saying which and when. The row grows by that line, and the rows below move down.
- **Agents:** one page, with a section each for Claude Code, Other agents, and Shell, stacked top to bottom, each showing what to copy with a Copy button. Shell shows `mac-tally-lamp-ctl hold <resource> -- <command>` with the command's real path. Then Connected now, saying what each session has and waits for, such as "Has Browser · waiting for Screen". The one hold limit that was here is gone, since each resource has its own. Chosen in building, then changed: the three were first tabs in a segmented control, and became sections on one page so every way of connecting shows at once (2026-12-16).

- **Guidance:** between Agents and Experiments, read-only. It shows the whole text an agent reads when it connects, in three parts: About sharing, Resources on this Mac (tagged "Written from Resources"), and Rules. The owner chose read-only for this version on 2026-12-16. A Default/Custom switch that would make About sharing and the rules editable waits (see `planned.md`). Chosen in building:
  - The text comes from `AgentGuidance` in the core library, which the MCP server sends as its instructions, so the pane and the server cannot drift. The pane lays the same words out as headings, rows, and bullets.
  - Each resource shows its short name and colour, then what holding it covers and its hold limit. The name people see, which the server's text gives in brackets, is left out, as drawn.
  - One grey line closes it: "Written by Tally Lamp. It can be viewed here, not edited."
  - A shared resource's entry says so after what it covers: "Shared: several agents may hold it at once, and 8 at a time is advised." A rule says a shared resource goes to every agent that asks, that they still request and release it, and that past the number the answer says so and they still get it. The opening paragraph says most resources are one at a time and a shared one is used by several at once.

**The panel has Check for Updates…** between Settings… and Quit Tally Lamp, asked for by the owner on 2026-12-16. It calls the same Sparkle updater as Settings, General. Chosen in building: a build that cannot update itself, such as one from `scripts/bundle.sh` alone, shows the item turned off rather than hiding it, so the items below never move.

## What agents read when they connect

**The server's instructions carry the list.** Each resource by its short name, with the name people see, what holding it covers, and its hold limit, so an agent knows the list without calling `list_resources`. The owner asked for the list to be compiled in on 2026-12-16. The rules no longer tell the agent to call `list_resources` first, and their substance is otherwise unchanged. `list_resources` stays as a tool for a fresh copy with who holds each now. `request_resource`'s answer says who holds the resource when someone else does, so the status is checked at the moment of claiming. Chosen in building:
  - The helper reads the list from the app's preferences when an agent connects (initialize), not over the socket. Asking the app would start it, and would show every agent session as connected before it asks for anything. The list there is the one the app last saved, which it does on every change. Without a stored list, the five defaults, which the app writes on first run.
  - The instructions are read once per session. A change to the list reaches a session through `list_resources` and the answers to its calls, not through new instructions. `list_resources` says its list is the one now and can differ from the instructions', and a name not on the list says the list may have changed since the agent connected.
  - A rule says an agent may add a resource that is missing, change one, or take one that is gone off, that the person sees each change with its name, and that it cannot remove a resource, or change its short name, while someone else holds it or waits for it (2026-12-23).
  - A last rule says the list is as it was when the agent connected, that the person and other agents can change it, and that `list_resources` gives a fresh copy.

## Running

**Claims live in memory only.** A restart clears every hold, line, and Do Not Disturb switch, and the MCP servers connect again at their next call.

**Updates wait until nobody holds or waits for any resource**, then install and relaunch. A relaunch would clear them.

## Experiments

None yet.
