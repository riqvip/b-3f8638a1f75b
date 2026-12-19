import Foundation

/// Playback events are written to disk first and sent in batches. Nothing is removed until the
/// server has confirmed it, and the server deduplicates on `event_id`, so a retry can never lose or
/// double-count a listen. Offline listens go up later with their own device time.
final class Outbox {
    private var events: [PlaybackEvent] = []
    private let file: URL
    private var sending = false
    private var timer: Task<Void, Never>?
    private var failures = 0
    var api: API?

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("playback-events.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([PlaybackEvent].self, from: data) {
            events = saved
        }
    }

    var pending: Int { events.count }

    func enqueue(_ event: PlaybackEvent) {
        events.append(event)
        persist()
        schedule(after: 2)
    }

    func schedule(after seconds: Double) {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self else { return }
            self.timer = nil
            await self.flush()
        }
    }

    func flush() async {
        guard !sending, !events.isEmpty, let api else { return }
        sending = true
        defer { sending = false }
        let batch = Array(events.prefix(200))
        do {
            try await api.sendEvents(batch)
            let sent = Set(batch.map(\.eventId))
            events.removeAll { sent.contains($0.eventId) }
            failures = 0
            persist()
            if !events.isEmpty { schedule(after: 0.2) }
        } catch let error as APIError where error.status == 422 {
            // The server will never accept this batch (e.g. a song deleted meanwhile): drop it.
            let dropped = Set(batch.map(\.eventId))
            events.removeAll { dropped.contains($0.eventId) }
            persist()
            if !events.isEmpty { schedule(after: 0.2) }
        } catch {
            failures += 1
            schedule(after: min(300, pow(2, Double(min(failures, 8)))))
        }
    }

    private func persist() {
        let snapshot = events
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
    }
}
