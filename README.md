# triage

<p align="center">
  <img src="docs/media/triage-demo-wallpaper.gif" alt="triage showing a permission request next to the Dynamic Island, approving it, listing agent sessions and running terminals, then opening a row to show the agent's last message" width="720">
</p>
<p align="center"><sub>A permission request opens next to the island, one click approves it, and the card lists your agent sessions and running terminals. The arrow on a row shows the agent's whole last message. <a href="docs/media/triage-demo-wallpaper.mp4">Sharper MP4</a>. The sessions shown are made up.</sub></p>

<details>
<summary>More clips: the pill's alert state, and making room for a Live Activity</summary>

<p align="center">
  <img src="docs/media/triage-pill-wallpaper.gif" alt="The status pill showing the triage mark and the number of active agents, flashing red with 1 when a request is pending, then returning to normal after approval" width="720"><br>
  <sub>The pill alone: the triage mark and a number. It flashes red when something needs you, and settles after you approve.</sub>
</p>
<p align="center">
  <img src="docs/media/triage-music-wallpaper.gif" alt="The pill sliding aside as a Live Activity opens in the Dynamic Island, then returning" width="720"><br>
  <sub>When the island opens for a Live Activity (a stand-in is drawn here), the pill slides aside and back.</sub>
</p>

</details>

