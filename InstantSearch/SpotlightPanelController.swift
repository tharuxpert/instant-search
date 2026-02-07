//
//  SpotlightPanelController.swift
//  InstantSearch
//

import SwiftUI
import AppKit
import Combine

final class SpotlightPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class SpotlightPanelController {
    private var panel: SpotlightPanel?
    private var resultsCancellable: AnyCancellable?
    private var moveObserver: NSObjectProtocol?

    private let posXKey = "panel.lastPosition.x"
    private let posYKey = "panel.lastPosition.y"
    private let maxAllowedCoordinateMagnitude: CGFloat = 100_000

    func toggle(indexer: Indexer) {
        if let panel, panel.isVisible {
            hide()
        } else {
            show(indexer: indexer)
        }
    }

    func show(indexer: Indexer) {
        if panel == nil {
            panel = makePanel(indexer: indexer)
        } else if let panel {
            panel.contentView = NSHostingView(rootView: makeSearchView(indexer: indexer))
        }

        guard let panel else { return }
        observeResults(for: indexer)
        applyInitialPosition(to: panel)
        resize(forResultCount: indexer.results.count)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        savePosition()
        panel?.orderOut(nil)
    }

    private func makePanel(indexer: Indexer) -> SpotlightPanel {
        let panel = SpotlightPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(rootView: makeSearchView(indexer: indexer))

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.savePosition()
            }
        }

        return panel
    }

    private func makeSearchView(indexer: Indexer) -> SearchPanelView {
        SearchPanelView(
            indexer: indexer,
            onClose: { [weak self] in self?.hide() }
        )
    }

    private func observeResults(for indexer: Indexer) {
        resultsCancellable = indexer.$results
            .receive(on: DispatchQueue.main)
            .sink { [weak self] results in
                self?.resize(forResultCount: results.count)
            }
    }

    private func resize(forResultCount count: Int) {
        guard let panel else { return }

        let visibleRows = min(max(count, 1), 8)
        let targetHeight = max(188, min(540, 128 + (visibleRows * 58)))
        var frame = panel.frame
        if Int(frame.height) == targetHeight { return }

        let oldMaxY = frame.maxY
        frame.size.height = CGFloat(targetHeight)
        frame.origin.y = oldMaxY - frame.size.height
        panel.setFrame(frame, display: true, animate: true)
        clampToVisibleFrame(panel)
        savePosition()
    }

    private func applyInitialPosition(to panel: NSPanel) {
        if let savedPosition = loadSavedPosition() {
            panel.setFrameOrigin(savedPosition)
            clampToVisibleFrame(panel)
            return
        }
        centerNearTop(panel)
    }

    private func centerNearTop(_ panel: NSPanel) {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let width = panel.frame.width
        let height = panel.frame.height
        let x = frame.midX - (width / 2)
        let y = frame.maxY - height - 80
        panel.setFrameOrigin(CGPoint(x: x, y: y))
    }

    private func clampToVisibleFrame(_ panel: NSPanel) {
        let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(panel.frame) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        var frame = panel.frame
        frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        panel.setFrameOrigin(frame.origin)
    }

    private func savePosition() {
        guard let panel else { return }
        let origin = panel.frame.origin
        guard isValidCoordinate(origin.x), isValidCoordinate(origin.y) else { return }
        UserDefaults.standard.set(origin.x, forKey: posXKey)
        UserDefaults.standard.set(origin.y, forKey: posYKey)
    }

    private func loadSavedPosition() -> CGPoint? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: posXKey) != nil, defaults.object(forKey: posYKey) != nil else {
            return nil
        }

        let point = CGPoint(
            x: defaults.double(forKey: posXKey),
            y: defaults.double(forKey: posYKey)
        )
        guard isValidCoordinate(point.x), isValidCoordinate(point.y) else {
            defaults.removeObject(forKey: posXKey)
            defaults.removeObject(forKey: posYKey)
            return nil
        }
        return point
    }

    private func isValidCoordinate(_ value: CGFloat) -> Bool {
        value.isFinite && abs(value) <= maxAllowedCoordinateMagnitude
    }
}
