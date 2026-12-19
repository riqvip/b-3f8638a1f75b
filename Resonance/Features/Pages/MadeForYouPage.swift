import SwiftUI

nonisolated struct MadeForYouSection: Codable, Hashable, Sendable { var id: String; var title: String; var mixes: [Mix] }
nonisolated struct MadeForYou: Codable, Sendable { var sections: [MadeForYouSection] }

/// Every mix, grouped (web `/made-for-you`): Right now, Daily, Favorites, Discover, genres, eras…
struct MadeForYouPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sections: [MadeForYouSection]?
    @State private var failed = false
    @State private var scroll = PageScroll()

    var body: some View {
        let tint = CollectionStyle.tint("#1c2a24")
        ZStack(alignment: .top) {
            CollectionStyle.bg.ignoresSafeArea()
            PageTintLayer(tint: tint, scroll: scroll, height: 460)
            GeometryReader { geo in
                let cardSize = max(140, ((geo.size.width - 48) / 2).rounded())
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text("Made for you").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                            .accessibilityAddTraits(.isHeader)
                            .trackCollectionTitle(scroll)
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                        if failed {
                            VStack(spacing: 12) {
                                Text("Your mixes couldn’t be loaded.").font(.system(size: 15)).foregroundStyle(Theme.text2)
                                Button {
                                    failed = false
                                    Task { await load() }
                                } label: {
                                    Text("Try again").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.bg)
                                        .padding(.horizontal, 20).frame(height: 36)
                                        .background(Capsule().fill(Theme.text))
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity).padding(.top, 44)
                        } else if let sections {
                            if sections.isEmpty {
                                ContentUnavailableView("No mixes yet", systemImage: "music.note.list",
                                                       description: Text("Mixes are made from what you play. Listen for a while and they’ll show up here."))
                            }
                            ForEach(sections, id: \.id) { s in
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(s.title).font(.system(size: 21, weight: .bold)).foregroundStyle(Theme.text)
                                        .padding(.horizontal, 16)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], alignment: .leading, spacing: 20) {
                                        ForEach(s.mixes) { m in
                                            Card(title: m.title, subtitle: m.subtitle, artwork: m.artworkUrls.first, size: cardSize) {
                                                model.open(.mix(m.id))
                                            }
                                            .contextMenu { MenuItemsView(items: model.collectionMenu(.mix(m), title: m.title)) }
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                                .padding(.top, s.id == sections.first?.id ? 24 : 28)
                            }
                        } else {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                        }
                    }
                    .padding(.bottom, 60)
                }
                .trackCollectionScroll(scroll)
            }
            CollectionTopBar(title: "Made for you", tint: tint, scroll: scroll, onBack: { dismiss() })
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task { await load() }
        .accessibilityIdentifier("madeForYou")
    }

    private func load() async {
        guard let api = model.api else { return }
        if let demo = api.demo { sections = [MadeForYouSection(id: "daily", title: "Your daily mixes", mixes: demo.mixes)]; return }
        do { sections = try await api.send("GET", "/api/mixes", as: MadeForYou.self).sections.filter { !$0.mixes.isEmpty } }
        catch { failed = true }
    }
}
