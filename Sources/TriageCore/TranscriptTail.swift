import Foundation

/// How a turn ended.
public enum TurnEnding: Equatable, Sendable { case finished, interrupted, failed }

/// Reads the end of a Claude Code transcript for a turn that stopped without a hook saying so: an older
/// Claude Code has no `Interrupt` event, and a hook doesn't run in every case.
public enum TranscriptTail {
    private static let window: UInt64 = 256 * 1024

    public static func ending(path: String, since start: Date?) -> TurnEnding? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd() else { return nil }
        try? h.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? h.readToEnd() else { return nil }
        return ending(tail: data, since: start)
    }

    /// Looks at the last message of the main conversation only: anything after an interruption (a new
    /// prompt, a reply) means the session moved on.
    static func ending(tail: Data, since start: Date?) -> TurnEnding? {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let type = o["type"] as? String, type == "user" || type == "assistant",
                  o["isSidechain"] as? Bool != true else { continue }
            if let start, let at = (o["timestamp"] as? String).flatMap(date), at < start { return nil }
            if type == "assistant" { return o["isApiErrorMessage"] as? Bool == true ? .failed : nil }
            return text(o).hasPrefix("[Request interrupted by user") ? .interrupted : nil
        }
        return nil
    }

    private static func text(_ o: [String: Any]) -> String {
        let content = (o["message"] as? [String: Any])?["content"]
        if let s = content as? String { return s }
        return (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.first ?? ""
    }

    private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
