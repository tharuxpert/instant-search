//
//  InstantSearchApp.swift
//  InstantSearch
//
//  Created by Tharusha Nirmal Amarasooriya on 2026-02-07.
//

import SwiftUI

@main
struct InstantSearchApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        MenuBarExtra("InstantSearch", systemImage: "magnifyingglass") {
            MenuBarMenuView(coordinator: coordinator)
        }
        .menuBarExtraStyle(.menu)
    }
}
