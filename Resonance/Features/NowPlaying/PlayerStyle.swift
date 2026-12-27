import SwiftUI

/// Spotify-iOS measurements and small pieces shared by the player, queue, lyrics, Connect
/// sheet and mini player, so the screens stay consistent without touching the shared Theme.
enum PlayerStyle {
    static let page = Color(hex: "#121212")
    static let card = Color(hex: "#252525")
    static let sheet = Color(hex: "#1d1d1d")
    static let raised = Color(hex: "#2e2e2e")
    static let cardRadius: CGFloat = 12
    static let cardGap: CGFloat = 24
    static let cardPadding: CGFloat = 16
    static let sidePadding: CGFloat = 16
    /// Space below a sheet's drag indicator, shared by the Connect, Queue and action sheets.
    static let sheetTitleTop: CGFloat = 24
}

/// Spotify's sheet chrome: native glass while half open, solid dark once pulled up.
struct GlassSheetChrome: ViewModifier {
    @Binding var detent: PresentationDetent
    /// How solid the sheet is at its height right now, 0...1.
    @State private var solid: Double = 0

    func body(content: Content) -> some View {
        // No presentationBackground: that would replace the system's Liquid Glass sheet with a
        // flat material. Half open the sheet is the real glass; on the way up our own colour
        // comes in over it. It follows the sheet's height, not the detent, which only changes
        // once the finger lets go: until then the system's own colour, a dark green over some
        // covers, showed instead (seen on the phone, 2026-12-23).
        let screen = UIScreen.main.bounds.height
        content
            .background {
                PlayerStyle.sheet
                    .opacity(detent == .large ? 1 : solid)
                    .ignoresSafeArea()
            }
            .onGeometryChange(for: Double.self) { proxy in
                Self.solid(height: proxy.size.height, screen: screen)
            } action: { next in
                solid = next
            }
            .presentationDetents([.medium, .large], selection: $detent)
            .presentationDragIndicator(.visible)
    }

    /// Glass up to a little over half the screen, solid well before the top.
    nonisolated static func solid(height: CGFloat, screen: CGFloat) -> Double {
        guard screen > 0 else { return 0 }
        return Double(min(1, max(0, (height / screen - 0.56) / 0.16)))
    }
}

extension View {
    func glassSheet(detent: Binding<PresentationDetent>) -> some View {
        modifier(GlassSheetChrome(detent: detent))
    }
}

/// The three bouncing bars next to the playing song, moving exactly as the web's
/// (`Equalizer.svelte`): every 0.9 s from a quarter to full height, a third apart. They freeze
/// when paused.
struct EqualizerBars: View {
    var playing = true
    var color: Color = Theme.accent
    var height: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Drawn on a canvas, so moving every frame lays nothing out.
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !playing || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                for i in 0..<3 {
                    let tall = size.height * (reduceMotion ? [0.6, 1, 0.6][i] : Self.scale(i, at: t))
                    let bar = CGRect(x: CGFloat(i) * 4.5, y: size.height - tall, width: 2.5, height: tall)
                    canvas.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(color))
                }
            }
        }
        .frame(width: 11.5, height: height)
        .accessibilityHidden(true)
    }

    /// Bar `i`'s share of the full height at a time in seconds.
    nonisolated static func scale(_ i: Int, at t: TimeInterval) -> Double {
        let phase = ((t + 0.3 * Double(i)) / 0.9).truncatingRemainder(dividingBy: 1)
        return 0.25 + 0.75 * (1 - cos(2 * .pi * phase)) / 2
    }
}

/// Spotify's outlined capsule button (Follow / Following).
struct OutlinePillButton: View {
    let title: String
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The thin playback line used by the player's compact header and the mini player.
struct ProgressLine: View {
    let progress: Double
    var trackColor: Color = Color.white.opacity(0.22)
    var fillColor: Color = Theme.text
    var height: CGFloat = 2.5

    var body: some View {
        GeometryReader { geo in
            let clamped = min(1, max(0, progress.isFinite ? progress : 0))
            ZStack(alignment: .leading) {
                Capsule().fill(trackColor)
                Capsule().fill(fillColor).frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A bare, Spotify-like slider: thin capsule track, round knob, drag anywhere on it.
struct ThinSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var trackHeight: CGFloat = 4
    var knobSize: CGFloat = 10
    var fill: Color = Theme.text
    var track: Color = Color.white.opacity(0.2)
    var label: String = "Position"
    var hitHeight: CGFloat = 28
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let usable = max(width - knobSize, 1)
            let span = max(range.upperBound - range.lowerBound, 0.0001)
            let fraction = min(1, max(0, (value - range.lowerBound) / span))
            ZStack(alignment: .leading) {
                Capsule().fill(track).frame(height: trackHeight)
                Capsule().fill(fill)
                    .frame(width: max(trackHeight, usable * fraction + knobSize / 2), height: trackHeight)
                Circle().fill(fill)
                    .frame(width: knobSize, height: knobSize)
                    .offset(x: usable * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        value = valueFor(v.location.x, usable: usable, span: span)
                    }
                    .onEnded { v in
                        value = valueFor(v.location.x, usable: usable, span: span)
                        if dragging {
                            dragging = false
                            onEditingChanged(false)
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(Format.time(value))
            .accessibilityAdjustableAction { direction in
                let step = max(1, span / 100)
                switch direction {
                case .increment: value = min(range.upperBound, value + step)
                case .decrement: value = max(range.lowerBound, value - step)
                @unknown default: break
                }
            }
        }
        .frame(height: max(knobSize, hitHeight))
    }

    private func valueFor(_ x: CGFloat, usable: CGFloat, span: Double) -> Double {
        let clamped = min(max(x - knobSize / 2, 0), usable)
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + Double(clamped / usable) * span))
    }
}

/// Spotify's 64 pt round white transport button.
struct PlayerPlayButton: View {
    let playing: Bool
    var buffering = false
    var size: CGFloat = 64
    var identifier: String = "nowPlayingPlayPause"
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                Circle().fill(Theme.text)
                if buffering {
                    ProgressView().controlSize(.small).tint(Theme.bg)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.38, weight: .bold))
                        .foregroundStyle(Theme.bg)
                        .offset(x: playing ? 0 : size * 0.03)
                        .contentTransition(.identity)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .transaction { $0.disablesAnimations = true }
        .accessibilityLabel(playing ? "Pause" : "Play")
        .accessibilityIdentifier(identifier)
    }
}

/// The song's device icon: an iPhone for this phone, the device's own symbol otherwise.
func playerDeviceSymbol(_ now: Playback) -> String {
    if let remote = now.remote { return remote.device.symbol }
    return "iphone"
}

/// The line shown on the player's device button: the device's name, or "Last played on …".
func playerDeviceName(_ now: Playback) -> String {
    if let remote = now.remote { return now.isAsleep ? DevicePresence.lastPlayedLine(remote.device.name) : remote.device.name }
    return "This iPhone"
}

/// Spotify's queue glyph: three lines, the last one shorter.
struct QueueGlyph: View {
    var color: Color = Theme.text
    var body: some View {
        VStack(alignment: .leading, spacing: 3.2) {
            Capsule().fill(color).frame(width: 16, height: 1.8)
            Capsule().fill(color).frame(width: 16, height: 1.8)
            Capsule().fill(color).frame(width: 10.5, height: 1.8)
        }
        .frame(width: 16, height: 13, alignment: .leading)
    }
}
