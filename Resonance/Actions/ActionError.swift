import AppIntents
import Foundation

/// What a Shortcuts action says when it can't do its work.
nonisolated struct ActionError: Error, CustomLocalizedStringResourceConvertible, Equatable {
    var message: String
    init(_ message: String) { self.message = message }

    var localizedStringResource: LocalizedStringResource { "\(message)" }

    static let signedOut = ActionError("Open Resonance and sign in first.")
    static let nothingPlaying = ActionError("Nothing is playing in Resonance.")
}
