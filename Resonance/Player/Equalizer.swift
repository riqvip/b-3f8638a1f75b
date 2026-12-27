import AVFoundation
import CoreAudio
import MediaToolbox
import os

/// The web's equalizer (`web/src/lib/player/engine/dsp.ts` and the Web Audio chain in `stream.ts`):
/// ten bands, a low shelf, eight peaking filters at Q 1.1 and a high shelf, ±12 dB, the same
/// presets. On the phone it runs as an audio processing tap on each song, so it works for
/// streamed and downloaded songs alike.
nonisolated enum Equalizer {
    static let bands: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let limitDb = 12
    static let presets: [(name: String, gains: [Int])] = [
        ("Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("Bass boost", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Bass cut", [-6, -5, -3, -1, 0, 0, 0, 0, 0, 0]),
        ("Treble boost", [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        ("Vocal", [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
        ("Loudness", [5, 4, 2, 0, -1, -1, 0, 2, 4, 5]),
        ("Acoustic", [3, 3, 2, 1, 1, 1, 2, 3, 2, 1]),
        ("Electronic", [5, 4, 1, 0, -2, 1, 0, 2, 4, 5]),
    ]

    static func preset(for gains: [Int]) -> String? { presets.first { $0.gains == gains }?.name }

    static func label(_ hz: Double) -> String { hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))" }

    /// An audio mix that runs the equalizer on `track`, or nil if the tap can't be made.
    static func audioMix(for track: AVAssetTrack) -> AVAudioMix? {
        guard let tap = makeTap() else { return nil }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }

    private static func makeTap() -> MTAudioProcessingTap? {
        let context = Unmanaged.passRetained(EQTapContext()).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: context,
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee)
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                let context = Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                context.process(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee))
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        if status != noErr {
            // The tap never took ownership, so drop the context here.
            Unmanaged<EQTapContext>.fromOpaque(context).release()
            return nil
        }
        return tap
    }
}

/// What the audio thread reads: the gains and whether the equalizer is on, with a version so
/// each tap recomputes its filters only after a change.
nonisolated final class EQSettings: @unchecked Sendable {
    static let shared = EQSettings()
    private struct State { var version = 0; var enabled = false; var gains = [Double](repeating: 0, count: 10) }
    private let lock = OSAllocatedUnfairLock(initialState: State())

    func set(enabled: Bool, gains: [Int]) {
        lock.withLock { s in
            s.version += 1
            s.enabled = enabled
            s.gains = gains.map { Double(max(-Equalizer.limitDb, min(Equalizer.limitDb, $0))) }
        }
    }

    /// The settings if they changed since `version`, else nil (no copying on the audio thread).
    func changed(since version: Int) -> (version: Int, enabled: Bool, gains: [Double])? {
        lock.withLock { s in s.version == version ? nil : (s.version, s.enabled, s.gains) }
    }
}

/// One tap's filter state: ten biquads per channel, run in place on the decoded float samples.
nonisolated final class EQTapContext {
    private var sampleRate: Double = 44_100
    private var channels = 0
    private var usable = false
    private var version = -1
    private var active = false
    /// Per band: b0, b1, b2, a1, a2 (normalised by a0).
    private var coefficients = [Float](repeating: 0, count: 50)
    private var bandOn = [Bool](repeating: false, count: 10)
    /// Per channel and band: x1, x2, y1, y2.
    private var memory: [Float] = []

    func prepare(_ format: AudioStreamBasicDescription) {
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        channels = Int(format.mChannelsPerFrame)
        // AVFoundation hands taps 32-bit float, one buffer per channel; anything else passes through.
        usable = format.mFormatID == kAudioFormatLinearPCM
            && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            && format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            && format.mBitsPerChannel == 32
        memory = [Float](repeating: 0, count: max(1, channels) * 40)
        version = -1
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        if let s = EQSettings.shared.changed(since: version) {
            version = s.version
            let wasActive = active
            active = s.enabled && s.gains.contains { $0 != 0 }
            // Coming back on starts the filters from silence rather than from old samples.
            if active && !wasActive { for i in memory.indices { memory[i] = 0 } }
            design(s.gains)
        }
        guard active, usable else { return }
        coefficients.withUnsafeBufferPointer { c in
            memory.withUnsafeMutableBufferPointer { m in
                for (channel, buffer) in buffers.enumerated() where channel < channels {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let n = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                    for band in 0..<10 where bandOn[band] {
                        let k = band * 5, s = channel * 40 + band * 4
                        let b0 = c[k], b1 = c[k + 1], b2 = c[k + 2], a1 = c[k + 3], a2 = c[k + 4]
                        var x1 = m[s], x2 = m[s + 1], y1 = m[s + 2], y2 = m[s + 3]
                        for i in 0..<n {
                            let x = data[i]
                            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                            x2 = x1; x1 = x; y2 = y1; y1 = y
                            data[i] = y
                        }
                        m[s] = x1; m[s + 1] = x2; m[s + 2] = y1; m[s + 3] = y2
                    }
                }
            }
        }
    }

    /// The Audio EQ Cookbook filters Web Audio uses: shelves with slope 1, peaking at Q 1.1.
    private func design(_ gains: [Double]) {
        let last = Equalizer.bands.count - 1
        for (band, hz) in Equalizer.bands.enumerated() {
            let gain = band < gains.count ? gains[band] : 0
            // A band at 0 dB, or above what this sample rate can carry, is left out.
            bandOn[band] = gain != 0 && hz < sampleRate * 0.45
            guard bandOn[band] else { continue }
            let a = pow(10, gain / 40)
            let w0 = 2 * Double.pi * hz / sampleRate
            let cosw = cos(w0), sinw = sin(w0)
            var b0, b1, b2, a0, a1, a2: Double
            if band == 0 || band == last {
                let alpha = sinw / 2 * sqrt(2.0)
                let sq = 2 * sqrt(a) * alpha
                if band == 0 {
                    b0 = a * ((a + 1) - (a - 1) * cosw + sq)
                    b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
                    b2 = a * ((a + 1) - (a - 1) * cosw - sq)
                    a0 = (a + 1) + (a - 1) * cosw + sq
                    a1 = -2 * ((a - 1) + (a + 1) * cosw)
                    a2 = (a + 1) + (a - 1) * cosw - sq
                } else {
                    b0 = a * ((a + 1) + (a - 1) * cosw + sq)
                    b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
                    b2 = a * ((a + 1) + (a - 1) * cosw - sq)
                    a0 = (a + 1) - (a - 1) * cosw + sq
                    a1 = 2 * ((a - 1) - (a + 1) * cosw)
                    a2 = (a + 1) - (a - 1) * cosw - sq
                }
            } else {
                let alpha = sinw / (2 * 1.1)
                b0 = 1 + alpha * a
                b1 = -2 * cosw
                b2 = 1 - alpha * a
                a0 = 1 + alpha / a
                a1 = -2 * cosw
                a2 = 1 - alpha / a
            }
            let k = band * 5
            coefficients[k] = Float(b0 / a0)
            coefficients[k + 1] = Float(b1 / a0)
            coefficients[k + 2] = Float(b2 / a0)
            coefficients[k + 3] = Float(a1 / a0)
            coefficients[k + 4] = Float(a2 / a0)
        }
    }
}
