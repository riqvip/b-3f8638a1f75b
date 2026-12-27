import SwiftUI

/// Settings → Playback → Play counts: how long a song has to play before it counts (web
/// `PlayLengthSettings.svelte`, ADR 0145).
nonisolated enum PlayLengthText {
    static let choices = [5, 10, 15, 20, 30, 45, 60, 90, 120]

    static func label(_ ms: Int) -> String {
        let s = (Double(ms) / 100).rounded() / 10
        if s < 60 { return "\(number(s)) \(s == 1 ? "second" : "seconds")" }
        let min = Int(s / 60)
        let rest = ((s - Double(min) * 60) * 10).rounded() / 10
        return rest > 0 ? "\(min) min \(number(rest)) s" : "\(min) \(min == 1 ? "minute" : "minutes")"
    }

    /// The lengths offered; one set some other way is offered too.
    static func options(current: Int) -> [Int] { Set(choices.map { $0 * 1000 } + [current]).sorted() }

    /// What counting every play, old ones too, from the new number would change.
    static func preview(more: Int, fewer: Int) -> String {
        func plays(_ n: Int) -> String { "\(n.formatted()) past \(n == 1 ? "play" : "plays")" }
        if more > 0 && fewer > 0 { return "\(plays(more)) would start counting and \(plays(fewer)) would stop." }
        if more > 0 { return "\(plays(more)) would start counting." }
        if fewer > 0 { return "\(plays(fewer)) would stop counting." }
        return "No past play would change."
    }

    private static func number(_ n: Double) -> String { n == n.rounded() ? String(Int(n)) : String(n) }
}

struct PlayCountSection: View {
    @Environment(AppModel.self) private var model
    @State private var current: Current?
    @State private var failed = false
    @State private var asking: Asking?
    @State private var saving = false

    nonisolated struct Current: Codable, Sendable { var minMs: Int; var since: String? }
    nonisolated struct Preview: Codable, Sendable { var more: Int; var fewer: Int }

    /// A new number waiting for which plays it applies to.
    struct Asking: Identifiable {
        let ms: Int
        var detail: String
        var id: Int { ms }
    }

    var body: some View {
        Section {
            if let current {
                Picker("Shortest play that counts", selection: Binding(get: { current.minMs }, set: { ms in Task { await ask(ms) } })) {
                    ForEach(PlayLengthText.options(current: current.minMs), id: \.self) { Text(PlayLengthText.label($0)).tag($0) }
                }
                .disabled(saving)
                if let since = current.since.flatMap({ EditLog.date($0) }) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Counting from \(PlayLengthText.label(current.minMs)) since \(since.formatted(date: .abbreviated, time: .omitted)). Older plays keep the number they had.")
                            .font(.system(size: 13)).foregroundStyle(Theme.text2)
                        Button("Count all plays this way") { Task { await ask(current.minMs) } }.disabled(saving)
                    }
                }
            } else if failed {
                HStack {
                    Text("This couldn’t be loaded.").foregroundStyle(Theme.text2)
                    Spacer()
                    Button("Try again") { Task { await load() } }
                }
            } else { ProgressView() }
        } header: { Text("Play counts") } footer: {
            Text("A play counts in Stats, play counts and lists once it has run this long. A song heard to the end always counts, and nothing you played is ever deleted.")
        }
        .task { await load() }
        .confirmationDialog(asking.map { "Count from \(PlayLengthText.label($0.ms)): which plays?" } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { a in
            Button("Only new plays") { save(a.ms, all: false) }
            Button("All plays") { save(a.ms, all: true) }
            Button("Cancel", role: .cancel) {}
        } message: { a in Text(a.detail) }
    }

    private func load() async {
        do { current = try await model.api?.send("GET", "/api/settings/plays", as: Current.self); failed = false }
        catch is CancellationError {} catch { failed = true }
    }

    private func ask(_ ms: Int) async {
        let found = try? await model.api?.send("GET", "/api/settings/plays/preview?min_ms=\(ms)", as: Preview.self)
        let all = found.map { PlayLengthText.preview(more: $0.more, fewer: $0.fewer) } ?? "Couldn’t work out how many would change."
        asking = Asking(ms: ms, detail: "Only new plays leaves past plays as they are. All plays recounts your whole history: \(all)")
    }

    private func save(_ ms: Int, all: Bool) {
        struct Body: Encodable { let minMs: Int; let apply: String }
        saving = true
        model.attempt("change that") {
            defer { saving = false }
            current = try await model.api?.send("PUT", "/api/settings/plays", body: Body(minMs: ms, apply: all ? "all" : "new"), as: Current.self)
            model.say(all ? "Every play now counts from \(PlayLengthText.label(ms))" : "New plays count from \(PlayLengthText.label(ms))")
        }
    }
}
