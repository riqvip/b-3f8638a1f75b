import SwiftUI

/// The player above the tab bar: tap to open Now playing. Its card takes a dark shade of the
/// artwork's colour; line one is title · artist, line two is the device in green, and a thin
/// progress line sits at the bottom edge.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var model
    /// True in the Liquid Glass tab bar's accessory, whose capsule is the system's glass.
    var glass = false
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        let now = Playback(model: model)
        let track = now.track
        // In the system accessory the capsule is the system's own glass: no card colour of ours
        // on top, more room at the rounded ends, and only play/pause when it shrinks inline.
        let inline = glass && placement == .inline
        ZStack(alignment: .bottom) {
            if !glass {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(cardColor(track))
            }
            if let track {
                HStack(spacing: glass ? 10 : 8) {
                    ArtworkView(path: track.artworkUrl, size: glass ? 34 : 40, shape: .rounded)
                    VStack(alignment: .leading, spacing: 1) {
                        (Text(track.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Theme.text) +
                         Text(track.artistLine.isEmpty ? "" : " · \(track.artistLine)")
                            .font(.system(size: 15))
                            .foregroundColor(Theme.text2))
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Image(systemName: playerDeviceSymbol(now))
                                .font(.system(size: 12, weight: .semibold))
                            Text(playerDeviceName(now))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.accent)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 0) {
                        if !inline {
                        Button {
                            Haptics.tap()
                            model.showDevices = true
                        } label: {
                            Image(systemName: playerDeviceSymbol(now))
                                .font(.system(size: 20, weight: .regular))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Devices")
                        SaveButton(track: track, size: 22)
                            .frame(width: 44, height: 44)
                        }
                        Button {
                            Haptics.tap()
                            now.toggle()
                        } label: {
                            ZStack {
                                if now.isBuffering { ProgressView().controlSize(.small).tint(Theme.text) }
                                else {
                                    Image(systemName: now.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 19, weight: .bold))
                                        .foregroundStyle(Theme.text)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                            }
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(now.isPlaying ? "Pause" : "Play")
                        .accessibilityIdentifier("miniPlayPause")
                    }
                }
                .padding(.leading, glass ? 14 : 8)
                .padding(.trailing, glass ? 10 : 6)
                .padding(.vertical, glass ? 0 : 6)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "music.note").foregroundStyle(Theme.text3)
                    Text("Pick something to play").font(.system(size: 14)).foregroundStyle(Theme.text2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(height: 52)
            }
            if !glass, let track, now.duration > 0 {
                ProgressLine(
                    progress: now.position / now.duration,
                    trackColor: Color.white.opacity(0.22),
                    height: 2
                )
                .padding(.horizontal, 8)
            }
        }
        .frame(height: glass ? nil : 56)
        .frame(maxHeight: glass ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: glass ? 0 : 8, style: .continuous))
        .contentShape(glass ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)))
        .onTapGesture {
            guard track != nil else { return }
            Haptics.tap()
            model.showNowPlaying = true
        }
        .onChange(of: inline, initial: true) { _, small in if glass { model.tabBarSmall = small } }
        .accessibilityIdentifier("miniPlayer")
    }

    /// A darker shade of the artwork's contrast-safe colour, so the mini card reads as part of
    /// the cover without competing with white text.
    private func cardColor(_ track: Track?) -> Color {
        guard let hex = track?.artworkColor, let adjusted = ArtworkTint.adjustedHex(hex) else {
            return Color(hex: "#262626")
        }
        var s = adjusted
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return Color(hex: "#262626") }
        let factor = 0.58
        let r = Double((v >> 16) & 0xff) * factor / 255
        let g = Double((v >> 8) & 0xff) * factor / 255
        let b = Double(v & 0xff) * factor / 255
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}
