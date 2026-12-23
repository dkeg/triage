import AppKit
import SwiftUI
import Observation

/// triage as a menu bar item: a dot and a short status, with the same card dropping below it.
/// Used on displays with no Dynamic Island (an external monitor, or a MacBook without one), or when
/// the user picks it. The model, hooks and approval flow are the same as beside the island.
@MainActor
final class MenuBarPresence {
    struct Actions {
        var toggle: () -> Void
        var resolve: (Bool) -> Void
        var skip: () -> Void
        var always: () -> Void
        var jump: (Session) -> Void
        var simulate: () -> Void
        var openSettings: () -> Void
        var quit: () -> Void
    }

    private let model: IslandModel
    private let actions: Actions
    private var item: NSStatusItem?
    private var panel: IslandPanel?
    private var flashTimer: Timer?
    private var flashOn = false
    private var observing = false
    private var pillView: PillStatusView?
    private var resizeObserver: NSObjectProtocol?

    init(model: IslandModel, actions: Actions) {
        self.model = model
        self.actions = actions
    }

    var isInstalled: Bool { item != nil }

    // MARK: Install / remove

    func install() {
        guard item == nil else { return }
        // A fixed width: the text changes ("All clear", "3 pending"), and a status item that resized
        // would push the other menu bar items around each time.
        let item = NSStatusBar.system.statusItem(withLength: PillStatusView.fixedWidth)
        // A name keeps the item's place stable across launches. It can't be ⌘-dragged, which matches
        // the system's own pills (Live Activities); and it can't be dragged away either: in this
        // placement it is the only way to reach triage, so it must not be possible to lose it.
        item.autosaveName = "io.github.dkeg.triage.status"
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("triage")
            // 1pt taller than the button on each side: the system's pills are a little taller than the
            // button's own area, and it sits in a window that has room for them.
            // The status item's window (30pt) is taller than its button (22pt), which has its origin at the
            // top. The pill reaches 2pt above and 1pt below the button: that is what matches the system's
            // pills on a 30pt menu bar (measured on screen against the Live Activity and app pills).
            // Drawn as the button's image, not as a view on top of it: macOS copies the item to the other
            // displays' menu bars as an image, and only an image is redrawn at each display's scale. A
            // custom view arrives there pixelated (Retina beside a standard display) or without its capsule.
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            self.pillView = PillStatusView()
        }
        self.item = item
        // The window gets its height after this, and a different one on a display with another menu bar height.
        if let window = item.button?.window {
            resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window,
                                                                    queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
        observe()
    }

    func remove() {
        hideCard(animated: false)
        flashTimer?.invalidate(); flashTimer = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        pillView = nil
    }

    func setVisible(_ visible: Bool) {
        item?.isVisible = visible
        if !visible { hideCard(animated: false) }
    }

    // MARK: Anchor

