//
//  SettingsWindowController.swift
//  InstantSearch
//

import SwiftUI
import AppKit

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(coordinator: AppCoordinator) {
        if let existing = window {
            existing.orderOut(nil)
            window = nil
        }

        window = makeWindow(coordinator: coordinator)
        guard let window else { return }
        position(window: window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(coordinator: AppCoordinator) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "InstantSearch Settings"
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(rootView: SettingsView(coordinator: coordinator))
        return window
    }

    private func position(window: NSWindow) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }

        let size = window.frame.size
        let x = visibleFrame.midX - (size.width / 2)
        let y = visibleFrame.midY - (size.height / 2)
        window.setFrameOrigin(CGPoint(x: x, y: y))
    }
}
