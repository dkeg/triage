import SwiftUI
import ServiceManagement
import TriageCore

struct SettingsView: View {
    @AppStorage(Pref.hoverOpen) private var hoverOpen = true
    @AppStorage(Pref.hoverDelay) private var hoverDelay = 0.5
    @AppStorage(Pref.approvalTimeout) private var approvalTimeout = 45.0
    @AppStorage(Pref.autoOpenOnAttention) private var autoOpen = true
    @AppStorage(Pref.autoCollapseSeconds) private var autoCollapse = 5.0
    @AppStorage(Pref.holdWhenFocused) private var holdWhenFocused = true
    @AppStorage(Pref.pillWidth) private var pillWidth = PillWidthMode.wide.rawValue
    @AppStorage(Pref.pillSide) private var pillSide = PillSide.left.rawValue
    @AppStorage(Pref.placement) private var placement = PlacementPreference.automatic.rawValue
    @AppStorage(Pref.pillNudge) private var pillNudge = 0.0
    @AppStorage(Pref.showTerminals) private var showTerminals = true
    @AppStorage(Pref.showIdleTerminals) private var showIdleTerminals = false
    @AppStorage(Pref.showCommandArguments) private var showCommandArguments = true
    @AppStorage(Pref.rowsPerSection) private var rowsPerSection = 4
    @AppStorage(Pref.cardLayout) private var cardLayout = CardLayout.sideBySide.rawValue
    @AppStorage(Pref.avoidMenuIcons) private var avoidMenuIcons = true
    @AppStorage(Pref.alertNeedsYou) private var alertNeedsYou = true
    @AppStorage(Pref.alertFinished) private var alertFinished = true
    @AppStorage(Pref.alertSound) private var alertSound = true
    @AppStorage(Pref.alertSkipFront) private var alertSkipFront = true
    @State private var notifications = AlertCenter.Access.unknown
    @State private var screenAccess = SystemIslandProbe.hasPermission
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var hooksInstalled = HookInstaller.isInstalled()
    @State private var hookError: String?

    private enum Tab: String { case general, behavior, alerts, pill, sessions }
    /// `--settings-tab=pill` (dev flag) opens a specific tab.
    @State private var tab: Tab = CommandLine.arguments.compactMap { a -> Tab? in
        a.hasPrefix("--settings-tab=") ? Tab(rawValue: String(a.dropFirst("--settings-tab=".count))) : nil
    }.first ?? .general

    var body: some View {
        TabView(selection: $tab) {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            behaviorTab
                .tabItem { Label("Behavior", systemImage: "cursorarrow.click.2") }.tag(Tab.behavior)
            alertsTab
                .tabItem { Label("Alerts", systemImage: "bell") }.tag(Tab.alerts)
            pillTab
                .tabItem { Label("Pill", systemImage: "capsule") }.tag(Tab.pill)
            sessionsTab
                .tabItem { Label("Sessions", systemImage: "list.bullet.rectangle") }.tag(Tab.sessions)
        }
        .onAppear { hooksInstalled = HookInstaller.isInstalled(); screenAccess = SystemIslandProbe.hasPermission }
        .frame(width: 520, height: 560)
    }

