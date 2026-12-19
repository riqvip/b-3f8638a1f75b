import SwiftUI

/// What the Library date scrubber needs to label one row.
nonisolated struct LibraryScrubItem: Equatable, Sendable {
    var name: String
    var creator: String = ""
    var lastPlayedAt: String? = nil
    var addedAt: String? = nil
}

/// The date scrubber's bubble label, following the current Library sort. Pure so the four
/// sorts can be unit-tested without a scroll view.
nonisolated enum LibraryScrubber {
    /// The label for `item` under `sort` (`recents`, `added`, `alpha`, `creator`, `custom`).
    static func label(sort: String, item: LibraryScrubItem, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        switch sort {
        case "alpha":
            return initial(item.name)
        case "creator":
            return initial(item.creator.isEmpty ? item.name : item.creator)
        case "added":
            // Liked songs, local files and clips only carry last-played in the API.
            return monthYear(item.addedAt, locale: locale, timeZone: timeZone)
                ?? monthYear(item.lastPlayedAt, locale: locale, timeZone: timeZone)
        default:
            // Recents and Custom order show when it was last played, or added if never played.
            return monthYear(item.lastPlayedAt, locale: locale, timeZone: timeZone)
                ?? monthYear(item.addedAt, locale: locale, timeZone: timeZone)
        }
    }

    /// "Dec 2026" from an ISO timestamp; nil when missing or unreadable.
    static func monthYear(_ iso: String?, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = Format.iso.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMM yyyy")
        return formatter.string(from: date)
    }

    /// The first letter, uppercased; digits and symbols become "#" as on the iOS library.
    static func initial(_ text: String) -> String {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first else { return "#" }
        return first.isLetter ? String(first).uppercased() : "#"
    }
}

/// Geometry of the Library scroll view, kept small so the scrubber can map the thumb to the
/// list's scroll range without touching UIKit.
nonisolated struct LibraryScrollMetrics: Equatable, Sendable {
    var offsetY: CGFloat = 0
    var contentHeight: CGFloat = 0
    var containerHeight: CGFloat = 0
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0

    init() {}

    init(_ geometry: ScrollGeometry) {
        offsetY = geometry.contentOffset.y
        contentHeight = geometry.contentSize.height
        containerHeight = geometry.containerSize.height
        topInset = geometry.contentInsets.top
        bottomInset = geometry.contentInsets.bottom
    }

    var maxOffset: CGFloat {
        max(0, contentHeight + topInset + bottomInset - containerHeight)
    }

    var canScroll: Bool { maxOffset > 4 }

    /// 0 at the top, 1 at the bottom.
    var progress: CGFloat {
        guard maxOffset > 0 else { return 0 }
        // With a pinned top inset the resting offset is -topInset.
        return min(1, max(0, (offsetY + topInset) / maxOffset))
    }
}
