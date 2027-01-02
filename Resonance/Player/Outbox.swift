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
    /// Smaller after the server refused a batch, to find the listen it refuses.
    private var batchSize = 200
    var api: API?

    /// `folder` is for tests.
    init(folder: URL? = nil) {
        let dir = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("playback-events.json")
        readSaved()
    }

    private var hasRead = false

    /// Listens saved before this start come first. False while the file can't be read yet.
    @discardableResult
    private func readSaved() -> Bool {
        if hasRead { return true }
        switch SavedFile<[PlaybackEvent]>.list(file, of: PlaybackEvent.self) {
        case .locked: return false
        case .value(let saved): events = saved + events
        case .missing, .damaged: break
        }
        hasRead = true
        return true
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
        readSaved()
        guard !sending, !events.isEmpty, let api else { return }
        sending = true
        defer { sending = false }
        let batch = Array(events.prefix(batchSize))
        do {
            try await api.sendEvents(batch)
            let sent = Set(batch.map(\.eventId))
            events.removeAll { sent.contains($0.eventId) }
            failures = 0
            batchSize = min(200, batchSize * 2)
            persist()
            if !events.isEmpty { schedule(after: 0.2) }
        } catch let error as APIError where error.status == 422 {
            // Something in this batch will never be accepted (e.g. a song that is gone). Only that
            // one goes: the batch gets smaller until it stands alone.
            if batch.count > 1 {
                batchSize = batch.count / 2
            } else {
                playerLog.error("the server refused a listen: \(error.message, privacy: .public)")
                events.removeAll { $0.eventId == batch[0].eventId }
                persist()
            }
            if !events.isEmpty { schedule(after: 0.2) }
        } catch {
            failures += 1
            schedule(after: min(300, pow(2, Double(min(failures, 8)))))
        }
    }

    private func persist() {
        guard readSaved() else { return }
        let snapshot = events
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
    }
}
