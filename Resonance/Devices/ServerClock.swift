import Foundation

/// The server's clock as seen from here (Devices 2.0): devices playing together time their songs
/// by it. Estimated NTP-style from `/ws` pings; the sample with the shortest round trip wins.
final class ServerClock {
    private var samples: [(offset: Double, rtt: Double)] = []
    private(set) var offset: Double?

    static func localMs() -> Double { Date().timeIntervalSince1970 * 1000 }

    func ping() -> [String: JSONValue] { ["type": .string("time"), "t0": .number(Self.localMs())] }

    /// `at`: when the answer came, by this iPhone's clock.
    func pong(t0: Double, serverMs: Double, at t1: Double = ServerClock.localMs()) {
        let rtt = t1 - t0
        guard rtt >= 0, rtt <= 3000, serverMs.isFinite else { return }
        samples.append((serverMs + rtt / 2 - t1, rtt))
        if samples.count > 8 { samples.removeFirst() }
        offset = samples.min { $0.rtt < $1.rtt }?.offset
    }

    func now() -> Double? { offset.map { Self.localMs() + $0 } }

    func reset() { samples = []; offset = nil }

    /// How a follower corrects being `err` ms ahead (positive) or behind its leader: a jump for
    /// big gaps, otherwise a touch faster or slower until it catches up (a jump would click).
    static func step(_ err: Double) -> (seek: Bool, rate: Float) {
        let a = abs(err)
        if a > 250 { return (true, 1) }
        if a < 12 { return (false, 1) }
        return (false, Float(min(1.03, max(0.97, 1 - err / 2000))))
    }
}
