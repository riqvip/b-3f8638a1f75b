import AVFoundation
import OSLog
import SwiftUI

private nonisolated let markLog = Logger(subsystem: "com.riqvip.resonance", category: "logo")

/// The logo as the web moves it (`web/src/lib/logo-motion.ts`): while music plays its rings turn
/// opposite ways and the dot beats to the song's low end; on pause they coast to a stop.
///
/// The beat comes from the downloaded file, read a little ahead on its own, so playback is never
/// touched. A streamed song, or one playing on another device, gets a calm steady pulse.
struct LivingMark: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = LogoMotion()
    @State private var bass: BassLevels?
    /// The song `bass` was measured from.
    @State private var measured: String?
    /// Drawing frames: while music plays, and until the rings have stopped after it.
    @State private var moving = false

    var body: some View {
        let playing = Playback(model: model).isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !moving)) { frame in
            let pose = motion.step(to: frame.date, playing: playing, bass: playing ? level : nil)
            ResonanceMark(inner: pose.inner, outer: pose.outer, pulse: pose.pulse, color: Theme.accent)
        }
        .task(id: playing) {
            if playing {
                moving = true
                await listen()
            } else if moving {
                try? await Task.sleep(for: .seconds(LogoMotion.coastSeconds))
                if !Task.isCancelled { moving = false }
            }
        }
    }

    /// The downloaded file behind what this phone plays now.
    private var file: URL? {
        Playback(model: model).remote == nil ? model.player.playingFile : nil
    }

    private var level: Double? {
        guard let bass, Playback(model: model).remote == nil, measured == model.player.current?.id else { return nil }
        return bass.level(at: model.player.livePosition)
    }

    /// Keeps the next few seconds measured, wherever the song is and whichever song it is.
    private func listen() async {
        var unreadable: URL?
        while !Task.isCancelled {
            if let file, file != unreadable {
                let position = model.player.livePosition, song = model.player.current?.id
                if bass?.covers(file, from: position, ahead: 4) != true {
                    do {
                        bass = try await BassLevels.read(file, from: position, seconds: 20)
                        measured = song
                    } catch {
                        markLog.error("could not measure the beat: \(error.localizedDescription, privacy: .public)")
                        bass = nil
                        unreadable = file
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

/// Where the logo's parts are, moved forward frame by frame. Same figures as the web's.
nonisolated final class LogoMotion {
    struct Pose: Equatable {
        /// Degrees.
        var inner = 0.0
        var outer = 0.0
        /// 0 to 1: how far the dot has swelled.
        var pulse = 0.0
    }

    /// Long enough for the rings to come to rest after a pause.
    static let coastSeconds = 3.0

    private static let innerSpeed = 100.0
    private static let outerSpeed = -60.0
    private static let spinEase = 2.2
    private static let steadySeconds = 1.0
    private static let steadyPulse = 0.45

    private(set) var pose = Pose()
    private var last: Date?
    private var speed = 0.0
    private var beat = BeatFinder()
    private var steady = 0.0

    func step(to date: Date, playing: Bool, bass: Double?) -> Pose {
        let dt = min(0.05, max(0, last.map { date.timeIntervalSince($0) } ?? 0))
        last = date
        speed += ((playing ? 1 : 0) - speed) * (1 - exp(-dt * Self.spinEase))
        pose.inner = (pose.inner + Self.innerSpeed * speed * dt).truncatingRemainder(dividingBy: 360)
        pose.outer = (pose.outer + Self.outerSpeed * speed * dt).truncatingRemainder(dividingBy: 360)
        if playing { listen(bass, dt) }
        pose.pulse *= exp(-dt * 9)
        return pose
    }

    private func listen(_ bass: Double?, _ dt: Double) {
        guard let bass else {
            steady += dt
            if steady >= Self.steadySeconds {
                steady = steady.truncatingRemainder(dividingBy: Self.steadySeconds)
                pose.pulse = max(pose.pulse, Self.steadyPulse)
            }
            return
        }
        let hit = beat.hear(bass, dt)
        if hit > 0 { pose.pulse = max(pose.pulse, min(1, 0.5 + hit * 0.6)) }
    }
}

/// Finds the beat in a song's bass, exactly as the web does (`web/src/lib/beat.ts`, which says why):
/// a rise measured against the song's own recent loudness, and only accents count.
nonisolated struct BeatFinder {
    private static let loudestSeconds = 6.0
    private static let silence = 1e-3
    private static let riseSeconds = 0.09
    private static let minimumRise = 0.12
    private static let barShare = 0.8
    private static let barSeconds = 2.0
    private static let minimumGap = 0.28
    private static let sameHit = 0.08

    private var loudest = Self.silence
    private var recent: [(at: Double, level: Double)] = []
    private var bar = 0.0
    private var now = 0.0
    private var last: Double?

    /// Takes the bass now (its amplitude) and the time since the last call: the hit's strength, or 0.
    mutating func hear(_ bass: Double, _ dt: Double) -> Double {
        now += dt
        loudest = max(loudest * exp(-dt / Self.loudestSeconds), bass, Self.silence)
        let level = bass / loudest
        recent.removeAll { now - $0.at > Self.riseSeconds }
        recent.append((at: now, level: level))
        let rise = level - (recent.map(\.level).min() ?? level)
        bar *= exp(-dt / Self.barSeconds)
        let since = last.map { now - $0 } ?? .infinity
        if rise > max(Self.minimumRise, bar), since > Self.minimumGap {
            last = now
            bar = rise * Self.barShare
            return rise
        }
        // The rise of one hit can still be going on after it was noticed.
        if since < Self.sameHit { bar = max(bar, rise * Self.barShare) }
        return 0
    }
}

/// How strong the kick drum and bass (about 40–150 Hz) are through a stretch of a song: their
/// amplitude, as the web's analyser gives it.
nonisolated struct BassLevels: Sendable {
    let url: URL
    let start: TimeInterval
    /// The stretch reaches the end of the song.
    let last: Bool
    let values: [Float]

    static let sampleRate = 11_025.0
    static let window = 256
    static let step = Double(window) / sampleRate

    var end: TimeInterval { start + Double(values.count) * Self.step }

    func level(at time: TimeInterval) -> Double? {
        let i = Int(((time - start) / Self.step).rounded(.down))
        return values.indices.contains(i) ? Double(values[i]) : nil
    }

    func covers(_ url: URL, from time: TimeInterval, ahead: TimeInterval) -> Bool {
        url == self.url && time >= start - 0.2 && (last || time + ahead <= end)
    }

    static func read(_ url: URL, from position: TimeInterval, seconds: TimeInterval) async throws -> BassLevels {
        try await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let from = max(0, position)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                return BassLevels(url: url, start: 0, last: true, values: [])
            }
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 44_100),
                                           duration: CMTime(seconds: seconds, preferredTimescale: 44_100))
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
            var samples: [Float] = []
            var first: TimeInterval?
            while let buffer = output.copyNextSampleBuffer() {
                if first == nil {
                    let t = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                    first = t.isFinite ? t : from
                }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
                guard count > 0 else { continue }
                var part = [Float](repeating: 0, count: count)
                let status = part.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
                }
                if status == kCMBlockBufferNoErr { samples += part }
            }
            if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
            return BassLevels(url: url, start: first ?? from,
                              last: Double(samples.count) / sampleRate < seconds - 1, values: measure(samples))
        }.value
    }

    /// One level for every window of samples.
    static func measure(_ samples: [Float]) -> [Float] {
        let n = window
        let turn = 2 * Double.pi / Double(n)
        // The bins around 43, 86 and 129 Hz, through a Blackman window as Web Audio does.
        let shape: [Double] = (0..<n).map { i in
            let angle = turn * Double(i)
            return 0.42 - 0.5 * cos(angle) + 0.08 * cos(2 * angle)
        }
        let waves: [[(cos: Double, sin: Double)]] = (1...3).map { bin in
            (0..<n).map { i in
                let angle = turn * Double(bin * i)
                return (cos: cos(angle) * shape[i], sin: sin(angle) * shape[i])
            }
        }
        return stride(from: 0, to: samples.count - n + 1, by: n).map { (at: Int) -> Float in
            var sum = 0.0
            for wave in waves {
                var re = 0.0, im = 0.0
                for i in 0..<n {
                    let x = Double(samples[at + i])
                    re += x * wave[i].cos
                    im += x * wave[i].sin
                }
                sum += (re * re + im * im).squareRoot() / Double(n)
            }
            return Float(sum)
        }
    }
}
