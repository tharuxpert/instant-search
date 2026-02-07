//
//  SearchPanelView.swift
//  InstantSearch
//

import SwiftUI
import AppKit

struct SearchPanelView: View {
    @ObservedObject var indexer: Indexer
    let onClose: () -> Void

    @State private var query: String = ""
    @State private var selectedResultID: String?
    @FocusState private var searchFocused: Bool
    @State private var debouncer = Debouncer(delay: 0.12)

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    private var visibleResults: [SearchResult] {
        Array(indexer.results.prefix(12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            dragHandle
            searchBar
            resultList
            footer
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.black.opacity(0.78))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
        .onAppear {
            searchFocused = true
            if selectedResult == nil {
                selectedResultID = indexer.results.first?.id
            }
        }
        .onExitCommand {
            onClose()
        }
        .onMoveCommand(perform: moveSelection)
        .onChange(of: indexer.results) { _, newResults in
            if let selectedResultID, newResults.contains(where: { $0.id == selectedResultID }) {
                return
            }
            selectedResultID = newResults.first?.id
        }
    }

    private var dragHandle: some View {
        HStack {
            Spacer()
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 52, height: 5)
            Spacer()
        }
        .padding(.top, 2)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents()
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.66))

            TextField("Search hidden and visible files in Home...", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white)
                .focused($searchFocused)
                .onChange(of: query) { _, newValue in
                    debouncer.run { [newValue] in
                        _ = indexer.search(query: newValue)
                    }
                }
                .onSubmit {
                    openSelected()
                }

            if indexer.isIndexing {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var resultList: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.06))

            if !query.isEmpty && visibleResults.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.white.opacity(0.6))
                    Text("No Results")
                        .foregroundStyle(Color.white.opacity(0.75))
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(visibleResults) { result in
                            resultRow(for: result)
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(height: listHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            Text(indexer.isIndexing ? "Indexing \(indexer.indexedFileCount) items..." : "\(indexer.results.count) results")
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.62))
            Spacer()
            Text("Enter to open • Esc to close")
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.62))
        }
        .padding(.horizontal, 2)
    }

    private var listHeight: CGFloat {
        let rows = min(max(visibleResults.count, 1), 8)
        return CGFloat(54 * rows)
    }

    private var selectedResult: SearchResult? {
        guard let selectedResultID else { return nil }
        return indexer.results.first(where: { $0.id == selectedResultID })
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let ids = visibleResults.map(\.id)
        guard !ids.isEmpty else { return }
        guard let currentID = selectedResultID, let currentIndex = ids.firstIndex(of: currentID) else {
            selectedResultID = ids.first
            return
        }

        switch direction {
        case .down:
            selectedResultID = ids[min(currentIndex + 1, ids.count - 1)]
        case .up:
            selectedResultID = ids[max(currentIndex - 1, 0)]
        default:
            break
        }
    }

    private func openSelected() {
        let fallback = indexer.results.first
        guard let result = selectedResult ?? fallback else { return }
        open(result)
    }

    private func open(_ result: SearchResult) {
        let url = URL(fileURLWithPath: result.fullPath)
        if result.isDirectory {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
        onClose()
    }

    private func resultRow(for result: SearchResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Text(result.fullPath)
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.62))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(Self.dateFormatter.string(from: result.modifiedAt))
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(selectedResultID == result.id ? Color.white.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedResultID = result.id
        }
        .onTapGesture(count: 2) {
            open(result)
        }
    }
}
