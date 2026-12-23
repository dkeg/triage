import SwiftUI
import Observation
import TriageCore

enum IslandMode: Equatable { case collapsed, peek, expanded }

/// What the collapsed pill shows: the triage mark and one number. The lit dot says what the number
/// counts: red for pending requests, amber for agents waiting on you, green for active agents (none lit at 0).
enum PillStatus: Equatable {
    case pending(Int), waiting(Int), active(Int)

    var count: Int {
        switch self { case .pending(let n), .waiting(let n), .active(let n): n }
    }
    var level: MarkLevel {
        switch self {
        case .pending: .red
        case .waiting: .amber
        case .active(let n): n > 0 ? .green : .idle
        }
    }
    /// Spoken by VoiceOver.
    var text: String {
        switch self {
        case .pending(let n): "\(n) pending"
        case .waiting(let n): "\(n) waiting"
        case .active(0): "All clear"
        case .active(let n): "\(n) active"
        }
    }
}

/// Which dot of the triage mark is lit.
enum MarkLevel { case red, amber, green, idle }

/// How the open card arranges agents and terminals when both are present.
enum CardLayout: String, CaseIterable, Identifiable {
    /// Agents on the left, terminals on the right (a wider card).
    case sideBySide
    /// One column: agents, then terminals below them.
    case single
    var id: String { rawValue }
    var label: String { self == .sideBySide ? "Side by side" : "Single column" }
}

/// The two groups of rows in the open card.
enum CardSection: Hashable { case agents, terminals }

/// Which side of the hardware island the status pill sits on.
enum PillSide: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var label: String { self == .left ? "Left" : "Right" }
}

/// How wide the collapsed pill is.
enum PillWidthMode: String, CaseIterable, Identifiable {
    /// Hugs the hardware island.
    case compact
    /// Fixed width that clears a system Live Activity (recommended).
    case wide
    /// Follows the system island's real width (needs Screen Recording).
    case auto
    var id: String { rawValue }
    var label: String {
        switch self {
        case .compact: "Compact"
        case .wide: "Wide (recommended)"
        case .auto: "Auto"
        }
    }
}

@MainActor @Observable
final class IslandModel {
    var mode: IslandMode = .collapsed {
        // Every opening starts short. (Not reset on closing: the card would shrink while it fades out.)
        didSet {
            if mode == .expanded, oldValue != .expanded { openSections = []; openRow = nil }
            if mode == .collapsed { keyboardActive = false; selection = nil }
        }
    }
    /// The card was opened with the shortcut and takes key presses.
    var keyboardActive = false
    /// The row the arrow keys are on.
    private(set) var selection: UUID?
    /// The row whose details are shown, opened with its arrow. One at a time, so the card stays small.
    private(set) var openRow: UUID?
    func toggleRow(_ id: UUID) { openRow = openRow == id ? nil : id }
    /// Sections showing all their rows, opened with their "+N more" line.
    private(set) var openSections: Set<CardSection> = []
    var sessions: [Session] = []
    /// Rows you hid; they come back when the session is active again (see `dismiss`).
    var dismissed: [Session] = []
    /// Permission requests waiting on the user, oldest first.
    var pending: [AttentionRequest] = [] {
        didSet { if pending.first?.id != oldValue.first?.id { attentionSince = Date() } }
    }
    /// When the request on top came up. A key press meant for the one before it must not answer it.
    private(set) var attentionSince = Date.distantPast
    var attention: AttentionRequest? { pending.first }
    var geometry: IslandGeometry = .init(cutout: .zero, screenFrame: .zero, isPhysical: false)

    var pillWidthMode: PillWidthMode = .wide
    /// Where the pill and card are shown (see `PillPlacement`).
    var placement: PillPlacement = .island
    var usesMenuBarPlacement: Bool { placement == .menuBar }
    /// Running terminals (tabs with something in the foreground), kept apart from agent sessions.
    var terminals: [Session] = []
    /// Most rows shown in each section of the open card.
    var rowsPerSection = 4
    var cardLayout: CardLayout = .sideBySide
    var pillSide: PillSide = .left
    /// System island width measured by the probe (Auto mode), in points.
    var measuredIslandWidth: CGFloat?
    /// The system island's top edge, in points from the screen top, measured by the probe. The island is
    /// shorter at the top when idle (about 8.5pt) than with a Live Activity (`baseTopInset`); nil: no reading.
    var measuredIslandTop: CGFloat?
    private var pendingIslandTop: CGFloat?

