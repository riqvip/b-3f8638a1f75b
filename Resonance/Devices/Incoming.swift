import Foundation

/// A message of the devices connection, read away from the main thread. While another device plays
/// its report comes every few seconds, with up to a hundred songs in it.
nonisolated struct Incoming: Sendable {
    var type: String
    var message: JSONValue
    /// Another device's report, alone or with the answer to a command.
    var state: RemoteState?
    var devices: [Device]?
    /// Every device's last report, at the start of the connection.
    var states: [String: RemoteState] = [:]

    private nonisolated struct Parts: Decodable, Sendable {
        var state: Loose<RemoteState>?
        var devices: Loose<[Device]>?
        var states: [String: Loose<RemoteState>]?
    }

    init?(_ data: Data) {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: data), let type = message["type"]?.stringValue else { return nil }
        (self.type, self.message) = (type, message)
        guard ["welcome", "devices", "state", "command_result"].contains(type), let parts = try? APIJSON.decode(Parts.self, data) else { return }
        state = parts.state?.value
        devices = parts.devices?.value
        states = parts.states?.compactMapValues(\.value) ?? [:]
    }

    @concurrent static func read(_ data: Data) async -> Incoming? { Incoming(data) }
}
