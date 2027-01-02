import SwiftUI

/// One line of text that slides slowly to its end and back when it doesn't fit, as in the web
/// player (`Marquee`). An edge fades only while more text is behind it, so the first and the last
/// letter can be read. With Reduce Motion on, text that is too long ends in "…" instead.
struct SlidingText: View {
    let text: Text
    /// Starts over when this changes: another song.
    let id: String
    /// Goes on for as long as it is shown; otherwise it slides once.
    var repeats = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var room: CGFloat = 0
    @State private var length: CGFloat = 0
    @State private var atEnd = false

    static let speed: CGFloat = 32
    static let rest: Double = 1.6
    private static let fade: CGFloat = 20

    /// How far it has to go. Less than a point is rounding, not text.
    static func travel(length: CGFloat, room: CGFloat) -> CGFloat {
        room > 0 && length - room >= 1 ? length - room : 0
    }

    private var travel: CGFloat { reduceMotion ? 0 : Self.travel(length: length, room: room) }

    var body: some View {
        // The cut-off line takes the place there is; the whole one lies over it and slides.
        text.lineLimit(1)
            .opacity(travel > 0 ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .overlay(alignment: .leading) {
                text.lineLimit(1).fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { length = $0 }
                    .offset(x: atEnd ? -travel : 0)
                    .opacity(travel > 0 ? 1 : 0)
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: travel > 0 && atEnd ? Self.fade : 0)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: travel > 0 && !atEnd ? Self.fade : 0)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
            .task(id: Slide(id: id, travel: travel)) { await slide() }
    }

    private struct Slide: Equatable {
        let id: String
        let travel: CGFloat
    }

    private func slide() async {
        atEnd = false
        guard travel > 0 else { return }
        let seconds = max(0.6, Double(travel / Self.speed))
        repeat {
            for end in [true, false] {
                guard (try? await Task.sleep(for: .seconds(Self.rest))) != nil else { return }
                withAnimation(.easeInOut(duration: seconds)) { atEnd = end }
                guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
            }
        } while repeats && !Task.isCancelled
    }
}
