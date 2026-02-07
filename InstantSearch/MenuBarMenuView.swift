//
//  MenuBarMenuView.swift
//  InstantSearch
//

import SwiftUI
import AppKit

struct MenuBarMenuView: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Open Search (\(coordinator.shortcut.displayString))") {
                coordinator.toggleSearchPanel()
            }

            Button("Settings…") {
                coordinator.openSettingsWindow()
            }

            Divider()

            Button("Quit InstantSearch") {
                NSApp.terminate(nil)
            }
        }
        .padding(8)
    }
}
