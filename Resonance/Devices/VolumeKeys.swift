import AVFoundation
import MediaPlayer
import SwiftUI

/// While you control another device, the phone's volume buttons change that device's volume
/// (Spotify Connect does the same). The phone listens to its own output volume, sends each step
/// to the other device, and puts its own volume back so the buttons never stop at an end.
struct VolumeKeys: UIViewRepresentable {
    let active: Bool
    let step: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MPVolumeView {
        // A volume view in the window also keeps the system volume banner away.
        let view = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 10, height: 10))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        context.coordinator.step = step
        context.coordinator.set(active: active)
    }

    static func dismantleUIView(_ view: MPVolumeView, coordinator: Coordinator) { coordinator.set(active: false) }

    final class Coordinator {
        weak var view: MPVolumeView?
        var step: (Double) -> Void = { _ in }
        private var observation: NSKeyValueObservation?
        /// The volume this put the phone back to, until it is reported.
        private var resettingTo: Float?
        private(set) var last: Float = 0.5

        func set(active: Bool) {
            if active && observation == nil {
                let session = AVAudioSession.sharedInstance()
                // A video or podcast on this iPhone keeps playing, and its volume with it. Asked again
                // with the next change of what is shown.
                guard !session.isOtherAudioPlaying else { return }
                try? session.setActive(true)
                last = session.outputVolume
                observation = Self.observe(session) { [weak self] volume in
                    Task { @MainActor in self?.changed(volume) }
                }
                recenter()
            } else if !active {
                observation = nil
            }
        }

        nonisolated private static func observe(_ session: AVAudioSession, _ change: @escaping @Sendable (Float) -> Void) -> NSKeyValueObservation {
            session.observe(\.outputVolume, options: [.new]) { s, _ in change(s.outputVolume) }
        }

        func changed(_ volume: Float) {
            // Only the volume it was put back to is that; a press can come in between.
            if let target = resettingTo, abs(volume - target) < 0.02 {
                resettingTo = nil
                last = volume
                return
            }
            let delta = Double(volume - last)
            last = volume
            guard abs(delta) > 0.001 else { return }
            step(delta)
            recenter()
        }

        /// Moves the phone's own volume back to the middle, so the next press always registers.
        private func recenter() {
            guard abs(last - 0.5) > 0.2, let slider = view?.subviews.compactMap({ $0 as? UISlider }).first else { return }
            resettingTo = 0.5
            slider.value = 0.5
        }
    }
}
