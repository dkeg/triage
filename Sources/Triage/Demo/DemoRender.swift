import AppKit
import Observation
import SwiftUI
import TriageCore

/// Draws the README's clips and stills (`--demo-render=FOLDER`, used by scripts/demo/render.sh).
///
/// The real card and pill views play a scripted story, with made-up sessions, in a window outside every
/// screen, and are saved frame by frame at Retina scale. Nothing of the desktop can get into a clip, no
/// Screen Recording permission is needed, and the triage you are using isn't touched. The pointer, the
/// hardware island and the rest of the menu bar are drawn stand-ins; clicks go through the real buttons.
@MainActor
enum DemoRender {
    nonisolated static var folder: String? {
        CommandLine.arguments.first { $0.hasPrefix("--demo-render=") }.map { String($0.dropFirst("--demo-render=".count)) }
    }

    static func start(into folder: String) {
        Task { @MainActor in
            for scene in ["demo", "pill", "music"] { await IslandRender(scene: scene, folder: folder).run() }
            await MenuBarStills(folder: folder).run()
            print("done"); fflush(stdout)
            _exit(0)        // nothing to clean up, and a normal exit can wait forever on the window server
        }
    }
}

/// Renders at 2x on any display.
private final class RetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init<V: View>(_ view: V, size: CGSize) {
        super.init(contentRect: CGRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                   styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view.environment(\.displayScale, 2))
        host.sizingOptions = []
        contentView = host
        isReleasedWhenClosed = false
        orderFrontRegardless()
    }

    func bitmap() -> NSBitmapImageRep {
        let v = contentView!, size = v.bounds.size
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: Int(size.width * 2) * 4, bitsPerPixel: 32)!
        rep.size = size
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep
    }

    func savePNG(_ path: String) {
        try? bitmap().representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// A click at a point measured from the top left.
    func click(_ p: CGPoint) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: frame.height - p.y), modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { sendEvent(e) }
            try? await Task.sleep(for: .milliseconds(90))
        }
    }
}

@MainActor @Observable
private final class DemoPointer {
    var at = CGPoint(x: 800, y: 260)
    var visible = false
}

@MainActor
enum DemoData {
    static func seed(_ m: IslandModel) {
        var api = Session(externalID: "demo-api", name: "api-server", source: .claudeCode, state: .idle, detail: "Ready",
                          cwd: "/Users/dev/api-server", hostBundleID: "com.mitchellh.ghostty")
        api.branch = "main"
        var web = Session(externalID: "demo-web", name: "web-app", source: .claudeCode, state: .done,
                          detail: "The checkout form now shows card errors inline.", lastActivity: Date().addingTimeInterval(-240),
                          cwd: "/Users/dev/web-app", hostBundleID: "com.anthropic.claudefordesktop")
        web.full = "The checkout form now shows card errors inline.\n\n- Each field has its own message\n- All 48 tests pass\n\nWant me to open a pull request?"
        web.prompt = "show card errors next to the field, not at the top of the page"
        web.branch = "checkout-errors"
        var docs = Session(externalID: "demo-docs", name: "docs-site", source: .claudeCode, state: .idle, detail: "Ready",
                           cwd: "/Users/dev/docs-site", hostBundleID: "com.mitchellh.ghostty")
        docs.branch = "main"
        m.sessions = [api, web, docs]
    }

    static func work(_ m: IslandModel) {
        guard let i = m.sessions.firstIndex(where: { $0.externalID == "demo-api" }) else { return }
        m.sessions[i].state = .running
        m.sessions[i].turnStartedAt = Date().addingTimeInterval(-52)
        m.sessions[i].detail = "Editing auth.ts"
    }

