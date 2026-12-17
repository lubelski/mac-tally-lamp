# Planned and open

What is proposed, open, or not started. Newest thinking at the top of each section.

## Agreed and built: turns on more than the screen

The owner agreed this on 2026-12-10, from drawings in Figma ([the views](https://www.figma.com/design/k2OzeSaKDiFVNu33QK7igF?node-id=15-2), row 6, with rows 1 to 3 for detail). It replaces the screen-only design in `decided.md`. As each part is built, its lines move there, and the lines they replace come out.

The idea: a Mac that agents share has more than one thing only one of them can use at a time. The screen is one. Sound, a browser window an agent drives, and a phone or an e-reader plugged in for testing are others. The app is one place where agents, scripts, and the person at the Mac say who is using which, and wait their turn. It stays a notice board among parties that trust each other. Nothing is locked or enforced.

All of it is built, and its lines are in `decided.md`, but for one line still open below: whether updates wait on the person's switches too.

### After this

Not in this version, by the owner's choice:

- **Notices and questions.** A free-text message any party can post and others mark as seen ("I need to slam the disk for a few minutes"), and a question an agent leaves for the person while it carries on with other work. They are one stream, apart from turns, with their own mark in the menu bar and section in the menu. The drawings are rows 2 and 5 of the Figma page.
- **Pools,** such as four containers where any two agents can each have one.
- **Do Not Disturb for every resource, in the menu.**
- **Schedules, budgets** for memory and processor, **and a view of which sessions are active or idle.**
- **Yellow** as a fourth colour, and settings that only tune.
- **Editing the guidance.** A Default/Custom switch on Settings, Guidance that makes About sharing and the rules editable, with Restore Default, while the list stays written from Resources. Read-only was chosen for now (2026-12-16).

### Open in this design

- **Two agents each holding what the other waits for.** With several resources, session A can hold the screen and wait for the browser while B does the reverse. Where a hold limit is set, the lapse breaks the tie. Where it is "no limit", nothing does. Nobody has seen it happen yet.
- **"Asked to finish" reaches an agent only when it next calls.** An agent that holds something and calls nothing never hears it. The same gap is under "Telling a waiting agent sooner" below.
- **Whether agents let go when asked,** or whether "Take now" becomes the usual click. Only use will show.
- **`AGENTS.md` still describes the lamp and the screen-only code** in its product rules and its map: the lamp card and its panel are gone, so "the lamp is a panel that never becomes key" no longer applies, and the menu is a panel now. `ScreenClaims` is now `ResourceClaims`, `ScreenWords.swift` is now `ResourceWords.swift`, the bundle holds `mac-tally-lamp-ctl` too, the message format changed once without adding only optional fields, and its line that the menu has no render is out of date. The owner approves changes to that file.
- **Updates and the person's switches.** "Updates wait until no agent holds or waits for anything" was agreed with the views. Built for now: updates wait while anyone holds or waits for anything, the person included, since a relaunch clears every Do Not Disturb switch with the rest. Waiting only on agents would let an update turn the person's switches off without telling them.

## Before agents use it

These need the owner, since each changes live configuration on the Mac.

- **Try it once.** Nobody has launched the app yet. Check the dot on a real menu bar, light and dark, that the panel opens and closes on a click and does not take focus from the app in front until a control in it is used, that its switches, Take now, and Check for Updates… work, that Settings opens in front, and that the Resources row menus and the edit sheet work.
- **Add the MCP server for every agent.** For Claude Code, `claude mcp add --scope user` with the helper in the installed app (the README has the command). Other agents need their own entries.
- **Tell agents the rule in `~/dev/AGENTS.md`**, so a session asks for the screen even when it does not think to look at the server's instructions.
- **Join the release poller:** a `[repo mac-tally-lamp]` section in `mac-app-release-poller/config.ini`, then its "Adding a repo" steps. Until then a push to `main` ships nothing.

## Open questions

- **Enforcing it.** Today an agent that does not ask can still take the screen. One way: a Claude Code `PreToolUse` hook on screen-driving tools (Peekaboo, computer use) that asks the app whether this session holds the screen and refuses the call if not. The hook and the MCP server would need to agree on which session is which. Both run under the same agent process, so its process ID may be enough.
- **Noticing the person without a click.** Claim the screen for the person when the keyboard or mouse moves. Agents' synthetic input may look the same as a person's to macOS, so this needs a probe before it is built.
- **A forgotten claim.** The person's claim never lapses. If they walk away holding it, agents wait forever. Maybe it lapses after some minutes with no input.
- **Telling a waiting agent sooner.** MCP cannot reach an agent between its calls, so an agent that stopped waiting learns its turn came only when it asks again. Today an agent is only in line while it waits inside the call, which avoids the question.
