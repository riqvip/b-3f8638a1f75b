import SwiftUI
import UIKit

/// Small bars that move while music plays. iOS's own animation service moves them, not the app: they
/// can go on for hours on a page nobody scrolls, or behind the player, without the app drawing a
/// single picture for them.
struct MovingBars: UIViewRepresentable {
    struct Bar: Equatable {
        /// Shares of the full height, one after another, evenly spread over `seconds`, again and again.
        var heights: [Double]
        var seconds: Double
    }

    /// The tiles on Home: three bars going up and down against each other.
    static let tile: [Bar] = [swinging(from: 0.5, to: 0.8), swinging(from: 1, to: 0.5), swinging(from: 0.6, to: 1)]

    /// There and back again, slower at both ends.
    private static func swinging(from first: Double, to second: Double) -> Bar {
        let heights: [Double] = (0...30).map { (step: Int) -> Double in
            let turn: Double = 2 * Double.pi * Double(step) / 30
            let share: Double = (1 - cos(turn)) / 2
            return first + (second - first) * share
        }
        return Bar(heights: heights, seconds: 0.9)
    }

    let playing: Bool
    let color: Color
    let bars: [Bar]
    let width: CGFloat
    let gap: CGFloat
    // The accent is read when something is drawn, and these draw nothing themselves.
    @AppStorage("accentColor") private var accent = ""
    @AppStorage("accentMode") private var accentMode = ""
    @AppStorage("accentSongColor") private var accentOfSong = ""

    init(playing: Bool, color: Color = Theme.accent, bars: [Bar], width: CGFloat, gap: CGFloat) {
        (self.playing, self.color, self.bars, self.width, self.gap) = (playing, color, bars, width, gap)
    }

    func makeUIView(context: Context) -> BarsView { BarsView() }

    func updateUIView(_ view: BarsView, context: Context) {
        _ = (accent, accentMode, accentOfSong)
        view.show(bars, width: width, gap: gap, color: UIColor(color), playing: playing)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BarsView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class BarsView: UIView {
        private var bars: [Bar] = []
        private var shapes: [CALayer] = []
        private var width: CGFloat = 2
        private var gap: CGFloat = 2
        private var playing = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: BarsView, _: UITraitCollection) in view.paint() }
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        private var color: UIColor = .white

        func show(_ bars: [Bar], width: CGFloat, gap: CGFloat, color: UIColor, playing: Bool) {
            self.color = color
            if bars != self.bars || width != self.width || gap != self.gap {
                (self.bars, self.width, self.gap) = (bars, width, gap)
                shapes.forEach { $0.removeFromSuperlayer() }
                shapes = bars.map { _ in
                    let shape = CALayer()
                    // They grow from the bottom.
                    shape.anchorPoint = CGPoint(x: 0.5, y: 1)
                    shape.cornerRadius = width / 2.5
                    layer.addSublayer(shape)
                    return shape
                }
                place()
                start()
            }
            paint()
            guard playing != self.playing else { return }
            self.playing = playing
            playing ? go() : freeze()
        }

        private func paint() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for shape in shapes { shape.backgroundColor = color.resolvedColor(with: traitCollection).cgColor }
            CATransaction.commit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            place()
            start()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // iOS drops animations of a view that leaves the screen.
            if window != nil { start() }
        }

        private func place() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, shape) in shapes.enumerated() {
                let tall = bounds.height * (bars[i].heights.first ?? 1)
                shape.bounds = CGRect(x: 0, y: 0, width: width, height: tall)
                shape.position = CGPoint(x: CGFloat(i) * (width + gap) + width / 2, y: bounds.height)
            }
            CATransaction.commit()
        }

        private func start() {
            guard bounds.height > 0 else { return }
            for (shape, bar) in zip(shapes, bars) where bar.seconds > 0 {
                let move = CAKeyframeAnimation(keyPath: "bounds.size.height")
                move.values = bar.heights.map { $0 * bounds.height }
                move.duration = bar.seconds
                move.repeatCount = .infinity
                // Goes on after the app was in the background.
                move.isRemovedOnCompletion = false
                // Little bars don't need 120 pictures a second.
                move.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                shape.add(move, forKey: "move")
            }
            if !playing { freeze() }
        }

        /// Stops them where they are, as the web does.
        private func freeze() {
            guard layer.speed != 0 else { return }
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = now
        }

        private func go() {
            guard layer.speed == 0 else { return }
            let stopped = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - stopped
        }
    }
}
