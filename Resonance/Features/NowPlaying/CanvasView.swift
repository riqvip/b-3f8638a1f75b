import AVFoundation
import AVKit
import SwiftUI

nonisolated struct CanvasInfo: Codable, Hashable, Sendable {
    var status: String
    var url: String?
    /// The checked, moving video the Canvas is made from; also there while Canvas is off.
    var watch: WatchTarget?
}

/// The song's video on YouTube, from where the song starts in it.
nonisolated struct WatchTarget: Codable, Hashable, Sendable {
    var videoId: String
    var startMs: Int

    var url: URL? {
        var parts = URLComponents(string: "https://www.youtube.com/watch")
        parts?.queryItems = [URLQueryItem(name: "v", value: videoId)]
        if startMs >= 1000 { parts?.queryItems?.append(URLQueryItem(name: "t", value: "\(startMs / 1000)s")) }
        return parts?.url
    }
}

/// "Watch video": pauses the music and opens the song's video in the YouTube app or Safari.
struct WatchVideoButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let target: WatchTarget

    var body: some View {
        Button {
            guard let url = target.url else { return }
            Haptics.tap()
            let now = Playback(model: model)
            if now.isPlaying { now.toggle() }
            openURL(url)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "play.rectangle").font(.system(size: 14, weight: .semibold))
                Text("Watch video").font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.leading, 11)
            .padding(.trailing, 13)
            .frame(height: 32)
            .background(Capsule().fill(.white.opacity(0.16)))
            .background(Capsule().fill(.black.opacity(0.18)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens it on YouTube")
        .accessibilityIdentifier("watchVideo")
    }
}

/// The song's Canvas: a muted portrait loop filling Now playing, like Spotify's. The player is
/// created once and reused across renders; it pauses while the music is paused or the app is in
/// the background and is torn down when Now playing closes.
struct CanvasView: UIViewRepresentable {
    let url: URL
    let cookie: String?
    var active = true

    func makeUIView(context: Context) -> CanvasPlayerView {
        CanvasPlayerView()
    }

    func updateUIView(_ view: CanvasPlayerView, context: Context) {
        view.setActive(active)
        view.configure(url: url, cookie: cookie)
    }

    static func dismantleUIView(_ view: CanvasPlayerView, coordinator: ()) { view.stop() }
}

final class CanvasPlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private(set) var url: URL?
    private var active = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        player.isMuted = true
        // Start immediately instead of waiting for a buffer threshold: the loop is short.
        player.automaticallyWaitsToMinimizeStalling = false
        // Never take over the audio session from the music.
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(url: URL, cookie: String?) {
        guard self.url != url else { return }
        self.url = url
        player.pause()
        looper = nil
        player.removeAllItems()
        var options: [String: Any] = [:]
        if let cookie { options["AVURLAssetHTTPHeaderFieldsKey"] = ["Cookie": cookie] }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        looper = AVPlayerLooper(player: player, templateItem: item)
        if active { player.play() }
    }

    func setActive(_ on: Bool) {
        active = on
        guard url != nil else { return }
        if on { player.play() } else { player.pause() }
    }

    func stop() {
        active = false
        player.pause()
        looper = nil
        player.removeAllItems()
        playerLayer.player = nil
        url = nil
    }
}

/// The Canvas behind the top of Now playing, paused whenever the music or the app isn't running
/// or it has scrolled off the screen.
struct CanvasBackdrop: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let url: URL
    let scroll: PlayerScrollObserver

    var body: some View {
        let playing = Playback(model: model).isPlaying
        CanvasView(url: url, cookie: model.api?.cookieHeader, active: phase == .active && playing && !scroll.pastCanvas)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Keeps white controls readable over a Canvas: a slight shade under the status bar and header,
/// clear through the picture, dark behind the title and controls, and the page's own colour at
/// the very bottom, where the cards begin. `low` is for the hidden controls, which sit lower.
struct CanvasShade: View {
    var low = false

    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.32), location: 0),
                .init(color: .black.opacity(0.0), location: 0.16),
                .init(color: .black.opacity(0.0), location: 0.44),
                .init(color: .black.opacity(0.48), location: 0.72),
                .init(color: PlayerStyle.page.opacity(0.9), location: 0.92),
                .init(color: PlayerStyle.page, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .opacity(low ? 0 : 1)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.32), location: 0),
                .init(color: .black.opacity(0.0), location: 0.16),
                .init(color: .black.opacity(0.0), location: 0.64),
                .init(color: .black.opacity(0.5), location: 0.86),
                .init(color: PlayerStyle.page.opacity(0.86), location: 0.985),
                .init(color: PlayerStyle.page, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .opacity(low ? 1 : 0)
        }
        .allowsHitTesting(false)
    }
}

/// The system's AirPlay and Bluetooth output picker.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor(Theme.text)
        v.activeTintColor = UIColor(Theme.accent)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