A macOS app that shows your **AI coding agent** sessions beside the MacBook Pro's Dynamic Island,
or in the menu bar on displays without one, and lets you approve or deny permission requests from there. Claude Code is supported out of the
box; any other agent can use it by sending a small hook event ([see below](#using-triage-with-other-agents)).

- **A small status pill** next to the island (or in the menu bar): the triage mark and one number.
  The lit dot says what it counts: green for active agents, amber for agents waiting on you, and a
  red flashing count when a request is pending.
- **Approve or deny** from an expanded card that shows the full command, the tool's
  description, a before/after preview for edits, and the project and branch.
- **See an agent's questions**, with their options, and go to its app to answer them.
- **See what each session is doing** ("Editing X.swift", "Running: swift build") with a timer, and how its
  last turn ended: done, stopped by you, or an error. The ones that matter come first.
- **See running terminals too**: tabs with something in the foreground (a build, a dev server, `ssh`)
  are listed next to your agent sessions, with the command and how long it's been running. The open
  card shows agents and terminals side by side, a few rows each; click "+N more" for the rest.
- **Open a row in place** with its arrow: the agent's whole last message, your last prompt, the folder and
  branch. Hide finished and idle agents with the x, or all of them with **Clear**.
- **Get notified** when an agent has a question, leaves a request unanswered, finishes a longer turn, or stops
  with an error.
- **Use it from the keyboard**: ⌃⌥⌘T opens the card in any app; approve, deny or jump without the mouse.
- **Jump to a session** in the app that hosts it: Subspace, Ghostty, Kaku, iTerm2, Terminal.app
  and others.
- Works with agents running in terminals, in Subspace, in Cursor, and in the Claude Code desktop app.

> **Status: early.** Built on a 16" MacBook Pro with a Dynamic Island on macOS 27. It needs macOS 14
> or later. On a display with no island (an external monitor, or a MacBook without one) triage sits in
> the menu bar instead (Settings > Pill > Placement); that has been tried on an external monitor, not yet
> on a notch-less MacBook.

### On an external monitor

On a display with no island, the pill sits in the menu bar beside the system's own pills, and the card
drops below it. With a MacBook open next to a monitor, Automatic follows whichever display is the main one.

<p align="center">
  <img src="docs/media/menubar/1-idle-pill.png" alt="The triage pill in the menu bar showing the triage mark and a green 1 (one agent working), next to other menu bar icons" width="300"><br>
  <sub>The pill when nothing needs you.</sub>
</p>
<p align="center">
  <img src="docs/media/menubar/2-request-card.png" alt="The pill flashing a red 1 (one pending request), with the card open below it showing an Edit request with a diff, Deny and Approve buttons, and three agent sessions" width="700"><br>
  <sub>A request flashes the pill and opens the card.</sub>
</p>
<p align="center">
  <img src="docs/media/menubar/3-card-with-terminals.png" alt="The same card with a Terminals column listing npm run dev and docker compose up, and one agent row opened to show its last message, prompt, folder and branch" width="700"><br>
  <sub>Agents and running terminals side by side, with one row opened to read what the agent said.</sub>
</p>
<p align="center">
  <img src="docs/media/menubar/4-question.png" alt="The card showing an agent's question with three options and a button that goes to the app to answer it" width="700"><br>
  <sub>An agent's question, with a button that takes you to its app.</sub>
</p>

<sub>These pictures and clips are drawn from the app's own views with made-up sessions. The mouse pointer, the
hardware island and the other menu bar icons are stand-ins.</sub>

## Install

```
brew install --cask dkeg/triage/triage
```

Or download `Triage-<version>.zip` from the [releases](https://github.com/dkeg/triage/releases),
unzip it and drag `Triage.app` to Applications.

On first launch triage offers to **connect to Claude Code** (adds hook entries to
`~/.claude/settings.json`) and to **start at login**. You can do both later in Settings.

## How it works

An agent runs a small helper, `triage-hook`, on events such as a permission request, a tool
finishing or a turn ending (Claude Code does this through its hooks). The helper forwards the event over a Unix socket
(`~/Library/Application Support/Triage/triage.sock`, owner-only) to the app. For a permission
request the helper waits for your answer and prints it for the agent.

- **If triage isn't running, the helper does nothing**, and the agent behaves exactly as before.
- Everything stays on your Mac. triage makes no network requests.
- The installer only adds and removes its own entries in `settings.json`. It keeps a one-time backup
  next to the file (`settings.json.triage-backup`) and leaves other tools' hooks alone.

```
triage-hook install      # add the hooks (the app also offers this on first launch)
triage-hook uninstall    # remove them
triage-hook status
```

### Keyboard

⌃⌥⌘T opens the card from any app and closes it again. Change it or turn it off in Settings > Behavior.

| Key | In the card |
|---|---|
| ↑ ↓ ← → | Select a row |
| ↩ | Go to the session |
| Space | Show or hide the row's details |
| ⌫ | Hide a finished or idle agent until it's active again |
| ⌘↩ / ⌘⌫ | Approve / deny the request (for a question, ⌘↩ goes to its app) |
| esc | Close |

### Where approvals go

| Session runs in | Behavior |
|---|---|
| A terminal (Terminal, iTerm2, Ghostty, Kaku, Warp, kitty, Alacritty, WezTerm) | If that terminal is in front, triage stays out of the way and you answer in the agent's own prompt. Otherwise the request appears in the island, and **Skip** hands it back. |
| Subspace, the Claude Code desktop app, anything else | Always shown in the island. Answering in the app's own prompt also clears it here. |

An empty answer to a permission hook is treated as a denial by some hosts, so triage only steps
aside for hosts known to show their own prompt.

Questions work differently, because approving one doesn't answer it. In a terminal they go straight to the
agent's own prompt, and triage shows the agent as waiting on you. Elsewhere the card shows the question with a
button that takes you to the app.

Tested so far: Kaku, Subspace, Cursor and the Claude Code desktop app. The other terminals use the same
rule as Kaku but haven't been tried; please open an issue if one misbehaves.

## Using triage with other agents

triage understands Claude Code's hook events, and anything that can run a command can send them. The
helper reads **one JSON object on stdin**: `triage-hook` is on your PATH after a Homebrew install, or
at `Triage.app/Contents/MacOS/triage-hook`.

```
echo '{"hook_event_name":"SessionStart","session_id":"abc","cwd":"/path/to/project","session_title":"My agent"}' | triage-hook
```

| `hook_event_name` | What triage does |
|---|---|
| `SessionStart` | Adds a session (named from `session_title`, else the folder name of `cwd`). |
| `UserPromptSubmit` | Marks it working and starts the timer; `prompt` is shown. |
| `PreToolUse` | Shows the current activity from `tool_name` and `tool_input`. |
| `PostToolUse`, `PostToolUseFailure` | The tool finished. This also clears a request that was answered somewhere else. |
| `Notification` | `notification_type` of `elicitation_dialog` or `agent_needs_input` means it's waiting on you; `idle_prompt` means it's done. |
| `Stop` | The turn finished; `last_assistant_message` is shown. |
| `StopFailure` | The turn ended with an error; shown as "Error". |
| `Interrupt` | You stopped the turn; shown as "Stopped". |
| `SessionEnd` | Removes the session. If it had finished a turn and runs in an app rather than a terminal, it stays as "Done" for 30 minutes. |
| `PermissionRequest` | Shows an approval card and **waits** for your answer (see below). For `AskUserQuestion` and `ExitPlanMode` it shows the question or plan, which is answered in the agent's own app. |

Always send `hook_event_name` and `session_id`; without a `session_id` nothing is tracked. Useful
extras: `cwd` (names the session and shows the git branch), `tool_name`, and `tool_input` with any of
`command`, `file_path`, `path`, `url`, `pattern` or `description`. Send `agent_id` on events from a subagent,
so they don't count as the session's own turn, and `background_tasks` with `Stop` if subagents are still
running (the session then stays "Working").

`Interrupt` needs Claude Code 2.1.335 or later. With an older one triage leaves that hook out and reads the end
of the session's transcript instead, which takes a little longer to notice.

**Permission requests block.** The helper prints the answer on stdout and always exits 0:

```
$ echo '{"hook_event_name":"PermissionRequest","session_id":"abc","cwd":"/tmp","tool_name":"Bash",
         "tool_input":{"command":"rm -rf build","description":"Remove build output"}}' | triage-hook
{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}
```

A denial has `"behavior":"deny"` and a `"message"`. **Empty output means "no answer"**: triage isn't
running, or it stepped aside for the agent's own prompt. Treat that as "ask the user the way you
normally would"; don't treat it as approval or denial.

**Without the helper**, connect to the socket at
`~/Library/Application Support/Triage/triage.sock` (owner-only). Each message is a 4-byte big-endian
length followed by the JSON; the reply uses the same framing, and an empty reply means no decision.
The connection stays open while a request is pending; closing it withdraws the request.

Limits for now:
- triage has no per-agent field yet. Sessions show the icon of the app that hosts them, found by
  walking up the helper's process tree, so run the helper from the agent's own process tree.
- Apps outside the terminal list in [Where approvals go](#where-approvals-go) always show requests on
  the island.
- Verified with Claude Code. An agent running in Cursor has also sent a hand-built request that was
  shown and answered correctly.

## Permissions

| Permission | Why | Needed? |
|---|---|---|
| Notifications | Tell you when an agent needs you or finishes | Only for alerts |
| Automation (Terminal.app, iTerm2) | Select the right tab when you jump to a session | Only for those two apps |
| Screen Recording | **Auto** pill width measures a thin strip at the top of the screen to see how wide the system island is. Nothing is stored or sent. | Only if you choose Auto |

If triage doesn't appear in System Settings → Privacy & Security → Screen Recording after you choose
Auto, click **+** under that list and add `Triage.app` (Settings → Pill has a **Show triage in
Finder** button), then relaunch triage.

## Settings

Open them with the gear in the card, or by right-clicking the menu bar pill.

- **General**: start at login, and the Claude Code hooks.
- **Behavior**: opening on hover, opening by itself when a session needs you and how long it stays, when a
  terminal request is handed back, and the keyboard shortcut.
- **Alerts**: which notifications you get, the sound, and staying quiet when the agent's app is in front.
- **Pill**: beside the island or in the menu bar (Automatic picks by the main display), and for the island: which
  side, the width (Compact, Wide or Auto) and the vertical position.
- **Sessions**: which terminals to list (running only, or idle ones too), side by side or a single column, rows
  per section, and whether to show command arguments. Values that look secret, like tokens and URL credentials,
  are masked, but that's a heuristic, so turn arguments off if you share your screen.

## Build from source

```
swift build
swift test
scripts/bundle.sh debug        # build/Triage.app, signed with a development identity if you have one
```

Release builds (universal, hardened runtime, notarized):

```
SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=… scripts/release.sh
```

The pictures and clips above come from `scripts/demo/render.sh`. It draws the app's own views with fake sessions
(`Sources/Triage/Demo/DemoRender.swift`) in a window outside the screen, so it needs no Screen Recording permission
and can't capture your desktop. It needs `ffmpeg`, and Google Chrome for the one-pager.
`scripts/demo/record.sh` still records the screen instead, for a clip on real hardware. See `docs/media/README.md`.

Developer flags: `--demo-attention`, `--demo-pending`, `--open-settings`. The debug log is at
`~/Library/Logs/Triage/triage.log`.

## Uninstall

```
brew uninstall --cask triage          # removes the app; the hooks stay (harmless without the app)
brew uninstall --zap triage           # also removes the Claude Code hooks, settings and logs
```

or run `triage-hook uninstall` first and then delete the app.

## Design

How triage is built, why (including the approval-routing rules and what didn't work), how it ships, and
what's planned: [docs/DESIGN.md](docs/DESIGN.md). A one-page summary: [docs/media/one-pager.png](docs/media/one-pager.png).

## License

MIT. See [LICENSE](LICENSE).