    /// The status item's frame in global screen coordinates, or nil when it isn't really on a screen
    /// (hidden by the system for lack of room, or by a menu-bar manager).
    var buttonFrame: CGRect? {
        guard let button = item?.button, let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard frame.width > 1, NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) else { return nil }
        return frame
    }

    private var anchorScreen: NSScreen? {
        if let f = buttonFrame, let s = NSScreen.screens.first(where: { $0.frame.intersects(f) }) { return s }
        return IslandGeometry.preferredScreen()
    }

    /// The card's frame while it is open, for hover and auto-close checks.
    var cardFrame: CGRect? { panel?.isVisible == true ? panel?.frame : nil }

    private func targetFrame() -> CGRect? {
        guard let screen = anchorScreen else { return nil }
        // How far the card can reach down on this display (above the Dock).
        let top = (buttonFrame?.minY ?? screen.visibleFrame.maxY) - MenuBarAnchor.gap
        let limit = top - screen.visibleFrame.minY - MenuBarAnchor.edgeMargin
        if model.menuBarHeightLimit != limit { model.menuBarHeightLimit = limit }
        return MenuBarAnchor.cardFrame(button: buttonFrame, size: model.menuBarCardSize,
                                       screenFrame: screen.frame, menuBarBottom: screen.visibleFrame.maxY)
    }

    // MARK: Card

    /// Gives the open card the keyboard. The app in front stays in front: the panel doesn't activate triage.
    func takeKeyboard() {
        refresh()
        panel?.makeKey()
    }
    var cardPanel: NSPanel? { panel }

    private func ensurePanel() -> IslandPanel {
        if let panel { return panel }
        let p = IslandPanel()
        p.hasShadow = true
        let host = NSHostingView(rootView: MenuBarCardView(
            model: model,
            onResolve: { [actions] in actions.resolve($0) },
            onSkip: { [actions] in actions.skip() },
            onAlways: { [actions] in actions.always() },
            onJump: { [actions] in actions.jump($0) }))
        host.sizingOptions = []
        // Frosted like the system's own menu bar cards: the wallpaper and windows behind it are blurred.
        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.wantsLayer = true
        blur.layer?.cornerRadius = MenuBarCardView.cornerRadius
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        host.frame = blur.bounds
        host.autoresizingMask = [.width, .height]
        blur.addSubview(host)
        p.contentView = blur
        panel = p
        return p
    }

    private func showCard() {
        guard let frame = targetFrame() else { return }
        let p = ensurePanel()
        let wasVisible = p.isVisible
        p.setFrame(frame, display: true)
        p.invalidateShadow()
        guard !wasVisible else { return }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = 1 }
    }

    private func hideCard(animated: Bool = true) {
        guard let p = panel, p.isVisible else { return }
        guard animated else { p.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 0 }) { [weak self] in
            MainActor.assumeIsolated {
                // Reopened in the meantime: leave it be.
                if self?.model.mode == .collapsed { p.orderOut(nil) }
            }
        }
    }

    // MARK: Status text

    static func line(for status: PillStatus) -> PillStatusView.Line {
        let color: NSColor = switch status {
        case .pending: .systemRed
        case .waiting: .systemOrange
        // Opaque greys, not a see-through white: only the capsule is translucent.
        case .active(let n): NSColor(white: n > 0 ? 1 : 0.65, alpha: 1)
        }
        return .init(text: "\(status.count)", textColor: color, level: status.level)
    }

    /// A new status item's window has no height until macOS lays it out a moment later; the menu bar's own
    /// height, which the window will get, stands in until then.
    static func capsuleHeight(window: CGFloat, menuBar: CGFloat) -> CGFloat {
        let full = window > 0 ? window : menuBar > 0 ? menuBar : 30
        return max(18, min(full - 4, 23))
    }

    /// Updates the item and the card from the model.
    private func refresh() {
        guard item != nil else { return }
        let current = model.pillStatus
        if let pillView, let button = item?.button {
            pillView.apply(Self.line(for: current), flashing: flashing, flashOn: flashOn)
            // As tall as the system's pills (Live Activities), which reach a little past the button: the
            // status item's window less 2pt above and below, at most 23pt (measured against a Live Activity
            // pill on a standard-resolution display).
            let screen = button.window?.screen ?? NSScreen.screens.first
            let height = Self.capsuleHeight(window: button.window?.frame.height ?? 0,
                                            menuBar: screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0)
            // 2pt taller than the capsule's old height: the capsule keeps its top edge and reaches 1pt lower.
            button.image = pillView.image(size: NSSize(width: PillStatusView.fixedWidth, height: height + 2))
        }
        item?.button?.setAccessibilityValue(current.text)

        if flashing, flashTimer == nil {
            flashTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.flashOn.toggle(); self?.refresh() }
            }
        } else if !flashing {
            flashTimer?.invalidate(); flashTimer = nil; flashOn = false
        }

        if model.mode == .expanded { showCard() } else { hideCard() }
    }

    private var flashing: Bool { !model.pending.isEmpty }

    /// Re-runs `refresh` whenever something the status item or card shows changes.
    private func observe() {
        guard !observing else { return }
        observing = true
        track()
    }

    private func track() {
        withObservationTracking {
            _ = model.pillStatus
            _ = model.mode
            _ = model.menuBarCardSize
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.item != nil else { self?.observing = false; return }
                self.refresh()
                self.track()
            }
        }
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            actions.toggle()
        }
    }

    private func showMenu() {
        guard let item else { return }
        let menu = NSMenu()
        func add(_ title: String, key: String = "", _ block: @escaping () -> Void) {
            let m = BlockMenuItem(title: title, key: key, block: block)
            menu.addItem(m)
        }
        add("Settings…", key: ",") { [actions] in actions.openSettings() }
        add("Simulate Request (demo)") { [actions] in actions.simulate() }
        menu.addItem(.separator())
        add("Quit triage", key: "q") { [actions] in actions.quit() }
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }
}

private final class BlockMenuItem: NSMenuItem {
    private let block: () -> Void
    init(title: String, key: String, block: @escaping () -> Void) {
        self.block = block
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError("unused") }
    @objc private func run() { block() }
}


