import AVFoundation
import AVKit
import SwiftUI

nonisolated struct CanvasInfo: Codable, Hashable, Sendable {
    var status: String
    var url: String?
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

/// The full-screen Canvas behind Now playing, paused whenever the music or app isn't running.
struct CanvasBackdrop: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let url: URL

    var body: some View {
        let playing = Playback(model: model).isPlaying
        CanvasView(url: url, cookie: model.api?.cookieHeader, active: phase == .active && playing)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Keeps white controls readable over a Canvas: a slight shade under the status bar and header,
/// clear through the picture, and a dark gradient behind the title and transport row.
struct CanvasShade: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.32), location: 0),
            .init(color: .black.opacity(0.0), location: 0.16),
            .init(color: .black.opacity(0.0), location: 0.44),
            .init(color: .black.opacity(0.48), location: 0.72),
            .init(color: .black.opacity(0.86), location: 1),
        ], startPoint: .top, endPoint: .bottom)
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
