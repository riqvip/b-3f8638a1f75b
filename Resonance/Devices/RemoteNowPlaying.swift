import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// The lock screen and Control Center while this iPhone controls another device (batch 25):
/// that device's song, cover and position, and buttons that act on it, as Spotify shows them.
///
/// iOS only shows a card for the app playing audio, so while the other device plays this one
/// plays silence: Resonance stays the "now playing" app and keeps running in the background,
/// so its connection to the server stays open and the buttons reach the other device. When
/// the music comes back to this iPhone, its own player takes the card over again.
@MainActor
final class RemoteNowPlaying {
    private let devices: Devices
    private let player: Player
    private var silence: AVAudioPlayer?
    private var artworkFor: String?
    private var active = false

    init(devices: Devices, player: Player) {
        self.devices = devices
        self.player = player
        player.remoteTransport = { [weak self] key in self?.handle(key) ?? false }
        observe()
        // A call stops the silence; without it iOS puts the app to sleep and the buttons go dead.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            MainActor.assumeIsolated { if type == .ended { self?.sync() } }
        }
    }

    /// Follows the controlled device's reports and the songs' details as they load.
    private func observe() {
        withObservationTracking {
            _ = devices.remote
            _ = devices.queueTracks
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.sync()
                self?.observe()
            }
        }
    }

    private var remote: (device: Device, state: RemoteState, at: Date)? {
        // Only for a device that's on: the buttons of a closed one couldn't do anything.
        guard let r = devices.remote, r.state.track != nil, r.device.online else { return nil }
        return r
    }

    private func sync() {
        guard let r = remote else { return stop() }
        if !active {
            active = true
            player.nowPlayingOwnedElsewhere = true
        }
        if r.state.paused { silence?.pause() } else { playSilence() }
        publish(r)
    }

    private func stop() {
        guard active else { return }
        active = false
        silence?.stop()
        silence = nil
        artworkFor = nil
        player.nowPlayingOwnedElsewhere = false
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        // The music may have come here: this iPhone's own card again.
        player.updateNowPlaying()
    }

    private func playSilence() {
        if silence == nil {
            silence = try? AVAudioPlayer(data: Self.silentWave())
            silence?.numberOfLoops = -1
        }
        guard let silence, !silence.isPlaying else { return }
        let session = AVAudioSession.sharedInstance()
        // A video or podcast on this iPhone keeps playing: the card isn't worth stopping it.
        // The next report tries again.
        guard !session.isOtherAudioPlaying else { return }
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setActive(true)
        silence.play()
    }

    private func publish(_ r: (device: Device, state: RemoteState, at: Date)) {
        guard let lite = r.state.track else { return }
        var track = devices.queueTracks[lite.id] ?? lite.asTrack
        if let context = r.state.context?.list, lite.album?.id == context.id { track = devices.placed(track, in: context) }
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistLine,
            MPMediaItemPropertyPlaybackDuration: Double(lite.durationMs ?? 0) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: devices.position(r),
            MPNowPlayingInfoPropertyPlaybackRate: r.state.paused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyAppEntityIdentifiers: SiriSong.nowPlaying(track.id),
        ]
        if let album = track.album?.title { info[MPMediaItemPropertyAlbumTitle] = album }
        if artworkFor == track.id, let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = existing
        }
        center.nowPlayingInfo = info
        center.playbackState = r.state.paused ? .paused : .playing
        if artworkFor != track.id, let path = track.artworkUrl {
            artworkFor = track.id
            Task { [weak self] in
                guard let image = await ImageLoader.shared.load(path, pixels: 512),
                      self?.active == true, self?.devices.remote?.state.track?.id == track.id else { return }
                var updated = center.nowPlayingInfo ?? info
                updated[MPMediaItemPropertyArtwork] = Player.artwork(image)
                center.nowPlayingInfo = updated
            }
        }
    }

    /// A lock screen, Control Center or headphone button: to the device being controlled.
    private func handle(_ key: Player.RemoteKey) -> Bool {
        guard let r = remote else { return false }
        switch key {
        case .play: devices.control("play")
        case .pause: devices.control("pause")
        case .toggle: devices.control(r.state.paused ? "play" : "pause")
        case .next: devices.control("next")
        case .previous: devices.control("previous")
        case .seek(let seconds): devices.control("seek", ["position_ms": .number((seconds * 1000).rounded())])
        }
        return true
    }

    /// One second of 16-bit mono silence as a WAV file.
    private static func silentWave() -> Data {
        let rate: UInt32 = 8000
        let samples = Data(count: Int(rate) * 2)
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + samples.count))
        d.append(contentsOf: Array("WAVE".utf8)); d.append(contentsOf: Array("fmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(UInt32(samples.count))
        d.append(samples)
        return d
    }
}
