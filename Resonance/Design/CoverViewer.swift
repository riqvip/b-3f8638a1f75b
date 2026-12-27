import SwiftUI
import UIKit

/// A cover to show large (web `artworkView`).
nonisolated struct CoverImage: Equatable, Sendable {
    var path: String
    var title: String
    /// Where it is on the page (screen points): it grows from there and goes back to it.
    var from: CGRect
    /// The size the page loaded it in, so it's there from the first frame.
    var pixels: Int
}

/// Where a view is on the screen, kept without redrawing the page on every scrolled point.
final class ScreenPlace { var frame: CGRect = .zero }

/// A cover as wide as the screen, on top of the page, which goes grey behind it (web
/// `ArtworkViewer`). Pinch to look at the details; a tap or a swipe down closes it.
struct CoverViewer: View {
    let cover: CoverImage
    let closed: () -> Void
    @State private var image: UIImage?
    @State private var dragged: CGFloat = 0
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(cover: CoverImage, closed: @escaping () -> Void) {
        self.cover = cover
        self.closed = closed
        _image = State(initialValue: ImageLoader.shared.cached("\(cover.path)#\(cover.pixels)"))
    }

    var body: some View {
        GeometryReader { geo in
            let screen = geo.frame(in: .global)
            // On the page: the cover's own place and size there. Without motion it only fades.
            let away = !open && !reduceMotion && cover.from.width > 0
            let scale = away ? cover.from.width / max(1, screen.width) : 1
            let corner = open ? 0 : CollectionStyle.coverCorner / scale
            ZStack {
                Color.black.opacity(open ? 0.7 * Double(1 - min(1, dragged / 420)) : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                ZStack {
                    // The shadow it has on the page, gone once it's large.
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(.black)
                        .frame(width: screen.width, height: screen.width * (image.map { $0.size.height / max(1, $0.size.width) } ?? 1))
                        .shadow(color: .black.opacity(0.35), radius: 18 / scale, y: 8 / scale)
                        .opacity(open ? 0 : 1)
                    if let image {
                        ZoomableImage(image: image, corner: corner, close: close, dragged: drag)
                    } else {
                        // Until the big version is here, and for covers that are drawn.
                        ArtworkView(path: cover.path, size: screen.width, shape: .square)
                            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                            .onTapGesture { close() }
                    }
                }
                .frame(width: screen.width, height: screen.height)
                .scaleEffect(scale)
                .offset(x: away ? cover.from.midX - screen.midX : 0,
                        y: (away ? cover.from.midY - screen.midY : 0) + dragged)
                .opacity(open || !reduceMotion ? 1 : 0)
            }
            .frame(width: screen.width, height: screen.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(open)
        .onAppear { withAnimation(.smooth(duration: 0.32)) { open = true } }
        .task {
            // The size the page has already, then the largest the server keeps.
            for pixels in [1024, 2048] {
                if let loaded = await ImageLoader.shared.load(cover.path, pixels: pixels), !Task.isCancelled { image = loaded }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cover of \(cover.title)")
        .accessibilityAddTraits(.isImage)
        .accessibilityAction(named: "Close") { close() }
        .accessibilityIdentifier("coverViewer")
    }

    /// Follows the finger down; let go early, it goes back to the middle.
    private func drag(_ y: CGFloat, _ done: Bool) {
        guard open else { return }
        if done { withAnimation(.smooth(duration: 0.24)) { dragged = 0 } } else { dragged = y }
    }

    private func close() {
        guard open else { return }
        withAnimation(.smooth(duration: 0.28), completionCriteria: .logicallyComplete) {
            open = false
            dragged = 0
        } completion: {
            closed()
        }
    }
}

/// Pinch to zoom, as in Photos: a scroll view around the picture.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    /// The picture's corners: the page's while it's there, square once it's large.
    let corner: CGFloat
    let close: () -> Void
    /// How far it's dragged down, and whether it was let go.
    let dragged: (CGFloat, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ZoomView {
        let view = ZoomView()
        view.delegate = context.coordinator
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: ZoomView, context: Context) {
        context.coordinator.parent = self
        view.show(image)
        context.animate { view.picture.layer.cornerRadius = corner }
    }

    final class ZoomView: UIScrollView {
        let picture = UIImageView()

        init() {
            super.init(frame: .zero)
            minimumZoomScale = 1
            maximumZoomScale = 6
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            backgroundColor = .clear
            picture.contentMode = .scaleAspectFit
            picture.clipsToBounds = true
            addSubview(picture)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ image: UIImage) {
            guard picture.image !== image else { return }
            picture.image = image
        }

        private var laidOut: CGSize = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != laidOut, bounds.width > 0 {
                laidOut = bounds.size
                zoomScale = 1
                let ratio = picture.image.map { $0.size.height / max(1, $0.size.width) } ?? 1
                picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, bounds.width * ratio))
                contentSize = picture.frame.size
            }
            // Kept in the middle while it's smaller than the screen.
            let y = max(0, (bounds.height - picture.frame.height) / 2)
            let x = max(0, (bounds.width - picture.frame.width) / 2)
            if contentInset.top != y || contentInset.left != x {
                contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ZoomableImage
        init(_ parent: ZoomableImage) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? ZoomView)?.picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { scrollView.setNeedsLayout() }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            // Zoomed in, it goes back to its whole size on the way.
            (tap.view as? ZoomView)?.setZoomScale(1, animated: true)
            parent.close()
        }

        /// Only a drag down on the picture at its normal size closes it; zoomed in it moves around.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer, let view = pan.view as? UIScrollView else { return true }
            let v = pan.velocity(in: view)
            return view.zoomScale <= 1.01 && v.y > abs(v.x)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === (gesture.view as? UIScrollView)?.panGestureRecognizer
        }

        @objc func panned(_ pan: UIPanGestureRecognizer) {
            // Measured on the screen: the picture itself moves with the finger.
            let y = max(0, pan.translation(in: nil).y)
            switch pan.state {
            case .changed: parent.dragged(y, false)
            case .ended where y > 110 || pan.velocity(in: nil).y > 900: parent.close()
            case .ended, .cancelled: parent.dragged(0, true)
            default: break
            }
        }
    }
}
