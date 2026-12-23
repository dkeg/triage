import SwiftUI
import TriageCore

struct IslandView: View {
    @Bindable var model: IslandModel
    var onResolve: (Bool) -> Void = { _ in }
    var onSkip: () -> Void = {}
    var onAlways: () -> Void = {}
    var onOpen: () -> Void = {}
    var onJump: (Session) -> Void = { _ in }

    var body: some View {
        let size = model.size
        let shape = RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous)
        Group {
            if model.mode == .collapsed {
                // One status pill beside the hardware island; the rest of the frame is clear.
                StatusPill(model: model, onOpen: onOpen)
                    .frame(width: size.width, height: size.height)
            } else {
                ZStack(alignment: .top) {
                    shape.fill(Color.black)
                    content
                        .id(model.mode)
                        .transition(.opacity)
                        .padding(.top, model.bandHeight)
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                // Thin rim, like the system island shows when a Live Activity is active.
                .overlay(shape.strokeBorder(Color.white.opacity(0.2), lineWidth: 1.5))
            }
        }
        .opacity(size == .zero ? 0 : 1)
        .padding(.top, model.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: model.mode)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.centerReserve)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: model.pending.count)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: model.sessions)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var content: some View {
        switch model.mode {
        case .collapsed: EmptyView()
        case .peek: PeekContent(model: model)
        case .expanded: ExpandedContent(model: model, onResolve: onResolve, onSkip: onSkip, onAlways: onAlways, onJump: onJump)
        }
    }
}

/// The open card in the menu bar placement: the same content as beside the island, in a rounded
/// black card (there is no island for it to grow out of).
struct MenuBarCardView: View {
    /// Corner radius of the card, shared with the blur view behind it.
    static let cornerRadius: CGFloat = 20
    /// How dark the tint over the blur is.
    static let tint: Double = 0.45
    @Bindable var model: IslandModel
    var onResolve: (Bool) -> Void = { _ in }
    var onSkip: () -> Void = {}
    var onAlways: () -> Void = {}
    var onJump: (Session) -> Void = { _ in }

