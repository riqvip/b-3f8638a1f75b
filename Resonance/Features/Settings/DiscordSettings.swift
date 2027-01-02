import SwiftUI

// Settings → General → Discord status (web `DiscordSettings.svelte`, ADR 0147): one choice for
// every device of who shows what plays, and what each needs for it.

nonisolated struct DiscordLink: Codable, Hashable, Sendable {
    var available: Bool
    var connection: String
    var redirectUri: String
    var linkedAt: String?
    /// The application's bot, which sees whether the owner is on Discord (missing before 0.49).
    var bot: String?

    var linked: Bool { connection != "not_linked" && connection != "refused" }

    /// What the link is doing, in words (web `SERVER_STATE`).
    var state: String {
        switch connection {
        case "idle": "Linked. Your status shows as soon as you play something."
        case "away": "You’re not on Discord right now, so nothing shows."
        case "connecting": "Connecting to Discord…"
        case "connected": "Connected to Discord."
        case "unreachable": "Discord can’t be reached. Resonance keeps trying while you listen."
        case "refused": "Discord no longer accepts the link, so nothing shows right now."
        default: "Not linked."
        }
    }
}

struct DiscordSettingsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var link: DiscordLink?
    @State private var failed = false
    @State private var newId = ""
    @State private var changing = false
    @State private var working = false
    @State private var settingUpBot = false
    @State private var botToken = ""

    private static let portal = URL(string: "https://discord.com/developers/applications")!
    private static let about = [
        "off": "Your profile doesn’t show what you play.",
        "pc_app": "Through Discord on your PC: Resonance and Discord both have to be open there.",
        "server": "Wherever you listen, also on your phone with the PC off. You look online on Discord while it shows, unless you set yourself to Invisible.",
    ]

    var body: some View {
        let prefs = model.preferences
        let d = prefs.discord
        let hasId = !d.appId.isEmpty
        let linked = link?.linked == true
        Form {
            Section {
                Picker("Shown by", selection: Binding(get: { d.status }, set: { prefs.setDiscord(status: $0) })) {
                    Text("Off").tag("off")
                    Text("PC app").tag("pc_app")
                    Text("Server").tag("server")
                }
                .pickerStyle(.segmented)
            } header: { Text("Shown by") } footer: { Text(Self.about[d.status] ?? "") }

            if d.status != "off" {
                Section {
                    if hasId && !changing {
                        HStack {
                            SettingLabel("Application ID", d.appId)
                            Spacer()
                            Button("Change") { newId = d.appId; changing = true }.buttonStyle(.glass).controlSize(.small)
                        }
                    } else {
                        TextField("Application ID", text: $newId).keyboardType(.numberPad)
                        Button("Save ID") { Task { await saveId(unlinkFirst: d.status == "server" && linked) } }
                            .disabled(working || !Self.valid(newId))
                        if hasId { Button("Cancel") { changing = false } }
                    }
                    if d.status == "server", hasId { serverLink }
                } footer: {
                    if !hasId || changing {
                        Text("Discord shows a status only for an app you register, once. Make one named Resonance at discord.com/developers/applications (that name is what “Listening to” shows) and copy its Application ID from the General Information page.")
                    }
                }
            }
            if d.status == "server", linked, let bot = link?.bot { onlyHereSection(d, bot: bot) }
            if d.status == "pc_app" ? hasId : d.status == "server" && hasId && linked {
                Section {
                    Picker("Next to your name", selection: Binding(get: { d.line }, set: { prefs.setDiscord(line: $0) })) {
                        Text("Listening to Resonance").tag("app")
                        Text("Listening to the song").tag("song")
                        Text("Listening to the artist").tag("artist")
                    }
                    Picker("Third line", selection: Binding(get: { d.thirdLine }, set: { prefs.setDiscord(thirdLine: $0) })) {
                        Text("Off").tag("off")
                        Text("Album").tag("album")
                        Text("Fun facts").tag("facts")
                    }
                    if d.thirdLine == "facts" {
                        Picker("When there’s no fact", selection: Binding(get: { d.noFact }, set: { prefs.setDiscord(noFact: $0) })) {
                            Text("Nothing").tag("nothing")
                            Text("Album").tag("album")
                        }
                    }
                    Toggle(isOn: Binding(get: { d.logo }, set: { prefs.setDiscord(logo: $0) })) {
                        SettingLabel("Show the Resonance logo", "The small logo on the cover.")
                    }
                    .tint(Theme.accent)
                } footer: {
                    Text(d.thirdLine == "facts"
                        ? "The third line is something true about you and the song, like “First listen”, “3rd time today” or “Top artist this week”. Not every song has one."
                        : "The third line is under the song and the artist. It also shows when someone points at the cover.")
                }
            }
        }
        .navigationTitle("Discord status")
        // The link may be finished in Safari, and the connection comes and goes with the music.
        .task(id: "\(d.status)|\(phase == .active)") {
            guard d.status == "server", phase == .active else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .accessibilityIdentifier("discordSettings")
    }

    @ViewBuilder private var serverLink: some View {
        if let link {
            if !link.available {
                Text("This server doesn’t have Discord’s library, so it can’t show a status. The PC app still can.").foregroundStyle(Theme.text2)
            } else {
                HStack {
                    SettingLabel("Discord account", link.state)
                    Spacer()
                    if link.linked {
                        Button("Unlink") { Task { await unlink() } }.buttonStyle(.glass).controlSize(.small).disabled(working)
                    }
                }
                if !link.linked {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1. Open your app on Discord’s page. Under Discord Social SDK, send in the short form once.")
                        Text("2. Under OAuth2, turn on Public Client, add this address to Redirects and save:")
                        Text(link.redirectUri).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.text).textSelection(.enabled)
                        Text("3. Link Discord and choose Authorize on Discord’s page.")
                    }
                    .font(.system(size: 14)).foregroundStyle(Theme.text2)
                    .padding(.vertical, 4)
                    Button("Copy the address") { UIPasteboard.general.string = link.redirectUri; model.say("Copied") }
                    Link("Open Discord’s page", destination: Self.portal)
                    Button("Link Discord") { Task { await startLink() } }.disabled(working)
                }
            }
        } else if failed {
            HStack {
                Text("Couldn’t load the link to Discord.").foregroundStyle(Theme.text2)
                Spacer()
                Button("Try again") { Task { await load() } }
            }
        } else { ProgressView() }
    }

    // MARK: Only while I'm on Discord

    private static let botStates = [
        "ready": "It sees when Discord is open on your phone, PC or in a browser.",
        "refused": "Discord no longer accepts the bot’s token, so nothing shows. Set it up again.",
        "no_intent": "Presence Intent was turned off for the bot, so nothing shows. Set it up again.",
    ]

    @ViewBuilder private func onlyHereSection(_ d: SyncedDiscord, bot: String) -> some View {
        let broken = d.onlyHere && (bot == "refused" || bot == "no_intent")
        Section {
            Toggle(isOn: Binding(get: { d.onlyHere && bot != "none" }, set: { on in
                // It needs the bot: without one the switch goes on once that is there.
                if on && bot != "ready" { settingUpBot = true }
                else { settingUpBot = false; model.preferences.setDiscord(onlyHere: on) }
            })) {
                SettingLabel("Only while I’m on Discord", "Your song shows only while Discord is open on your phone, PC or in a browser. Otherwise you stay offline there.")
            }
            .tint(Theme.accent)
            if settingUpBot || broken {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Self.botStates[bot] ?? "Discord only tells a bot whether you’re online. Your Resonance app has one: it sits in a server with you and does nothing else.")
                    Text("1. On Discord’s page, open your app and go to Bot. Turn on Presence Intent and save.")
                    Text("2. Add the bot to a server you’re in. An empty one of your own is best.")
                    Text("3. Back under Bot, tap Reset Token, copy it and paste it here.")
                }
                .font(.system(size: 14)).foregroundStyle(Theme.text2)
                .padding(.vertical, 4)
                Link("Open Discord’s page", destination: Self.portal)
                if let invite = URL(string: "https://discord.com/oauth2/authorize?client_id=\(d.appId)&scope=bot&permissions=0") {
                    Link("Add the bot to a server", destination: invite)
                }
                SecureField("Bot token", text: $botToken)
                Button("Save") { Task { await saveBot() } }
                    .disabled(working || botToken.trimmingCharacters(in: .whitespacesAndNewlines).count < 20)
                if settingUpBot { Button("Cancel") { settingUpBot = false; botToken = "" } }
            } else if bot != "none" {
                HStack {
                    SettingLabel("Bot", Self.botStates[bot] ?? "")
                    Spacer()
                    Button("Remove") { Task { await removeBot() } }.buttonStyle(.glass).controlSize(.small).disabled(working)
                }
            }
        }
    }

    private func saveBot() async {
        struct Body: Encodable { let token: String }
        working = true
        defer { working = false }
        do {
            let body = Body(token: botToken.trimmingCharacters(in: .whitespacesAndNewlines))
            link = try await model.api?.send("PUT", "/api/discord/bot", body: body, as: DiscordLink.self)
            botToken = ""
            settingUpBot = false
            model.preferences.setDiscord(onlyHere: true)
            model.say("The bot is set up")
        } catch {
            let why = switch (error as? APIError)?.code {
            case "bot_refused": "Discord doesn’t accept that token. Copy it again under Bot, Reset Token."
            case "bot_no_intent": "Presence Intent is still off. Turn it on under Bot and save there first."
            case "bot_no_server": "The bot isn’t in a server with you yet. Add it to one of yours first."
            default: "Discord couldn’t be reached. Please try again."
            }
            model.say(why)
        }
    }

    private func removeBot() async {
        guard await model.dialogs.confirm(title: "Remove the bot?", message: "Your status then shows whenever music plays, also with Discord closed.",
                                          confirmLabel: "Remove", danger: true) else { return }
        working = true
        defer { working = false }
        do {
            link = try await model.api?.send("DELETE", "/api/discord/bot", as: DiscordLink.self)
            model.preferences.setDiscord(onlyHere: false)
        } catch { model.say("Couldn’t remove it. Please try again.") }
    }

    nonisolated static func valid(_ id: String) -> Bool {
        let text = id.trimmingCharacters(in: .whitespaces)
        return (15...22).contains(text.count) && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    private func load() async {
        do {
            link = try await model.api?.send("GET", "/api/discord", as: DiscordLink.self)
            failed = false
        } catch is CancellationError {} catch { failed = true }
    }

    private func saveId(unlinkFirst: Bool) async {
        let id = newId.trimmingCharacters(in: .whitespaces)
        if unlinkFirst {
            guard await model.dialogs.confirm(title: "Change the Application ID?",
                                              message: "Saving a new ID unlinks Discord until you link it again.", confirmLabel: "Change") else { return }
        }
        working = true
        defer { working = false }
        do {
            if unlinkFirst { try await model.api?.call("DELETE", "/api/discord/link") }
            model.preferences.setDiscord(appId: id)
            changing = false
            await load()
        } catch { model.say("Couldn’t save the Application ID. Please try again.") }
    }

    private func startLink() async {
        struct Answer: Decodable { let authorizeUrl: String }
        working = true
        defer { working = false }
        do {
            guard let answer = try await model.api?.send("POST", "/api/discord/link", as: Answer.self),
                  let url = URL(string: answer.authorizeUrl) else { return }
            openURL(url)
        } catch { model.say("Couldn’t start linking. Please try again.") }
    }

    private func unlink() async {
        guard await model.dialogs.confirm(title: "Unlink Discord?", message: "The server can’t show your status anymore until you link it again.",
                                          confirmLabel: "Unlink", danger: true) else { return }
        working = true
        defer { working = false }
        do { try await model.api?.call("DELETE", "/api/discord/link"); await load() }
        catch { model.say("Couldn’t reach Discord to unlink. Please try again.") }
    }
}