    /// How much shorter than the band the pill is at the top, to match the island beside it. Its bottom
    /// edge stays put, as the island's does.
    var pillTopTrim: CGFloat {
        guard let top = measuredIslandTop else { return 0 }
        return min(max(top - Self.baseTopInset, 0), 6)
    }

    /// Feeds one reading of the island's top edge. A change needs two agreeing readings (rounded to half a
    /// point, one Retina pixel), so a frame caught mid-animation can't stick. A nil reading changes nothing.
    func ingestIslandTop(_ reading: CGFloat?) {
        guard let raw = reading else { return }
        let top = (raw * 2).rounded() / 2
        if top == measuredIslandTop { pendingIslandTop = nil; return }
        if pendingIslandTop == top { measuredIslandTop = top; pendingIslandTop = nil } else { pendingIslandTop = top }
    }
    /// The system island is showing something large (Spotlight/Siri): hide the pill meanwhile.
    var yielding = false

    /// Menu bar icons (for example ones a menu-bar manager reveals) are showing where the pill would
    /// be, so it steps aside until they go away.
    var menuIconsOverlap = false
    private var iconStreak = 0
    static let iconEdgeThreshold = 40

    /// Feeds the number of icon edges seen under the pill. The state flips only after two agreeing
    /// samples, so one odd frame doesn't make the pill flicker.
    func ingestIconEdges(_ count: Int) {
        let present = count >= Self.iconEdgeThreshold
        if present == menuIconsOverlap { iconStreak = 0; return }
        iconStreak += 1
        if iconStreak >= 2 { menuIconsOverlap = present; iconStreak = 0 }
    }

    /// Where the collapsed pill is, in the probe's strip coordinates (points, origin top-left).
    func pillRectInStrip(stripWidth: CGFloat) -> CGRect {
        let half = centerReserve / 2
        let x = pillSide == .left ? stripWidth / 2 - half - Self.wing : stripWidth / 2 + half
        return CGRect(x: x, y: topInset, width: Self.wing, height: Self.pillHeight)
    }

    /// Reading waiting for a second confirmation before it is applied (see `ingestIslandReading`).
    private var pendingIslandReading: CGFloat?

    /// Feeds one measurement of the system island's width. Widening is applied at once, so the pill
    /// moves aside the moment something (charging, Music, a timer) opens the island. Narrowing, and
    /// anything huge (Spotlight/Siri), needs two agreeing readings, so a value caught mid-animation
    /// can't stick. A nil reading changes nothing.
    func ingestIslandReading(_ reading: CGFloat?) {
        guard let w = reading else { return }
        func accept() { measuredIslandWidth = w; pendingIslandReading = nil; yielding = w > 420 }
        guard let current = measuredIslandWidth else { accept(); return }
        if abs(w - current) < 4 { pendingIslandReading = nil; return }
        if w > current && w <= 420 { accept(); return }
        if let p = pendingIslandReading, abs(p - w) < 6 { accept() } else { pendingIslandReading = w }
    }
    /// Agent sessions that are working or waiting on you (shown in the Agents header).
    var activeAgentCount: Int { sessions.filter { $0.state == .running || $0.state == .needsInput }.count }

    /// What the pill shows: the most urgent state, else the number of active agents.
    var pillStatus: PillStatus {
        if !pending.isEmpty { return .pending(pending.count) }
        if needsInputCount > 0 { return .waiting(needsInputCount) }
        return .active(activeAgentCount)
    }

    /// What the pill calls "waiting": approvals and questions, i.e. an agent blocked on you.
    /// (Finished sessions awaiting your next prompt deliberately don't count.)
    var needsInputCount: Int { sessions.filter { $0.state == .needsInput }.count }
    var waitingCount: Int { needsInputCount }

    /// The hardware island floats this far below the top screen edge; we match it (measured on a 16" MacBook
    /// Pro: the island with a Live Activity covers pixel rows 13-78, i.e. 6.5pt down and 33pt tall).
    static let baseTopInset: CGFloat = 6.5
    /// Fixed pill height, so moving the pill never resizes it.
    static let pillHeight: CGFloat = 33
    /// How far the pill is nudged up from its base position, in points (0.5pt = 1 physical pixel).
    var pillNudge: CGFloat = 0
    var topInset: CGFloat { Self.baseTopInset - pillNudge }
    /// Width reserved in the middle for the hardware island, including a system Live Activity.
    static let wideReserve: CGFloat = 150
    static let wing: CGFloat = 96
    static let expandedWidth: CGFloat = 540
    /// Used when agents and terminals are shown side by side.
    static let expandedWidthTwoColumns: CGFloat = 680
    static let rowHeight: CGFloat = 52, sectionHeaderHeight: CGFloat = 26, overflowRowHeight: CGFloat = 22

