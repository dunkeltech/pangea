// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftData

/// Program entry point. Pangea is a menu-bar (accessory) app with no main
/// window — the notes themselves are the app.
@main
enum PangeaMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // .regular so the app has a Dock icon (clicking it reopens the notes);
        // the menu-bar status item stays available too.
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var modelContainer: ModelContainer!
    private var windowManager: NoteWindowManager!
    private var statusController: StatusItemController!
    private var searchController: SearchWindowController!
    private var hotKeyManager: HotKeyManager!
    private var aiSettings: AISettings!
    private var appearanceSettings: AppearanceSettings!
    private var behaviorSettings: BehaviorSettings!
    private var embeddingService: EmbeddingService!
    private var chatService: ChatService!
    private var chatController: ChatWindowController!
    private var settingsController: SettingsWindowController!
    private var assistantService: NoteAssistantService!
    private var assistantController: NoteAssistantWindowController!
    private var researchController: ResearchWindowController!
    private var overviewController: OverviewWindowController!
    private var miroAuth: MiroAuth!
    private var miroExport: MiroExportService!
    private var googleAuth: GoogleAuth!
    private var googleDocs: GoogleDocService!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Under XCTest the app is only a host: skip container/window setup so we
        // don't register the @Model classes twice in one process (CoreData crash).
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }

        do {
            let schema = Schema([Note.self, NoteGroup.self])
            // Per-profile store URL (nil = default profile's default location).
            let configuration: ModelConfiguration = ProfileManager.activeStoreURL.map {
                ModelConfiguration(schema: schema, url: $0)
            } ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            modelContainer = try ModelContainer(for: schema, configurations: configuration)
        } catch {
            fatalError("Failed to create SwiftData container: \(error)")
        }
        modelContainer.mainContext.autosaveEnabled = true

        // Standard main menu so text-editing shortcuts work in notes and search.
        NSApp.mainMenu = AppMenu.makeMainMenu()

        // Appearance + hotkeys stay global; KI + behavior settings are per-profile.
        appearanceSettings = AppearanceSettings()
        behaviorSettings = BehaviorSettings(defaults: ProfileManager.activeDefaults)

        // AI stack (all gated by the global toggle in AISettings).
        aiSettings = AISettings(defaults: ProfileManager.activeDefaults)
        let client = OpenRouterClient()
        embeddingService = EmbeddingService(
            modelContext: modelContainer.mainContext,
            settings: aiSettings,
            client: client
        )
        chatService = ChatService(
            modelContext: modelContainer.mainContext,
            settings: aiSettings,
            client: client
        )
        assistantService = NoteAssistantService(settings: aiSettings, client: client)
        assistantController = NoteAssistantWindowController(service: assistantService)
        researchController = ResearchWindowController(service: assistantService)

        // Miro export (OAuth + REST); independent of the KI toggle.
        miroAuth = MiroAuth()
        miroExport = MiroExportService(auth: miroAuth)

        // Google Drive (OAuth) for embedding Docs/Sheets in whiteboards.
        googleAuth = GoogleAuth()
        googleDocs = GoogleDocService(auth: googleAuth)

        windowManager = NoteWindowManager(
            modelContainer: modelContainer,
            appearanceSettings: appearanceSettings,
            aiSettings: aiSettings,
            behaviorSettings: behaviorSettings,
            miroExport: miroExport,
            googleDocs: googleDocs
        )
        windowManager.onNoteContentChanged = { [weak self] note in
            self?.embeddingService.scheduleEmbedding(for: note)
        }
        windowManager.onOpenAssistant = { [weak self] note, controller in
            self?.assistantController.open(
                note: note,
                onInsert: { [weak controller] text in controller?.insertPlainText(text) },
                onCreateNote: { [weak self] text in self?.windowManager.createNote(content: text) }
            )
        }
        windowManager.onOpenWhiteboardAssistant = { [weak self] note, context, insertNode in
            self?.assistantController.openWhiteboard(
                note: note,
                diagramText: context,
                onInsertNode: insertNode,
                onCreateNote: { [weak self] text in self?.windowManager.createNote(content: text) }
            )
        }
        researchController.onCreateNote = { [weak self] text in
            self?.windowManager.createNote(content: text)
        }

        let manager = windowManager!
        let embeddings = embeddingService!
        overviewController = OverviewWindowController(
            modelContainer: modelContainer,
            appearanceSettings: appearanceSettings,
            aiSettings: aiSettings,
            miroExport: miroExport,
            googleDocs: googleDocs,
            actions: OverviewActions(
                newNote: { manager.createNote(revealWindow: false) },
                newWhiteboard: { manager.createWhiteboard(revealWindow: false) },
                reveal: { manager.reveal(noteID: $0) },
                hide: { manager.hideNote(id: $0) },
                show: { manager.showNote(id: $0) },
                delete: { manager.deleteNote(id: $0) },
                contentChanged: { embeddings.scheduleEmbedding(for: $0) },
                pinToggled: { manager.applyPinLevel(for: $0) },
                groupChanged: { manager.refreshVisibility(for: $0) },
                openAssistant: { manager.openAssistant(for: $0, controller: $1) }
            )
        )
        overviewController.onVisibilityChanged = { visible in
            manager.setOverviewVisible(visible)
        }

        searchController = SearchWindowController(modelContainer: modelContainer) { [weak self] id in
            self?.windowManager.reveal(noteID: id)
        }
        chatController = ChatWindowController(
            modelContainer: modelContainer,
            chatService: chatService,
            settings: aiSettings
        )
        settingsController = SettingsWindowController(
            settings: aiSettings,
            appearance: appearanceSettings,
            behavior: behaviorSettings,
            miroAuth: miroAuth,
            googleAuth: googleAuth,
            profileManager: ProfileManager.shared,
            onEmbeddingModelChanged: { [weak self] in
                guard let self else { return }
                Task { await self.embeddingService.reembedAll() }
            },
            onHotkeyChanged: { [weak self] combo in
                self?.hotKeyManager.register(id: HotkeyID.search, combo: combo) { [weak self] in
                    self?.searchController.toggle()
                }
            },
            onChatHotkeyChanged: { [weak self] combo in
                self?.hotKeyManager.register(id: HotkeyID.chat, combo: combo) { [weak self] in
                    self?.chatController.toggle()
                }
            },
            onNewNoteHotkeyChanged: { [weak self] combo in
                self?.hotKeyManager.register(id: HotkeyID.newNote, combo: combo) { [weak self] in
                    self?.windowManager.createNote()
                }
            },
            onResearchHotkeyChanged: { [weak self] combo in
                self?.hotKeyManager.register(id: HotkeyID.research, combo: combo) { [weak self] in
                    self?.researchController.open()
                }
            },
            onOverviewHotkeyChanged: { [weak self] combo in
                self?.hotKeyManager.register(id: HotkeyID.overview, combo: combo) { [weak self] in
                    self?.overviewController.open()
                }
            }
        )

        statusController = StatusItemController(
            windowManager: windowManager,
            settings: aiSettings,
            onSearch: { [weak self] in self?.searchController.toggle() },
            onOverview: { [weak self] in self?.overviewController.open() },
            onChat: { [weak self] in self?.chatController.show() },
            onResearch: { [weak self] in self?.researchController.open() },
            onSettings: { [weak self] in self?.settingsController.show() },
            onNewWhiteboard: { [weak self] in self?.windowManager.createWhiteboard() }
        )

        hotKeyManager = HotKeyManager()
        hotKeyManager.register(id: HotkeyID.search, combo: HotkeyStore.searchHotkey) { [weak self] in
            self?.searchController.toggle()
        }
        hotKeyManager.register(id: HotkeyID.chat, combo: HotkeyStore.chatHotkey) { [weak self] in
            self?.chatController.toggle()
        }
        hotKeyManager.register(id: HotkeyID.newNote, combo: HotkeyStore.newNoteHotkey) { [weak self] in
            self?.windowManager.createNote()
        }
        hotKeyManager.register(id: HotkeyID.research, combo: HotkeyStore.researchHotkey) { [weak self] in
            self?.researchController.open()
        }
        hotKeyManager.register(id: HotkeyID.overview, combo: HotkeyStore.overviewHotkey) { [weak self] in
            self?.overviewController.open()
        }

        if behaviorSettings.startInOverview {
            windowManager.restoreAllNotes(revealWindows: false)
            overviewController.open()
        } else {
            windowManager.restoreAllNotes()
        }
    }

    /// Dock icon clicked (with or without visible windows): bring notes forward,
    /// or focus the overview when it is open (or configured as default view).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if overviewController?.isVisible == true {
            overviewController.open()
        } else if behaviorSettings?.startInOverview == true {
            if windowManager?.hasVisibleWindows == true {
                windowManager?.bringAllToFront(visibleOnly: true)
            } else {
                overviewController?.open()
            }
        } else {
            windowManager?.bringAllToFront()
        }
        return true

        // First launch: give the user a starting note so the app isn't invisible.
        if isFirstLaunch {
            windowManager.createNote()
            UserDefaults.standard.set(true, forKey: Self.hasLaunchedKey)
        }
    }

    /// Right-click / long-press menu on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let title = (overviewController?.isVisible ?? false) ? String(localized: "Hide overview") : String(localized: "Show overview")
        let item = NSMenuItem(title: title, action: #selector(toggleOverview), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func toggleOverview() {
        overviewController.toggle()
    }

    private static let hasLaunchedKey = "tech.dunkel.pangea.hasLaunched"
    private var isFirstLaunch: Bool {
        !UserDefaults.standard.bool(forKey: Self.hasLaunchedKey)
    }
}
