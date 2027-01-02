import CoreSpotlight
import BackgroundTasks
import Combine
import Foundation
import SwiftUI
import UIKit

nonisolated final class BackgroundRefreshBox: @unchecked Sendable {
    private let task: BGAppRefreshTask
    private let lock = NSLock()
    private var finished = false

    init(_ task: BGAppRefreshTask) { self.task = task }

    func complete(_ success: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        task.setTaskCompleted(success: success)
    }
}

/// Background downloads finish while the app is closed; iOS wakes it to hand them over.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static weak var downloads: Downloads?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        AppModel.shared.reminders.listen()
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: downloadRefreshTaskId, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = BackgroundRefreshBox(refresh)
            refresh.expirationHandler = {
                Task { @MainActor in box.complete(false) }
            }
            Task { @MainActor in
                await AppDelegate.downloads?.sync()
                AppDelegate.downloads?.scheduleBackgroundRefresh()
                box.complete(true)
            }
        }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Self.downloads?.setBackgroundDone(completionHandler)
    }
}

@main
struct ResonanceApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("accentColor") private var accentColor = "#3ddc97"
    @AppStorage("accentMode") private var accentMode = "preset"
    @AppStorage("accentSongColor") private var accentSongColor = ""

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(scheme)
                .tint(Theme.text)
                .onChange(of: Playback(model: model).track?.artworkColor) { _, color in
                    // "Match the song": the accent follows the playing song's cover colour.
                    if let color { accentSongColor = color }
                }
                .onOpenURL { url in
                    if let link = AppLink.music(in: url) { model.searchFor(link) }
                    if AppLink.isPlayer(url), Playback(model: model).track != nil { model.showNowPlaying = true }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { model.open(found: id) }
                }
                .onChange(of: phase) { _, now in
                    switch now {
                    case .active: model.becameActive()
                    case .background: model.wentToBackground()
                    default: break
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    model.devices.goodbye()
                    model.widgets?.closing()
                }
                .task {
                    // Saves the queue now and then so it's there when the app opens again.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(3))
                        model.queue.tick(model.player)
                    }
                }
        }
    }

    private var scheme: ColorScheme? {
        let forced = ProcessInfo.processInfo.arguments.firstIndex(of: "--appearance").flatMap { ProcessInfo.processInfo.arguments[safe: $0 + 1] }
        switch forced ?? appearance {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.signedIn {
                MainTabs().overlay {
                    if model.signInEnded { SignInView(again: true).background(Theme.bg.ignoresSafeArea()).transition(.opacity) }
                }
            } else {
                SignInView()
            }
        }
        .animation(.default, value: model.signedIn)
        .animation(.default, value: model.signInEnded)
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tabBarStyle") private var tabBarStyle = "spotify"
    /// The other device's volume after a volume-button press, shown for a moment.
    @State private var remoteVolume = RemoteVolumeBannerState.shared

    var body: some View {
        @Bindable var model = model
        Group {
            if tabBarStyle == "liquidGlass" {
                liquidGlassTabs
            } else {
                spotifyTabs
            }
        }
        .background {
            // Only while controlling another device: the hidden volume view this needs also hides
            // iOS's own volume indicator, which should show whenever the phone plays itself.
            if model.devices.remote?.device.online == true && !model.isDemo {
                VolumeKeys(active: true) { delta in
                    guard let r = model.devices.remote else { return }
                    let value = max(0, min(1, r.state.volume + delta))
                    model.devices.control("volume", ["value": .number((value * 100).rounded() / 100)])
                    remoteVolume.show(name: r.device.name, value: value)
                }
                .frame(width: 1, height: 1)
            }
        }
        .overlay(alignment: .top) {
            if let v = remoteVolume.current {
                RemoteVolumeBanner(name: v.name, value: v.value)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .fullScreenCover(isPresented: $model.showNowPlaying) {
            // Clear, so the page shows behind the player while it's swiped down.
            NowPlayingView().sheetDialogs().presentationBackground(.clear)
        }
        // While Now playing is open it shows the sheets itself (a sheet can't open behind it).
        .appSheets(model, active: !model.showNowPlaying)
        // The profile menu slides in from the left over the tabs, as Spotify's does.
        .overlay {
            ZStack(alignment: .leading) {
                if model.showProfile {
                    LibraryPalette.drawerScrim
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture { model.showProfile = false }
                    ProfileDrawer()
                        .transition(.move(edge: .leading))
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.88), value: model.showProfile)
        }
        // The "+" create sheet: a floating card inset 8 pt from the screen edges.
        .overlay {
            ZStack(alignment: .bottom) {
                if model.showCreate {
                    LibraryPalette.sheetScrim
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture { model.showCreate = false }
                    CreateDrawer()
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom))
                }
            }
            .ignoresSafeArea()
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: model.showCreate)
        }
        // An album's cover, over everything.
        .overlay {
            if let cover = model.cover { CoverViewer(cover: cover) { model.cover = nil } }
        }
        .sheet(isPresented: Binding(get: { !model.showNowPlaying && model.showDevices }, set: { model.showDevices = $0 })) {
            // DevicesSheet sets its own glass half/full detents.
            DevicesSheet()
        }
        .sheet(isPresented: $model.showSyncNotes) {
            SyncNotesSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .top) { ToastOverlay() }
        .dialogHost()
        .task { await model.refreshLikes() }
        .task { await DemoScreens.apply(model) }
    }

    // MARK: Spotify tab bar (the default)

    /// The three stacks stay alive (hidden, not rebuilt) so each tab keeps its scroll position
    /// and navigation path; the tab bar is Spotify's flat bar rather than the system glass one.
    private var spotifyTabs: some View {
        @Bindable var model = model
        // The bar sits under the pages instead of over them: pages inside a navigation stack
        // don't hear of a bar laid over the stack, so their last rows ended up behind it.
        return VStack(spacing: 0) {
            ZStack {
                tabContent(.home) {
                    NavigationStack(path: $model.homePath) {
                        HomeView().routes()
                    }
                }
                tabContent(.search) {
                    NavigationStack(path: $model.searchPath) {
                        SearchView().routes()
                    }
                }
                tabContent(.library) {
                    NavigationStack(path: $model.libraryPath) {
                        LibraryView().routes()
                    }
                }
            }
            bottomBar
        }
        // As in Spotify the keyboard slides over the mini player and tab bar instead of pushing
        // them up above it.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // Switching tabs is instant: no cross-fade of the stacks or the tab icons.
        .animation(nil, value: model.tab)
    }

    /// Keeps every tab's view tree mounted (so scroll offsets and navigation paths survive tab
    /// switches) while showing only the selected one.
    @ViewBuilder private func tabContent<Content: View>(_ tab: AppTab, @ViewBuilder content: () -> Content) -> some View {
        let selected = model.tab == tab
        content()
            .opacity(selected ? 1 : 0)
            .allowsHitTesting(selected)
            .accessibilityHidden(!selected)
            .zIndex(selected ? 1 : 0)
    }

    /// Spotify's bottom chrome: the mini player sits inset above a flat, full-width tab bar on
    /// the page background, with the home indicator area filled in underneath.
    private var bottomBar: some View {
        VStack(spacing: 0) {
            if model.player.current != nil || model.devices.remote != nil {
                // Outside the system tab bar the accessory placement is nil, which MiniPlayer
                // already lays out as the full (expanded) player.
                MiniPlayer()
                    .padding(.horizontal, 8)
            }
            SpotifyTabBar()
        }
        .background(Theme.surface.ignoresSafeArea(edges: .bottom))
    }

    // MARK: Liquid Glass tab bar (iOS 27 TabView)

    /// The native tab bar with the system Liquid Glass material, the mini player in the
    /// tab view's bottom accessory, and the same custom pages.
    private var liquidGlassTabs: some View {
        @Bindable var model = model
        return TabView(selection: Binding(get: { model.tab }, set: { next in
            guard next != model.tab else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { model.tab = next }
        })) {
            Tab(value: AppTab.home) {
                NavigationStack(path: $model.homePath) {
                    HomeView().routes()
                }
            } label: {
                tabLabel("Home", tab: .home, symbol: "house", selectedSymbol: "house.fill")
            }
            Tab(value: AppTab.search) {
                NavigationStack(path: $model.searchPath) {
                    SearchView().routes()
                }
            } label: {
                tabLabel("Search", tab: .search, symbol: "magnifyingglass")
            }
            Tab(value: AppTab.library) {
                NavigationStack(path: $model.libraryPath) {
                    LibraryView().routes()
                }
            } label: {
                tabLabel("Your Library", tab: .library, symbol: "books.vertical", selectedSymbol: "books.vertical.fill")
            }
        }
        // iOS's own rule: small on the way down, open again at the top or with a tap. Opened from
        // here on the way up, the tabs and the mini player were drawn on top of each other until the
        // page stood still (batch 26, tried with SwiftUI and UIKit).
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: model.player.current != nil || model.devices.remote != nil) {
            MiniPlayer(glass: true)
        }
        .background {
            // SwiftUI's tab bar doesn't report a tap on the already-selected tab; UIKit's
            // does, so this keeps tap-to-root/scroll-to-top working in the native style too.
            let tabs: [AppTab] = [.home, .search, .library]
            TabBarReselectObserver(
                selectedIndex: { tabs.firstIndex(of: model.tab) ?? 0 },
                isSmall: { model.tabBarSmall },
                onReselect: { index in
                    guard tabs.indices.contains(index) else { return }
                    Haptics.selection()
                    model.reselect(tabs[index])
                }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        }
        .animation(nil, value: model.tab)
    }

    /// Tab bar items don't use the automatic `.fill` symbol variant: unselected tabs keep the
    /// hollow icon, and only the selected tab shows the filled one (or a bolder search glyph).
    private func tabLabel(_ title: String, tab: AppTab, symbol: String, selectedSymbol: String? = nil) -> some View {
        let selected = model.tab == tab
        let color = selected ? Theme.text : Theme.text2
        let name = selected ? (selectedSymbol ?? symbol) : symbol
        let weight: Font.Weight = selected && selectedSymbol == nil ? .bold : .regular
        return Label {
            Text(title).foregroundStyle(color)
        } icon: {
            Image(systemName: name)
                .font(.system(size: 20, weight: weight))
                .foregroundStyle(color)
                .environment(\.symbolVariants, .none)
        }
    }
}

