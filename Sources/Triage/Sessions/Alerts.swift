import AppKit
import UserNotifications
import TriageCore

/// Something worth telling you about when you aren't looking.
struct SessionAlert: Equatable {
    enum Kind: String { case needsYou, finished, failed }
    var kind: Kind
    var sessionID: UUID
    var title: String
    var body: String
}

enum AlertPolicy {
    /// Shorter turns than this don't announce that they finished: you are most likely still there.
    static let shortTurn: TimeInterval = 30

    /// What an event is worth announcing, from the session before and after it. Pure, so it can be tested.
    static func alert(for e: HookEvent, before: Session?, after: Session?, name: String, now: Date = Date()) -> SessionAlert? {
        // A session with no app behind it is a scheduled job: nobody is waiting for it.
        guard let after, after.hostBundleID != nil else { return nil }
        if after.state == .needsInput, before?.state != .needsInput {
            return .init(kind: .needsYou, sessionID: after.id, title: "\(name) needs you", body: after.detail)
        }
        guard after.state == .done, let before, before.state == .running || before.state == .needsInput else { return nil }
        switch e.eventName {
        case "StopFailure":
            return .init(kind: .failed, sessionID: after.id, title: "\(name) stopped with an error", body: after.detail)
        case "Stop":
            guard let start = before.turnStartedAt, now.timeIntervalSince(start) >= shortTurn else { return nil }
            return .init(kind: .finished, sessionID: after.id, title: "\(name) finished", body: after.detail)
        default:
            return nil          // you interrupted it yourself, or it isn't the end of a turn
        }
    }

    static func wanted(_ kind: SessionAlert.Kind, needsYou: Bool, finished: Bool, skipFront: Bool,
                       host: String?, frontmost: String?) -> Bool {
        guard kind == .needsYou ? needsYou : finished else { return false }
        return !(skipFront && host != nil && host == frontmost)
    }
}

/// Posts alerts as macOS notifications. Clicking one opens the session.
@MainActor
final class AlertCenter: NSObject, UNUserNotificationCenterDelegate {
    enum Access { case unknown, allowed, denied }

    /// Called with the session and the kind of alert that was clicked.
    var onOpen: (UUID, SessionAlert.Kind) -> Void = { _, _ in }
    private var shown = Set<UUID>()

    /// Notifications need an app bundle; there is none under `swift run` and in tests.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    private static func on(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    func start() {
        guard let center = Self.center else { return }
        center.delegate = self
        guard Self.on(Pref.alertNeedsYou) || Self.on(Pref.alertFinished) else { return }
        Self.requestAccess()
    }

    /// Shows the system's prompt the first time; does nothing once it has been answered.
    static func requestAccess() {
        center?.requestAuthorization(options: [.alert, .sound]) { ok, error in
            TriageLog.write("notifications allowed: \(ok)\(error.map { " (\($0.localizedDescription))" } ?? "")")
        }
    }

    static func access() async -> Access {
        guard let center else { return .unknown }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return .allowed
        case .denied: return .denied
        default: return .unknown
        }
    }

    func post(_ a: SessionAlert, host: String?) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard AlertPolicy.wanted(a.kind, needsYou: Self.on(Pref.alertNeedsYou), finished: Self.on(Pref.alertFinished),
                                 skipFront: Self.on(Pref.alertSkipFront), host: host, frontmost: front) else { return }
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.body = a.body
        content.userInfo = ["session": a.sessionID.uuidString, "kind": a.kind.rawValue]
        if Self.on(Pref.alertSound) { content.sound = .default }
        // One per session: a newer alert replaces the old one.
        Self.center?.add(UNNotificationRequest(identifier: a.sessionID.uuidString, content: content, trigger: nil)) { [kind = a.kind.rawValue] error in
            TriageLog.write("alert: \(kind)\(error.map { " failed: \($0.localizedDescription)" } ?? "")")
        }
        shown.insert(a.sessionID)
    }

    /// The session moved on, so its alert is out of date.
    func withdraw(_ id: UUID) {
        guard shown.remove(id) != nil else { return }
        Self.center?.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let id = (info["session"] as? String).flatMap(UUID.init(uuidString:)),
              let kind = (info["kind"] as? String).flatMap(SessionAlert.Kind.init(rawValue:)) else { return }
        await MainActor.run { onOpen(id, kind) }
    }
}