    /// The tallest the menu bar card can be on its display; nil until it has been shown.
    var menuBarHeightLimit: CGFloat?

    /// Height available to the two sections.
    private var contentBudget: CGFloat {
        let panel = IslandGeometry.canvas.height - bandHeight
        let height = usesMenuBarPlacement ? min(menuBarHeightLimit ?? panel, panel) : panel
        return height - 44 - 8 - 12 - (attention.map(Self.cardHeight) ?? 0)
    }

    /// Rows actually shown per section: the setting, reduced if the card wouldn't fit its panel
    /// (several sections stacked, or a tall approval card on top).
    var effectiveRows: Int {
        let budget = contentBudget
        var r = max(rowsPerSection, 1)
        while r > 1 && contentHeight(rows: r) > budget { r -= 1 }
        return r
    }
    /// The agent sessions in the order the card lists them. Only a few rows fit, so what matters comes first:
    /// waiting on you, working, just finished, then idle; the most recent first within each.
    var orderedSessions: [Session] {
        func rank(_ s: Session) -> Int {
            switch s.state { case .needsInput: 0; case .running: 1; case .done: 2; case .idle: 3 }
        }
        // A working session sorts by when its turn began, so rows don't swap places on every tool call.
        func time(_ s: Session) -> Date { s.state == .running ? s.turnStartedAt ?? s.lastActivity : s.lastActivity }
        return sessions.enumerated().sorted { a, b in
            let (ra, rb) = (rank(a.element), rank(b.element))
            if ra != rb { return ra < rb }
            let (ta, tb) = (time(a.element), time(b.element))
            return ta != tb ? ta > tb : a.offset < b.offset
        }.map(\.element)
    }
    func visible(_ list: [Session]) -> [Session] { Array(list.prefix(effectiveRows)) }
    func overflow(_ list: [Session]) -> Int { max(list.count - effectiveRows, 0) }

    func list(_ section: CardSection) -> [Session] { section == .agents ? orderedSessions : terminals }
    private func count(_ section: CardSection) -> Int { section == .agents ? sessions.count : terminals.count }

    func isOpen(_ section: CardSection) -> Bool { openSections.contains(section) && count(section) > effectiveRows }

    /// The "+N more" / "Show fewer" line.
    func toggleSection(_ section: CardSection) {
        if openSections.remove(section) == nil { openSections.insert(section) }
    }

    /// Rows each section has room for. An open section shows all of its rows, or as many as fit
    /// (it scrolls through the rest).
    private var roomyRows: (agents: Int, terminals: Int) {
        let base = effectiveRows, budget = contentBudget
        let extra = (agents: detailsHeight(.agents), terminals: detailsHeight(.terminals))
        var a = isOpen(.agents) ? sessions.count : min(sessions.count, base)
        var t = isOpen(.terminals) ? terminals.count : min(terminals.count, base)
        while (a > base || t > base) && contentHeight(agents: a, terminals: t, base: base, extra: extra) > budget {
            if a >= t { a -= 1 } else { t -= 1 }
        }
        return (a, t)
    }
    func shownRows(_ section: CardSection) -> Int { section == .agents ? roomyRows.agents : roomyRows.terminals }

    /// The rows the arrow keys can reach: the ones shown, or all of an open section (it scrolls along).
    func reachable(_ section: CardSection) -> [Session] {
        isOpen(section) ? list(section) : visible(list(section))
    }

    /// The selected row, if it is still there.
    var selectedSession: Session? { selection.flatMap { id in (sessions + terminals).first { $0.id == id } } }

    func moveSelection(_ key: CardKey) {
        let columns = [reachable(.agents), reachable(.terminals)]
        guard let at = columns.firstIndex(where: { $0.contains { $0.id == selection } }),
              let row = columns[at].firstIndex(where: { $0.id == selection }) else {
            selection = columns.first { !$0.isEmpty }?.first?.id
            return
        }
        switch key {
        case .up, .down:
            // Side by side, up and down stay in the column; stacked, they run through both.
            let rows = twoColumns ? columns[at] : columns[0] + columns[1]
            let index = (twoColumns ? row : row + (at == 1 ? columns[0].count : 0)) + (key == .up ? -1 : 1)
            if rows.indices.contains(index) { selection = rows[index].id }
        case .left, .right:
            let other = columns[key == .left ? 0 : 1]
            if twoColumns, !other.isEmpty { selection = other[min(row, other.count - 1)].id }
        default: break
        }
    }