    static func request(_ m: IslandModel) {
        let json = #"""
        {"hook_event_name":"PermissionRequest","session_id":"demo-api","cwd":"/Users/dev/api-server","tool_name":"Edit",
         "tool_input":{"file_path":"/Users/dev/api-server/src/auth.ts","old_string":"const TOKEN_TTL = 3600",
         "new_string":"const TOKEN_TTL = Number(env.TOKEN_TTL ?? 3600)","description":"Make the token expiry configurable"}}
        """#
        guard let e = HookEvent.decode(Data(json.utf8)) else { return }
        m.addPermission(e) { [weak m] _ in
            guard let m, let i = m.sessions.firstIndex(where: { $0.externalID == "demo-api" }) else { return }
            m.sessions[i].detail = "Running: npm test"
        }
        host(m)
    }

    static func question(_ m: IslandModel) {
        let json = #"""
        {"hook_event_name":"PermissionRequest","session_id":"demo-web","cwd":"/Users/dev/web-app","tool_name":"AskUserQuestion",
         "tool_input":{"questions":[{"question":"How should the form handle a declined card?","options":[
         {"label":"Keep the details and show why (Recommended)"},{"label":"Clear the form"},{"label":"Offer another payment method"}]}]}}
        """#
        guard let e = HookEvent.decode(Data(json.utf8)) else { return }
        m.addPermission(e) { _ in }
        host(m)
    }

    /// The made-up event has no process behind it, so say which app and branch it is from.
    private static func host(_ m: IslandModel) {
        guard var r = m.pending.popLast(), let s = m.sessions.first(where: { $0.id == r.sessionID }) else { return }
        r.hostBundleID = s.hostBundleID
        r.location = "\(s.name) · \(s.branch ?? "main")"
        m.pending.append(r)
    }

    static func terminals(_ m: IslandModel) {
        m.terminals = [("web-app", "npm run dev", 724.0), ("api-server", "docker compose up", 11_520)].map { name, command, seconds in
            var s = Session(name: name, source: .terminal, state: .running, detail: command, cwd: "/Users/dev/\(name)",
                            hostBundleID: "com.mitchellh.ghostty")
            s.turnStartedAt = Date().addingTimeInterval(-seconds)
            return s
        }
    }
}

// MARK: Beside the island

@MainActor
private final class IslandRender {
    static let screen = CGSize(width: 1728, height: 1117)       // a 16" MacBook Pro
    static let mid: CGFloat = 360                               // the island's middle in the clip

    private let scene: String, folder: String
    private let model = IslandModel(), island = DemoIsland(), pointer = DemoPointer()
    private var window: RetinaWindow!
    private let size: CGSize
    private var t0 = Date()

    init(scene: String, folder: String) {
        self.scene = scene; self.folder = folder
        size = CGSize(width: 720, height: scene == "demo" ? 470 : 110)
    }

    func run() async {
        DemoData.seed(model)
        model.pillWidthMode = .auto
        setMusic(false)
        model.geometry = IslandGeometry(cutout: CGRect(x: Self.screen.width / 2 - 29.5, y: Self.screen.height - 40, width: 59, height: 40),
                                        screenFrame: CGRect(origin: .zero, size: Self.screen), isPhysical: true)
        if scene == "music" { DemoData.work(model) }
        window = RetinaWindow(IslandScene(model: model, island: island, pointer: pointer, size: size,
                                          resolve: { [weak self] in self?.resolve($0) }, open: { [weak self] in self?.model.mode = .expanded }),
                              size: size)
        try? await Task.sleep(for: .seconds(0.8))
        t0 = Date()
        let length: Double = switch scene { case "demo": 16.8; case "pill": 9.8; default: 7.8 }
        let recorder = Task { await record(seconds: length) }
        switch scene {
        case "demo": await demo()
        case "pill": await pill()
        default: await music()
        }
        await recorder.value
        window.orderOut(nil)
    }

    private func resolve(_ approve: Bool) {
        model.resolve(approve: approve)
        Task { try? await Task.sleep(for: .seconds(0.6)); model.mode = .collapsed }
    }

    private func demo() async {
        let rest = CGPoint(x: 800, y: 260)
        await at(2.0); DemoData.work(model)
        await at(3.6); DemoData.request(model); model.mode = .expanded
        await at(4.8); pointer.visible = true
        let approve = CGPoint(x: Self.mid - 540 / 2 + 101, y: 212)
        await glide(to: approve, seconds: 0.8)
        await at(6.1); await window.click(approve)
        await at(6.5); await glide(to: rest, seconds: 0.7)
        await at(7.4); DemoData.terminals(model)
        let pill = CGPoint(x: Self.mid - model.centerReserve / 2 - IslandModel.wing / 2, y: 24)
        await glide(to: pill, seconds: 0.8)
        await at(8.6); await window.click(pill)
        await at(10.2)
        // The arrow on the second agent (web-app).
        let arrow = CGPoint(x: Self.mid - 340 + 8 + 329 - 17,
                            y: model.topInset + model.bandHeight + 44 + IslandModel.sectionHeaderHeight + IslandModel.rowHeight * 1.5)
        await glide(to: arrow, seconds: 0.8)
        await at(11.3); await window.click(arrow)
        await at(12.0); await glide(to: CGPoint(x: arrow.x + 40, y: arrow.y + 130), seconds: 0.7)
        await at(14.8); await glide(to: rest, seconds: 0.7)
        model.mode = .collapsed
    }

    private func pill() async {
        await at(2.0); DemoData.work(model)
        await at(3.6); DemoData.request(model)
        await at(7.0); model.resolve(approve: true)
    }

    private func music() async {
        await at(1.6); withAnimation(.spring(response: 0.5, dampingFraction: 0.74)) { setMusic(true) }
        await at(5.2); withAnimation(.spring(response: 0.5, dampingFraction: 0.74)) { setMusic(false) }
    }

    private func setMusic(_ on: Bool) {
        island.width = on ? 137 : 59
        model.measuredIslandWidth = on ? 137 : 58
        model.measuredIslandTop = on ? IslandModel.baseTopInset : DemoStory.idleIslandTop
    }

    private func at(_ s: Double) async {
        let d = s - Date().timeIntervalSince(t0)
        if d > 0 { try? await Task.sleep(for: .seconds(d)) }
    }

    private func glide(to end: CGPoint, seconds: Double) async {
        let from = pointer.at, start = Date()
        while true {
            let t = min(Date().timeIntervalSince(start) / seconds, 1)
            let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            pointer.at = CGPoint(x: from.x + (end.x - from.x) * e, y: from.y + (end.y - from.y) * e)
            if t >= 1 { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    /// 30 frames a second of raw video. A frame that took too long is repeated, so the timing stays true.
    private func record(seconds: Double) async {
        let path = "\(folder)/\(scene).rgba"
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let out = FileHandle(forWritingAtPath: path) else { return }
        let total = Int(seconds * 30)
        var written = 0, drawn = 0
        while written < total {
            let rep = window.bitmap()
            drawn += 1
            let due = min(Int(Date().timeIntervalSince(t0) * 30) + 1, total)
            let data = Data(bytes: rep.bitmapData!, count: rep.bytesPerRow * rep.pixelsHigh)
            while written < due { out.write(data); written += 1 }
            let next = Double(written) / 30 - Date().timeIntervalSince(t0)
            try? await Task.sleep(for: .seconds(max(next, 0.001)))
        }
        try? out.close()
        print("\(scene): \(drawn) of \(total) frames drawn")
    }
}

private struct IslandScene: View {
    let model: IslandModel
    let island: DemoIsland
    let pointer: DemoPointer
    let size: CGSize
    let resolve: (Bool) -> Void
    let open: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            StageView(centerX: 0.5, islandMidX: IslandRender.screen.width / 2, island: island, marker: DemoMarker(),
                      backdrop: "stage", wallpaper: nil)
                .frame(width: IslandRender.screen.width, height: IslandRender.screen.height)
                .offset(x: IslandRender.mid - IslandRender.screen.width / 2)
            IslandView(model: model, onResolve: resolve, onOpen: open)
                .frame(width: size.width, height: size.height)
            // The hardware island, which is a hole in the screen: nothing shows over it.
            Capsule(style: .continuous).fill(.black)
                .frame(width: 59, height: 31)
                .position(x: IslandRender.mid, y: DemoStory.idleIslandTop + 15.5)
                .allowsHitTesting(false)
            if pointer.visible { PointerImage().offset(x: pointer.at.x - 4, y: pointer.at.y - 4).allowsHitTesting(false) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}

private struct PointerImage: View {
    var body: some View {
        Image(nsImage: NSCursor.arrow.image)
    }
}

// MARK: In the menu bar

@MainActor
private final class MenuBarStills {
    private let folder: String
    init(folder: String) { self.folder = folder }

    private func model(_ setUp: (IslandModel) -> Void) -> IslandModel {
        let m = IslandModel()
        m.placement = .menuBar
        DemoData.seed(m)
        DemoData.work(m)
        setUp(m)
        m.mode = .expanded
        return m
    }

    func run() async {
        await save("1-idle-pill", model { _ in }, CGSize(width: 300, height: 70), card: false)
        await save("2-request-card", model { DemoData.request($0) }, CGSize(width: 700, height: 440))
        await save("3-card-with-terminals", model { DemoData.terminals($0) }, CGSize(width: 700, height: 440)) { m in
            m.toggleRow(m.sessions[1].id)
        }
        await save("4-question", model { DemoData.question($0) }, CGSize(width: 700, height: 470))
    }

    private func save(_ name: String, _ m: IslandModel, _ size: CGSize, card: Bool = true, then: (IslandModel) -> Void = { _ in }) async {
        then(m)
        let w = RetinaWindow(MenuBarScene(model: m, size: size, card: card), size: size)
        try? await Task.sleep(for: .seconds(0.8))
        w.savePNG("\(folder)/\(name).png")
        w.orderOut(nil)
    }
}

private struct MenuBarScene: View {
    let model: IslandModel
    let size: CGSize
    let card: Bool

    private var pill: NSImage {
        let v = PillStatusView()
        v.apply(MenuBarPresence.line(for: model.pillStatus), flashing: !model.pending.isEmpty, flashOn: true)
        return v.image(size: NSSize(width: PillStatusView.fixedWidth, height: 25))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.045, green: 0.05, blue: 0.07)
            RadialGradient(colors: [Color(red: 0.16, green: 0.19, blue: 0.27), .clear], center: .top, startRadius: 0, endRadius: 520)
            // A menu bar over a light wallpaper, with a few of the system's own icons.
            LinearGradient(colors: [Color(red: 0.62, green: 0.60, blue: 0.54), Color(red: 0.55, green: 0.54, blue: 0.49)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 30)
            HStack(spacing: 16) {
                Image(nsImage: pill)
                Group {
                    Image(systemName: "moon.fill"); Image(systemName: "wifi"); Image(systemName: "battery.75percent")
                }
                .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }
            .frame(height: 30)
            .offset(x: size.width / 2 - (card ? PillStatusView.fixedWidth / 2 : 90))
            if card {
                // The blur behind the real card can't be drawn off-screen; on this plain backdrop it is a flat tone.
                let s = model.menuBarCardSize
                MenuBarCardView(model: model)
                    .background(RoundedRectangle(cornerRadius: MenuBarCardView.cornerRadius, style: .continuous)
                        .fill(Color(white: 0.17)))
                    .frame(width: s.width, height: s.height)
                    .offset(x: (size.width - s.width) / 2, y: 34)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}