    var body: some View {
        let size = model.menuBarCardSize
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        ZStack(alignment: .top) {
            // The frosted blur is the panel's own backing (see `MenuBarPresence`); this is only the dark
            // tint over it, which keeps the text readable on a light wallpaper.
            shape.fill(Color.black.opacity(MenuBarCardView.tint))
            ExpandedContent(model: model, onResolve: onResolve, onSkip: onSkip, onAlways: onAlways, onJump: onJump)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
    }
}

/// A status dot; pulses when something is blocked on you.
private struct PulsingDot: View {
    let color: Color
    let pulsing: Bool
    @State private var dim = false

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .opacity(pulsing && dim ? 0.3 : 1)
            .onAppear {
                guard pulsing else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

private struct PeekContent: View {
    let model: IslandModel
    var body: some View {
        HStack(spacing: 8) {
            PulsingDot(color: model.pending.count > 0 ? .red : model.needsInputCount > 0 ? .orange : .green,
                       pulsing: model.needsInputCount > 0)
            Text(model.waitingCount > 0
                 ? "\(model.waitingCount) waiting on you"
                 : "\(model.sessions.count) sessions running")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity)
    }
}

struct ExpandedContent: View {
    @Bindable var model: IslandModel
    let onResolve: (Bool) -> Void
    let onSkip: () -> Void
    let onAlways: () -> Void
    let onJump: (Session) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sessions").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                if model.keyboardActive {
                    Text(model.attention.map { $0.isQuestion ? "⌘↩ go and answer · esc close" : "⌘↩ approve · ⌘⌫ deny · esc close" }
                         ?? "↑↓ select · ↩ open · space details · ⌫ hide · esc close")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                        .padding(.leading, 6)
                }
                Spacer()
                Button { SettingsWindow.show() } label: {
                    Image(systemName: "gearshape").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .frame(height: 44)

            if let a = model.attention {
                AttentionCard(request: a, more: model.pending.count - 1,
                              approve: { onResolve(true) },
                              deny: { onResolve(false) }, skip: onSkip, always: onAlways,
                              answer: { if let s = model.sessions.first(where: { $0.id == a.sessionID }) { onJump(s) } })
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }

            if model.sessions.isEmpty && model.terminals.isEmpty {
                Text("No active sessions")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, minHeight: 56)
            } else if model.twoColumns {
                HStack(alignment: .top, spacing: 6) {
                    SessionSection(title: "Agents", section: .agents, model: model, compact: true, active: model.activeAgentCount, onJump: onJump)
                    SessionSection(title: "Terminals", section: .terminals, model: model, compact: true, onJump: onJump)
                }
                .padding(.horizontal, 8)
            } else {
                // One column: agents, then terminals (either may be empty).
                VStack(spacing: 0) {
                    if !model.sessions.isEmpty {
                        SessionSection(title: "Agents", section: .agents, model: model, compact: false, active: model.activeAgentCount, onJump: onJump)
                    }
                    if !model.terminals.isEmpty {
                        SessionSection(title: "Terminals", section: .terminals, model: model, compact: false, onJump: onJump)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 8)
    }
}

/// A titled group of rows, limited to `rowsPerSection` with a "+N more" line that shows the rest.
private struct SessionSection: View {
    let title: String
    let section: CardSection
    let model: IslandModel
    let compact: Bool
    /// Shown after the total as "· N active" when above zero (agents only).
    var active: Int? = nil
    let onJump: (Session) -> Void
    @State private var hoveringMore = false
    @State private var hoveringClear = false

    var body: some View {
        let list = model.list(section), open = model.isOpen(section)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6)
                Text("\(list.count)").font(.system(size: 10, weight: .medium).monospacedDigit())
                if let active, active > 0 {
                    Text("· \(active) active").font(.system(size: 10, weight: .medium).monospacedDigit())
                }
                Spacer()
                if section == .agents, list.contains(where: \.canDismiss) {
                    Button { model.dismissAll() } label: {
                        Text("Clear").font(.system(size: 10, weight: .medium)).contentShape(Rectangle())
                            .foregroundStyle(.white.opacity(hoveringClear ? 0.85 : 0.4))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringClear = $0 }
                    .help("Hide finished and idle agents until they are active again")
                }
            }
            .foregroundStyle(.white.opacity(0.4))
            .padding(.horizontal, compact ? 14 : 24)
            .frame(height: IslandModel.sectionHeaderHeight, alignment: .bottom)
            let rowList = model.reachable(section), height = model.rowsHeight(section)
            if CGFloat(rowList.count) * IslandModel.rowHeight + model.detailsHeight(section) > height + 0.5 {
                // More than the display has room for: scroll through them.
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) { rows(rowList) }
                    }
                    .onChange(of: model.selection) { _, id in if let id { scroll.scrollTo(id) } }
                    .onChange(of: model.openRow, initial: true) { _, id in if let id { scroll.scrollTo(id) } }
                }
                .frame(height: height)
            } else {
                rows(rowList)
            }
            if model.overflow(list) > 0 {
                Button { model.toggleSection(section) } label: {
                    HStack(spacing: 4) {
                        Text(open ? "Show fewer" : "+\(model.overflow(list)) more")
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(hoveringMore ? 0.8 : 0.4))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, compact ? 14 : 24)
                    .frame(height: IslandModel.overflowRowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringMore = $0 }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func rows(_ list: [Session]) -> some View {
        ForEach(list) { s in
            let opened = model.openRow == s.id
            VStack(spacing: 0) {
                SessionRow(session: s, distinction: section == .agents ? model.distinction(of: s) : nil, compact: compact,
                           selected: model.selection == s.id, opened: opened, toggle: { model.toggleRow(s.id) },
                           dismiss: { model.dismiss(s.id) }) { onJump(s) }
                if opened { RowDetailsView(details: RowDetails(s), compact: compact) }
            }
            .id(s.id)
        }
    }
}

private struct AttentionCard: View {
    let request: AttentionRequest
    let more: Int
    let approve: () -> Void
    let deny: () -> Void
    let skip: () -> Void
    let always: () -> Void
    let answer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HostIcon(bundleID: request.hostBundleID, fallback: nil, size: 14)
                Text(request.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Spacer(minLength: 8)
                if let loc = request.location {
                    Text(loc).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                }
            }
            if let note = request.note {
                Text(note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
            }
            Text(request.command)
                .font(.system(size: 12, design: request.isQuestion ? .default : .monospaced))
                .foregroundStyle(.white)
                .lineLimit(8)
                .fixedSize(horizontal: false, vertical: true)
            if !request.preview.isEmpty { DiffPreview(lines: request.preview) }
            HStack(spacing: 8) {
                if request.isQuestion {
                    Button("Answer in \(HostApp.name(for: request.hostBundleID) ?? "its app")", action: answer)
                        .buttonStyle(.borderedProminent).tint(.orange)
                } else {
                    Button("Deny", action: deny).buttonStyle(.bordered)
                    Button("Approve", action: approve).buttonStyle(.borderedProminent).tint(.orange)
                }
                if request.allowAlways != nil {
                    Button("Always allow", action: always).buttonStyle(.bordered)
                        .help(request.alwaysSummary ?? "Remember this choice")
                }
                if request.canHandBack {
                    Button("Skip", action: skip).buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.55)).help("Answer in the terminal's own prompt instead")
                }
                Spacer()
                if more > 0 {
                    Text("+\(more) more").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.08)))
    }
}

