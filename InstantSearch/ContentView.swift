//
//  ContentView.swift
//  InstantSearch
//
//  Created by Tharusha Nirmal Amarasooriya on 2026-02-07.
//

import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var indexer: Indexer

    @State private var query: String = ""
    @State private var selectedResultID: String?
    @State private var debouncer = Debouncer(delay: 0.2)

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                TextField("Search files in your Home folder...", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: query) { _, newValue in
                        debouncer.run { [newValue] in
                            _ = indexer.search(query: newValue)
                        }
                    }

                if indexer.isIndexing {
                    ProgressView()
                        .controlSize(.small)
                    Text("Indexing \(indexer.indexedFileCount) items...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Index ready")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let error = indexer.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            List(indexer.results, selection: $selectedResultID) { result in
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.name)
                        .font(.headline)

                    Text(result.fullPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(Self.dateFormatter.string(from: result.modifiedAt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .tag(result.id)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    open(result)
                }
                .contextMenu {
                    Button("Open") {
                        open(result)
                    }
                    Button("Reveal in Finder") {
                        revealInFinder(result)
                    }
                }
            }
            .overlay {
                if !query.isEmpty && indexer.results.isEmpty {
                    ContentUnavailableView(
                        "No Matches",
                        systemImage: "magnifyingglass",
                        description: Text("Try searching with a different filename.")
                    )
                }
            }

            HStack(spacing: 12) {
                Button("Open") {
                    openSelected()
                }
                .disabled(selectedResult == nil)

                Button("Reveal in Finder") {
                    revealSelectedInFinder()
                }
                .disabled(selectedResult == nil)

                Spacer()

                Text("\(indexer.results.count) results")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(minWidth: 760, minHeight: 520)
        .task {
            indexer.startIndexing()
        }
        .onChange(of: indexer.results) { _, newResults in
            if let selectedResultID, newResults.contains(where: { $0.id == selectedResultID }) {
                return
            }
            selectedResultID = newResults.first?.id
        }
    }

    private var selectedResult: SearchResult? {
        guard let selectedResultID else { return nil }
        return indexer.results.first(where: { $0.id == selectedResultID })
    }

    private func openSelected() {
        guard let selectedResult else { return }
        open(selectedResult)
    }

    private func revealSelectedInFinder() {
        guard let selectedResult else { return }
        revealInFinder(selectedResult)
    }

    private func open(_ result: SearchResult) {
        let fileURL = URL(fileURLWithPath: result.fullPath)
        NSWorkspace.shared.open(fileURL)
    }

    private func revealInFinder(_ result: SearchResult) {
        let fileURL = URL(fileURLWithPath: result.fullPath)
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}

#Preview {
    ContentView(indexer: Indexer())
}
