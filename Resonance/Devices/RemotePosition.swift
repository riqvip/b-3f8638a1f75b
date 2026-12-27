import Foundation

/// Where another device's song is, as shown here (like the web's `remote-position.ts`). It
/// reports its position only every few seconds, so the bar runs on by itself in between.
nonisolated struct PositionAnchor: Hashable, Sendable {
    /// The position shown at `at`.
    var ms: Double
    var at: Date
    var playing: Bool
    /// The song it belongs to.
    var song: String

    func ms(at now: Date) -> Double { playing ? ms + max(0, now.timeIntervalSince(at) * 1000) : ms }

    /// The same spot from now on, playing or paused.
    func turned(playing: Bool, now: Date) -> PositionAnchor {
        PositionAnchor(ms: ms(at: now), at: now, playing: playing, song: song)
    }

    /// What to show after a report: the position it gives, except that one less than half a
    /// second behind what's shown is only late, and never moves the bar back.
    static func next(_ prev: PositionAnchor?, _ report: PositionAnchor, now: Date) -> PositionAnchor {
        var next = report.turned(playing: report.playing, now: now)
        if let prev, prev.song == report.song {
            let shown = prev.ms(at: now)
            if shown > next.ms, shown - next.ms <= 500 { next.ms = shown }
        }
        return next
    }
}