/// Before/after lines for edits and writes.
private struct DiffPreview: View {
    let lines: [DiffLine]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(prefix(line.kind) + line.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(color(line.kind))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .frame(height: 14)
                    .background(background(line.kind))
            }
        }
        .padding(.vertical, 2)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.35)))
    }
    private func prefix(_ k: DiffLine.Kind) -> String { k == .added ? "+ " : k == .removed ? "- " : "  " }
    private func color(_ k: DiffLine.Kind) -> Color {
        k == .added ? Color(red: 0.55, green: 0.9, blue: 0.6) : k == .removed ? Color(red: 1, green: 0.6, blue: 0.6) : .white.opacity(0.5)
    }
    private func background(_ k: DiffLine.Kind) -> Color {
        k == .added ? .green.opacity(0.12) : k == .removed ? .red.opacity(0.12) : .clear
    }
}

private struct SessionRow: View {
    let session: Session
    var distinction: String? = nil
    var compact = false
    var selected = false
    var opened = false
    var toggle: () -> Void = {}
    var dismiss: () -> Void = {}
    let action: () -> Void
    @State private var hovering = false
    @State private var hoveringArrow = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 10 : 12) {
                HostIcon(bundleID: session.hostBundleID, fallback: session.source.symbol, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(session.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).layoutPriority(1)
                        if let distinction {
                            Text(distinction).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .lineLimit(1)
                    Text(session.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                Spacer()
                if hovering {
                    Image(systemName: "arrow.up.forward.app").foregroundStyle(.white.opacity(0.6))
                } else {
                    HStack(spacing: 6) {
                        Circle().fill(session.dotColor).frame(width: 6, height: 6)
                        StateLabel(session: session, compact: compact)
                    }
                }
            }
            .padding(.leading, compact ? 12 : 22)
            .padding(.trailing, (compact ? 12 : 22) + 20)          // room for the arrow
            .frame(height: IslandModel.rowHeight)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(selected ? 0.14 : hovering ? 0.07 : 0)).padding(.horizontal, compact ? 2 : 10))
        }
        .buttonStyle(.plain)
        .help("Jump to this session")
        // Over the row's button, not inside it, so they get their own clicks.
        .overlay(alignment: .trailing) {
            Button(action: toggle) {
                Image(systemName: opened ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(hoveringArrow || opened ? 0.9 : 0.35))
                    .frame(width: 28, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringArrow = $0 }
            .help(opened ? "Hide details" : "Show details")
            .accessibilityLabel(opened ? "Hide details" : "Show details")
            .padding(.trailing, compact ? 3 : 13)
        }
        .overlay(alignment: .trailing) {
            if hovering && session.canDismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6)).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide until it is active again")
                .padding(.trailing, (compact ? 12 : 22) + 42)
            }
        }
        .onHover { hovering = $0 }
    }
}

/// "Working 3m 12s" while a turn runs, "Done 2m ago" afterwards.
private struct StateLabel: View {
    let session: Session
    var compact = false
    var body: some View {
        Group {
            if session.state == .running, let start = session.turnStartedAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let t = Activity.elapsed(ctx.date.timeIntervalSince(start))
                    Text(compact ? t : "\(session.source == .terminal ? "Running" : "Working") \(t)")
                }
            } else if session.state == .done {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    let t = Activity.ago(ctx.date.timeIntervalSince(session.lastActivity))
                    // How it ended matters more than when, if it didn't end well.
                    switch session.ending {
                    case .finished: Text(compact ? t : "Done \(t)")
                    case .interrupted: Text(compact ? "Stopped" : "Stopped \(t)")
                    case .failed: Text(compact ? "Error" : "Error \(t)")
                    }
                }
            } else {
                Text(session.state.label)
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
    }
}

