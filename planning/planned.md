# Planned and open

What is proposed, open, or not started. Newest thinking at the top of each section.

## Agreed, not built: turns on more than the screen

The owner agreed this on 2026-12-10, from drawings in Figma ([the views](https://www.figma.com/design/k2OzeSaKDiFVNu33QK7igF?node-id=15-2), row 6, with rows 1 to 3 for detail). It replaces the screen-only design in `decided.md`. As each part is built, its lines move there, and the lines they replace come out.

The idea: a Mac that agents share has more than one thing only one of them can use at a time. The screen is one. Sound, a browser window an agent drives, and a phone or an e-reader plugged in for testing are others. The app is one place where agents, scripts, and the person at the Mac say who is using which, and wait their turn. It stays a notice board among parties that trust each other. Nothing is locked or enforced.

### Resources

- **The app keeps a list of resources.** Each has a name people see, a short name agents pass (`screen`, `pixel-phone`), one line that tells agents what holding it covers, how it shows (red, orange, or white), and how long an agent keeps it while others wait (a number of minutes, or no limit).
- **Five are seeded on first run, as ordinary rows:** Screen and Sound (red, 10 minutes), Browser (orange, 10 minutes), Pixel phone and E-reader (white, no limit). Any of them can be edited or deleted, and the add menu offers a deleted one back.
- **Only the person changes the list,** in Settings. Agents read it. Asking for a name that is not on the list is an error whose text gives the names that are.
- **Every resource is one at a time.** Each has its own holder and its own line, with the rules the screen has today: first come first served, a hold lapses only while others wait, a session that ends lets go of everything it held and leaves every line.
- **A session can hold or wait for more than one resource.**

### What agents call

- **Four MCP tools replace the three screen tools:** `list_resources`, `request_resource`, `release_resource`, and `resource_status`. `request_resource` takes the resource and otherwise works as `request_screen` does: it waits inside the call, and calling it again while holding renews the hold. `resource_status` with no resource reports all of them. No copy of the app is installed anywhere, so the old tool names go without a transition.
- **A command for scripts, beside the MCP helper in the bundle:** `mac-tally-lamp-ctl hold <resource> [--as <name>] [--purpose <text>] [--wait <seconds>] -- <command>`. It gets the resource, runs the command, and lets go when the command exits, with the command's exit code. A hold lasts only as long as its connection to the app, so a command that claimed and exited would hold nothing. That is why it wraps the work. `mac-tally-lamp-ctl status` prints who holds and waits for what.

### Do Not Disturb

This is how the person takes part. It replaces "Claim the Screen" and "Take the Screen".

- **Each resource has a Do Not Disturb switch.** On while the resource is free: the person holds it, and agents that ask wait in line. Their hold never lapses.
- **On while an agent holds it:** the agent keeps it and is asked to finish. It hears that on its next call. The person goes to the front of the line and gets the resource when the agent lets go. Agents already waiting keep their order behind the person.
- **"Take now"** is offered on that line once the agent has been asked. It ends the agent's hold at once, as taking the screen does today, and the agent hears why on its next call.
- **Off:** the person lets go, or leaves the line, and the next agent in line gets the resource.
- **Do Not Disturb for every resource** is one switch in Settings, General. It turns every switch on. Turning it off puts each one back as it was.

### What the person sees

- **The menu bar item is one dot.** It takes the colour of the loudest resource an agent holds: red, then orange, then white. With no agent holding anything it is a small hollow ring. What the person holds does not colour it. It still shows when the socket has failed.
- **The menu is a panel, built from the system's own controls,** because a standard menu cannot hold a switch on each line. One line per resource: its dot, its name, a line saying who has it, for how long, and how many wait, and its switch. The switches sit under one "Do Not Disturb" heading. Below them: Settings and Quit.
- **The panel is a view, so the render script can draw it.** Its states get renders.
- **The floating lamp card goes,** with its panel, its renders, and its picture in the README.
- **Settings** has a title bar across the full width with the app's name centred.
  - **General:** open at login, Do Not Disturb for every resource, updates.
  - **Resources (new):** the list as a table with Name, Shows as, and An agent keeps it, each editable in place. Under it, add (New Resource, and Add back a default), remove, and Edit, which opens a sheet with every field.
  - **Agents:** tabs at the top, with nothing above them, for Claude Code, Other agents, and Shell, each showing what to copy. Then Connected now, saying what each session holds and waits for. The one hold limit that was here is gone, since each resource has its own.
- **Updates wait** until no agent holds or waits for anything.

### After this

Not in this version, by the owner's choice:

- **Notices and questions.** A free-text message any party can post and others mark as seen ("I need to slam the disk for a few minutes"), and a question an agent leaves for the person while it carries on with other work. They are one stream, apart from turns, with their own mark in the menu bar and section in the menu. The drawings are rows 2 and 5 of the Figma page.
- **Pools,** such as four containers where any two agents can each have one.
- **Do Not Disturb for every resource, in the menu.**
- **Schedules, budgets** for memory and processor, **and a view of which sessions are active or idle.**
- **Yellow** as a fourth colour, and settings that only tune.

### Open in this design

- **Two agents each holding what the other waits for.** With several resources, session A can hold the screen and wait for the browser while B does the reverse. Where a hold limit is set, the lapse breaks the tie. Where it is "no limit", nothing does. Nobody has seen it happen yet.
- **"Asked to finish" reaches an agent only when it next calls.** An agent that holds something and calls nothing never hears it. The same gap is under "Telling a waiting agent sooner" below.
- **Whether agents let go when asked,** or whether "Take now" becomes the usual click. Only use will show.
- **`AGENTS.md` still describes the lamp** in its product rules. The owner approves changes to that file.

## Before agents use it

These need the owner, since each changes live configuration on the Mac.

- **Try it once.** Nobody has launched the app yet. Check the menu, the lamp's placement and size, that the lamp's button takes the screen without taking focus, and that Settings opens in front.
- **Add the MCP server for every agent.** For Claude Code, `claude mcp add --scope user` with the helper in the installed app (the README has the command). Other agents need their own entries.
- **Tell agents the rule in `~/dev/AGENTS.md`**, so a session asks for the screen even when it does not think to look at the server's instructions.
- **Join the release poller:** a `[repo mac-tally-lamp]` section in `mac-app-release-poller/config.ini`, then its "Adding a repo" steps. Until then a push to `main` ships nothing.

## Open questions

- **Enforcing it.** Today an agent that does not ask can still take the screen. One way: a Claude Code `PreToolUse` hook on screen-driving tools (Peekaboo, computer use) that asks the app whether this session holds the screen and refuses the call if not. The hook and the MCP server would need to agree on which session is which. Both run under the same agent process, so its process ID may be enough.
- **Noticing the person without a click.** Claim the screen for the person when the keyboard or mouse moves. Agents' synthetic input may look the same as a person's to macOS, so this needs a probe before it is built.
- **A forgotten claim.** The person's claim never lapses. If they walk away holding it, agents wait forever. Maybe it lapses after some minutes with no input.
- **The lamp in agents' screenshots.** Agents that capture the screen will see the lamp in the corner. A window can ask to be left out of captures, but that may also hide it from Screen Sharing, which the owner may use to watch the Mac remotely.
- **Telling a waiting agent sooner.** MCP cannot reach an agent between its calls, so an agent that stopped waiting learns its turn came only when it asks again. Today an agent is only in line while it waits inside the call, which avoids the question.
- **The menu bar menu has no render.** It is a real menu, which cannot be drawn offscreen. A stand-in view, as `meeting-agenda-clock` has for its New Agenda menu, would let pull requests show it.
