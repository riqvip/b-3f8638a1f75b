import SwiftUI
import UIKit

/// Swiping a song, as the mobile web does it (web `swipe.ts`): right adds it to the queue, left
/// removes it. The row follows the finger exactly; past the line it ticks and is armed, and
/// letting go then does it. Moving back before the line and letting go does nothing.
nonisolated enum RowSwipe {
    /// How far to pull before letting go acts: about a fifth of the phone's width.
    static let arm: CGFloat = 80
    /// Touches this close to the left edge belong to swipe-back.
    static let edge: CGFloat = 28
    static let addSymbol = "text.append"
    static let removeSymbol = "trash"

    /// The distance the row moves for a finger that went `x`: nothing towards a side with no action.
    static func travel(_ x: CGFloat, add: Bool, remove: Bool) -> CGFloat {
        if x > 0 { return add ? x : 0 }
        return remove ? x : 0
    }

    static func armed(_ x: CGFloat) -> Bool { abs(x) >= arm }
}

/// Lets a sideways pan start only once the finger clearly moves sideways, so lists still scroll,
/// and makes the list and the full-width swipe-back wait for that decision.
final class RowSwipeGate: NSObject, UIGestureRecognizerDelegate {
    var add = false
    var remove = false
    /// The part at the row's end that has its own drag (the queue's reorder handle).
    var handle: CGFloat = 0

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.location(in: nil).x > RowSwipe.edge else { return false }
        guard handle > 0, let row = gesture.view else { return true }
        return touch.location(in: row).x < row.bounds.width - handle
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer else { return false }
        let v = pan.velocity(in: pan.view)
        guard abs(v.x) > abs(v.y) else { return false }
        return v.x > 0 ? add : remove
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer
    }
}

/// A sideways pan for SwiftUI views inside a scrolling page. SwiftUI's own drag gesture keeps
/// the page from scrolling when the finger starts on the view.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Whether it moves to the right, and to the left.
    let right: Bool
    let left: Bool
    let changed: (CGFloat) -> Void
    /// `speed` in points a second.
    let ended: (_ x: CGFloat, _ speed: CGFloat, _ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> RowSwipeGate { RowSwipeGate() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.add = right
        context.coordinator.remove = left
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.add = right
        context.coordinator.remove = left
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x, false)
        case .cancelled, .failed: ended(0, 0, true)
        default: break
        }
    }
}

private struct SwipeRowModifier: ViewModifier {
    let add: (() -> Void)?
    let remove: (() -> Void)?
    /// What the left side does, for VoiceOver, and its picture.
    let removeLabel: String
    let removeSymbol: String
    @State private var dx: CGFloat = 0
    @State private var armed = false

    func body(content: Content) -> some View {
        content
            .offset(x: dx)
            .background(alignment: dx >= 0 ? .leading : .trailing) { behind }
            .clipped()
            .gesture(SidewaysPan(right: add != nil, left: remove != nil, changed: move) { x, _, cancelled in end(x, cancelled) })
            .accessibilityActions {
                if let add { Button("Add to queue", action: add) }
                if let remove { Button(removeLabel, action: remove) }
            }
    }

    /// Only the part the row has uncovered is coloured, so rows need no background of their own.
    @ViewBuilder private var behind: some View {
        if dx != 0 {
            let adding = dx > 0
            Rectangle()
                .fill(adding ? Theme.accent : Theme.danger)
                .frame(width: abs(dx))
                .overlay(alignment: adding ? .leading : .trailing) {
                    Image(systemName: adding ? RowSwipe.addSymbol : removeSymbol)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(adding ? Color.black : Color.white)
                        .scaleEffect(armed ? 1.1 : 0.8)
                        .opacity(armed ? 1 : 0.7)
                        .animation(.easeOut(duration: 0.12), value: armed)
                        .padding(.horizontal, 24)
                        .fixedSize()
                }
                .clipped()
                .accessibilityHidden(true)
        }
    }

    private func move(_ x: CGFloat) {
        dx = RowSwipe.travel(x, add: add != nil, remove: remove != nil)
        let now = RowSwipe.armed(dx)
        if now != armed {
            armed = now
            if now { Haptics.tap() }
        }
    }

    private func end(_ x: CGFloat, _ cancelled: Bool) {
        let at = RowSwipe.travel(x, add: add != nil, remove: remove != nil)
        let acts = !cancelled && RowSwipe.armed(at)
        armed = false
        if acts, at < 0, let remove {
            // The row carries on off the side, then goes.
            withAnimation(.easeOut(duration: 0.16)) { dx = -UIScreen.main.bounds.width } completion: {
                remove()
                // A row that stays (the song couldn't be removed) comes back.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    withAnimation(.easeOut(duration: 0.16)) { dx = 0 }
                }
            }
            return
        }
        withAnimation(.easeOut(duration: 0.18)) { dx = 0 }
        if acts, at > 0 { add?() }
    }
}