/// The icon of the app hosting a session; an SF Symbol when the app is unknown.
private struct HostIcon: View {
    let bundleID: String?
    let fallback: String?
    let size: CGFloat
    var body: some View {
        if let img = HostApp.icon(for: bundleID) {
            Image(nsImage: img).resizable().interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else if let fallback {
            Image(systemName: fallback).frame(width: size).foregroundStyle(.white.opacity(0.7))
        }
    }
}

/// The collapsed pill: a single status pill beside the hardware island, showing the triage mark and
/// one number.
private struct StatusPill: View {
    let model: IslandModel
    let onOpen: () -> Void

    var body: some View {
        // The same rows as the hardware island beside it: the band (the island with a Live Activity) less
        // `pillTopTrim` at the top when the idle island is shorter. The bottom edge never moves. Solid black
        // with no rim at rest, like the island.
        let pill = FlashingPill(width: IslandModel.wing, height: model.bandHeight - model.pillTopTrim,
                                flashing: model.pending.count > 0, onOpen: onOpen,
                                content: StatusRotator(model: model))
            .frame(height: model.bandHeight, alignment: .bottom)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.pillTopTrim)
        let clear = Color.clear.frame(width: IslandModel.wing, height: 1)   // keeps the island centered
        HStack(spacing: 0) {
            if model.pillSide == .left {
                pill
                Spacer(minLength: 0).frame(width: model.centerReserve)
                clear
            } else {
                clear
                Spacer(minLength: 0).frame(width: model.centerReserve)
                pill
            }
        }
    }
}

/// What the pill shows: the triage mark (three graduated dots, the lit one saying what is counted) and
/// one number. The same as the menu bar pill.
private struct StatusRotator: View {
    let model: IslandModel

    var body: some View {
        let status = model.pillStatus
        let color: Color = switch status {
        case .pending: .red
        case .waiting: .orange
        case .active(let n): .white.opacity(n > 0 ? 0.9 : 0.5)
        }
        HStack(spacing: 7) {
            TriageMark(level: status.level, pulsing: status.level == .red || status.level == .amber)
            Text("\(status.count)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.text)
    }
}

/// The triage mark: three graduated dots (red, amber, green, as in the app icon). The dot for the current
/// level is lit (and pulses when something needs you); the others are dim.
struct TriageMark: View {
    let level: MarkLevel
    var pulsing = false
    @State private var dim = false

    private static let dots: [(size: CGFloat, color: Color, level: MarkLevel)] = [
        (7, Color(red: 1.00, green: 0.30, blue: 0.30), .red),
        (5.5, Color(red: 1.00, green: 0.69, blue: 0.13), .amber),
        (4, Color(red: 0.20, green: 0.78, blue: 0.35), .green),
    ]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Self.dots, id: \.size) { dot in
                let lit = dot.level == level
                Circle().fill(dot.color).frame(width: dot.size, height: dot.size)
                    .opacity(lit ? (pulsing && dim ? 0.5 : 1) : 0.28)
            }
        }
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}

/// One wing pill. While `flashing` it pulses red (a request is waiting on you); otherwise it
/// has the system island's plain thin rim.
private struct FlashingPill<C: View>: View {
    let width: CGFloat
    let height: CGFloat
    let flashing: Bool
    let onOpen: () -> Void
    let content: C
    @State private var on = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        content
            .frame(width: width, height: height)
            .background(shape.fill(Color.black))
            .background(shape.fill(Color.red.opacity(flashing ? (on ? 0.35 : 0.05) : 0)))
            // No rim at rest: the hardware island beside it has none, and a grey rim reads as background,
            // making the black look shorter than the island. Only the pending alert gets one.
            .overlay {
                let rim = shape.strokeBorder(Color.red.opacity(flashing ? (on ? 0.95 : 0.35) : 0), lineWidth: 2)
                // Off-screen, a continuous curve's border gets square notches at the ends unless it is flattened first.
                if DemoRender.folder == nil { rim } else { rim.drawingGroup() }
            }
            // Flat like the hardware island; only the pending alert glows.
            .shadow(color: flashing ? Color.red.opacity(on ? 0.6 : 0.1) : .clear, radius: flashing ? 10 : 0, y: flashing ? 3 : 0)
            .contentShape(shape)
            .onTapGesture(perform: onOpen)
            .onAppear { restart() }
            .onChange(of: flashing) { _, _ in restart() }
    }

    private func restart() {
        on = false
        guard flashing else { return }
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { on = true }
    }
}