/// The status item's content: a translucent black capsule like the system's own menu bar pills, the
/// triage mark (three graduated dots, as in the app icon) and a short text. The mark lights the dot
/// for the current status and dims the others. Pending requests flash, the same as beside the island.
final class PillStatusView {
    typealias Level = MarkLevel
    struct Line { let text: String; let textColor: NSColor; let level: Level }

    private static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let padding: CGFloat = 11, gap: CGFloat = 7
    /// The mark's dots, largest to smallest, as in the app icon.
    private static let marks: [(size: CGFloat, color: NSColor, level: Level)] = [
        (7, NSColor(red: 1.00, green: 0.30, blue: 0.30, alpha: 1), .red),
        (5.5, NSColor(red: 1.00, green: 0.69, blue: 0.13, alpha: 1), .amber),
        (4, NSColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1), .green),
    ]
    private static let markGap: CGFloat = 2.5
    private static let markWidth = marks.reduce(0) { $0 + $1.size } + markGap * CGFloat(marks.count - 1)

    /// The system's own menu bar pills (Live Activities, app items) fill the status item's full height and
    /// are black at about 70% so the wallpaper shows through, with no rim.
    private static let fillAlpha: CGFloat = 0.70

    /// Wide enough for the longest text the pill can show, so the width never changes.
    static let fixedWidth: CGFloat = {
        let widest = ["99"]
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 70
        return ceil(padding * 2 + markWidth + gap + widest)
    }()

    private var line = Line(text: "", textColor: .white, level: .idle)
    private var flashing = false, flashOn = false

    func apply(_ line: Line, flashing: Bool, flashOn: Bool) {
        self.line = line; self.flashing = flashing; self.flashOn = flashOn
    }

    /// The pill as an image that draws itself at whatever scale it is shown at.
    func image(size: NSSize) -> NSImage {
        let line = line, flashing = flashing, flashOn = flashOn
        let image = NSImage(size: size, flipped: false) { rect in
            Self.draw(in: rect, line: line, flashing: flashing, flashOn: flashOn); return true
        }
        image.isTemplate = false
        return image
    }

    private static func draw(in area: NSRect, line: Line, flashing: Bool, flashOn: Bool) {
        // The image is 1pt taller than the capsule's old height at each edge. The capsule starts 1pt below
        // the image's top and runs to its bottom: one pixel lower than before, to sit on the same rows as
        // the system's pills. (Not flipped: a lower y is further down the screen.)
        let rect = NSRect(x: area.minX, y: area.minY, width: area.width, height: area.height - 1)
        let capsule = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        NSColor.black.withAlphaComponent(fillAlpha).setFill(); capsule.fill()
        if flashing {
            // Only the pending alert gets a rim, so it stands out from the system's plain pills.
            NSColor.systemRed.withAlphaComponent(flashOn ? 0.35 : 0.05).setFill(); capsule.fill()
            let inner = rect.insetBy(dx: 0.75, dy: 0.75)
            let rim = NSBezierPath(roundedRect: inner, xRadius: inner.height / 2, yRadius: inner.height / 2)
            NSColor.systemRed.withAlphaComponent(flashOn ? 0.95 : 0.35).setStroke()
            rim.lineWidth = 1.5; rim.stroke()
        }

        // Mark and text sit half a point above the capsule's exact center (measured against the system's).
        let midY = area.midY + 1
        // Mark at the left edge and the text after it, so the mark never moves when the text changes.
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: line.textColor]
        let text = line.text as NSString
        var x = Self.padding
        for m in Self.marks {
            let lit = m.level == line.level
            // The lit dot is full strength (and pulses while flashing); the others are dim. Dimmed by
            // darkening, not by alpha: the capsule is translucent, so a see-through dot would show the wallpaper.
            let strength: CGFloat = lit ? (flashing && !flashOn ? 0.6 : 1) : 0.45
            (m.color.blended(withFraction: 1 - strength, of: .black) ?? m.color).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: midY - m.size / 2, width: m.size, height: m.size)).fill()
            x += m.size + Self.markGap
        }
        x += Self.gap - Self.markGap
        // Center on the capital letters (not the line box, whose descender space makes text sit high),
        // then 1pt lower, which is where the system draws its own menu bar text (measured).
        let font = Self.font
        let originY = midY - font.capHeight / 2 + font.descender - 1
        text.draw(at: NSPoint(x: x, y: originY), withAttributes: attrs)
    }
}
