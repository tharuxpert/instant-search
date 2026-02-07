//
//  SettingsView.swift
//  InstantSearch
//

import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case hotkey
    case indexing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hotkey: return "Hotkey"
        case .indexing: return "Indexing"
        }
    }

    var iconName: String {
        switch self {
        case .hotkey: return "keyboard"
        case .indexing: return "externaldrive.badge.magnifyingglass"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var selectedSection: SettingsSection? = .hotkey

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selectedSection) { section in
                Label(section.title, systemImage: section.iconName)
                    .tag(section as SettingsSection?)
            }
            .listStyle(.sidebar)
        } detail: {
            switch selectedSection ?? .hotkey {
            case .hotkey:
                Form {
                    Section("Global Shortcut") {
                        HStack {
                            Text("Current")
                            Spacer()
                            Text(coordinator.shortcut.displayString)
                                .font(.headline)
                        }

                        Picker("Key", selection: keyBinding) {
                            ForEach(ShortcutKeyOption.allCases) { option in
                                Text(option.title).tag(option.keyCode)
                            }
                        }

                        Toggle("Option (⌥)", isOn: optionBinding)
                        Toggle("Command (⌘)", isOn: commandBinding)
                        Toggle("Control (⌃)", isOn: controlBinding)
                        Toggle("Shift (⇧)", isOn: shiftBinding)

                        Button("Reset to Default (⌥Space)") {
                            coordinator.resetShortcutToDefault()
                        }
                    }

                    if coordinator.hotkeyRegistrationFailed {
                        Section {
                            Text("Shortcut registration failed. Try a different combination.")
                                .foregroundStyle(.red)
                        }
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Hotkey")

            case .indexing:
                Form {
                    Section("Indexing Performance") {
                        Toggle("Exclude heavy dev/cache folders", isOn: excludeHeavyDirectoriesBinding)
                        Text("Skips folders like node_modules, .git, .next, ~/Library/Caches, ~/Library/Developer, and ~/Library/Metadata.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Changing this setting rebuilds the index in the background.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Indexing")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 680, minHeight: 430)
    }

    private var keyBinding: Binding<UInt32> {
        Binding(
            get: { coordinator.shortcut.keyCode },
            set: { coordinator.updateShortcut(keyCode: $0) }
        )
    }

    private var optionBinding: Binding<Bool> {
        Binding(
            get: { coordinator.shortcut.option },
            set: { coordinator.updateShortcut(option: $0) }
        )
    }

    private var commandBinding: Binding<Bool> {
        Binding(
            get: { coordinator.shortcut.command },
            set: { coordinator.updateShortcut(command: $0) }
        )
    }

    private var controlBinding: Binding<Bool> {
        Binding(
            get: { coordinator.shortcut.control },
            set: { coordinator.updateShortcut(control: $0) }
        )
    }

    private var shiftBinding: Binding<Bool> {
        Binding(
            get: { coordinator.shortcut.shift },
            set: { coordinator.updateShortcut(shift: $0) }
        )
    }

    private var excludeHeavyDirectoriesBinding: Binding<Bool> {
        Binding(
            get: { coordinator.indexingPreferences.excludeHeavyDirectories },
            set: { coordinator.updateExcludeHeavyDirectories($0) }
        )
    }
}
