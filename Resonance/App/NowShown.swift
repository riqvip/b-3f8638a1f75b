import Foundation
import Observation

/// What lists and pages show of the music: which song and list play, on this iPhone or on the device
/// it controls. `Playback` works that out from every device's reports, so a view that reads it is
/// drawn again with each report, every few seconds while another device plays. These only change when
/// the answer does.
@Observable
final class NowShown {
    private(set) var trackId: String?
    private(set) var playing = false
    private(set) var context: PlayContext?
    @ObservationIgnored private weak var model: AppModel?

    func follow(_ model: AppModel) {
        self.model = model
        update()
    }

    private func update() {
        guard let model else { return }
        let (song, playing, context) = withObservationTracking {
            let now = Playback(model: model)
            return (now.track?.id, now.isPlaying, now.context)
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        if trackId != song { trackId = song }
        if self.playing != playing { self.playing = playing }
        if self.context != context { self.context = context }
    }

    /// Whether this list is the one playing and not paused (its play button shows Pause).
    func isPlaying(_ list: PlayContext) -> Bool { context == list && playing }
}