/// Spotify's bottom tab bar: equal thirds, 22 pt icons over 11 pt labels, selected in white and
/// unselected in grey. Unselected icons stay hollow; the selected one is filled (or bolder for
/// Search, which has no filled variant). Tapping the current tab pops to its root or scrolls to
/// the top; switching tabs has no animation.
private struct SpotifyTabBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            tabButton("Home", tab: .home, symbol: "house", selectedSymbol: "house.fill")
            tabButton("Search", tab: .search, symbol: "magnifyingglass")
            tabButton("Your Library", tab: .library, symbol: "books.vertical", selectedSymbol: "books.vertical.fill")
        }
        .padding(.top, 11)
        .padding(.bottom, 1)
        .frame(maxWidth: .infinity)
        .background(Theme.surface)
        .transaction { $0.disablesAnimations = true }
    }

    private func tabButton(_ title: String, tab: AppTab, symbol: String, selectedSymbol: String? = nil) -> some View {
        let selected = model.tab == tab
        let name = selected ? (selectedSymbol ?? symbol) : symbol
        let weight: Font.Weight = selected && selectedSymbol == nil ? .bold : .regular
        let color = selected ? Theme.text : Theme.text2
        return Button {
            Haptics.selection()
            if model.tab == tab {
                model.reselect(tab)
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { model.tab = tab }
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: name)
                    .font(.system(size: 22, weight: weight))
                    .environment(\.symbolVariants, .none)
                    .contentTransition(.identity)
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Watches the system tab bar for taps on the selected tab. A transparent background view finds
/// the underlying `UITabBar` once it is in a window and adds a non-blocking tap recognizer.
private struct TabBarReselectObserver: UIViewRepresentable {
    let selectedIndex: () -> Int
    /// Whether the bar is the small one: a tap on it only opens it.
    let isSmall: () -> Bool
    let onReselect: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedIndex: selectedIndex, isSmall: isSmall, onReselect: onReselect)
    }

    func makeUIView(context: Context) -> ReselectView {
        let view = ReselectView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onMoveToWindow = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.attach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: ReselectView, context: Context) {
        context.coordinator.selectedIndex = selectedIndex
        context.coordinator.isSmall = isSmall
        context.coordinator.onReselect = onReselect
        if uiView.window != nil { context.coordinator.attach(from: uiView) }
    }

    final class ReselectView: UIView {
        var onMoveToWindow: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { onMoveToWindow?() }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var selectedIndex: () -> Int
        var isSmall: () -> Bool
        var onReselect: (Int) -> Void
        weak var tabBar: UITabBar?
        private var attempts = 0
        private var pendingIndex: Int?

        init(selectedIndex: @escaping () -> Int, isSmall: @escaping () -> Bool, onReselect: @escaping (Int) -> Void) {
            self.selectedIndex = selectedIndex
            self.isSmall = isSmall
            self.onReselect = onReselect
        }

        func attach(from view: UIView) {
            guard tabBar == nil, attempts < 12 else { return }
            attempts += 1
            guard let window = view.window, let bar = Self.findTabBar(in: window) else {
                // The accessory can appear before UIKit installs the system tab bar.
                Task { @MainActor [weak self, weak view] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard let self, let view else { return }
                    self.attach(from: view)
                }
                return
            }
            // A zero-duration long press reports touch-down, before the system changes the
            // selection, so a tap on another tab is never mistaken for a re-tap.
            let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
            press.minimumPressDuration = 0
            press.cancelsTouchesInView = false
            press.delaysTouchesBegan = false
            press.delaysTouchesEnded = false
            press.delegate = self
            bar.addGestureRecognizer(press)
            tabBar = bar
        }

        @objc private func handlePress(_ gesture: UILongPressGestureRecognizer) {
            guard let bar = gesture.view as? UITabBar else { return }
            let index = Self.index(of: gesture.location(in: bar), in: bar)
            switch gesture.state {
            case .began:
                pendingIndex = index == selectedIndex() && !isSmall() ? index : nil
            case .ended:
                if let pending = pendingIndex, index == pending { onReselect(pending) }
                pendingIndex = nil
            case .cancelled, .failed:
                pendingIndex = nil
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        private static func findTabBar(in view: UIView) -> UITabBar? {
            if let bar = view as? UITabBar, !bar.isHidden, bar.alpha > 0.01 { return bar }
            for sub in view.subviews {
                if let bar = findTabBar(in: sub) { return bar }
            }
            return nil
        }

        private static func index(of point: CGPoint, in bar: UITabBar) -> Int {
            let count = max(1, bar.items?.count ?? 3)
            let buttons = tabButtons(in: bar)
            if buttons.count == count, let hit = buttons.firstIndex(where: { $0.convert($0.bounds, to: bar).contains(point) }) {
                return hit
            }
            // Liquid Glass tab bars may nest their buttons; fall back to equal slots.
            let width = bar.bounds.width / CGFloat(max(1, count))
            return min(count - 1, max(0, Int(point.x / max(1, width))))
        }

        private static func tabButtons(in bar: UITabBar) -> [UIView] {
            var found: [UIView] = []
            func walk(_ view: UIView) {
                if String(describing: type(of: view)).contains("TabBarButton") {
                    found.append(view)
                    return
                }
                for sub in view.subviews { walk(sub) }
            }
            walk(bar)
            return found.sorted { $0.convert($0.bounds, to: bar).minX < $1.convert($1.bounds, to: bar).minX }
        }
    }
}

extension View {
    func routes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .playlist(let id): PlaylistPage(id: id)
            case .album(let id): AlbumPage(id: id)
            case .release(let album, let id): AlbumPage(id: album, release: id)
            case .song(let album, let release, let track): AlbumPage(id: album, release: release, highlight: track)
            case .notifications: NotificationsView()
            case .artist(let id): ArtistPage(id: id)
            case .discography(let id): DiscographyPage(id: id)
            case .ytPlaylist(let id): PlaylistPage(youtube: id)
            case .mix(let id): MixPage(id: id)
            case .liked: LikedPage()
            case .chart(let id): ChartsPage(initial: id)
            case .charts: ChartsPage(initial: nil)
            case .madeForYou: MadeForYouPage()
            case .settingsPage(let page):
                switch page {
                case "general": GeneralSettingsPage()
                case "playback": PlaybackSettingsPage()
                case "notifications": NotificationSettingsPage()
                case "reminders": ReminderSettingsPage()
                case "apps": AppsSettingsPage()
                case "device": ThisPhoneSettingsPage()
                case "library": LibrarySettingsPage()
                case "details": DetailsSettingsPage()
                case "account": AccountSettingsPage()
                default: SystemSettingsPage()
                }
            case .folder(let id): FolderPage(id: id)
            case .settings: SettingsView()
            case .history: HistoryView()
            case .stats: StatsView()
            case .statsMonth(let first): StatsView(month: first)
            case .deleted: DeletedView()
            case .downloads: DownloadsPage()
            case .local: LocalFilesPage()
            case .clips: ClipsPage()
            case .manage(let page):
                switch page {
                case "spotify": SpotifyView()
                case "uploads": UploadsView()
                case "matching": MatchingView()
                case "autochanges": AutoChangesView()
                case "duplicates": DuplicatesView()
                case "storage": StorageSettingsPage()
                case "sources": SourcesSettingsPage()
                default: SystemView()
                }
            }
        }
    }
}

