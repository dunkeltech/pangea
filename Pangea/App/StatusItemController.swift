// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit

/// The menu-bar presence of the app: create a note, toggle group visibility,
/// and quit. The menu is rebuilt each time it opens so groups stay current.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let windowManager: NoteWindowManager
    private let settings: AISettings
    private let onSearch: () -> Void
    private let onOverview: () -> Void
    private let onChat: () -> Void
    private let onResearch: () -> Void
    private let onSettings: () -> Void
    private let onNewWhiteboard: () -> Void

    init(
        windowManager: NoteWindowManager,
        settings: AISettings,
        onSearch: @escaping () -> Void,
        onOverview: @escaping () -> Void,
        onChat: @escaping () -> Void,
        onResearch: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onNewWhiteboard: @escaping () -> Void
    ) {
        self.windowManager = windowManager
        self.settings = settings
        self.onSearch = onSearch
        self.onOverview = onOverview
        self.onChat = onChat
        self.onResearch = onResearch
        self.onSettings = onSettings
        self.onNewWhiteboard = onNewWhiteboard
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        let icon = NSImage(named: "MenuBarIcon")
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.image?.size = NSSize(width: 18, height: 18)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let newItem = NSMenuItem(title: String(localized: "New note"), action: #selector(newNote), keyEquivalent: "n")
        newItem.target = self
        menu.addItem(newItem)

        let newBoardItem = NSMenuItem(title: String(localized: "New whiteboard"), action: #selector(newWhiteboard), keyEquivalent: "")
        newBoardItem.target = self
        menu.addItem(newBoardItem)

        let searchItem = NSMenuItem(title: String(localized: "Search…"), action: #selector(search), keyEquivalent: "f")
        searchItem.target = self
        menu.addItem(searchItem)

        let overviewItem = NSMenuItem(title: String(localized: "Overview…"), action: #selector(openOverview), keyEquivalent: "o")
        overviewItem.target = self
        menu.addItem(overviewItem)

        menu.addItem(.separator())

        let showAllItem = NSMenuItem(title: String(localized: "Show all notes"), action: #selector(showAllNotes), keyEquivalent: "")
        showAllItem.target = self
        menu.addItem(showAllItem)

        let hideAllItem = NSMenuItem(title: String(localized: "Hide all notes"), action: #selector(hideAllNotes), keyEquivalent: "")
        hideAllItem.target = self
        menu.addItem(hideAllItem)

        menu.addItem(.separator())

        let groups = windowManager.allGroups()
        let header = NSMenuItem(title: String(localized: "Groups"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if groups.isEmpty {
            let empty = NSMenuItem(title: String(localized: "  No groups"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for group in groups {
                let item = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
                let submenu = NSMenu()

                let visibleItem = NSMenuItem(title: String(localized: "Visible"), action: #selector(toggleGroup(_:)), keyEquivalent: "")
                visibleItem.target = self
                visibleItem.representedObject = group
                visibleItem.state = group.isVisible ? .on : .off
                submenu.addItem(visibleItem)

                submenu.addItem(.separator())

                let deleteItem = NSMenuItem(title: String(localized: "Delete group"), action: #selector(deleteGroup(_:)), keyEquivalent: "")
                deleteItem.target = self
                deleteItem.representedObject = group
                submenu.addItem(deleteItem)

                item.submenu = submenu
                menu.addItem(item)
            }
        }

        let hidden = windowManager.hiddenNotes()
        if !hidden.isEmpty {
            let header = NSMenuItem(title: String(localized: "Hidden notes"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for note in hidden {
                let title = "  " + NoteSearch.snippet(for: note.content)
                let item = NSMenuItem(title: title, action: #selector(showHiddenNote(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = note.id
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        if settings.isEnabled {
            let researchItem = NSMenuItem(title: String(localized: "AI research…"), action: #selector(openResearch), keyEquivalent: "")
            researchItem.target = self
            menu.addItem(researchItem)

            let chatItem = NSMenuItem(title: String(localized: "AI chat…"), action: #selector(openChat), keyEquivalent: "")
            chatItem.target = self
            menu.addItem(chatItem)
        }

        // Profile submenu: switch active profile (⟳ relaunch) or manage them.
        let profileManager = ProfileManager.shared
        let profileRoot = NSMenuItem(title: String(localized: "Profile: \(profileManager.current.name)"), action: nil, keyEquivalent: "")
        let profileMenu = NSMenu()
        for profile in profileManager.profiles {
            let item = NSMenuItem(title: profile.name, action: #selector(switchProfile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = profile.id
            item.state = profile.id == profileManager.currentID ? .on : .off
            profileMenu.addItem(item)
        }
        profileMenu.addItem(.separator())
        let manageItem = NSMenuItem(title: String(localized: "Manage profiles…"), action: #selector(openSettings), keyEquivalent: "")
        manageItem.target = self
        profileMenu.addItem(manageItem)
        profileRoot.submenu = profileMenu
        menu.addItem(profileRoot)

        let settingsItem = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: String(localized: "Quit Pangea"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func newNote() {
        windowManager.createNote()
    }

    @objc private func newWhiteboard() {
        onNewWhiteboard()
    }

    @objc private func search() {
        onSearch()
    }

    @objc private func openOverview() {
        onOverview()
    }

    @objc private func switchProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        ProfileManager.shared.switchTo(id: id)
    }

    @objc private func showAllNotes() {
        windowManager.showAll()
    }

    @objc private func hideAllNotes() {
        windowManager.hideAll()
    }

    @objc private func showHiddenNote(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        windowManager.showNote(id: id)
    }

    @objc private func openChat() {
        onChat()
    }

    @objc private func openResearch() {
        onResearch()
    }

    @objc private func openSettings() {
        onSettings()
    }

    @objc private func toggleGroup(_ sender: NSMenuItem) {
        guard let group = sender.representedObject as? NoteGroup else { return }
        windowManager.setVisibility(!group.isVisible, forGroup: group)
    }

    @objc private func deleteGroup(_ sender: NSMenuItem) {
        guard let group = sender.representedObject as? NoteGroup else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete group “\(group.name)”?")
        alert.informativeText = String(localized: "The notes are kept and removed from the group.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            windowManager.deleteGroup(group)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
