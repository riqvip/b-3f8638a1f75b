import Foundation
import Network

/// Whether the server can be reached: the phone's network path, plus what the last requests
/// found (a network can be up while the server isn't). Coming back online replays edits made
/// offline, resyncs downloads and reconnects the devices socket.
@Observable
final class Connectivity {
    static let shared = Connectivity()

    /// The phone has a network path at all.
    private(set) var network = true
    /// The last request to the server failed for lack of a connection.
    private(set) var serverUnreachable = false
    /// When the server last answered.
    private(set) var lastOnline: Date?

    var online: Bool { network && !serverUnreachable && !simulated }

    /// Offline on purpose (demo screenshots of the offline library).
    private(set) var simulated = false
    func simulateOffline() { simulated = true }

    @ObservationIgnored private var listeners: [() -> Void] = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var probe: Task<Void, Never>?

    init() {
        Self.watch(monitor) { [weak self] satisfied in
            Task { @MainActor in self?.pathChanged(satisfied) }
        }
    }

    nonisolated private static func watch(_ monitor: NWPathMonitor, _ changed: @escaping @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { path in changed(path.status == .satisfied) }
        monitor.start(queue: DispatchQueue(label: "resonance.network"))
    }

    /// Runs `action` every time the server is reachable again.
    func onReconnect(_ action: @escaping () -> Void) { listeners.append(action) }

    private func pathChanged(_ satisfied: Bool) {
        let was = online
        network = satisfied
        if satisfied { serverUnreachable = false }
        if !was && online { reconnected() }
    }

    func reached() {
        let was = online
        serverUnreachable = false
        lastOnline = Date()
        probe?.cancel(); probe = nil
        if !was { reconnected() }
    }

    func unreachable() {
        guard !serverUnreachable else { return }
        serverUnreachable = true
        // Check again now and then; any request that gets through also clears it.
        probe = Task { [weak self] in
            var wait = 5.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                guard let self, self.serverUnreachable, !Task.isCancelled else { return }
                await self.check?()
                wait = min(60, wait * 1.5)
            }
        }
    }

    /// A cheap request that proves the server is back (set by the app model).
    @ObservationIgnored var check: (() async -> Void)?

    private func reconnected() {
        for l in listeners { l() }
    }
}