    /// Hides the selected row and moves to the one that takes its place.
    func dismissSelection() {
        guard let s = selectedSession, s.canDismiss else { return }
        let rows = reachable(.agents), i = rows.firstIndex { $0.id == s.id } ?? 0
        let next = i + 1 < rows.count ? rows[i + 1] : i > 0 ? rows[i - 1] : nil
        dismiss(s.id)
        selection = next?.id
    }

    private func contentHeight(agents a: Int, terminals t: Int, base: Int,
                               extra: (agents: CGFloat, terminals: CGFloat)) -> CGFloat {
        if sessions.isEmpty && terminals.isEmpty { return 56 }
        func height(_ count: Int, _ rows: Int) -> CGFloat {
            count == 0 ? 0 : Self.sectionHeaderHeight + CGFloat(rows) * Self.rowHeight
                + (count > base ? Self.overflowRowHeight : 0)
        }
        let (ha, ht) = (height(sessions.count, a) + extra.agents, height(terminals.count, t) + extra.terminals)
        return twoColumns ? max(ha, ht) : ha + ht
    }
    /// Height of the sessions area as shown.
    var contentHeight: CGFloat {
        let rows = roomyRows
        let wanted = contentHeight(agents: rows.agents, terminals: rows.terminals, base: effectiveRows,
                                   extra: (detailsHeight(.agents), detailsHeight(.terminals)))
        return min(wanted, max(contentBudget, contentHeight(rows: effectiveRows)))
    }

    /// Height the opened row adds to its section; 0 when it isn't in it.
    func detailsHeight(_ section: CardSection) -> CGFloat {
        guard let openRow, let s = reachable(section).first(where: { $0.id == openRow }) else { return 0 }
        return RowDetails(s).height(width: RowDetails.width(compact: twoColumns))
    }

    /// Height of a section's rows as shown. When it is less than they need, they scroll.
    func rowsHeight(_ section: CardSection) -> CGFloat {
        let wanted = CGFloat(shownRows(section)) * Self.rowHeight + detailsHeight(section)
        // Whatever the card had to give up comes off the section with the opened row.
        guard detailsHeight(section) > 0 else { return wanted }
        let rows = roomyRows
        let full = contentHeight(agents: rows.agents, terminals: rows.terminals, base: effectiveRows,
                                 extra: (detailsHeight(.agents), detailsHeight(.terminals)))
        return wanted - max(full - contentHeight, 0)
    }

    /// Agents on the left, terminals on the right: only when chosen and there is something in both.
    var twoColumns: Bool { cardLayout == .sideBySide && !sessions.isEmpty && !terminals.isEmpty }

    func sectionHeight(_ list: [Session], rows r: Int) -> CGFloat {
        guard !list.isEmpty else { return 0 }
        return Self.sectionHeaderHeight + CGFloat(min(list.count, r)) * Self.rowHeight
            + (list.count > r ? Self.overflowRowHeight : 0)
    }
    func sectionHeight(_ list: [Session]) -> CGFloat { sectionHeight(list, rows: effectiveRows) }

    /// Height of the sessions area for a given row limit.
    func contentHeight(rows r: Int) -> CGFloat {
        if sessions.isEmpty && terminals.isEmpty { return 56 }
        if twoColumns { return max(sectionHeight(sessions, rows: r), sectionHeight(terminals, rows: r)) }
        return sectionHeight(sessions, rows: r) + sectionHeight(terminals, rows: r)
    }

    /// Width kept clear in the middle for the system island.
    var centerReserve: CGFloat {
        let hardware = geometry.cutout.width + 10
        switch pillWidthMode {
        case .compact: return hardware
        case .wide: return Self.wideReserve
        case .auto:
            guard let m = measuredIslandWidth else { return Self.wideReserve }   // no reading: be safe
            return max(hardware, m + 16)
        }
    }

    /// Whether a screen point should count as hovering triage. While collapsed, only the status
    /// pill beside the hardware island counts: not the island itself, not the clear space on
    /// its other side.
    func hoverHit(_ point: CGPoint, in rect: CGRect, slack: CGFloat = 0) -> Bool {
        guard rect.insetBy(dx: -slack, dy: -slack).contains(point) else { return false }
        guard mode == .collapsed else { return true }
        let half = centerReserve / 2
        return pillSide == .left ? point.x <= geometry.cutout.midX - half : point.x >= geometry.cutout.midX + half
    }

