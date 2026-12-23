import XCTest
@testable import TriageCore

final class TranscriptTailTests: XCTestCase {
    private let prompt = #"{"type":"user","timestamp":"2026-01-01T10:00:00.000Z","message":{"content":"go"}}"#
    private let reply = #"{"type":"assistant","timestamp":"2026-01-01T10:00:05.000Z","message":{"content":[{"type":"text","text":"ok"}]}}"#
    private let stopped = #"{"type":"user","timestamp":"2026-01-01T10:00:10.000Z","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#
    private let failed = #"{"type":"assistant","timestamp":"2026-01-01T10:00:10.000Z","isApiErrorMessage":true,"message":{"content":[{"type":"text","text":"API Error"}]}}"#
    private let noise = #"{"type":"last-prompt","lastPrompt":"go"}"#

    private func ending(_ lines: String..., since: String = "2026-01-01T09:59:00Z") -> TurnEnding? {
        TranscriptTail.ending(tail: Data(lines.joined(separator: "\n").utf8), since: ISO8601DateFormatter().date(from: since))
    }

    func testEndings() {
        XCTAssertEqual(ending(prompt, reply, stopped, noise), .interrupted)
        XCTAssertEqual(ending(prompt, failed, noise), .failed)
        XCTAssertNil(ending(prompt, reply))                                              // still working, or finished: not known
        XCTAssertNil(ending(prompt, stopped, prompt))                                    // went on
        XCTAssertNil(ending(prompt, stopped, since: "2026-01-01T10:30:00Z"))              // from an earlier turn
        XCTAssertEqual(ending(prompt, stopped, reply.replacingOccurrences(of: #""type":"assistant""#, with: #""isSidechain":true,"type":"assistant""#)), .interrupted)
        XCTAssertNil(ending("{broken"))
    }
}
