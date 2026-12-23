import XCTest
import AppKit
import Carbon.HIToolbox
import TriageCore
@testable import Triage

@MainActor
final class TurnAndAlertTests: XCTestCase {
    private func event(_ name: String, session: String = "s1", cwd: String = "/Users/x/triage", _ extra: String = "") -> HookEvent {
        HookEvent.decode(Data(#"{"hook_event_name":"\#(name)","session_id":"\#(session)","cwd":"\#(cwd)"\#(extra)}"#.utf8))!
    }
    private let tool = #","tool_name":"Bash","tool_input":{"command":"ls"}"#
    private let question = #","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which one?","options":[{"label":"A"},{"label":"B"}]}]}"#

    // MARK: Turns that end without Stop

    func testInterruptAndErrorEndTheTurn() {
        for (name, ending) in [("Interrupt", TurnEnding.interrupted), ("StopFailure", .failed)] {
            let m = IslandModel()
            m.apply(event("UserPromptSubmit", #","prompt":"go""#))
            m.addPermission(event("PermissionRequest", tool)) { _ in }
            m.apply(event(name, #","source":"user","error":"rate_limit""#))
            XCTAssertEqual(m.sessions[0].state, .done)
            XCTAssertEqual(m.sessions[0].ending, ending)
            XCTAssertTrue(m.pending.isEmpty)
            XCTAssertEqual(m.activeAgentCount, 0)
            // The interrupted tool's own event can arrive afterwards.
            m.apply(event("PostToolUseFailure", tool))
            XCTAssertEqual(m.sessions[0].state, .done)
            // The next turn starts clean.
            m.apply(event("UserPromptSubmit", #","prompt":"again""#))
            m.apply(event("Stop"))
            XCTAssertEqual(m.sessions[0].ending, .finished)
        }
    }

    func testSubagentEventsDontRestartOrEndTheSessionsTurn() {
        let m = IslandModel()
        m.apply(event("UserPromptSubmit"))
        m.apply(event("StopFailure", #","agent_id":"a1""#))
        XCTAssertEqual(m.sessions[0].state, .running)
        m.apply(event("Stop"))
        m.apply(event("PreToolUse", tool + #","agent_id":"a1""#))
        XCTAssertEqual(m.sessions[0].state, .done)
        m.apply(event("PreToolUse", tool))                              // the session itself went on
        XCTAssertEqual(m.sessions[0].state, .running)
    }

    func testBackgroundAgentsKeepItWorkingButShellsDont() {
        let m = IslandModel()
        m.apply(event("UserPromptSubmit"))
        m.apply(event("Stop", #","background_tasks":[{"type":"shell"},{"type":"subagent"}]"#))
        XCTAssertEqual(m.sessions[0].state, .running)
        m.stopWaitingForSilentAgents(now: Date().addingTimeInterval(60))
        XCTAssertEqual(m.sessions[0].state, .running)
        m.stopWaitingForSilentAgents(now: Date().addingTimeInterval(11 * 60))
        XCTAssertEqual(m.sessions[0].state, .done)
        m.apply(event("UserPromptSubmit"))
        m.apply(event("Stop", #","background_tasks":[{"type":"shell"}]"#))
        XCTAssertEqual(m.sessions[0].state, .done)
    }

    func testTranscriptResultIsOnlyUsedIfNothingHappenedSince() {
        let m = IslandModel()
        m.apply(event("UserPromptSubmit", #","transcript_path":"/tmp/t.jsonl""#))
        XCTAssertTrue(m.silentTurns().isEmpty)
        let silent = m.silentTurns(now: Date().addingTimeInterval(30))
        XCTAssertEqual(silent.count, 1)
        m.apply(event("PreToolUse", tool))
        m.turnEnded(silent[0], .interrupted)
        XCTAssertEqual(m.sessions[0].state, .running)
        m.turnEnded(m.sessions[0], .interrupted)
        XCTAssertEqual(m.sessions[0].ending, .interrupted)
    }

    // MARK: Questions

    func testAQuestionShowsItsTextAndClearsWhenAnsweredInTheApp() {
        let m = IslandModel()
        m.apply(event("UserPromptSubmit"))
        m.addPermission(event("PermissionRequest", question)) { _ in XCTFail("nothing to decide") }
        XCTAssertTrue(m.attention!.isQuestion)
        XCTAssertEqual(m.attention!.command, "Which one?\n• A\n• B")
        m.apply(event("PostToolUse", #","tool_name":"AskUserQuestion","tool_input":{"answers":{"Which one?":"A"}}"#))
        XCTAssertTrue(m.pending.isEmpty)
        XCTAssertEqual(m.sessions[0].state, .running)
    }

    func testAQuestionHandedToTheTerminalWaitsOnYou() {
        let m = IslandModel()
        m.apply(event("UserPromptSubmit"))
        _ = m.markQuestion(event("PermissionRequest", question))
        m.apply(event("PreToolUse", question))                          // the same call's other event, late
        XCTAssertEqual(m.sessions[0].state, .needsInput)
        XCTAssertTrue(m.pending.isEmpty)
        m.apply(event("PostToolUse", question))
        XCTAssertEqual(m.sessions[0].state, .running)
    }

    // MARK: Alerts

    private func session(_ state: SessionState, started: TimeInterval? = nil, host: String? = "com.app") -> Session {
        var s = Session(name: "x", source: .claudeCode, state: state, detail: "d", hostBundleID: host)
        s.turnStartedAt = started.map { Date().addingTimeInterval(-$0) }
        return s
    }
    private func kind(_ name: String, _ before: Session?, _ after: Session?) -> SessionAlert.Kind? {
        AlertPolicy.alert(for: event(name), before: before, after: after, name: "x")?.kind
    }

    func testWhatIsAnnounced() {
        XCTAssertEqual(kind("Stop", session(.running, started: 60), session(.done)), .finished)
        XCTAssertNil(kind("Stop", session(.running, started: 5), session(.done)))                  // short: you are still there
        XCTAssertEqual(kind("StopFailure", session(.running, started: 5), session(.done)), .failed)
        XCTAssertNil(kind("Interrupt", session(.running, started: 60), session(.done)))            // you did that
        XCTAssertNil(kind("Stop", session(.running, started: 60), session(.running)))              // background agents go on
        XCTAssertEqual(kind("Notification", session(.running), session(.needsInput)), .needsYou)
        XCTAssertNil(kind("Notification", session(.needsInput), session(.needsInput)))             // once
        XCTAssertNil(kind("Stop", session(.running, started: 60, host: nil), session(.done, host: nil)))   // a scheduled job
    }

    func testAlertSettings() {
        func wanted(_ k: SessionAlert.Kind, needsYou: Bool = true, finished: Bool = true, skip: Bool = true, front: String = "b") -> Bool {
            AlertPolicy.wanted(k, needsYou: needsYou, finished: finished, skipFront: skip, host: "a", frontmost: front)
        }
        XCTAssertTrue(wanted(.finished))
        XCTAssertFalse(wanted(.finished, finished: false))
        XCTAssertFalse(wanted(.failed, finished: false))
        XCTAssertFalse(wanted(.needsYou, needsYou: false))
        XCTAssertFalse(wanted(.needsYou, front: "a"))
        XCTAssertTrue(wanted(.needsYou, skip: false, front: "a"))
    }

    // MARK: Dismissing

    func testDismissedRowStaysAwayUntilTheSessionIsActive() {
        let m = IslandModel()
        let chain = [ProcRef(pid: 500, name: "claude")]
        m.discover(agents: [(pid: 500, cwd: "/a", chain: chain, tty: nil)])
        m.dismiss(m.sessions[0].id)
        XCTAssertTrue(m.sessions.isEmpty)
        m.discover(agents: [(pid: 500, cwd: "/a", chain: chain, tty: nil)])      // the process scan must not bring it back
        XCTAssertTrue(m.sessions.isEmpty)
        let from = #","_triage":{"chain":[{"pid":500,"name":"claude"}]}"#
        m.apply(event("Notification", #","notification_type":"idle_prompt""# + from))
        XCTAssertTrue(m.sessions.isEmpty)
        m.apply(event("UserPromptSubmit", from))
        XCTAssertEqual(m.sessions.count, 1)
        XCTAssertEqual(m.sessions[0].state, .running)
        XCTAssertTrue(m.dismissed.isEmpty)
        m.dismiss(m.sessions[0].id)                                              // working: can't be hidden
        XCTAssertEqual(m.sessions.count, 1)
        m.apply(event("Stop"))
        m.dismissAll()
        XCTAssertEqual(m.dismissed.count, 1)
        m.pruneDead(isAlive: { _ in false })
        XCTAssertTrue(m.dismissed.isEmpty)
    }

    // MARK: Telling sessions apart

    func testSessionsInTheSameFolderAreToldApart() {
        let m = IslandModel()
        m.apply(event("UserPromptSubmit", #","prompt":"<system>note</system>""#))
        XCTAssertNil(m.distinction(of: m.sessions[0]))                           // alone: the name is enough
        m.apply(event("UserPromptSubmit", #","prompt":"Fix the pill""#))
        m.apply(event("UserPromptSubmit", session: "s2", #","prompt":"Write docs""#))
        XCTAssertEqual(m.displayName(m.sessions[0]), "triage · Fix the pill")
        XCTAssertEqual(m.displayName(m.sessions[1]), "triage · Write docs")
        m.sessions[0].branch = "main"; m.sessions[1].branch = "docs"
        XCTAssertEqual(m.distinction(of: m.sessions[1]), "docs")
    }

    // MARK: Keyboard

    func testArrowsMoveThroughTheRowsShown() {
        let m = IslandModel()
        m.sessions = (0..<5).map { Session(name: "a\($0)", source: .claudeCode, state: .idle, detail: "", lastActivity: Date(timeIntervalSince1970: Double(10 - $0))) }
        m.terminals = (0..<2).map { Session(name: "t\($0)", source: .terminal, state: .running, detail: "") }
        m.rowsPerSection = 3
        m.mode = .expanded
        func name() -> String? { m.selectedSession?.name }
        m.moveSelection(.down); XCTAssertEqual(name(), "a0")
        m.moveSelection(.up); XCTAssertEqual(name(), "a0")
        for _ in 0..<5 { m.moveSelection(.down) }
        XCTAssertEqual(name(), "a2")                                             // stops at the last row shown
        m.moveSelection(.right); XCTAssertEqual(name(), "t1")
        m.moveSelection(.left); XCTAssertEqual(name(), "a1")
        m.dismissSelection(); XCTAssertEqual(name(), "a2")                       // the next row takes its place
        m.cardLayout = .single
        m.moveSelection(.down); m.moveSelection(.down); XCTAssertEqual(name(), "t0")
        m.mode = .collapsed
        XCTAssertNil(m.selection)
    }

    func testKeysAndShortcuts() {
        XCTAssertEqual(CardKey.from(keyCode: UInt16(kVK_Return), modifiers: []), .open)
        XCTAssertEqual(CardKey.from(keyCode: UInt16(kVK_Return), modifiers: .command), .approve)
        XCTAssertEqual(CardKey.from(keyCode: UInt16(kVK_DownArrow), modifiers: [.numericPad, .function]), .down)
        XCTAssertNil(CardKey.from(keyCode: UInt16(kVK_ANSI_A), modifiers: []))
        XCTAssertEqual(Shortcut.load(nil), .standard)
        XCTAssertNil(Shortcut.load("off"))
        XCTAssertEqual(Shortcut.load(Shortcut(keyCode: 5, modifiers: 256).stored), Shortcut(keyCode: 5, modifiers: 256))
        XCTAssertTrue(Shortcut.standard.label.hasPrefix("⌃⌥⌘"))
    }

    // MARK: Opened rows

    func testOpenedRowShowsTheWholeMessageAndMakesRoomForIt() {
        let m = IslandModel()
        let long = String(repeating: "A long sentence about the work. ", count: 12)
        m.apply(event("UserPromptSubmit", #","prompt":"Fix **it**""#))
        m.apply(event("Stop", #","last_assistant_message":"\#(long)""#))
        m.mode = .expanded
        let before = m.size.height
        let s = m.sessions[0]
        XCTAssertLessThan(s.detail.count, long.count)
        XCTAssertEqual(RowDetails(s).message, long.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(RowDetails(s).prompt, "Fix **it**")
        XCTAssertEqual(RowDetails(s).place, "/Users/x/triage")
        m.toggleRow(s.id)
        XCTAssertEqual(m.size.height - before, m.detailsHeight(.agents), accuracy: 0.5)
        m.toggleRow(s.id)
        XCTAssertEqual(m.size.height, before)
        // New activity doesn't leave the old message behind.
        m.apply(event("PreToolUse", tool))
        XCTAssertEqual(RowDetails(m.sessions[0]).message, "ls")
        m.apply(event("Interrupt"))
        XCTAssertEqual(RowDetails(m.sessions[0]).message, "Interrupted")
    }

    func testOpenedRowNeverOutgrowsTheDisplay() {
        for layout in CardLayout.allCases {
            let m = IslandModel()
            m.placement = .menuBar
            m.cardLayout = layout
            m.menuBarHeightLimit = 560
            m.sessions = (0..<12).map { Session(name: "a\($0)", source: .claudeCode, state: .idle, detail: String(repeating: "word ", count: 300)) }
            m.terminals = (0..<12).map { Session(name: "t\($0)", source: .terminal, state: .running, detail: "x") }
            m.rowsPerSection = 8
            m.mode = .expanded
            for open in [false, true] {
                if open { m.toggleSection(.agents) }
                if m.openRow == nil { m.toggleRow(m.orderedSessions[0].id) }
                XCTAssertGreaterThan(m.detailsHeight(.agents), 0)
                XCTAssertLessThanOrEqual(m.menuBarCardSize.height, 560, "\(layout) \(open)")
                XCTAssertGreaterThan(m.rowsHeight(.agents), 0)
            }
        }
    }
}
