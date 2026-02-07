//
//  Models.swift
//  InstantSearch
//

import Foundation

/// Row displayed in the search results list.
struct SearchResult: Identifiable, Hashable {
    let id: String
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let size: Int64
    let modifiedAt: Date

    init(name: String, fullPath: String, isDirectory: Bool, size: Int64, modifiedAt: Date) {
        self.id = fullPath
        self.name = name
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
    }
}

/// Internal structure used by the indexer before writing to the database.
struct IndexedFile: Hashable {
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let size: Int64
    let modifiedAt: Date

    var lowerName: String {
        name.lowercased()
    }
}
