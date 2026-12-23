import SwiftUI
import AppKit

/// What an opened row shows, with its height worked out up front: the card's window is sized from the model.
struct RowDetails: Equatable {
    var message: String
    var prompt: String?
    var place: String?

    static let maxMessageHeight: CGFloat = 160
    static let gap: CGFloat = 8, bottom: CGFloat = 12
    static let maxPromptLines = 3
    static let fontSize: CGFloat = 11

    init(_ s: Session) {
        message = Self.plain(s.full ?? s.detail)
        if message.isEmpty { message = s.state.label }
        prompt = s.prompt
        let path = s.cwd.map { ($0 as NSString).abbreviatingWithTildeInPath }
        place = path.map { p in s.branch.map { "\(p) · \($0)" } ?? p }
    }

    /// The text without its Markdown marks (bold, code, links); line breaks stay.
    static func plain(_ s: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options)).map { String($0.characters) } ?? s
    }

    /// SwiftUI's line height at this size is a little more than AppKit's, so count lines and use its own.
    private static let line: CGFloat = 14
    private static func textHeight(_ s: String, width: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize)
        func measured(_ t: String) -> CGFloat {
            (t as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        }
        return max((measured(s) / measured("X")).rounded(), 1) * line
    }

    func fullMessageHeight(width: CGFloat) -> CGFloat { Self.textHeight(message, width: width) }
    func messageHeight(width: CGFloat) -> CGFloat { min(fullMessageHeight(width: width), Self.maxMessageHeight) }
    func promptHeight(width: CGFloat) -> CGFloat {
        prompt.map { min(Self.textHeight("You: " + $0, width: width), Self.line * CGFloat(Self.maxPromptLines)) } ?? 0
    }
    func height(width: CGFloat) -> CGFloat {
        messageHeight(width: width) + (prompt == nil ? 0 : Self.gap + promptHeight(width: width))
            + (place == nil ? 0 : Self.gap + Self.line) + Self.bottom
    }

    /// Text width under a row's name, in a column of the side-by-side card or in the single column.
    @MainActor static func width(compact: Bool) -> CGFloat {
        compact ? (IslandModel.expandedWidthTwoColumns - 16 - 6) / 2 - leading(compact: true) - 14
            : IslandModel.expandedWidth - leading(compact: false) - 24
    }
    static func leading(compact: Bool) -> CGFloat { compact ? 12 + 24 + 10 : 22 + 24 + 12 }
}

struct RowDetailsView: View {
    let details: RowDetails
    let compact: Bool

    var body: some View {
        let width = RowDetails.width(compact: compact)
        let scrolls = details.fullMessageHeight(width: width) > RowDetails.maxMessageHeight
        VStack(alignment: .leading, spacing: RowDetails.gap) {
            Group {
                if scrolls { ScrollView { message(width) } } else { message(width) }
            }
            .frame(width: width, height: details.messageHeight(width: width), alignment: .topLeading)
            if let prompt = details.prompt {
                (Text("You: ").foregroundStyle(.white.opacity(0.4)) + Text(prompt).foregroundStyle(.white.opacity(0.65)))
                    .lineLimit(RowDetails.maxPromptLines)
                    .frame(width: width, height: details.promptHeight(width: width), alignment: .topLeading)
            }
            if let place = details.place {
                Text(place).foregroundStyle(.white.opacity(0.4)).lineLimit(1).truncationMode(.middle)
                    .frame(width: width, alignment: .leading)
            }
        }
        .font(.system(size: RowDetails.fontSize))
        .padding(.leading, RowDetails.leading(compact: compact))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: details.height(width: width), alignment: .top)
    }

    private func message(_ width: CGFloat) -> some View {
        Text(details.message).foregroundStyle(.white.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
    }
}