    /// Height of the band that lines up with the hardware island.
    var bandHeight: CGFloat { Self.pillHeight }

    /// Floating pill size for the current mode. Origin is `topInset` below the screen top.
    var size: CGSize {
        let band = bandHeight
        let wide = centerReserve + Self.wing * 2
        switch mode {
        case .collapsed:
            return yielding || menuIconsOverlap ? .zero : CGSize(width: wide, height: band)
        case .peek:
            return CGSize(width: wide, height: band + 36)
        case .expanded:
            return expandedSize
        }
    }

    /// The open card beside the island: the content plus the band that lines up with the hardware island.
    var expandedSize: CGSize {
        let body = 44 + contentHeight + 8
        let card: CGFloat = attention.map(Self.cardHeight) ?? 0
        return CGSize(width: twoColumns ? Self.expandedWidthTwoColumns : Self.expandedWidth, height: bandHeight + body + card)
    }

    /// The open card in the menu bar placement: the same content without the island band.
    var menuBarCardSize: CGSize {
        let s = expandedSize
        return CGSize(width: s.width, height: s.height - bandHeight)
    }

    var cornerRadius: CGFloat { mode == .expanded ? 28 : bandHeight / 2 }

    /// Estimated height of the approval card (the panel is sized from this, so it errs generous).
    static func cardHeight(for r: AttentionRequest) -> CGFloat {
        let charsPerLine = 58.0          // monospaced 12pt in the ~490pt-wide card, with margin
        let cmdLines = min(max(Int((Double(r.command.count) / charsPerLine).rounded(.up)), 1), 6)
            + max(r.command.filter { $0 == "\n" }.count, 0)
        var h: CGFloat = 12 + 16 + 8            // padding, header, gap
        if r.note != nil { h += 16 }
        h += CGFloat(min(cmdLines, 8)) * 16 + 8
        if !r.preview.isEmpty { h += CGFloat(r.preview.count) * 14 + 16 }
        h += 36                                  // buttons row + bottom padding
        return h
    }

    /// Approves the oldest pending request and remembers it ("Always allow").
    func resolveAlways() {
        guard let req = pending.first, let always = req.allowAlways else { return }
        pending.removeFirst()
        always()
        markResolved(sessionID: req.sessionID)
    }

    /// Answers the oldest pending request.
    func resolve(approve: Bool) {
        guard !pending.isEmpty else { return }
        let req = pending.removeFirst()
        req.decide(approve)
        markResolved(sessionID: req.sessionID)
    }

    /// Demo request for trying the UI: one clearly labelled session, removed when answered.
    func simulateAttention() {
        let demoID = "triage-demo"
        let i: Int
        if let existing = sessions.firstIndex(where: { $0.externalID == demoID }) { i = existing }
        else {
            sessions.append(Session(externalID: demoID, name: "Demo session", source: .claudeCode,
                                    state: .needsInput, detail: "Simulated request"))
            i = sessions.count - 1
        }
        sessions[i].state = .needsInput
        let sid = sessions[i].id
        let done: () -> Void = { [weak self] in self?.sessions.removeAll { $0.id == sid } }
        pending.append(AttentionRequest(
            id: UUID(), sessionID: sid, title: "Sources/Triage/Island/IslandView.swift",
            detail: "Demo session wants to use Edit",
            decide: { _ in done() },
            command: "/Users/you/Projects/triage/Sources/Triage/Island/IslandView.swift",
            note: "Make the wing pills 1px shorter",
            toolName: "Edit",
            preview: [DiffLine(kind: .removed, text: "static let topInset: CGFloat = 5"),
                      DiffLine(kind: .added, text: "static let topInset: CGFloat = 6"),
                      DiffLine(kind: .context, text: "… 2 more lines")],
            location: "triage · main",
            alwaysSummary: Features.alwaysAllow ? "Edit(/Users/you/Projects/triage/**)" : nil,
            allowAlways: Features.alwaysAllow ? { done() } : nil))
    }

    static func mockSessions() -> [Session] {
        [
            Session(name: "triage / main", source: .claudeCode, state: .running, detail: "Editing IslandView.swift"),
            Session(name: "fullstack-triage", source: .supacode, state: .idle, detail: "Topic ready"),
            Session(name: "zsh — api", source: .terminal, state: .running, detail: "npm run dev"),
            Session(name: "codex · refactor", source: .otherAgent, state: .done, detail: "Finished 2m ago"),
        ]
    }
}
