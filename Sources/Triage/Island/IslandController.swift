import AppKit
import SwiftUI
import TriageCore

@MainActor
final class IslandController {
    static let shared = IslandController()

    let model = IslandModel()
    private var presence: MenuBarPresence?
    /// The placement that has actually been set up (nil until `start`), so a change is detected once.
    private var appliedPlacement: PillPlacement?

    private init() {
        // Known before the first scene is built, so the menu bar doesn't flash the wrong item at launch.
        model.placement = Self.wantedPlacement()
    }

    /// `--placement=menubar|island|automatic` overrides the setting for this run (development).
    private static var placementPreference: PlacementPreference {
        let flag = CommandLine.arguments.first { $0.hasPrefix("--placement=") }
            .map { String($0.dropFirst("--placement=".count)) }
        let raw = flag.map { $0 == "menubar" ? "menuBar" : $0 }
            ?? UserDefaults.standard.string(forKey: Pref.placement) ?? ""
        return PlacementPreference(rawValue: raw) ?? .automatic
    }

    private static func wantedPlacement() -> PillPlacement {
        if DemoStory.isEnabled { return DemoStory.scene == "menubar" ? .menuBar : .island }
        // Decided by the primary display (the one with the menu bar, set in System Settings > Displays),
        // not by whether any display has a cutout: with the lid open and an external monitor as main,
        // the work happens on the external one, so the pill belongs in its menu bar.
        let hasCutout = (NSScreen.screens.first?.safeAreaInsets.top ?? 0) > 0
        return PlacementPlanner.resolve(placementPreference, screenHasCutout: hasCutout)
    }
    private var panel: IslandPanel?
    private var hosting: IslandHostingView<IslandView>?
    private var monitors: [Any] = []
    private var hoverTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var openedByAttention = false
    /// The user moved the pointer onto the open island (as opposed to it opening under a resting cursor).
    private var pointerEngaged = false
    private(set) var isVisible = true
    private var server: HookServer?
    private let focuser = SessionFocuser()
    private(set) lazy var terminalMonitor = TerminalMonitor(model: model)
    private(set) lazy var probe = SystemIslandProbe(model: model)
    private var pillWidthMode: PillWidthMode {
        PillWidthMode(rawValue: defaults.string(forKey: Pref.pillWidth) ?? "") ?? .wide
    }

    private var defaults: UserDefaults { .standard }
    private var hoverOpen: Bool { defaults.object(forKey: Pref.hoverOpen) as? Bool ?? true }
    private var hoverDelay: Double { defaults.object(forKey: Pref.hoverDelay) as? Double ?? 0.5 }
    private var autoOpen: Bool { defaults.object(forKey: Pref.autoOpenOnAttention) as? Bool ?? true }
    private var holdWhenFocused: Bool { defaults.object(forKey: Pref.holdWhenFocused) as? Bool ?? true }
    private var approvalTimeout: Double { defaults.object(forKey: Pref.approvalTimeout) as? Double ?? 45 }
    private var autoCollapse: Double { defaults.object(forKey: Pref.autoCollapseSeconds) as? Double ?? 5 }

