//
//  AppCoordinator.swift
//  InstantSearch
//

import Foundation
import Combine

@MainActor
final class AppCoordinator: ObservableObject {
    let indexer: Indexer
    @Published var shortcut: Shortcut
    @Published var indexingPreferences: IndexingPreferences
    @Published var hotkeyRegistrationFailed = false

    private let panelController = SpotlightPanelController()
    private let settingsWindowController = SettingsWindowController()
    private lazy var hotkeyManager = HotkeyManager { [weak self] in
        guard let self else { return }
        self.panelController.toggle(indexer: self.indexer)
    }

    init() {
        let loadedPreferences = IndexingPreferencesStore.load()
        shortcut = ShortcutStore.load()
        indexingPreferences = loadedPreferences
        indexer = Indexer(preferences: loadedPreferences)
        indexer.startIndexing()
        registerHotkey()
    }

    func toggleSearchPanel() {
        panelController.toggle(indexer: indexer)
    }

    func openSettingsWindow() {
        settingsWindowController.show(coordinator: self)
    }

    func updateShortcut(keyCode: UInt32? = nil, option: Bool? = nil, command: Bool? = nil, control: Bool? = nil, shift: Bool? = nil) {
        if let keyCode { shortcut.keyCode = keyCode }
        if let option { shortcut.option = option }
        if let command { shortcut.command = command }
        if let control { shortcut.control = control }
        if let shift { shortcut.shift = shift }

        ShortcutStore.save(shortcut)
        registerHotkey()
    }

    func resetShortcutToDefault() {
        shortcut = .default
        ShortcutStore.save(shortcut)
        registerHotkey()
    }

    func updateExcludeHeavyDirectories(_ value: Bool) {
        guard indexingPreferences.excludeHeavyDirectories != value else { return }
        indexingPreferences.excludeHeavyDirectories = value
        IndexingPreferencesStore.save(indexingPreferences)
        indexer.updatePreferences(indexingPreferences)
    }

    private func registerHotkey() {
        hotkeyRegistrationFailed = !hotkeyManager.register(shortcut: shortcut)
    }
}
