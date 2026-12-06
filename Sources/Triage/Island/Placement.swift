import AppKit

/// What the user chose in Settings.
enum PlacementPreference: String, CaseIterable, Identifiable {
    /// Beside the island when the display has one, otherwise in the menu bar.
    case automatic
    case island
    case menuBar
    var id: String { rawValue }
    var label: String {
        switch self {
        case .automatic: "Automatic"
        case .island: "Beside the island"
        case .menuBar: "In the menu bar"
        }
    }
}

/// Where the pill and card actually are.
enum PillPlacement: Equatable {
    /// A floating panel beside the hardware Dynamic Island.
    case island
    /// A status item in the menu bar, with the card dropping below it.
    case menuBar
}

enum PlacementPlanner {
    /// `screenHasCutout` is about the display triage would use (the one with the island, else the main one).
    /// An explicit choice always wins, even without a cutout (the island placement then uses its
    /// synthetic pill).
    static func resolve(_ preference: PlacementPreference, screenHasCutout: Bool) -> PillPlacement {
        switch preference {
        case .island: .island
        case .menuBar: .menuBar
        case .automatic: screenHasCutout ? .island : .menuBar
        }
    }
}

enum MenuBarAnchor {
    /// Space kept between the card and the screen's side edges, and below the menu bar.
    static let edgeMargin: CGFloat = 8
    static let gap: CGFloat = 6

    /// Where the card goes, in global screen coordinates (origin bottom-left).
    /// - `button`: the status item's frame, or nil when it can't be seen (hidden by the system or by a
    ///   menu-bar manager). The card then hangs from the top right, under the menu bar, so a request
    ///   is never left without a place to appear.
    /// - `menuBarBottom`: the y of the menu bar's lower edge (`visibleFrame.maxY`).
    static func cardFrame(button: CGRect?, size: CGSize, screenFrame: CGRect, menuBarBottom: CGFloat) -> CGRect {
        let minX = screenFrame.minX + edgeMargin
        let maxX = max(screenFrame.maxX - size.width - edgeMargin, minX)
        let top: CGFloat
        let x: CGFloat
        if let button {
            top = button.minY - gap
            x = min(max(button.midX - size.width / 2, minX), maxX)
        } else {
            top = menuBarBottom - gap
            x = maxX
        }
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }
}