extension View {
    /// Swipe right to add to the queue, left to remove; `nil` turns a side off.
    func swipeRow(add: (() -> Void)?, remove: (() -> Void)? = nil) -> some View {
        modifier(SwipeRowModifier(add: add, remove: remove, removeLabel: "Remove", removeSymbol: RowSwipe.removeSymbol))
    }

    /// Swipe left to take a row out of a list that only tells something: nothing is deleted.
    func swipeToClear(_ clear: (() -> Void)?) -> some View {
        modifier(SwipeRowModifier(add: nil, remove: clear, removeLabel: "Clear", removeSymbol: "xmark"))
    }
}

/// How far a queue row is pulled aside.
@Observable final class RowPull { var x: CGFloat = 0 }

/// The song in a queue row, moved from inside: SwiftUI draws it straight into the cell, where
/// moving UIKit's views around it leaves it behind.
struct PulledRow<Row: View>: View {
    let pull: RowPull
    @ViewBuilder let row: Row

    var body: some View { row.offset(x: pull.x) }
}

/// The same swipe for a UIKit list cell (the queue), moving everything in it: the song
/// (`PulledRow`) and the reorder handle.
final class SwipeCell: UICollectionViewListCell {
    let pull = RowPull()
    var onAdd: (() -> Void)? { didSet { gate.add = onAdd != nil } }
    var onRemove: (() -> Void)? { didSet { gate.remove = onRemove != nil } }
    private let gate = RowSwipeGate()
    private let behind = UIView()
    private let icon = UIImageView()
    private var armed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        gate.handle = 56
        behind.clipsToBounds = true
        behind.isHidden = true
        behind.isAccessibilityElement = false
        icon.contentMode = .center
        icon.frame.size = CGSize(width: 28, height: 28)
        behind.addSubview(icon)
        insertSubview(behind, at: 0)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = gate
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func prepareForReuse() {
        super.prepareForReuse()
        place(0)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let x = RowSwipe.travel(pan.translation(in: self).x, add: onAdd != nil, remove: onRemove != nil)
        switch pan.state {
        case .began, .changed:
            place(x)
            let now = RowSwipe.armed(x)
            if now != armed {
                armed = now
                if now { Haptics.tap() }
                UIView.animate(withDuration: 0.12) { self.drawIcon() }
            }
        case .ended where RowSwipe.armed(x):
            if x > 0 {
                slide(to: 0)
                onAdd?()
            } else {
                // The row carries on off the side, then goes.
                let remove = onRemove
                slide(to: -bounds.width) { [weak self] in
                    remove?()
                    // A row that stays (another device refused) comes back.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        self?.slide(to: 0)
                    }
                }
            }
        default: slide(to: 0)
        }
    }

    private func slide(to x: CGFloat, then done: (() -> Void)? = nil) {
        armed = false
        withAnimation(.easeOut(duration: 0.17)) { pull.x = x }
        UIView.animate(withDuration: 0.17, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.move(x)
        } completion: { _ in
            if x == 0 { self.behind.isHidden = true }
            done?()
        }
    }

    private func place(_ x: CGFloat) {
        pull.x = x
        move(x)
    }

    /// The handle next to the song, and the colour behind the row.
    private func move(_ x: CGFloat) {
        for view in subviews where view !== behind && view !== contentView {
            view.transform = CGAffineTransform(translationX: x, y: 0)
        }
        guard x != 0 else {
            behind.frame.size.width = 0
            return
        }
        let adding = x > 0
        behind.isHidden = false
        behind.backgroundColor = UIColor(adding ? Theme.accent : Theme.danger)
        icon.image = UIImage(systemName: adding ? RowSwipe.addSymbol : RowSwipe.removeSymbol,
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold))
        icon.tintColor = adding ? .black : .white
        behind.frame = CGRect(x: adding ? 0 : bounds.width + x, y: 0, width: abs(x), height: bounds.height)
        icon.center = CGPoint(x: adding ? 36 : abs(x) - 36, y: bounds.height / 2)
        drawIcon()
    }

    private func drawIcon() {
        icon.transform = armed ? CGAffineTransform(scaleX: 1.1, y: 1.1) : CGAffineTransform(scaleX: 0.8, y: 0.8)
        icon.alpha = armed ? 1 : 0.7
    }
}