    private var generalTab: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    }
            }
            Section("Claude Code") {
                LabeledContent("Hooks") {
                    Text(hooksInstalled ? "Installed" : "Not installed")
                        .foregroundStyle(hooksInstalled ? .green : .secondary)
                }
                HStack {
                    Button(hooksInstalled ? "Reinstall" : "Install Hooks") { install() }
                    if hooksInstalled { Button("Remove") { remove() } }
                }
                Text("Adds triage's entries to ~/.claude/settings.json and leaves your other hooks untouched. A one-time backup is saved as settings.json.triage-backup.")
                    .font(.caption).foregroundStyle(.secondary)
                if let hookError { Text(hookError).font(.caption).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
    }

    private var behaviorTab: some View {
        Form {
            Section("Opening and approvals") {
                Toggle("Open on hover", isOn: $hoverOpen)
                LabeledContent("Hover delay") {
                    Slider(value: $hoverDelay, in: 0.1...1.5) { Text("") }.frame(width: 160)
                    Text(String(format: "%.2fs", hoverDelay)).monospacedDigit().frame(width: 48)
                }.disabled(!hoverOpen)
                Toggle("Auto-open when a session needs me", isOn: $autoOpen)
                Toggle("Skip approvals from the app that's in front", isOn: $holdWhenFocused)
                Text("For terminal sessions: if the terminal is in front, triage stays out of the way and you answer in Claude's own prompt. Sessions hosted by other apps (like Subspace) always use the island.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Hand back if unanswered") {
                    Slider(value: $approvalTimeout, in: 15...300, step: 5) { Text("") }.frame(width: 160)
                    Text("\(Int(approvalTimeout))s").monospacedDigit().frame(width: 48)
                }
                Text("Terminal sessions only: an unanswered request goes back to Claude's own prompt after this long. Sessions in other apps (like Subspace) stay in the island until answered.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Auto-close after") {
                    Slider(value: $autoCollapse, in: 3...60, step: 1) { Text("") }.frame(width: 160)
                    Text("\(Int(autoCollapse))s").monospacedDigit().frame(width: 48)
                }.disabled(!autoOpen)
            }
            Section("Keyboard") {
                LabeledContent("Open the card") { ShortcutField() }
                Text("Works in any app. In the card: ↑ ↓ ← → select, ↩ opens the session, space shows its details, ⌫ hides a finished or idle one, ⌘↩ approves, ⌘⌫ denies, esc closes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var alertsTab: some View {
        Form {
            Section("Notify me when an agent") {
                Toggle("Needs me", isOn: $alertNeedsYou)
                Text("A question, or a permission request you haven't answered by the time the card closes.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Finishes or stops with an error", isOn: $alertFinished)
                Text("Finishing is announced only for turns of 30 seconds or more.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Play a sound", isOn: $alertSound)
                Toggle("Stay quiet when the agent's app is in front", isOn: $alertSkipFront)
                if notifications == .denied {
                    HStack {
                        Text("Notifications are turned off for triage").foregroundStyle(.orange)
                        Spacer()
                        Button("Open System Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(TriagePaths.bundleID)")!)
                        }
                    }
                }
            }.disabled(!alertNeedsYou && !alertFinished)
        }
        .formStyle(.grouped)
        .task { notifications = await AlertCenter.access() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { notifications = await AlertCenter.access() }
        }
        .onChange(of: alertNeedsYou || alertFinished) { _, on in if on { AlertCenter.requestAccess() } }
    }

    private var pillTab: some View {
        Form {
            Section("Placement") {
                Picker("Show triage", selection: $placement) {
                    ForEach(PlacementPreference.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Text("Automatic puts the pill beside the Dynamic Island, and in the menu bar on a display without one (an external monitor, or a MacBook with no island). In the menu bar, click the item to open the card; the settings below apply beside the island.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Pill") {
                Picker("Collapsed width", selection: $pillWidth) {
                    ForEach(PillWidthMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Pill side", selection: $pillSide) {
                    ForEach(PillSide.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Step aside for menu bar icons", isOn: $avoidMenuIcons)
                Text("When icons (for example ones your menu bar manager reveals) appear where the pill sits, the pill hides until they're gone. Works with Auto width, which is what lets triage see the menu bar.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Move pill up") {
                    Slider(value: $pillNudge, in: 0...3, step: 0.5) { Text("") }.frame(width: 160)
                    Text(String(format: "%.1fpt", pillNudge)).monospacedDigit().frame(width: 48)
                }
                Text("Fine-tune the pill's height on screen. 0.5pt is one physical pixel; the pill keeps its size.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("The pill shows the triage mark and one number. The lit dot says what it counts: red for pending requests, amber for agents waiting on you, green for active agents.")
                    .font(.caption).foregroundStyle(.secondary)
                Group {
                    switch PillWidthMode(rawValue: pillWidth) ?? .wide {
                    case .compact: Text("Hugs the hardware island. Status text can sit under the system island while it shows a Live Activity.")
                    case .wide: Text("Fixed width that clears a system Live Activity such as Music or a timer.")
                    case .auto: Text("Widens only when the system island does, and steps aside while Spotlight or Siri is open. triage reads a thin strip of the screen to measure the island's width; nothing is stored or sent.")
                    }
                }.font(.caption).foregroundStyle(.secondary)
                if pillWidth == PillWidthMode.auto.rawValue && !screenAccess {
                    HStack {
                        Text("Needs Screen Recording access").foregroundStyle(.orange)
                        Spacer()
                        Button("Grant…") {
                            SystemIslandProbe.registerForAccess(activate: true)
                            if !SystemIslandProbe.hasPermission {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                            }
                            screenAccess = SystemIslandProbe.hasPermission
                        }
                    }
                    Text("Until it's granted, Auto behaves like Wide. If macOS doesn't list triage, click + under the list and add it (or drag it in from Finder). Then relaunch triage.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Show triage in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var sessionsTab: some View {
        Form {
            Section("Sessions") {
                Toggle("Show running terminals", isOn: $showTerminals)
                Toggle("Include idle terminals", isOn: $showIdleTerminals).disabled(!showTerminals)
                Toggle("Show command arguments", isOn: $showCommandArguments).disabled(!showTerminals)
                Text("A terminal is listed while something is running in it (a build, a server, ssh). Arguments that look like secrets (tokens, passwords, URL credentials) are masked, but the check is a heuristic, so turn arguments off if you share your screen.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("When both are shown", selection: $cardLayout) {
                    ForEach(CardLayout.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Text("Side by side puts agents on the left and terminals on the right (a wider card). Single column stacks them. With only one kind running, the card is always a single column.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Rows per section: \(rowsPerSection)", value: $rowsPerSection, in: 2...8)
            }
        }
        .formStyle(.grouped)
    }

    private func install() {
        do {
            try HookSetup.installFromBundle()
            UserDefaults.standard.set(false, forKey: Pref.hooksReconnectDeclined)
            hookError = nil
        } catch { hookError = error.localizedDescription }
        hooksInstalled = HookInstaller.isInstalled()
    }

    private func remove() {
        do { try HookInstaller.uninstall(); UserDefaults.standard.set(true, forKey: Pref.hooksReconnectDeclined); hookError = nil } catch { hookError = error.localizedDescription }
        hooksInstalled = HookInstaller.isInstalled()
    }
}
