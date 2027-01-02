import SwiftUI
import WidgetKit

/// Home Screen widgets and the buttons for Control Center, the Lock Screen and the Action button.
/// They run apart from the app: what they show comes from the folder it shares (`WidgetShare`), and
/// their buttons start actions that iOS runs in the app.
@main
struct ResonanceWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        PlaylistsWidget()
        PlayPauseControl()
        NextSongControl()
        LikeSongControl()
        PlayMusicControl()
    }
}

/// A round button of a widget: white for the main one.
struct RoundButton: View {
    var symbol: String
    var main = false
    var size: CGFloat = 40
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        // A tinted or clear Home Screen draws everything in one colour: black on white would vanish.
        let solid = main && mode == .fullColor
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(solid ? .black : .white)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size)
            .background(Circle().fill(.white.opacity(solid ? 1 : 0.16)))
    }
}

/// A cover from the shared folder, or a plain square until it's there.
struct Cover: View {
    var file: String?
    var symbol = "music.note"
    var radius: CGFloat = 8
    var liked = false
    /// Moves the symbol up, away from a name below it.
    var lift: CGFloat = 0

    var body: some View {
        Color.clear
            .overlay {
                if let image = Cover.image(file) {
                    Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                } else {
                    CoverStandIn(symbol: symbol, liked: liked, lift: lift)
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }

    static func image(_ file: String?) -> UIImage? {
        guard let file, let share = WidgetShare.group else { return nil }
        return UIImage(contentsOfFile: share.coverURL(file).path)
    }
}

/// Liked Songs' heart, as in the app, or the kind's symbol.
struct CoverStandIn: View {
    var symbol: String
    var liked = false
    var lift: CGFloat = 0

    var body: some View {
        GeometryReader { box in
            ZStack {
                if liked {
                    LinearGradient(colors: [Color(hex: "#4b3bdb"), Color(hex: "#a7c4c4")], startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    Color(hex: "#2a2a2a")
                }
                Image(systemName: liked ? "heart.fill" : symbol)
                    .font(.system(size: min(box.size.width, box.size.height) * 0.34))
                    .foregroundStyle(liked ? .white : Color(hex: "#a7a7a7"))
                    .offset(y: -lift)
            }
        }
    }
}
