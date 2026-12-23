# triage: plan and design

Status as of 2026-12-06. Shipped: v0.3.0 (tagged 2026-12-06). Repo: github.com/dkeg/triage. Tap: dkeg/homebrew-triage.

This document records what triage is, how it is built, why the main choices were made, how it ships, and
what comes next. It describes the code as it exists in `main`. Where the original plan and the shipped
product differ, the differences are called out in [Plan versus what shipped](#plan-versus-what-shipped).

## 1. Summary

triage is a native macOS menu-bar app (SwiftUI with an AppKit shell, SwiftPM) that shows AI coding-agent
sessions around the MacBook Pro's Dynamic Island and lets you approve or deny permission requests from
there. Claude Code is supported through its hooks. Any other agent can send the same JSON.

What it does today:

- A flat status pill beside the island (or in the menu bar): the triage mark and one number. The lit dot
  says what it counts: green for active agents, amber for agents waiting on you, red and flashing for
  pending requests.
- An expandable card with the full command, tool description, edit preview, project and branch for each
  request, with Deny and Approve.
- A live list of agent sessions (activity text, elapsed time) and running terminals (folder, command,
  how long), side by side or stacked.
- Jump to the app that hosts a session (Subspace topic, Terminal tab, iTerm2 session, or just the app).
- Signed, notarized releases through GitHub Actions, installed with
  `brew install --cask dkeg/triage/triage`.

## 2. Goals and non-goals

**Goals**

1. Make "an agent is waiting on me" impossible to miss without being noisy.
2. Let the user answer a permission request in one click, from wherever they are.
3. Never leave an agent stranded: if triage is absent or unsure, the agent behaves as if triage did not exist.
4. Stay local and private. No network requests, no accounts.
5. Look like part of the hardware island, not a separate widget.
6. Be installable and removable by a normal user without surprises.

**Non-goals (so far)**

- Rendering inside the system-owned island, or publishing a system Live Activity (not possible when this was written; see the update in D1).
- Sending input to, starting or stopping sessions. The original plan listed these; they were dropped (see
  [Plan versus what shipped](#plan-versus-what-shipped)).
- Mac App Store distribution. The app is unsandboxed because it reads the process table, edits
  `~/.claude/settings.json`, and drives other apps.
- Windows or Linux. Displays without a Dynamic Island are supported through the menu bar placement (D12),
  tried on an external monitor but not yet on a MacBook without an island.

## 3. Architecture

Three SwiftPM targets plus tests (`Package.swift`; macOS 14 minimum):

| Target | Path | Role |
|---|---|---|
| `TriageCore` | `Sources/TriageCore` | Everything that has no UI: wire protocol, socket server and client, hook event model, settings.json installer, process table and tree, terminal scanner, command redaction, focus planner, git info |
| `Triage` | `Sources/Triage` | The menu-bar app: island panel and views, session store, approval gate, settings, demo mode |
| `triage-hook` | `Sources/TriageHook` | The tiny command Claude Code runs as a hook; forwards one JSON object to the app and (for permission requests) prints the answer |

Keeping `TriageCore` UI-free let the protocol, the installer and the process logic be unit tested
without a window server, and let `triage-hook` stay small (it links only `TriageCore`).

```
 Claude Code (terminal, Subspace, Cursor, desktop app)
        │  runs hook command with event JSON on stdin
        ▼
  triage-hook ──(adds process chain, tty, env)──►  Unix socket, owner-only
                                                   ~/Library/Application Support/Triage/triage.sock
                                                              │
                                                              ▼
                                                    HookServer (TriageCore)
                                                              │ HookEvent
                                                              ▼
                              SessionStore ◄──── ApprovalGate (where may this request go?)
                              (sessions, pending requests)
                                    │
                                    ▼
              IslandModel (@Observable) ──► IslandView in IslandPanel (NSPanel)
                                    ▲
   TerminalSessions (3s scan of the process table) ─┘    SystemIslandProbe (optional width probe)
```

### 3.1 Hook transport

- **Install.** `HookInstaller` adds its own handlers to `~/.claude/settings.json` for nine events:
  `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`,
  `Notification`, `Stop` (all async) and `PermissionRequest` (synchronous, because it must block for a
  decision). It only touches its own entries, saves a one-time backup (`settings.json.triage-backup`),
  and leaves other tools' hooks alone. A copy of the helper is kept under
  `~/Library/Application Support/Triage/bin/` so the hook path does not depend on where the app bundle is.
- **Wire format.** A 4-byte big-endian length followed by JSON, in both directions (`Wire.swift`). An empty
  reply means "no decision".
- **Socket.** Directory mode 0700, socket mode 0600, in the user's Application Support folder.
- **Blocking requests.** For `PermissionRequest` the helper keeps the connection open until the app
  replies. The app watches for the peer closing (`HookConnection.watchForClose`); a closed connection
  withdraws the request. The reply is Claude Code's `hookSpecificOutput.decision.behavior`
  (`allow` or `deny` plus a message).
- **Failure behavior.** If the socket does not exist or nobody answers, the helper prints nothing and exits
  0, so the agent falls back to its own prompt. triage can crash or be quit without breaking a session.
- **Context.** The helper attaches `ppid`, selected env (for example `ITERM_SESSION_ID`), the ancestor
  process chain and the controlling tty. These identify the host app and terminal.

### 3.2 Session model

`SessionStore` turns events into state:

| Event | Effect |
|---|---|
| `SessionStart` | Create the session; name it from `session_title`, else the folder of `cwd` |
| `UserPromptSubmit` | Mark working, start the timer, keep the prompt |
| `PreToolUse` | Set the activity text ("Editing X.swift", "Running: swift build") |
| `PostToolUse` / `...Failure` | Tool finished; also clears a request that was answered elsewhere |
| `Notification` | `elicitation_dialog` or `agent_needs_input` means waiting on you; `idle_prompt` means done |
| `Stop` | Turn finished; keep the last assistant message |
| `StopFailure`, `Interrupt` | Turn over without `Stop` (an API error, or you stopped it). `Interrupt` needs Claude Code 2.1.335 and is only installed when the CLI is that new, because older versions warn about it at every start; the fallback is the end of the transcript, read when a working session has been silent for 20 seconds |
| `SessionEnd` | Remove the session; a finished one hosted by an app (no terminal) stays as `done` for 30 minutes, because apps like T3 Code close the process soon after each reply |
| `PermissionRequest` | Create a pending request and hold the connection. `AskUserQuestion` and `ExitPlanMode` can't be answered by allowing them, so the card only shows them; for a terminal they are handed back at once |

Sessions are also discovered from the process table so an agent that started before triage launched still
appears (`discover`), and dead sessions are pruned (`pruneDead`, with a 12 hour idle ceiling).

### 3.3 Terminals

`TerminalScanner` (in `TriageCore`, pure over a process table snapshot) finds terminal tabs with something
in the foreground: a build, a dev server, `ssh`. `TerminalSessions` rescans every 3 seconds. A terminal
that is running an agent is not listed twice. Display goes through `CommandRedactor`, which masks tokens,
passwords and URL credentials; arguments can be switched off entirely. The redaction is a heuristic and the
settings text says so.

### 3.4 Island panel

- `IslandPanel` is a borderless, non-activating `NSPanel` at `mainMenu + 3`, joins all Spaces, and is not
  movable. A custom `IslandHostingView.hitTest` claims events only inside the island's current rects, so the
  transparent remainder of the canvas stays click-through.
- `IslandGeometry` derives the cutout from `NSScreen.safeAreaInsets` and `auxiliaryTopLeftArea` /
  `auxiliaryTopRightArea` at runtime. It prefers the display that has a cutout and falls back to a
  120x32 synthetic pill centered at the top. The panel canvas is a fixed 740x900 starting at the top of the
  screen; the island morphs inside it so it grows out of the cutout.
- `IslandModel` is `@Observable` and holds mode (`collapsed`, `peek`, `expanded`), sessions, terminals,
  pending requests and the pill preferences. `PillStatus` is `pending`, `waiting`, `allClear` or `active`;
  urgent states stand alone, the calm states alternate.
- **Pill placement.** Three width modes: Compact (hugs the island), Wide (fixed, clears a Live Activity;
  the default), Auto (follows the real island). The pill sits on the left by default so it does not collide
  with menu-bar icons, with a fine vertical nudge in 0.5pt steps (one physical pixel).
- **Auto width** uses `SystemIslandProbe`, which samples a thin strip at the top of the screen with
  ScreenCaptureKit and measures the island's own black extent. That works on dark wallpapers and ignores
  Live Activity album art. It needs Screen Recording permission, nothing is stored or sent, and without
  the permission Auto behaves like Wide. The same probe lets the pill hide while menu-bar icons occupy
  its spot.
- **Open behavior.** Hover opens after a configurable delay (hover over the hardware island itself does not
  count, only over triage). A pending request auto-opens the card, collapses after a few seconds, then the
  pill flashes red "N pending". Auto-open and hover are separate settings.

### 3.5 Settings and menu bar

A `MenuBarExtra` holds status and the entry point. Settings is a custom `NSWindow` (SwiftUI's `Settings`
scene does not open for a menu-bar-only app) with four tabs: General (launch at login, hooks), Behavior,
Pill, Sessions. Preferences live in `UserDefaults` under `io.github.dkeg.triage`.

## 4. Key design decisions

Each entry gives the decision, the reason, and what was rejected.

**D1. A custom overlay, not a system Live Activity.** Apple's page says the Dynamic Island is the home for
Live Activities, so the plan first assumed an official route. A spike on macOS 27.3 / Xcode 27.2 found
`Activity`, `ActivityAttributes`, `ActivityConfiguration` and `DynamicIsland` all marked
`@available(macOS, unavailable)`. No public path exists. The overlay therefore reads geometry at runtime,
sits beside the hardware island, yields to Spotlight, Siri and Live Activities, and cannot draw inside the
island. Revisit if a future SDK exposes a public API.

*Update, 2026-12-23: that day has come.* The SDK in Xcode 27.3 marks `Activity.request`,
`ActivityConfiguration`, `DynamicIsland` and `LiveActivityIntent` (buttons) as available from macOS 27.3. A real
Live Activity now looks possible, but it hasn't been tried here. See item 12 in section 11.

**D2. Hooks plus a local socket, not log tailing.** Claude Code's hooks give structured events, and the
`PermissionRequest` hook can block and return a decision. Tailing transcripts would give history but no
control. The socket is owner-only and local; nothing leaves the machine.

**D3. The agent must never be stranded.** The helper exits 0 with empty output whenever it cannot get an
answer. Everything else follows from that: the pill is advisory, and quitting triage never breaks a session.

**D4. Approval routing is per host, and unknown hosts always use the island.** An empty reply to a
permission hook means "show your own prompt" in terminals, but some hosts treat it as a denial. The
sessions hosted by Subspace (launched with `--permission-prompt-tool`) lost every tool call this way.
`ApprovalGate.nativePromptHosts` therefore lists only hosts verified or very likely to show their own
prompt (Terminal, iTerm2, Ghostty, Kaku, Warp, kitty, Alacritty, WezTerm). Subspace, the Claude desktop app
and Cursor always go to the island. A developer override exists
(`defaults write io.github.dkeg.triage nativePromptHostsExtra -array <bundle id>`). A host joins the list
only after a live test.

**D5. Requests answered in the host are cleared by later events.** Terminals hang up the hook when answered
locally ("peer closed"). Subspace and the Claude app do not, so triage clears a pending request when a
matching `PostToolUse` arrives (same tool and input or command or path) or on `Stop`, `UserPromptSubmit`
or `SessionEnd`. Without this a request stays stuck in the pill after you answered it elsewhere.

**D6. "Always allow" is hidden.** It is built behind `Features.alwaysAllow = false`. Claude Code's suggested
rules are often broad wildcards (for example `gh repo *`), and the card did not show the rule that would
be saved. It returns only when the card can show the exact rule. Existing saved rules are never touched.

**D7. Focus is planned by a pure function.** `FocusPlanner.plan(hostBundleID:meta:cwd:topics:)` returns a
`FocusTarget` (`subspaceTopic`, `terminalTab`, `itermSession`, `app`, `unknown`). Subspace topics are
matched by longest working-directory prefix; Terminal tabs by tty; iTerm2 by the GUID half of
`ITERM_SESSION_ID`. The planner is unit tested; `SessionFocuser` executes the plan through the `subspace`
CLI and AppleScript.

**D8. SwiftPM and a bundling script, not an Xcode project.** CLI and CI builds are simple, the project is
diffable, and the script controls signing. `scripts/bundle.sh` assembles `Triage.app`, writes `Info.plist`
(`LSUIElement`, bundle id `io.github.dkeg.triage`), and signs. `RELEASE=1` forces Developer ID, hardened
runtime, secure timestamp and entitlements, and refuses to fall back to ad-hoc signing.

**D9. Lowercase "triage" in all user-visible text.** The product name is deliberately lowercase; the app
bundle and cask artifact are `Triage.app`.

**D10. Hooks survive upgrades.** A first cask removed hooks on `uninstall` and so on `brew upgrade`,
silently disconnecting users. The cask now has no uninstall hook: plain uninstall and upgrade leave
`settings.json` alone, `brew uninstall --zap` removes the entries, and the app offers to reconnect when
its helper copy exists but the hooks are gone (`HookReconnect.shouldOffer`). People upgrading from 0.1.x see
that offer once.

**D11. Demo mode is isolated and fictional.** `--demo-story` plays a scripted flow with fake sessions on a
full-screen stage. It isolates data in `TerminalSessions` so no real terminal can appear in a recording.
It does nothing unless the flag is passed.

**D12. A menu bar placement for displays with no island.** On an external monitor macOS itself moves
Live Activities into the menu bar, so triage does the same: a status item whose card drops below it.
`PlacementPlanner` chooses between the island panel and the status item from the setting (Automatic,
Beside the island, In the menu bar) and whether the display in use has a cutout, and the controller
switches live when displays change. The model, hooks and approval flow are shared; only presentation
differs (`MenuBarPresence`, `MenuBarCardView`, `MenuBarAnchor`).
Details that came from measuring the system's own pills: the item has one fixed width (a resizing item
pushes its neighbors around); it is drawn black at about 70% with no rim, 23pt tall in a 24pt button, with
text on the same rows as the system's; and the mark is the app icon's three graduated dots, lit for the
current status. The card is frosted (a behind-window blur with a dark tint, in a panel backed by
`NSVisualEffectView`), unlike the beside-island card, which stays black to grow out of the hardware island.
It opens on click and closes on a click elsewhere (no hover). If the item can't be seen
(no room, or hidden by a menu-bar manager) the card hangs from the top right instead, so a request always
has somewhere to appear. The item has an autosave name, so its place is stable across launches. It can't
be ⌘-dragged (checked by hand: it behaves like the system's own Live Activity pills, which can't be moved
either) and can't be dragged away, which matters because in this placement it is the only way to reach triage.
The width
probe, and its Screen Recording request, are not used here.

## 5. Privacy and security

- **Network:** none. No telemetry, accounts or update pings.
- **Socket:** user's Application Support directory, 0700 directory and 0600 socket.
- **Settings edits:** only triage's own entries; backed up once; removable with `triage-hook uninstall`.
- **Redaction:** terminal arguments that look like secrets are masked; the check is a heuristic and the
  UI says to turn arguments off when sharing the screen.
- **Permissions requested:** Automation (Terminal.app, iTerm2) only to select a tab; Screen Recording only
  for Auto pill width, and only a thin strip is sampled in memory.
- **Not sandboxed:** required for the process table, `settings.json` and app control. Hardened runtime and
  notarization are on.
- **Known limit:** any process running as the same user can talk to the socket. That matches the trust
  boundary of `~/.claude/settings.json`, which the same user already controls.

## 6. Build, release and distribution

- **CI** (`ci.yml`): `swift build` and `swift test` on `macos-15` for pushes to `main` and pull requests.
- **Release** (`release.yml`): pushing a `v*` tag runs the tests, builds a universal binary
  (arm64 + x86_64), signs with Developer ID, notarizes with an Apple ID and app-specific password,
  staples (with retries), publishes the GitHub release and updates the tap cask from the published
  asset's SHA. With `REQUIRE_NOTARIZATION=1` it fails rather than publish an unnotarized build.
- **Secrets** (repo): `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `NOTARY_APPLE_ID`, `NOTARY_PASSWORD`,
  `NOTARY_TEAM_ID`, `TAP_GITHUB_TOKEN` (fine-grained, contents write on the tap; it expires, and a 401 or
  403 on the cask step means renew it). The author supplies secrets in their own terminal; they are never
  requested in chat.
- **Manual fallback:** `NOTARY_PROFILE=triage-notary scripts/release.sh`, then `gh release create` and edit
  the tap cask by hand.
- **Cask:** `packaging/homebrew/triage.rb` is the template. It symlinks `triage-hook` onto PATH, quits the
  app on uninstall, and trashes support files on `--zap`. `brew audit` could not be run locally (stale
  Command Line Tools) when this was written, so the cask has not been audited since the last changes;
  re-audit when tooling allows. The deprecated `uninstall_preflight` hook is gone (see D10).
- **To cut a release:** bump `VERSION` and `CHANGELOG.md`, commit, push, then
  `git tag v$(cat VERSION) && git push origin v$(cat VERSION)`.

Release history:

| Version | Date (UTC) | Notes |
|---|---|---|
| 0.1.0 | 2026-11-14 | First release: pill, approvals, hosts, settings |
| 0.1.1 | 2026-11-14 | Notarization in CI, app icon, Screen Recording prompt. A first run published an unnotarized build; it was deleted and re-made |
| 0.1.2 | 2026-11-14 | Fully automated releases from a tag |
| 0.1.3 | 2026-11-15 | Flat pill, island-width measurement fixed, step aside for menu-bar icons |
| 0.2.0 | 2026-11-15 | Running terminals, side-by-side card, four settings tabs, hooks survive `brew upgrade`, process-id fix |
| 0.3.0 | 2026-12-06 | Menu bar placement for displays with no island (D12), Settings > Pill > Placement, demo tooling |

## 7. Testing

124 tests, all passing at the time of writing: 39 in `TriageCoreTests` (decision encoding, focus planner,
installer, process table, server, terminal scanner) and 85 in `TriageTests` (activity text, feature
switches, geometry, placement and card anchoring, status item width, hook reconnect, island measurement,
session store, terminal sessions). (An earlier version of this document had the two counts swapped.)

Not covered by automated tests, and checked by hand on the author's machine: the panel on real hardware,
hover timing, Screen Recording behavior, approvals per host app, and release notarization. Verified live:
Kaku, Subspace, Cursor and the Claude Code desktop app.

## 8. Demo and media tooling

`scripts/demo/render.sh` makes all the published media. It draws the app's own views, with made-up sessions, in a
window outside the screen (`DemoRender.swift`), so it needs no Screen Recording permission and can't show the
desktop. The pointer, the hardware island and the other menu bar icons are stand-ins.

The older `scripts/demo/record.sh [approval|pill|music]` plays the scripted story, records the screen, and produces
MP4, WebM and GIF. `scripts/demo/social.sh` makes the 1200x630 link image. Backdrops are `stage` (plain
dark), `wallpaper` (a still frame from the author's Aerial video wallpaper) and `light`. See
`docs/media/README.md`.

Safeguards in `record.sh`, added after a published clip briefly showed the real desktop:

- a sync marker flashed at the capture region's corner, and every cut is made relative to it;
- an exact clip-length check;
- a left/right edge stability check that rejects a clip whose edges change (the old leaky clip scored 38.3
  against a limit of 6);
- a restore trap that brings the real triage and the Music app back when the script exits.

## 9. Incidents and lessons

| What happened | Cause | Fix and lesson |
|---|---|---|
| Subspace sessions rejected every tool call | An early "skip approvals when the host is focused" rule returned an empty reply, which Subspace treats as a denial | Restrict hand-back to known terminals (D4). Test a host live before adding it to the list |
| Approved requests stayed in the pill | Hosts that do not hang up the hook | Clear on matching `PostToolUse` or turn end (D5) |
| Some agent sessions never appeared | `proc_listallpids` returns a count, not bytes; high pids were cut off | Growing buffer plus a regression test |
| `brew upgrade` removed hooks | Cask `uninstall` hook ran on upgrade | D10 |
| Unnotarized 0.1.1 published | Pipeline continued past a notarization failure | `REQUIRE_NOTARIZATION=1`; delete and re-make the release |
| Screen Recording grant did not appear for the dev build | Bundle id change and Apple Development signing | Documented fallback (+ in the list, Show in Finder button); the released build works cleanly |
| Hero clip showed the real desktop for about 0.4s (first name in a greeting, a calendar title) | Recording outran the demo stage | Sync-marker cuts and the guards in section 8; history was rewritten to drop the commit |
| A test failure was missed | A sub-suite line in `swift test` output hid a failing test | Read both test bundles' summary lines |

**Open from the leak.** `main` was rewritten and force-pushed (now `240d86e`), but GitHub still serves the
old commit by its SHA until GitHub Support purges cached views. Two local backup bundles in `/tmp` still
contain the old history.

## 10. Plan versus what shipped

| Original plan | Shipped |
|---|---|
| Route A (Live Activities) if available, else a custom overlay | Overlay; Route A was unavailable on the SDK it was built with (D1, updated) |
| `SessionProvider` protocol with per-source providers (Claude Code, Supacode/Subspace, terminals, other agents) | One hook event model and one store. Hosts are identified from the process chain; terminals come from a process scan; no provider protocol |
| Full control: approve/deny, focus, send input, stop and start | Approve/deny and focus. Send input, stop and start were not built |
| AppleScript bridge for terminals; Accessibility API | AppleScript only for Terminal.app and iTerm2 tab selection; no Accessibility permission needed |
| Codex and other agents through adapters | Any agent that can run a command can send the documented hook JSON. Verified with Claude Code, plus a hand-built request from an agent in Cursor. No per-agent field or icon yet |
| States: collapsed, peek, expanded, attention | `collapsed`, `peek`, `expanded`; attention is a flashing pill plus an auto-opened card |
| Gradient/morph from the cutout with `matchedGeometryEffect` | A flat pill and a card that grows from the island; the gradient and shadow were removed to match the hardware |
| Settings scene | Custom `NSWindow` with four tabs (the `Settings` scene does not open for menu-bar-only apps) |
| Notarized GitHub release plus personal-tap cask | Done, fully automated from a tag |
| Open question: minimum macOS | macOS 14; developed on macOS 27 |

## 11. Plan forward

Ordered by value and by how much is already known. Items marked (needs you) cannot be done without a
decision or an account action.

**Now: housekeeping**

1. (needs you) Ask GitHub Support to purge the old commit `30739294c171cb750729a14cea02880f2edf3dee`
   (blobs `517da5a590`, `c6056bd1cc`, `96d1a4fac2`); then delete `/tmp/triage-pre-purge.bundle` and
   `/tmp/triage-pre-rewrite.bundle`.
2. (needs you) Upload `docs/media/social.png` in the repo's social preview setting (GitHub has no API).
3. Watch the Apple ID app-specific password and `TAP_GITHUB_TOKEN` for expiry before the next tag.

**Next: 0.3.x**

4. Live-check terminals that are on the hand-back list but untested (Ghostty first, then iTerm2, Warp, kitty,
   Alacritty, WezTerm); verify terminal-row jumping and command discovery in Ghostty and Kaku.
5. Review the 28 saved always-allow rules in the project's `.claude/settings.local.json` (a risk review;
   nothing changed without your say-so).
6. Per-agent identity: add an `agent` field to the wire protocol, detect other agents by process name, and
   show the agent's own name and icon, instead of only the host app's icon.
7. Reintroduce "Always allow" only with a card that shows the exact rule that will be saved and a way to
   narrow wildcards (D6).
8. Re-run `brew audit` once Command Line Tools are current and fix what it reports.

**Later**

9. Try the menu bar placement on a MacBook without an island, and on a notch MacBook with the lid closed.
10. Multi-display behavior: which display's menu bar carries the status item and anchors the card, and
    display hot-plug while a request is pending.
11. A small recorded-event replay harness so island behavior can be tested without real agents.
12. Try a real Live Activity, now that the macOS 27.3 SDK has the API (D1). A spike should find out whether an
    app from outside the App Store may start one, whether Approve and Deny work as buttons in it, how the
    8-hour limit feels, and how it sits next to other activities. The session layer, hooks and settings are
    reusable, and the overlay stays for macOS 14 to 27.2.
13. Send input, stop and start from the card, only if there is a clear, safe use. These were in the first
    plan and remain unbuilt.
14. A website using the existing clips, `social.png` and the `<video>` snippet in `docs/media/README.md`.

**Risks to watch**

- Claude Code changes its hook payloads or the `PermissionRequest` reply format. Mitigation: the decoder
  ignores unknown fields; keep a test fixture per event; re-verify after Claude Code updates.
- A host starts treating an empty reply differently. Mitigation: the allow-list is closed by default (D4).
- macOS changes the island geometry or Screen Recording rules. Mitigation: geometry is read at runtime, and
  Auto degrades to Wide.
- A release credential expires mid-release. Mitigation: the pipeline fails loudly rather than publishing
  unnotarized builds.
- Another leak through generated media. Mitigation: the guards in section 8; always view the first and
  last frames of a new clip before publishing.
