# Changelog

## 0.4.0

- **Notifications** when an agent has a question, leaves a permission request unanswered, finishes a turn of
  30 seconds or more, or stops with an error. Clicking one takes you there. Settings > Alerts turns each kind
  and the sound off; triage stays quiet when the agent's app is in front.
- **Rows no longer get stuck on "Working"** when you interrupt an agent or it hits an API error: they show
  "Stopped" or "Error". triage adds two hook events for this (`StopFailure`, and `Interrupt` with Claude Code
  2.1.335 or later) and otherwise reads the end of the session's transcript. A session waiting for its
  background agents stays "Working" and says so.
- **Questions show their text and options**, with a button that takes you to the app to answer. They used to
  appear as a permission request whose Approve couldn't answer them. The same goes for plans to review.
- **Keyboard**: ⌃⌥⌘T opens the card from any app (change it in Settings > Behavior). Arrows select, return
  opens the session, space shows its details, delete hides it, ⌘return approves, ⌘delete denies, esc closes.
- **Rows open in place**: the arrow on a row shows the agent's whole last message (or what it is doing), your
  last prompt, and the folder and branch. Clicking the row itself still takes you to the session.
- **Hide rows**: finished and idle agents have an x, and "Clear" hides them all. They come back when active.
- **Agents in the same folder are told apart** by branch, or by the first thing you asked.
- The menu bar pill has its full height from the start. It used to be shorter after launch until a session changed.

## 0.3.4

- **Finished sessions stay in the card as "Done" for 30 minutes** when their app closes the agent process
  after a reply, as T3 Code does; they used to vanish after a couple of minutes. Sessions you exit in a
  terminal still go right away, and the pill's number still counts only active agents.
- **The card lists the agents that matter first**: waiting on you, working, just finished, then idle. Before,
  a few old idle sessions could push a working one under "+N more".
- **"+N more" is clickable**: it opens the section to show every row, and "Show fewer" folds it back. If they
  don't all fit on the display, the section scrolls.

## 0.3.3

- **The menu bar pill's mark and number are solid.** Only the black capsule is translucent now. The unlit
  dots and the number used to be see-through as well, so the wallpaper tinted them.

## 0.3.2

- **The pill shows the triage mark and one number**, beside the island and in the menu bar alike. The lit
  dot says what the number counts: red (flashing) for pending requests, amber for agents waiting on you,
  green for active agents, none lit at 0. It no longer cycles between "All clear" and "N active", so
  Settings > Pill no longer has "Cycle every". The menu bar pill is narrower, and its capsule reaches one
  pixel lower to sit on the same rows as the system's pills. VoiceOver still reads the full status.
- Beside the island the pill now covers exactly the same rows as the hardware island (measured: 6.5pt down,
  33pt tall; it sat 1pt low before), and it has no grey rim at rest, like the island. If you had moved it
  with Settings > Pill > "Move pill up", set that back to 0.
- The island pill follows the island's height: the idle island is about 2pt shorter at the top than one
  showing a Live Activity, and the pill now shortens and grows with it (its bottom edge stays put). This
  uses the same screen reading as the Auto width, so it needs Screen Recording; without it the pill keeps
  the Live Activity height.

## 0.3.1

- **Automatic placement follows the main display.** With a MacBook open next to an external monitor
  set as the main display, triage now uses the menu bar on that monitor instead of the laptop's island.
  It still switches live when the main display changes or a monitor is plugged in or out.
- **The menu bar pill looks the same on every display.** On the display without focus it used to lose
  its capsule (only the text showed), and on a Retina display beside a standard one it looked jagged.
  It is now redrawn sharply on each display.
- The menu bar pill matches the height of the system's Live Activity pills, and is no longer cut off
  (flat, with pointed ends) on the shorter menu bar beside the notch.
- Scripted demo scene for the menu bar placement (`--demo-scene=menubar`) and
  `scripts/demo/menubar-stills.sh` to capture stills of it.

If the pill doesn't appear at all, check any menu bar manager (Bartender, Ice): they can hide new items,
and items they hide don't show in System Settings > Menu Bar.

## 0.3.0

- **Menu bar placement.** On a display with no Dynamic Island (an external monitor, or a MacBook without
  one) triage now lives in the menu bar: a pill showing the triage mark (three graduated dots, lit for the
  current status), "All clear" / "N active" / "N pending", with the card dropping below it. It is shaded
  and sized like the system's own menu bar pills and has a fixed width, so it never shifts the other
  items. A click opens the card (frosted like the system's own menu bar cards), a click elsewhere
  closes it, and a pending request still opens it.
  Settings > Pill > Placement chooses Automatic (the default), Beside the island, or In the menu bar.
  The width probe and its Screen Recording request are not used in this placement.
- Demo clips can use a real wallpaper (or a light backdrop) behind the island.
- Scripted demo mode and recording scripts for the README/website animations (approval story, the pill
  alone, a Live Activity making room) and the social image (`--demo-story`; does nothing unless passed).

## 0.2.0

**New**
- Running terminals are listed next to your agent sessions: the folder, the command and how long it has
  been running. Secret-looking arguments (tokens, passwords, URL credentials) are masked, and arguments
  can be turned off. Terminals that are running an agent aren't listed twice.
- The open card shows Agents and Terminals side by side or in one column (Settings > Sessions), with a
  row limit per section and a "+N more" line. It always fits its panel, and it is narrower than before.
- The Agents header shows how many sessions are active (working or waiting on you).
- The idle pill always cycles between "All clear" and "N active", even when N is 0.
- Settings are organized in four tabs.

**Changed**
- "Always allow" is hidden for now. Claude Code's suggested rules are often broad wildcards (for example
  `gh repo *`), and the card didn't show what would be saved.

**Fixed**
- `brew upgrade` removed triage's Claude Code hooks. The cask now leaves them alone (`brew uninstall --zap`
  removes them), and the app offers to reconnect if its helper exists but the hooks are gone. People
  upgrading from 0.1.x will see this offer once, because their installed cask still removes the hooks.
- `triage-hook install` failed when run by name from PATH.
- Agent sessions with high process ids were missed, so some sessions never appeared.
- Pill position: the island's width is measured by its own black extent, which works on dark
  wallpapers and ignores Live Activity album art; the pill moves aside at once when the island widens.
- Hover/click regions, flat look (no drop shadow), and the pill is always visible.

## 0.1.3

- The pill is flat like the hardware island (no drop shadow) and always visible, even with no sessions.
- Fixed the pill sitting at an inconsistent distance from the island: the island's width is now measured
  by its own black extent, so it works on dark wallpapers and ignores Live Activity album art.
- The pill moves aside immediately when the island widens (charging, Music, timers).
- Auto width hides the pill while menu bar icons (for example ones a menu-bar manager reveals) are
  where it would sit. Setting: "Step aside for menu bar icons".

## 0.1.2

- Releases are fully automated: pushing a tag builds, notarizes, publishes and updates the cask.

## 0.1.1

- Release is now built, signed and notarized by GitHub Actions.
- App icon.
- Screen Recording request is asked once, with clearer guidance if macOS doesn't list the app.

## 0.1.0

First release.

- Status pill beside the Dynamic Island with cycling "All clear" / "N working" and a flashing red
  "N pending".
- Approve, deny or always-allow permission requests, with the full command, a tool description, an
  edit preview and project/branch.
- Live activity and elapsed time per session; jump to the app hosting a session.
- Hosts: terminals, Subspace and the Claude Code desktop app.
- Settings for pill side, cycling speed, vertical position, width (Compact / Wide / Auto) and more.