/// The remote-volume banner state, shared by the tabs and the full-screen player (a cover
/// hides the tabs' own overlay).
@Observable
final class RemoteVolumeBannerState {
    struct Banner: Equatable {
        let id = UUID()
        let name: String
        let value: Double
    }

    static let shared = RemoteVolumeBannerState()
    var current: Banner?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    func show(name: String, value: Double) {
        hideTask?.cancel()
        let next = Banner(name: name, value: value)
        withAnimation(.snappy) { current = next }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled, let self, self.current?.id == next.id else { return }
            withAnimation(.easeOut) { self.current = nil }
        }
    }
}

/// What edits made offline did when they synced: lost to a newer change, or replaced one.
/// iOS's volume banner can't show another device's volume, so this does, in glass.
struct RemoteVolumeBanner: View {
    let name: String
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: value == 0 ? "speaker.slash.fill" : value < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                .font(.system(size: 15, weight: .semibold)).frame(width: 22)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(Theme.text).frame(width: geo.size.width * value)
                    }
                }
                .frame(height: 5)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(width: 230)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) volume \(Int((value * 100).rounded())) percent")
    }
}

struct SyncNotesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.edits.notes.isEmpty {
                    ContentUnavailableView("All synced", systemImage: "checkmark.icloud")
                }
                ForEach(model.edits.notes) { note in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(note.title).font(.system(size: 15, weight: .semibold))
                        Text(note.detail).font(.system(size: 13)).foregroundStyle(Theme.text2)
                        HStack {
                            if note.fix != nil {
                                Button(note.fixLabel) { Task { await model.edits.apply(note) } }
                                    .buttonStyle(.glassProminent)
                            }
                            Button("OK") { model.edits.discard(note) }
                                .buttonStyle(.glass)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Synced changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .onChange(of: model.edits.notes.isEmpty) { _, empty in if empty { dismiss() } }
        .presentationBackground(Theme.surface)
        .accessibilityIdentifier("syncNotes")
    }
}

/// Toasts and offers, on top of the tabs and of Now playing (a full-screen cover hides the tabs' own).
struct ToastOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack {
            if let offer = model.offer {
                HStack(spacing: 14) {
                    Text(offer.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Button(offer.label) { Haptics.tap(); offer.run(); model.offer = nil }
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
                    Button { model.offer = nil } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                        .foregroundStyle(Theme.text2)
                        .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: offer.id) {
                    try? await Task.sleep(for: .seconds(12))
                    if model.offer?.id == offer.id { model.offer = nil }
                }
                .accessibilityIdentifier("offer")
            } else if let toast = model.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
            }
            ReminderCard()
        }
        .animation(.snappy, value: model.reminders.card)
        // The music plays here by now, started from a shortcut or a widget: nothing to continue.
        .onChange(of: model.player.isPlaying, initial: true) { _, playing in
            if playing, model.offer?.handoff == true { model.offer = nil }
        }
        .animation(.snappy, value: model.toast)
        .animation(.snappy, value: model.offer)
    }
}
