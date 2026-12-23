import Foundation
import TriageCore

/// Pure mapping from Claude Code hook events to session changes, kept separate from the
/// UI model so it can be unit tested.
extension IslandModel {
    private func snippet(_ s: String?, _ n: Int = 90) -> String {
        let t = (s ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.count > n ? String(t.prefix(n)) + "…" : t
    }

    /// Text for the opened row; nil when there is none. Capped: a session keeps it for as long as it is listed.
    private func full(_ parts: [String?]) -> String? {
        let t = parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return t.isEmpty ? nil : String(t.prefix(6000))
    }

    @discardableResult
    func upsertSession(for e: HookEvent) -> Int? {
        guard let ext = e.sessionID else { return nil }
        // A session we discovered by scanning processes: attach the real session id to it.
        if !sessions.contains(where: { $0.externalID == ext }),
           case let pids = Set((e.triage?.chain ?? []).filter { $0.name == "claude" }.map(\.pid)), !pids.isEmpty,
           let d = sessions.firstIndex(where: { $0.externalID == nil && !$0.agentPIDs.isDisjoint(with: pids) }) {
            sessions[d].externalID = ext
        }
        // A kept "Done" session that came back (T3 Code resumes a thread in a new process): the process scan
        // may have listed that process as a session of its own just before this event.
        if let pids = e.triage.map({ Set(($0.chain ?? []).filter { $0.name == "claude" }.map(\.pid)) }), !pids.isEmpty {
            sessions.removeAll { $0.externalID == nil && !$0.agentPIDs.isDisjoint(with: pids) }
        }
        if let i = sessions.firstIndex(where: { $0.externalID == ext }) {
            sessions[i].endedAt = nil
            if let t = e.sessionTitle, !t.isEmpty { sessions[i].name = t }
            if let c = e.cwd { sessions[i].cwd = c }
            note(e, at: i)
            if let m = e.triage {
                sessions[i].meta = m
                if let h = HostApp.bundleID(for: m) { sessions[i].hostBundleID = h }
            }
            return i
        }
        let name = e.sessionTitle ?? e.folderName ?? "Claude Code"
        sessions.append(Session(externalID: ext, name: name, source: .claudeCode, state: .idle, detail: "",
                                cwd: e.cwd, meta: e.triage, hostBundleID: HostApp.bundleID(for: e.triage)))
        note(e, at: sessions.count - 1)
        return sessions.count - 1
    }

    /// Keeps what tells this session apart from others in the same folder.
    private func note(_ e: HookEvent, at i: Int) {
        if let t = e.transcriptPath, !t.isEmpty { sessions[i].transcriptPath = t }
        let starts = e.eventName == "SessionStart" || e.eventName == "UserPromptSubmit"
        if starts || sessions[i].branch == nil { sessions[i].branch = GitInfo.branch(forDirectory: sessions[i].cwd) }
        // The first thing you asked. Not text wrapped in tags: that is the app talking, not you.
        if let p = e.prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty, !p.hasPrefix("<") {
            if sessions[i].topic == nil { sessions[i].topic = snippet(p, 40) }
            sessions[i].prompt = String(p.prefix(600))
        }
    }

    /// Set apart from other rows with the same name: by branch if that differs, else by the first prompt,
    /// else by terminal. Nil when the name is enough.
    func distinction(of s: Session) -> String? {
        let twins = sessions.filter { $0.name == s.name && $0.id != s.id }
        guard !twins.isEmpty else { return nil }
        if let b = s.branch, !twins.contains(where: { $0.branch == b }) { return b }
        return s.topic ?? s.meta?.tty.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
    func displayName(_ s: Session) -> String { distinction(of: s).map { "\(s.name) · \($0)" } ?? s.name }

    // MARK: Dismissed rows

    /// Hides an idle or finished row until the session does something again.
    func dismiss(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), sessions[i].canDismiss else { return }
        dismissed.append(sessions.remove(at: i))
    }
    func dismissAll() { sessions.filter(\.canDismiss).forEach { dismiss($0.id) } }

    /// Brings a dismissed session back when the event means it is active again. Returns true when the event
    /// was for one that stays hidden.
    private func handledAsDismissed(_ e: HookEvent) -> Bool {
        let pids = Set((e.triage?.chain ?? []).filter { $0.name == "claude" }.map(\.pid))
        guard let ext = e.sessionID, let i = dismissed.firstIndex(where: {
            $0.externalID == ext || ($0.externalID == nil && !$0.agentPIDs.isDisjoint(with: pids))
        }) else { return false }
        let active = switch e.eventName {
        case "UserPromptSubmit", "PermissionRequest", "StopFailure": true
        case "PreToolUse": e.agentID == nil
        case "Notification": e.notificationType == "elicitation_dialog" || e.notificationType == "agent_needs_input"
        default: false
        }
        if active { sessions.append(dismissed.remove(at: i)); return false }
        if e.eventName == "SessionEnd" { dismissed.remove(at: i); return true }
        dismissed[i].externalID = ext
        if let m = e.triage { dismissed[i].meta = m; dismissed[i].endedAt = nil }
        return true
    }

    /// Adds sessions for running `claude` processes we haven't heard from yet, so the island
    /// is useful straight after launch instead of waiting for the next hook event.
    func discover(agents: [(pid: Int, cwd: String?, chain: [ProcRef], tty: String?)]) {
        for a in agents where !(sessions + dismissed).contains(where: { $0.agentPIDs.contains(a.pid) }) {
            let name = a.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
            sessions.append(Session(name: name, source: .claudeCode, state: .idle, detail: "Running",
                                    cwd: a.cwd, meta: TriageMeta(chain: a.chain, tty: a.tty),
                                    hostBundleID: HostApp.bundleID(for: TriageMeta(chain: a.chain, tty: a.tty))))
            sessions[sessions.count - 1].branch = GitInfo.branch(forDirectory: a.cwd)
        }
    }

    /// Applies a non-blocking lifecycle event.
    func apply(_ e: HookEvent) {
        if handledAsDismissed(e) { return }
        if e.eventName == "SessionEnd" {
            if let ext = e.sessionID, let i = sessions.firstIndex(where: { $0.externalID == ext }) {
                dropAnsweredRequests(for: e, sessionID: sessions[i].id)
                if !endSession(at: i) { sessions.remove(at: i) }
            }
            return
        }
        guard let i = upsertSession(for: e) else { return }
        // Answered in the app itself (e.g. Subspace's own prompt) rather than here? Then the
        // hook was never hung up on, so spot it from what happens next.
        if e.agentID == nil || e.eventName.hasPrefix("PostToolUse") { dropAnsweredRequests(for: e, sessionID: sessions[i].id) }
        // A subagent's turn is not the session's turn. And once the turn is over, neither a subagent still
        // running nor the last tool's event arriving late (hooks run in parallel) means it is working again.
        if e.agentID != nil, ["Stop", "StopFailure", "Interrupt", "UserPromptSubmit"].contains(e.eventName) { return }
        if sessions[i].state == .done, e.eventName.hasPrefix("PostToolUse") || (e.agentID != nil && e.eventName == "PreToolUse") { return }
        sessions[i].lastActivity = Date()
        switch e.eventName {
        case "SessionStart":
            sessions[i].state = .idle
            sessions[i].detail = e.source == "resume" ? "Resumed" : "Started"
        case "UserPromptSubmit":
            sessions[i].state = .running
            sessions[i].waitsForAgents = false
            sessions[i].turnStartedAt = Date()
            sessions[i].detail = snippet(e.prompt)
        case "PreToolUse":
            // The question itself, arriving after the request that already showed it.
            if e.asksUser, sessions[i].state == .needsInput { break }
            if e.agentID == nil { sessions[i].waitsForAgents = false }
            // Don't clobber a pending approval for this session.
            if !pending.contains(where: { $0.sessionID == sessions[i].id }) { sessions[i].state = .running }
            sessions[i].detail = Activity.describe(toolName: e.toolName, summary: e.toolSummary)
            if !e.fullCommand.isEmpty, e.fullCommand != e.toolName { sessions[i].full = full([e.toolNote, e.fullCommand]) }
            if sessions[i].turnStartedAt == nil { sessions[i].turnStartedAt = Date() }
        case "Notification":
            switch e.notificationType {
            case "idle_prompt":
                // Already known to be over: keep its last message.
                if sessions[i].state != .done { endTurn(at: i, .finished, detail: "Waiting for your next prompt") }
            case "elicitation_dialog", "agent_needs_input":
                sessions[i].state = .needsInput
                sessions[i].detail = snippet(e.message)
                sessions[i].full = full([e.message])
            case "permission_prompt":
                // Real approvals arrive as PermissionRequest. When another app's own prompt
                // handles one, marking "waiting" here would never be cleared.
                break
            default:
                if let m = e.message, !m.isEmpty { sessions[i].detail = snippet(m) }
            }
        case "PostToolUse", "PostToolUseFailure":
            // A tool finished, so whatever it was waiting on has been answered.
            if !pending.contains(where: { $0.sessionID == sessions[i].id }) { sessions[i].state = .running }
        case "Stop":
            if e.backgroundAgents > 0 {
                sessions[i].state = .running
                sessions[i].waitsForAgents = true
                sessions[i].detail = "Waiting for \(e.backgroundAgents) background agent\(e.backgroundAgents == 1 ? "" : "s")"
                break
            }
            endTurn(at: i, .finished, detail: snippet(e.lastAssistantMessage.map(RowDetails.plain)).isEmpty ? "Finished" : snippet(e.lastAssistantMessage.map(RowDetails.plain)))
            sessions[i].full = full([e.lastAssistantMessage])
        case "StopFailure":
            endTurn(at: i, .failed, detail: snippet(e.lastAssistantMessage.map(RowDetails.plain)).isEmpty ? "Stopped by an error" : snippet(e.lastAssistantMessage.map(RowDetails.plain)))
            sessions[i].full = full([e.lastAssistantMessage])
        case "Interrupt":
            endTurn(at: i, .interrupted, detail: "Interrupted")
        default:
            break
        }
    }

    private func endTurn(at i: Int, _ ending: TurnEnding, detail: String) {
        sessions[i].state = .done
        sessions[i].ending = ending
        sessions[i].waitsForAgents = false
        sessions[i].turnStartedAt = nil
        sessions[i].detail = detail
    }

    /// Working sessions that have been silent for a while, with what is needed to look at their transcripts.
    func silentTurns(now: Date = Date(), after: TimeInterval = 20) -> [Session] {
        sessions.filter { $0.state == .running && $0.transcriptPath != nil && now.timeIntervalSince($0.lastActivity) > after }
    }

    /// Applies what the transcript of a silent session says, unless something happened since it was read.
    func turnEnded(_ s: Session, _ ending: TurnEnding) {
        guard let i = sessions.firstIndex(where: { $0.id == s.id }), sessions[i].state == .running,
              sessions[i].lastActivity == s.lastActivity else { return }
        endTurn(at: i, ending, detail: ending == .failed ? "Stopped by an error" : "Interrupted")
    }

    /// Subagents that were stopped never wake the session, so don't wait for silent ones forever.
    func stopWaitingForSilentAgents(now: Date = Date(), after: TimeInterval = 10 * 60) {
        for i in sessions.indices where sessions[i].waitsForAgents && now.timeIntervalSince(sessions[i].lastActivity) > after {
            endTurn(at: i, .finished, detail: "Finished")
        }
    }

    /// A question whose answer goes in the agent's own prompt (a terminal): shown as waiting on you, with
    /// nothing held up here.
    func markQuestion(_ e: HookEvent) -> Session? {
        _ = handledAsDismissed(e)
        guard let i = upsertSession(for: e) else { return nil }
        sessions[i].state = .needsInput
        sessions[i].lastActivity = Date()
        sessions[i].detail = snippet(e.questionText)
        sessions[i].full = full([e.questionText])
        return sessions[i]
    }

    /// Registers a blocking permission request. Returns its id so it can be cancelled.
    @discardableResult
    func addPermission(_ e: HookEvent, canHandBack: Bool = false, release: @escaping () -> Void = {},
                       allowAlways: (() -> Void)? = nil, decide: @escaping (Bool) -> Void) -> UUID? {
        _ = handledAsDismissed(e)
        guard let i = upsertSession(for: e) else { return nil }
        let session = sessions[i]
        sessions[i].state = .needsInput
        let plan = e.toolName == "ExitPlanMode"
        sessions[i].detail = e.asksUser ? snippet(e.questionText) : "Wants to use \(e.toolName ?? "a tool")"
        sessions[i].full = full(e.asksUser ? [e.questionText] : [sessions[i].detail, e.fullCommand])
        sessions[i].lastActivity = Date()
        let req = AttentionRequest(id: UUID(), sessionID: session.id,
                                   title: e.toolSummary ?? e.toolName ?? "Permission request",
                                   detail: "\(displayName(session)) "
                                       + (plan ? "has a plan for you to review" : e.asksUser ? "has a question" : "wants to use \(e.toolName ?? "a tool")"),
                                   decide: decide, canHandBack: canHandBack, hostBundleID: session.hostBundleID, release: release,
                                   command: e.asksUser ? e.questionText : e.fullCommand, note: e.toolNote, toolName: e.toolName ?? "", toolInput: e.toolInput,
                                   preview: e.diffPreview, location: Self.location(cwd: e.cwd ?? session.cwd),
                                   alwaysSummary: allowAlways == nil ? nil : e.suggestionSummary,
                                   allowAlways: allowAlways, isQuestion: e.asksUser)
        pending.append(req)
        return req.id
    }

    /// The client went away (answered in the terminal, or Claude gave up).
    func cancelPermission(_ id: UUID) {
        guard let idx = pending.firstIndex(where: { $0.id == id }) else { return }
        let sid = pending[idx].sessionID
        pending.remove(at: idx)
        markResolved(sessionID: sid)
    }

    /// Removes pending requests that are no longer waiting on anyone: the same tool call finished,
    /// or the turn ended/restarted. Closes their hooks so nothing is left hanging.
    @discardableResult
    func dropAnsweredRequests(for e: HookEvent, sessionID: UUID) -> Int {
        var dropped: [AttentionRequest] = []
        pending.removeAll { r in
            guard r.sessionID == sessionID else { return false }
            let answered: Bool
            switch e.eventName {
            case "PostToolUse", "PostToolUseFailure":
                // Same call: identical input, or the same command/path (the completion event can carry a
                // slightly different input object than the request did).
                answered = r.toolName == (e.toolName ?? "")
                    && (r.toolInput == e.toolInput || r.isQuestion || (!r.command.isEmpty && r.command == e.fullCommand))
            case "Stop", "StopFailure", "Interrupt", "UserPromptSubmit", "SessionEnd":
                answered = true
            default:
                answered = false
            }
            if answered { dropped.append(r) }
            return answered
        }
        dropped.forEach { $0.release() }
        return dropped.count
    }

    /// "folder · branch" for a working directory.
    static func location(cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: cwd).lastPathComponent
        guard let branch = GitInfo.branch(forDirectory: cwd) else { return folder }
        return "\(folder) · \(branch)"
    }

