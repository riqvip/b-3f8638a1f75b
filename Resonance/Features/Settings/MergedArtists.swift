import SwiftUI

/// Settings → Library → Merged artists: every artist merge, with Unmerge to split it back (web
/// `MergedArtists.svelte`).
struct MergedArtistsPage: View {
    @Environment(AppModel.self) private var model
    @State private var merges: [Merge]?
    @State private var cursor: String?
    @State private var error: Error?
    @State private var busy: String?

    nonisolated struct Merge: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var kept: ArtistSummary
        var mergedName: String
        var mergedPhotoUrl: String?
        var createdAt: String
        var exact: Bool
        var canUnmerge: Bool
    }
    nonisolated struct Page: Codable, Sendable { var merges: [Merge]; var nextCursor: String? }

    var body: some View {
        List {
            Section {
                if let merges {
                    if merges.isEmpty { Text("You haven’t merged any artists.").foregroundStyle(Theme.text2) }
                    ForEach(merges) { m in row(m) }
                    if cursor != nil { ProgressView().frame(maxWidth: .infinity).task { await load(more: true) } }
                } else if let error {
                    ErrorView(error: error) { await load(more: false) }
                } else { ProgressView() }
            } footer: { Text("Artists you merged into one page. The other name still finds the page in search.") }
        }
        .navigationTitle("Merged artists")
        .task { await load(more: false) }
        .refreshable { await load(more: false) }
    }

    private func row(_ m: Merge) -> some View {
        HStack(spacing: 12) {
            Button { model.open(.artist(m.kept.id)) } label: {
                HStack(spacing: 12) {
                    ArtworkView(path: m.kept.artworkUrl ?? m.mergedPhotoUrl, size: 44, shape: .circle, symbol: "person.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.kept.name).foregroundStyle(Theme.text).lineLimit(1)
                        Text("Merged with \(m.mergedName) · \(Format.relative(m.createdAt))\(m.exact ? "" : " · older merge")")
                            .font(.footnote).foregroundStyle(Theme.text2).lineLimit(2)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            if m.canUnmerge {
                Button("Unmerge") { Task { await unmerge(m) } }.buttonStyle(.glass).controlSize(.small).disabled(busy != nil)
            }
        }
    }

    private func load(more: Bool) async {
        guard let api = model.api else { return }
        do {
            let page: Page = try await api.send("GET", "/api/artists/merges" + (more ? cursor.map { "?cursor=\($0.queryEscaped)" } ?? "" : ""))
            merges = (more ? merges ?? [] : []) + page.merges
            cursor = page.nextCursor
            error = nil
        } catch is CancellationError {} catch {
            cursor = nil
            if merges == nil { self.error = error }
        }
    }

    private func unmerge(_ m: Merge) async {
        let ok = await model.dialogs.confirm(
            title: "Unmerge \(m.mergedName)?",
            message: m.exact
                ? "\(m.mergedName) gets its own page again, with the songs, albums and likes it had. Anything you added to \(m.kept.name) since stays there."
                : "This merge was made before Resonance kept a record of what moved, so the split is a best guess: \(m.mergedName) gets back the YouTube Music profiles and songs under that name. You can merge again if it isn’t right.",
            confirmLabel: "Unmerge")
        guard ok, let api = model.api else { return }
        busy = m.id
        defer { busy = nil }
        do {
            try await api.call("POST", "/api/artists/merges/\(m.id)/unmerge")
            model.say("\(m.mergedName) has its own page again.")
            await load(more: false)
        } catch {
            let why = switch (error as? APIError)?.code {
            case "unmerge_inexact": "Resonance can’t tell which songs were \(m.mergedName)’s, so it can’t split them."
            case "unmerge_order": "\(m.kept.name) was merged again later. Unmerge the newer one first."
            default: "Couldn’t unmerge. Please try again."
            }
            model.say(why)
        }
    }
}
