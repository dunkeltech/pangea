// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import AppKit
import Carbon.HIToolbox

/// AI settings: master switch, API key (→ Keychain), model choices and debounce.
struct SettingsView: View {
    @Bindable var settings: AISettings
    @Bindable var appearance: AppearanceSettings
    @Bindable var behavior: BehaviorSettings
    @ObservedObject var miroAuth: MiroAuth
    @ObservedObject var googleAuth: GoogleAuth
    @ObservedObject var profileManager: ProfileManager
    /// Triggered when the embedding model changes (re-embed all notes).
    var onEmbeddingModelChanged: () -> Void
    /// Triggered when the search hotkey changes (re-register the global hotkey).
    var onHotkeyChanged: (HotkeyCombo) -> Void
    /// Triggered when the chat hotkey changes.
    var onChatHotkeyChanged: (HotkeyCombo) -> Void
    /// Triggered when the new-note hotkey changes.
    var onNewNoteHotkeyChanged: (HotkeyCombo) -> Void
    /// Triggered when the research hotkey changes.
    var onResearchHotkeyChanged: (HotkeyCombo) -> Void
    /// Triggered when the overview hotkey changes.
    var onOverviewHotkeyChanged: (HotkeyCombo) -> Void

    @State private var apiKey = ""
    @State private var showPrivacyNotice = false
    @State private var launchAtLogin = LoginItemService.isEnabled
    @State private var hotkey = HotkeyStore.searchHotkey
    @State private var chatHotkey = HotkeyStore.chatHotkey
    @State private var newNoteHotkey = HotkeyStore.newNoteHotkey
    @State private var researchHotkey = HotkeyStore.researchHotkey
    @State private var overviewHotkey = HotkeyStore.overviewHotkey
    @State private var newChatModel = ""
    @State private var miroClientID = ""
    @State private var miroClientSecret = ""
    @State private var miroBoard = ""
    @State private var miroBusy = false
    @State private var miroError: String?
    @State private var miroBrowserID = ""
    @State private var miroBrowsers: [MiroBrowser.Option] = []
    @State private var googleClientID = ""
    @State private var googleClientSecret = ""
    @State private var googleBusy = false
    @State private var googleError: String?
    @State private var googleWebSignedOut = false
    @State private var newProfileName = ""
    private let fontFamilies = NSFontManager.shared.availableFontFamilies

    var body: some View {
        TabView {
            appearanceTab
                .tabItem { Label("Appearance", systemImage: "textformat") }
            aiTab
                .tabItem { Label("AI", systemImage: "sparkles") }
            integrationsTab
                .tabItem { Label("Integrations", systemImage: "square.and.arrow.up") }
            profileTab
                .tabItem { Label("Profiles", systemImage: "person.2") }
            behaviorTab
                .tabItem { Label("Behavior", systemImage: "gearshape") }
        }
        .frame(width: 500, height: 480)
        .onAppear {
            apiKey = KeychainStore.apiKey() ?? ""
            launchAtLogin = LoginItemService.isEnabled
            miroClientID = MiroCredentials.clientID
            miroClientSecret = MiroCredentials.clientSecret
            miroBoard = MiroCredentials.boardRef
            miroBrowserID = MiroBrowser.selectedBundleID
            miroBrowsers = MiroBrowser.installed()
            googleClientID = GoogleCredentials.clientID
            googleClientSecret = GoogleCredentials.clientSecret
        }
        .alert("About AI", isPresented: $showPrivacyNotice) {
            Button("Got it", role: .cancel) {}
        } message: {
            Text("While AI is on, note contents are sent to OpenRouter automatically "
                 + "(debounced as you type) to generate embeddings.")
        }
    }

    // MARK: - Tabs

    private var appearanceTab: some View {
        Form {
            Section("Font") {
                Picker("Typeface", selection: $appearance.fontName) {
                    ForEach(fontFamilies, id: \.self) { family in Text(family).tag(family) }
                }
                LabeledContent("Font size") {
                    Stepper(value: $appearance.fontSize, in: 9...30, step: 1) {
                        Text("\(Int(appearance.fontSize)) pt")
                    }
                }
            }
            Section("Formatting") {
                Toggle("Format lists automatically", isOn: $appearance.autoListFormatting)
            }
        }
        .formStyle(.grouped)
    }

