//
//  StyleGridNavigation.swift
//  TanqueStudio
//
//  Arrow-key movement through the Style Browser's grid and its preview sheet.
//  Pure functions over the grid's style keys, so the rules are testable
//  without a window.
//

import CoreGraphics

enum StyleGridNavigation {

    enum Move { case left, right, up, down }

    /// The grid's card sizing. The grid lays out this many flexible columns, so
    /// Up and Down know exactly what's above and below.
    static let minimumCardWidth: CGFloat = 170
    static let maximumCardWidth: CGFloat = 260
    static let columnSpacing: CGFloat = 14

    /// As many columns as fit at the minimum card width — the same count an
    /// adaptive grid with these sizes would choose.
    static func columnCount(forWidth width: CGFloat) -> Int {
        guard width > 0 else { return 1 }
        return max(1, Int(((width + columnSpacing) / (minimumCardWidth + columnSpacing)).rounded(.down)))
    }

    /// Where a key press moves the selection. Nothing selected (or a selection
    /// the filters now hide) starts at the first card. Never wraps: at an edge
    /// the selection stays put. Down from a card with nothing directly below it
    /// goes to the last card, if that's on a later row.
    static func move(_ move: Move, from key: String?, in keys: [String], columns: Int) -> String? {
        guard !keys.isEmpty else { return nil }
        guard let key, let index = keys.firstIndex(of: key) else { return keys.first }
        let columns = max(1, columns)
        let target: Int
        switch move {
        case .left: target = max(index - 1, 0)
        case .right: target = min(index + 1, keys.count - 1)
        case .up: target = index - columns >= 0 ? index - columns : index
        case .down:
            if index + columns < keys.count {
                target = index + columns
            } else {
                let last = keys.count - 1
                target = last / columns > index / columns ? last : index
            }
        }
        return keys[target]
    }

    /// The style before (-1) or after (+1) `key` in the sheet's sequence, or nil
    /// at the ends or when `key` isn't in it.
    static func neighbor(of key: String, in keys: [String], offset: Int) -> String? {
        guard let index = keys.firstIndex(of: key) else { return nil }
        let target = index + offset
        return keys.indices.contains(target) ? keys[target] : nil
    }
}