    /// Hands a pending request back to the app's own prompt.
    func release(id: UUID) {
        guard let idx = pending.firstIndex(where: { $0.id == id }), pending[idx].canHandBack else { return }
        let req = pending.remove(at: idx)
        req.release()
        markResolved(sessionID: req.sessionID)
    }

    /// How long a finished session stays in the card after its process has gone.
    static let keepFinished: TimeInterval = 30 * 60

    /// The session's process is gone. Apps like T3 Code close it a couple of minutes after each reply, though
    /// the conversation is still open there, so a finished one stays as "Done" for `keepFinished`. Returns
    /// false when it should be removed instead: it was in a terminal (you exited it), it belongs to no app
    /// (a scheduled job), or it hadn't finished a turn.
    private func endSession(at i: Int, now: Date = Date()) -> Bool {
        let s = sessions[i]
        guard s.state == .done, s.meta?.tty == nil, s.hostBundleID != nil else { return false }
        sessions[i].endedAt = now
        sessions[i].turnStartedAt = nil
        // Its process ids can be reused by something else; the host app's are still good for jumping to it.
        sessions[i].meta?.chain?.removeAll { $0.name == "claude" }
        return true
    }

    /// Drops sessions whose agent process has exited (crash, kill -9: no SessionEnd), finished ones
    /// that have been kept long enough, and long-silent sessions we can't check.
    func pruneDead(isAlive: (Int) -> Bool, now: Date = Date(), maxIdle: TimeInterval = 12 * 3600) {
        for i in sessions.indices where sessions[i].endedAt == nil && !sessions[i].agentPIDs.isEmpty
            && !sessions[i].agentPIDs.contains(where: isAlive) { _ = endSession(at: i, now: now) }
        func isDead(_ s: Session) -> Bool {
            if let ended = s.endedAt { return now.timeIntervalSince(ended) >= Self.keepFinished }
            if !s.agentPIDs.isEmpty { return !s.agentPIDs.contains(where: isAlive) }
            return now.timeIntervalSince(s.lastActivity) > maxIdle
        }
        dismissed.removeAll(where: isDead)
        let dead = sessions.filter(isDead)
        guard !dead.isEmpty else { return }
        let ids = Set(dead.map(\.id))
        pending.removeAll { ids.contains($0.sessionID) }
        sessions.removeAll { ids.contains($0.id) }
    }

    func markResolved(sessionID: UUID) {
        if let i = sessions.firstIndex(where: { $0.id == sessionID }),
           !pending.contains(where: { $0.sessionID == sessionID }) {
            sessions[i].state = .running
        }
    }
}