    private var aiTab: some View {
        Form {
            Section {
                Toggle("Enable AI", isOn: $settings.isEnabled)
                    .onChange(of: settings.isEnabled) { _, isOn in
                        if isOn { showPrivacyNotice = true }
                    }
                Text("With AI off, no note content ever leaves the device.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("OpenRouter") {
                SecureField("API key", text: $apiKey).onSubmit(saveKey)
                Button("Save key", action: saveKey).disabled(apiKey.isEmpty)
            }

            Section("Embedding model") {
                TextField("Model", text: $settings.embeddingModel)
                    .onChange(of: settings.embeddingModel) { _, _ in onEmbeddingModelChanged() }
                Text("e.g. openai/text-embedding-3-small, baai/bge-m3.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Chat models") {
                ForEach(settings.chatModels, id: \.self) { model in
                    HStack {
                        Text(model)
                        Spacer()
                        Button {
                            settings.chatModels.removeAll { $0 == model }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .disabled(settings.chatModels.count <= 1)
                    }
                }
                HStack {
                    TextField("Add model…", text: $newChatModel)
                        .onSubmit(addChatModel)
                    Button("Add", action: addChatModel)
                        .disabled(newChatModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Selectable in the chats (note chat + AI research), e.g. anthropic/claude-3.5-sonnet, openai/gpt-4o.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Research tools") {
                Text("Enabled tools let the AI research take actions from your Mac. Only turn on what you want.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(ResearchTools.catalog) { tool in
                    Toggle(isOn: Binding(
                        get: { settings.enabledResearchTools.contains(tool.id) },
                        set: { on in
                            if on { settings.enabledResearchTools.insert(tool.id) }
                            else { settings.enabledResearchTools.remove(tool.id) }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.title)
                            Text(tool.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var integrationsTab: some View {
        Form {
            Section("Miro") {
                if miroAuth.isConnected {
                    LabeledContent("Status") {
                        Label("Connected", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    Button("Disconnect", role: .destructive) { miroAuth.disconnect() }
                } else {
                    LabeledContent("Status") {
                        Label("Not connected", systemImage: "xmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        connectMiro()
                    } label: {
                        if miroBusy { ProgressView().controlSize(.small) }
                        else { Text("Connect to Miro") }
                    }
                    .disabled(miroBusy || miroClientID.isEmpty || miroClientSecret.isEmpty)
                }
                if let miroError {
                    Text(miroError).font(.caption).foregroundStyle(.red)
                }
                Picker("Browser for login", selection: $miroBrowserID) {
                    Text("Default browser").tag("")
                    ForEach(miroBrowsers) { Text($0.name).tag($0.id) }
                }
                .onChange(of: miroBrowserID) { _, value in MiroBrowser.selectedBundleID = value }
                Text("If you're signed in to Miro in a specific browser, pick it here.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Miro app (one-time setup)") {
                TextField("client_id", text: $miroClientID)
                    .onChange(of: miroClientID) { _, value in MiroCredentials.clientID = value }
                SecureField("client_secret", text: $miroClientSecret)
                    .onChange(of: miroClientSecret) { _, value in MiroCredentials.clientSecret = value }
                Text("Create an app in the Miro developer console, set the redirect URI exactly to "
                     + "“http://localhost:51703/callback”, and enable the scopes boards:read and "
                     + "boards:write. Then paste client_id and client_secret here.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Default board") {
                TextField("Board URL or ID", text: $miroBoard)
                    .onChange(of: miroBoard) { _, value in MiroCredentials.boardRef = value }
                Text("Pre-selected on export. You can still pick any of your Miro boards there. "
                     + "Full board URL (…/board/…) or the bare board ID.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Google") {
                if googleAuth.isConnected {
                    LabeledContent("Status") {
                        Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Button("Disconnect", role: .destructive) { googleAuth.disconnect() }
                } else {
                    LabeledContent("Status") {
                        Label("Not connected", systemImage: "xmark.circle").foregroundStyle(.secondary)
                    }
                    Button {
                        connectGoogle()
                    } label: {
                        if googleBusy { ProgressView().controlSize(.small) }
                        else { Text("Connect to Google") }
                    }
                    .disabled(googleBusy || googleClientID.isEmpty || googleClientSecret.isEmpty)
                }
                if let googleError {
                    Text(googleError).font(.caption).foregroundStyle(.red)
                }
                Button("Reset preview sign-in") {
                    Task { await EmbedWebSession.signOut(); googleWebSignedOut = true }
                }
                Text(googleWebSignedOut
                     ? "Session cleared. The next time you open a preview you can sign in with a different account."
                     : "Clears the Google sign-in inside the embedded document preview (separate from the API login above) — e.g. to switch accounts.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Google app (one-time setup)") {
                TextField("client_id", text: $googleClientID)
                    .onChange(of: googleClientID) { _, value in GoogleCredentials.clientID = value }
                SecureField("client_secret", text: $googleClientSecret)
                    .onChange(of: googleClientSecret) { _, value in GoogleCredentials.clientSecret = value }
                Text("In the Google Cloud console, enable the Google Drive API and create an OAuth "
                     + "client of type “Desktop app” (NO redirect URI is needed — loopback is allowed "
                     + "automatically). Then paste client_id and client_secret here. Private docs also "
                     + "require a one-time sign-in inside the preview.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func connectGoogle() {
        googleError = nil
        googleBusy = true
        Task {
            defer { googleBusy = false }
            do { try await googleAuth.connect() }
            catch is CancellationError {}
            catch GoogleAuthError.cancelled {}
            catch { googleError = error.localizedDescription }
        }
    }

    private func connectMiro() {
        miroError = nil
        miroBusy = true
        Task {
            defer { miroBusy = false }
            do { try await miroAuth.connect() }
            catch is CancellationError {}
            catch MiroAuthError.cancelled {}
            catch { miroError = error.localizedDescription }
        }
    }

    private var profileTab: some View {
        Form {
            Section("Profiles") {
                ForEach(profileManager.profiles) { profile in
                    HStack(spacing: 8) {
                        Image(systemName: profile.id == profileManager.currentID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(profile.id == profileManager.currentID ? .green : .secondary)
                        TextField("Name", text: Binding(
                            get: { profile.name },
                            set: { profileManager.rename(id: profile.id, name: $0) }
                        ))
                        Spacer()
                        if profile.id == profileManager.currentID {
                            Text("active").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Switch") { profileManager.switchTo(id: profile.id) }
                            Button(role: .destructive) { profileManager.delete(id: profile.id) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .disabled(profileManager.profiles.count <= 1)
                        }
                    }
                }
                HStack {
                    TextField("New profile…", text: $newProfileName)
                        .onSubmit(addProfile)
                    Button("Create", action: addProfile)
                        .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Each profile has its own notes/whiteboards, startup behavior, AI settings and integrations "
                     + "(Miro/Google). Switching relaunches Pangea. Appearance and keyboard shortcuts "
                     + "are shared across profiles.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func addProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        profileManager.create(name: name)
        newProfileName = ""
    }

    private var behaviorTab: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        do { try LoginItemService.setEnabled(newValue) }
                        catch { launchAtLogin = LoginItemService.isEnabled }
                    }
                Toggle("Start in overview", isOn: $behavior.startInOverview)
                Text("Opens the overview window on launch instead of individual note windows.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Embedding delay") {
                    Stepper(value: $settings.debounceSeconds, in: 0.5...10, step: 0.5) {
                        Text("\(settings.debounceSeconds, specifier: "%.1f") s")
                    }
                }
            }
            Section("Keyboard shortcuts") {
                LabeledContent("New note") {
                    HotkeyRecorderButton(combo: $newNoteHotkey) { combo in
                        HotkeyStore.newNoteHotkey = combo; onNewNoteHotkeyChanged(combo)
                    }
                }
                LabeledContent("Search") {
                    HotkeyRecorderButton(combo: $hotkey) { combo in
                        HotkeyStore.searchHotkey = combo; onHotkeyChanged(combo)
                    }
                }
                LabeledContent("Overview") {
                    HotkeyRecorderButton(combo: $overviewHotkey) { combo in
                        HotkeyStore.overviewHotkey = combo; onOverviewHotkeyChanged(combo)
                    }
                }
                LabeledContent("AI chat") {
                    HotkeyRecorderButton(combo: $chatHotkey) { combo in
                        HotkeyStore.chatHotkey = combo; onChatHotkeyChanged(combo)
                    }
                }
                LabeledContent("AI research") {
                    HotkeyRecorderButton(combo: $researchHotkey) { combo in
                        HotkeyStore.researchHotkey = combo; onResearchHotkeyChanged(combo)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addChatModel() {
        let model = newChatModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, !settings.chatModels.contains(model) else { return }
        settings.chatModels.append(model)
        newChatModel = ""
    }

    private func saveKey() {
        KeychainStore.setAPIKey(apiKey)
    }
}

/// A button that records the next modifier+key combination pressed.
private struct HotkeyRecorderButton: View {
    @Binding var combo: HotkeyCombo
    var onChange: (HotkeyCombo) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press a key…" : combo.display) { toggle() }
            .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.carbonFlags
            guard modifiers != 0 else { return event } // require at least one modifier
            let newCombo = HotkeyCombo(
                keyCode: UInt32(event.keyCode),
                carbonModifiers: modifiers,
                display: display(for: event)
            )
            combo = newCombo
            onChange(newCombo)
            stop()
            return nil // swallow the recorded key
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        recording = false
    }

    private func display(for event: NSEvent) -> String {
        let key = Int(event.keyCode) == kVK_Space
            ? "Space"
            : (event.charactersIgnoringModifiers?.uppercased().nilIfEmpty ?? "?")
        return event.modifierFlags.symbolPrefix + key
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