    func start() {
        let panel = IslandPanel()
        let host = IslandHostingView(rootView: IslandView(model: model, onResolve: { [weak self] approve in
            self?.resolve(approve: approve)
        }, onSkip: { [weak self] in
            self?.skipFirst()
        }, onAlways: { [weak self] in
            self?.approveAlways()
        }, onOpen: { [weak self] in
            self?.openFromClick()
        }, onJump: { [weak self] session in
            self?.jump(to: session)
        }))
        host.sizingOptions = []
        host.activeRects = { [weak self] in
            MainActor.assumeIsolated { self?.hitRects ?? [] }
        }
        panel.contentView = host
        self.panel = panel
        self.hosting = host
        presence = MenuBarPresence(model: model, actions: .init(
            toggle: { [weak self] in
                guard let self else { return }
                if self.model.mode == .expanded { self.openedByAttention = false; self.set(.collapsed) }
                else { self.openFromClick() }
            },
            resolve: { [weak self] in self?.resolve(approve: $0) },
            skip: { [weak self] in self?.skipFirst() },
            always: { [weak self] in self?.approveAlways() },
            jump: { [weak self] in self?.jump(to: $0) },
            simulate: { [weak self] in self?.simulateAttention() },
            openSettings: { SettingsWindow.show() },
            quit: { NSApplication.shared.terminate(nil) }))
        reposition()
        if !model.usesMenuBarPlacement { panel.orderFrontRegardless() }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        if DemoStory.isEnabled {
            // Recording mode: no real sessions, terminals, hook server or screen probe.
            applyPillPrefs()
            model.pillWidthMode = .auto
            model.measuredIslandWidth = 58
        } else {
            startServer()
            discoverSessions()
            terminalMonitor.start()
            Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.discoverSessions()
                    self?.model.pruneDead(isAlive: { kill(pid_t($0), 0) == 0 || errno == EPERM })
                }
            }
            applyPillWidthMode()
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyPillWidthMode() }
            }
        }
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }
        if let c = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.mode != .collapsed else { return }
                self.openedByAttention = false
                self.set(.collapsed)
            }
        }) { monitors.append(c) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { e in handler(e); return e }) {
            monitors.append(l)
        }
    }

    /// Reads the side and cycle-timing settings into the model (only when they changed).
    private func applyPillPrefs() {
        let side = PillSide(rawValue: defaults.string(forKey: Pref.pillSide) ?? "") ?? .left
        if model.pillSide != side { model.pillSide = side }
        let secs = defaults.object(forKey: Pref.rotateSeconds) as? Double ?? 3.5
        if model.rotateInterval != secs { model.rotateInterval = secs }
        let rows = defaults.object(forKey: Pref.rowsPerSection) as? Int ?? 4
        if model.rowsPerSection != rows { model.rowsPerSection = rows }
        let layout = CardLayout(rawValue: defaults.string(forKey: Pref.cardLayout) ?? "") ?? .sideBySide
        if model.cardLayout != layout { model.cardLayout = layout }
        terminalMonitor.scan()
        let nudge = CGFloat(defaults.object(forKey: Pref.pillNudge) as? Double ?? 0)
        if model.pillNudge != nudge { model.pillNudge = nudge }
    }

    /// Applies the width setting and runs the system-island probe only in Auto.
    func applyPillWidthMode() {
        applyPillPrefs()
        applyPlacement()
        let mode = pillWidthMode
        // The width probe (and its Screen Recording request) only matters beside the island.
        let wantsProbe = mode == .auto && !model.usesMenuBarPlacement
        guard mode != model.pillWidthMode || wantsProbe != (probe.status != .idle) else { return }
        model.pillWidthMode = mode
        if wantsProbe { probe.start() } else { probe.stop() }
    }

    /// Chooses between the island panel and the menu bar item from the setting and the display in
    /// use, and switches live (plugging in or unplugging a monitor changes the answer).
    func applyPlacement() {
        guard !DemoStory.isEnabled || DemoStory.scene == "menubar", panel != nil else { return }
        let wanted = Self.wantedPlacement()
        guard wanted != appliedPlacement else { return }
        TriageLog.write("placement: \(appliedPlacement.map { "\($0)" } ?? "none") -> \(wanted)")
        appliedPlacement = wanted
        collapseTask?.cancel(); hoverTask?.cancel(); hoverTask = nil
        openedByAttention = false
        pointerEngaged = false
        model.mode = .collapsed
        model.placement = wanted
        switch wanted {
        case .menuBar:
            panel?.orderOut(nil)
            presence?.install()
            presence?.setVisible(isVisible)
        case .island:
            presence?.remove()
            if isVisible { panel?.orderFrontRegardless() }
        }
    }

    // MARK: Hook server

    private func startServer() {
        let server = HookServer { data, conn in
            Task { @MainActor in IslandController.shared.handleHook(data, conn) }
        }
        do { try server.start(); self.server = server }
        catch { NSLog("Triage: hook server failed to start: \(error.localizedDescription)") }
    }

    func handleHook(_ data: Data, _ conn: HookConnection) {
        guard let event = HookEvent.decode(data) else { conn.reply(Data()); return }
        if event.eventName == "PermissionRequest" {
            let hostID = focuser.hostApp(for: event.triage)?.bundleIdentifier
            let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            if ApprovalGate.shouldBypass(enabled: holdWhenFocused, hostBundleID: hostID, frontmostBundleID: frontID) {
                // The app that sent this is in front: let its own prompt handle it.
                TriageLog.write("PermissionRequest bypassed (host \(hostID ?? "?") is frontmost) session=\(event.sessionID ?? "?")")
                conn.reply(Data())
                return
            }
            TriageLog.write("PermissionRequest session=\(event.sessionID ?? "?") tool=\(event.toolName ?? "?") host=\(hostID ?? "none") frontmost=\(frontID ?? "none")")
            let handBack = ApprovalGate.canHandBack(hostBundleID: hostID)
            let suggestions = event.permissionSuggestions ?? []
            TriageLog.write("suggestions: \(suggestions.isEmpty ? "none" : String(describing: suggestions).prefix(300).description)")
            let always: (() -> Void)? = !Features.alwaysAllow || suggestions.isEmpty ? nil : {
                TriageLog.write("decision approve=true (always allow) session=\(event.sessionID ?? "?")")
                conn.reply(HookDecision.permissionResponse(allow: true, updatedPermissions: suggestions))
            }
            let id = model.addPermission(event, canHandBack: handBack, release: { conn.reply(Data()) }, allowAlways: always) { approve in
                TriageLog.write("decision approve=\(approve) session=\(event.sessionID ?? "?")")
                conn.reply(HookDecision.permissionResponse(allow: approve,
                                                           message: approve ? nil : "Denied from triage"))
            }
            guard let id else { conn.reply(Data()); return }
            conn.setOnClose { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    TriageLog.write("peer closed (answered elsewhere or hook killed) session=\(event.sessionID ?? "?")")
                    self.model.cancelPermission(id)
                    if self.model.pending.isEmpty, self.openedByAttention { self.scheduleCollapse(after: 0.6) }
                }
            }
            attentionArrived()
            if handBack {
                // Safety net for terminals: never leave an agent waiting on an answer nobody sees.
                let timeout = approvalTimeout
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    guard let self, self.model.pending.contains(where: { $0.id == id }) else { return }
                    TriageLog.write("request unanswered for \(Int(timeout))s: handed back to the terminal's prompt session=\(event.sessionID ?? "?")")
                    self.model.release(id: id)
                    if self.model.pending.isEmpty { self.scheduleCollapse(after: 0.3) }
                }
            }
        } else {
            TriageLog.write("\(event.eventName) session=\(event.sessionID ?? "?")")
            let before = model.pending.count
            model.apply(event)
            conn.reply(Data())
            if model.pending.count < before {
                TriageLog.write("request cleared: answered elsewhere (\(event.eventName)) session=\(event.sessionID ?? "?")")
                if model.pending.isEmpty, openedByAttention { scheduleCollapse(after: 0.6) }
            }
        }
    }

    /// Finds running Claude Code processes so they show up before their first hook event.
    func discoverSessions() {
        guard !DemoStory.isEnabled else { return }
        let all = ProcessTree.pids(named: "claude")
        let agents: [(pid: Int, cwd: String?, chain: [ProcRef], tty: String?)] = all.compactMap { pid in
            // Skip helpers spawned by another claude process (e.g. `claude mcp ...`).
            if let parent = ProcessTree.parent(of: pid), all.contains(parent) { return nil }
            let chain = [ProcRef(pid: Int(pid), name: "claude")] + ProcessTree.ancestry(of: pid)
            return (Int(pid), ProcessTree.cwd(of: pid), chain, ProcessTree.nearestTTY(from: pid))
        }
        model.discover(agents: agents)
    }

    func reposition() {
        applyPlacement()
        guard let panel, let screen = IslandGeometry.preferredScreen() else { return }
        model.geometry = .compute(for: screen)
        panel.setFrame(model.geometry.panelFrame, display: true)
    }

    func toggleVisibility() {
        isVisible.toggle()
        if model.usesMenuBarPlacement { presence?.setVisible(isVisible); return }
        isVisible ? panel?.orderFrontRegardless() : panel?.orderOut(nil)
    }

    // MARK: Mode changes

    func set(_ mode: IslandMode) {
        guard model.mode != mode else { return }
        pointerEngaged = false
        model.mode = mode
    }

    /// Called after the user approves/denies from the island.
    func resolve(approve: Bool) {
        TriageLog.write("answered in island: approve=\(approve)")
        model.resolve(approve: approve)
        openedByAttention = false
        scheduleCollapse(after: 0.6)
    }

    /// Brings the session's terminal forward and tucks the island away.
    func jump(to session: Session) {
        focuser.focus(session)
        openedByAttention = false
        scheduleCollapse(after: 0.15)
    }

    /// Clicking a wing opens the island right away.
    func openFromClick() {
        TriageLog.write("island opened: click (waiting=\(model.waitingCount), pending=\(model.pending.count))")
        openedByAttention = false
        set(.expanded)
    }

    func approveAlways() {
        TriageLog.write("answered in island: always allow")
        model.resolveAlways()
        openedByAttention = false
        scheduleCollapse(after: 0.6)
    }

    /// "Skip": hand the oldest request back to the terminal's own prompt.
    func skipFirst() {
        guard let id = model.attention?.id else { return }
        TriageLog.write("answered in island: skip")
        model.release(id: id)
        if model.pending.isEmpty { scheduleCollapse(after: 0.3) }
    }

    func simulateAttention() {
        model.simulateAttention()
        attentionArrived()
    }

    func attentionArrived() {
        guard autoOpen else { return }
        openedByAttention = true
        collapseTask?.cancel()
        set(.expanded)
        scheduleCollapse(after: autoCollapse)
    }

    private func scheduleCollapse(after seconds: Double) {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            // Don't fold away under the pointer; otherwise collapse. A pending request keeps
            // flashing red in the pill, so it can't be missed.
            if self.model.mode == .expanded, self.pointerEngaged,
               self.model.hoverHit(NSEvent.mouseLocation, in: self.currentRect, slack: 8) {
                self.scheduleCollapse(after: 1.0)
                return
            }
            self.openedByAttention = false
            self.set(.collapsed)
        }
    }

    // MARK: Hover

    /// Shape rect in global screen coordinates for the current mode.
    private var currentRect: CGRect {
        if model.usesMenuBarPlacement { return presence?.cardFrame ?? .zero }
        let g = model.geometry
        let s = model.size
        let top = g.screenFrame.maxY - model.topInset
        return CGRect(x: g.cutout.midX - s.width / 2, y: top - s.height, width: s.width, height: s.height)
    }

    /// Clickable regions in the panel's coordinates. While collapsed only the two wings count,
    /// so clicks in the middle reach the real island and menu bar underneath.
    private var hitRects: [CGRect] {
        guard let panel, model.size != .zero else { return [] }
        let r = currentRect, f = panel.frame
        func rel(_ x: CGRect) -> CGRect { CGRect(x: x.minX - f.minX, y: x.minY - f.minY, width: x.width, height: x.height) }
        guard model.mode == .collapsed else { return [rel(r)] }
        let half = model.centerReserve / 2
        let pill = r.width / 2 - half
        let x = model.pillSide == .left ? r.minX : r.midX + half
        return [rel(CGRect(x: x, y: r.minY, width: pill, height: r.height))]
    }

    private func mouseMoved() {
        guard isVisible else { return }
        if model.usesMenuBarPlacement {
            // Opens on click, closes on a click elsewhere. Only note whether the pointer is on the
            // card, so an auto-opened card doesn't fold away under it.
            if model.mode == .expanded, model.hoverHit(NSEvent.mouseLocation, in: currentRect, slack: 8) {
                pointerEngaged = true
            }
            return
        }
        // Opening needs the pointer squarely on the pill; staying open gets a little slack.
        let slack: CGFloat = model.mode == .collapsed ? 0 : 8
        let inside = model.size != .zero
            && model.hoverHit(NSEvent.mouseLocation, in: currentRect, slack: slack)
        if inside {
            if model.mode == .expanded { pointerEngaged = true }
            collapseTask?.cancel()
            guard hoverOpen, model.mode == .collapsed, hoverTask == nil else { return }
            hoverTask = Task { [weak self] in
                // Be quick when something is blocked on you.
                let urgent = self?.model.attention != nil
                try? await Task.sleep(for: .seconds(urgent ? 0.12 : (self?.hoverDelay ?? 0.5)))
                guard !Task.isCancelled, let self else { return }
                self.hoverTask = nil
                self.openedByAttention = false
                self.set(.expanded)
            }
        } else {
            hoverTask?.cancel(); hoverTask = nil
            if model.mode != .collapsed {
                let pending = openedByAttention && model.attention != nil
                scheduleCollapse(after: pending ? autoCollapse : 0.3)
            }
        }
    }
}
