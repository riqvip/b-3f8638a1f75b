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
    /// True when the active network path is cellular or expensive (e.g. Personal Hotspot).
    private(set) var onCellular = false
    /// The last request to the server failed for lack of a connection.
    private(set) var serverUnreachable = false
    /// When the server last answered.
    private(set) var lastOnline = UserDefaults.standard.object(forKey: "lastOnline") as? Date
    @ObservationIgnored private var lastOnlineSaved = Date.distantPast

    var online: Bool { network && !serverUnreachable && !simulated }

    /// Offline on purpose (demo screenshots of the offline library).
    private(set) var simulated = false
    func simulateOffline() { simulated = true }

    @ObservationIgnored private var listeners: [() -> Void] = []
    @ObservationIgnored private var wifiListeners: [() -> Void] = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var probe: Task<Void, Never>?

    init() {
        Self.watch(monitor) { [weak self] satisfied, cellular in
            Task { @MainActor in self?.pathChanged(satisfied, cellular: cellular) }
        }
    }

    nonisolated private static func watch(_ monitor: NWPathMonitor, _ changed: @escaping @Sendable (Bool, Bool) -> Void) {
        monitor.pathUpdateHandler = { path in
            let satisfied = path.status == .satisfied
            let cellular = path.isExpensive || path.usesInterfaceType(.cellular)
            changed(satisfied, cellular)
        }
        monitor.start(queue: DispatchQueue(label: "resonance.network"))
    }

    /// Runs `action` every time the server is reachable again.
    func onReconnect(_ action: @escaping () -> Void) { listeners.append(action) }

    /// Runs `action` when the phone joins a non-cellular (Wi-Fi) network.
    func onWifi(_ action: @escaping () -> Void) { wifiListeners.append(action) }

    private func pathChanged(_ satisfied: Bool, cellular: Bool) {
        let wasOnline = online
        let wasCellular = onCellular
        if network != satisfied { network = satisfied }
        if onCellular != cellular { onCellular = cellular }
        if satisfied, serverUnreachable { serverUnreachable = false }
        if !wasOnline && online { reconnected() }
        if satisfied && !cellular && (!wasOnline || wasCellular) {
            for l in wifiListeners { l() }
        }
    }

    func reached() {
        let was = online
        // Said after every answer: only a change may have the covers and lists look again.
        if serverUnreachable { serverUnreachable = false }
        lastOnline = Date()
        // Kept over a start without a connection, for the notes about offline changes.
        if Date().timeIntervalSince(lastOnlineSaved) > 60 {
            lastOnlineSaved = Date()
            UserDefaults.standard.set(lastOnlineSaved, forKey: "lastOnline")
        }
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
