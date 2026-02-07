//
//  Indexer.swift
//  InstantSearch
//

import Foundation
import CoreServices
import Combine

private struct FileEvent {
    let path: String
    let flags: FSEventStreamEventFlags
}

struct IndexingPreferences: Equatable {
    var excludeHeavyDirectories: Bool = true
}

enum IndexingPreferencesStore {
    private static let excludeHeavyDirectoriesKey = "indexing.excludeHeavyDirectories"

    static func load() -> IndexingPreferences {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: excludeHeavyDirectoriesKey) == nil {
            save(IndexingPreferences())
            return IndexingPreferences()
        }

        return IndexingPreferences(
            excludeHeavyDirectories: defaults.bool(forKey: excludeHeavyDirectoriesKey)
        )
    }

    static func save(_ preferences: IndexingPreferences) {
        let defaults = UserDefaults.standard
        defaults.set(preferences.excludeHeavyDirectories, forKey: excludeHeavyDirectoriesKey)
    }
}

enum IndexStateStore {
    private static let indexFormatVersionKey = "indexing.indexFormatVersion"
    private static let currentIndexFormatVersion = 3

    static func needsRebuild() -> Bool {
        UserDefaults.standard.integer(forKey: indexFormatVersionKey) < currentIndexFormatVersion
    }

    static func markCurrentVersion() {
        UserDefaults.standard.set(currentIndexFormatVersion, forKey: indexFormatVersionKey)
    }
}

/// Scans Home folder into SQLite and keeps the index fresh with FSEvents.
final class Indexer: ObservableObject {
    @Published private(set) var results: [SearchResult] = []
    @Published private(set) var isIndexing: Bool = false
    @Published private(set) var indexedFileCount: Int = 0
    @Published private(set) var lastErrorMessage: String?

    private let writeDatabase: Database
    private let readDatabase: Database
    private let fileManager: FileManager
    private let homeURL: URL
    private let writeQueue = DispatchQueue(label: "instantsearch.db.write.queue", qos: .utility)
    private let readQueue = DispatchQueue(label: "instantsearch.db.read.queue", qos: .userInitiated)
    private let scanQueue = DispatchQueue(label: "instantsearch.scan.queue", qos: .utility)
    private let watchedResourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isDirectoryKey,
        .fileSizeKey,
        .contentModificationDateKey
    ]
    private let defaultExcludedDirectoryNames: Set<String> = [
        "node_modules",
        ".git",
        ".next",
        "DerivedData"
    ]
    private let batchSize = 2000
    private let uiProgressUpdateStep = 2000

    private var hasStarted = false
    private var scanInProgress = false
    private var stream: FSEventStreamRef?
    private var pendingProgressCount = 0
    private var preferences: IndexingPreferences
    private let preferencesLock = NSLock()
    private let searchStateLock = NSLock()
    private var searchCounter = 0
    private var latestSearchID = 0

    init(
        database: Database? = nil,
        fileManager: FileManager = .default,
        homeURL: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        preferences: IndexingPreferences = IndexingPreferencesStore.load()
    ) {
        self.fileManager = fileManager
        self.homeURL = homeURL
        self.preferences = preferences
        var configuredWriteDatabase: Database?
        var configuredReadDatabase: Database?

        do {
            if let database {
                configuredWriteDatabase = database
                configuredReadDatabase = database
            } else {
                let writer = try Database.makeDefault()
                configuredWriteDatabase = writer
                configuredReadDatabase = try Database(dbPath: writer.dbPath)
            }
        } catch {
            let fallbackPath = NSTemporaryDirectory().appending("InstantSearch-fallback.sqlite")
            do {
                let writer = try Database(dbPath: fallbackPath)
                configuredWriteDatabase = writer
                configuredReadDatabase = try Database(dbPath: writer.dbPath)
                self.lastErrorMessage = "Primary DB failed: \(error.localizedDescription)"
            } catch {
                fatalError("Failed to initialize SQLite database: \(error.localizedDescription)")
            }
        }

        guard let configuredWriteDatabase, let configuredReadDatabase else {
            fatalError("Failed to initialize database connections.")
        }
        self.writeDatabase = configuredWriteDatabase
        self.readDatabase = configuredReadDatabase
    }

    deinit {
        stopFileSystemWatcher()
    }

    func startIndexing() {
        guard !hasStarted else { return }
        hasStarted = true

        updateOnMain {
            $0.isIndexing = false
            $0.indexedFileCount = 0
            $0.lastErrorMessage = nil
        }

        startFileSystemWatcher()

        scanQueue.async { [weak self] in
            self?.startInitialIndexingFlow()
        }
    }

    func updatePreferences(_ newPreferences: IndexingPreferences) {
        let oldPreferences = currentPreferences()
        guard oldPreferences != newPreferences else { return }

        preferencesLock.lock()
        preferences = newPreferences
        preferencesLock.unlock()

        scanQueue.async { [weak self] in
            self?.requestFullRescan(resetIndex: true)
        }
    }

    @discardableResult
    func search(query: String) -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            invalidateSearches()
            updateOnMain { $0.results = [] }
            return []
        }

        let searchID = issueSearchID()
        readQueue.async { [weak self] in
            guard let self else { return }
            do {
                let found = try self.readDatabase.search(query: trimmed, limit: 200)
                guard self.isLatestSearchID(searchID) else { return }
                self.updateOnMain { $0.results = found }
            } catch {
                guard self.isLatestSearchID(searchID) else { return }
                self.reportError(error.localizedDescription)
                self.updateOnMain { $0.results = [] }
            }
        }
        return []
    }

    private func startInitialIndexingFlow() {
        do {
            let currentRowCount = try readQueue.sync { try readDatabase.rowCount() }
            updateOnMain { $0.indexedFileCount = currentRowCount }

            if currentRowCount > 0 {
                if IndexStateStore.needsRebuild() {
                    IndexStateStore.markCurrentVersion()
                }
                updateOnMain { $0.isIndexing = false }
                return
            }
        } catch {
            reportError("Failed to inspect index state: \(error.localizedDescription)")
        }

        requestFullRescan(resetIndex: false)
    }

    private func requestFullRescan(resetIndex: Bool) {
        guard !scanInProgress else { return }
        scanInProgress = true
        pendingProgressCount = 0

        updateOnMain {
            $0.isIndexing = true
            if resetIndex {
                $0.indexedFileCount = 0
            }
        }

        if resetIndex {
            do {
                try writeQueue.sync { try writeDatabase.clearAll() }
            } catch {
                reportError("Failed to clear index before rescan: \(error.localizedDescription)")
            }
        }

        performInitialScan()

        flushPendingProgress(force: true)
        IndexStateStore.markCurrentVersion()
        updateOnMain { $0.isIndexing = false }
        scanInProgress = false
    }

    private func performInitialScan() {
        var batch: [IndexedFile] = []

        // Include Home itself as a searchable directory.
        if let home = metadata(for: homeURL) {
            batch.append(home)
        }

        guard let enumerator = fileManager.enumerator(
            at: homeURL,
            includingPropertiesForKeys: Array(watchedResourceKeys),
            options: [.skipsPackageDescendants],
            errorHandler: { [weak self] url, error in
                self?.reportError("Skipping \(url.path): \(error.localizedDescription)")
                return true
            }
        ) else {
            reportError("Failed to create directory enumerator for \(homeURL.path).")
            updateOnMain { $0.isIndexing = false }
            return
        }

        for case let fileURL as URL in enumerator {
            autoreleasepool {
                let resourceValues = try? fileURL.resourceValues(forKeys: watchedResourceKeys)
                let isDirectory = resourceValues?.isDirectory ?? false

                if shouldExclude(path: fileURL.path, isDirectory: isDirectory) {
                    if isDirectory {
                        enumerator.skipDescendants()
                    }
                    return
                }

                guard let item = metadata(for: fileURL, resourceValues: resourceValues) else { return }
                batch.append(item)

                if batch.count >= batchSize {
                    flushBatch(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }
        }

        if !batch.isEmpty {
            flushBatch(batch)
        }
    }

    private func flushBatch(_ batch: [IndexedFile]) {
        guard !batch.isEmpty else { return }

        do {
            try writeQueue.sync {
                try writeDatabase.beginTransaction()
                do {
                    for item in batch {
                        try writeDatabase.upsert(item)
                    }
                    try writeDatabase.commit()
                } catch {
                    try? writeDatabase.rollback()
                    throw error
                }
            }
            pendingProgressCount += batch.count
            flushPendingProgress(force: false)
        } catch {
            reportError("Failed to write batch: \(error.localizedDescription)")
        }
    }

    private func flushPendingProgress(force: Bool) {
        guard force || pendingProgressCount >= uiProgressUpdateStep else { return }
        let delta = pendingProgressCount
        pendingProgressCount = 0
        updateOnMain { $0.indexedFileCount += delta }
    }

    // MARK: FSEvents

    private func startFileSystemWatcher() {
        guard stream == nil else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
        )

        guard let createdStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.fseventsCallback,
            &context,
            [homeURL.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else {
            reportError("Failed to create FSEvents stream.")
            return
        }

        stream = createdStream
        FSEventStreamSetDispatchQueue(createdStream, scanQueue)

        if !FSEventStreamStart(createdStream) {
            reportError("Failed to start FSEvents stream.")
            stopFileSystemWatcher()
        }
    }

    private func stopFileSystemWatcher() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private static let fseventsCallback: FSEventStreamCallback = { _, info, count, eventPathsPointer, eventFlagsPointer, _ in
        guard let info else { return }
        let indexer = Unmanaged<Indexer>.fromOpaque(info).takeUnretainedValue()

        let paths = unsafeBitCast(eventPathsPointer, to: NSArray.self) as? [String] ?? []

        var events: [FileEvent] = []
        events.reserveCapacity(Int(count))

        for index in 0 ..< Int(count) {
            guard index < paths.count else { continue }
            events.append(
                FileEvent(
                    path: paths[index],
                    flags: eventFlagsPointer[index]
                )
            )
        }

        indexer.handleFileEvents(events)
    }

    private func handleFileEvents(_ events: [FileEvent]) {
        for event in events {
            handleSingleFileEvent(event)
        }
    }

    private func handleSingleFileEvent(_ event: FileEvent) {
        guard event.path.hasPrefix(homeURL.path) else { return }

        if shouldExclude(path: event.path, isDirectory: nil) {
            return
        }

        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: event.path, isDirectory: &isDirectory)
        let url = URL(fileURLWithPath: event.path, isDirectory: isDirectory.boolValue)

        if !exists || flag(event.flags, contains: FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved)) {
            writeQueue.async { [weak self] in
                guard let self else { return }
                do {
                    try self.writeDatabase.delete(path: event.path)
                    try self.writeDatabase.deleteByPrefix(event.path)
                } catch {
                    self.reportError("Delete failed for \(event.path): \(error.localizedDescription)")
                }
            }
            return
        }

        if let item = metadata(for: url) {
            writeQueue.async { [weak self] in
                guard let self else { return }
                do {
                    try self.writeDatabase.upsert(item)
                } catch {
                    self.reportError("Upsert failed for \(event.path): \(error.localizedDescription)")
                }
            }
        }

        if isDirectory.boolValue && (
            flag(event.flags, contains: FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs))
                || flag(event.flags, contains: FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated))
                || flag(event.flags, contains: FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed))
        ) {
            reindexDirectory(at: url)
        }
    }

    private func reindexDirectory(at directoryURL: URL) {
        guard !shouldExclude(path: directoryURL.path, isDirectory: true) else { return }

        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: Array(watchedResourceKeys),
            options: [.skipsPackageDescendants]
        ) else {
            return
        }

        var batch: [IndexedFile] = []
        if let directoryItem = metadata(for: directoryURL) {
            batch.append(directoryItem)
        }

        for case let fileURL as URL in enumerator {
            let resourceValues = try? fileURL.resourceValues(forKeys: watchedResourceKeys)
            let isDirectory = resourceValues?.isDirectory ?? false

            if shouldExclude(path: fileURL.path, isDirectory: isDirectory) {
                if isDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }

            if let item = metadata(for: fileURL, resourceValues: resourceValues) {
                batch.append(item)
            }
            if batch.count >= batchSize {
                flushBatch(batch)
                batch.removeAll(keepingCapacity: true)
            }
        }

        if !batch.isEmpty {
            flushBatch(batch)
        }
    }

    // MARK: Helpers

    private func metadata(for url: URL, resourceValues: URLResourceValues? = nil) -> IndexedFile? {
        guard url.path.hasPrefix(homeURL.path) else { return nil }

        do {
            let values: URLResourceValues
            if let resourceValues {
                values = resourceValues
            } else {
                values = try url.resourceValues(forKeys: watchedResourceKeys)
            }
            let name = values.name ?? url.lastPathComponent
            let isDirectory = values.isDirectory ?? false
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast

            if shouldExclude(path: url.path, isDirectory: isDirectory) {
                return nil
            }

            return IndexedFile(
                name: name,
                fullPath: url.path,
                isDirectory: isDirectory,
                size: size,
                modifiedAt: modified
            )
        } catch {
            return nil
        }
    }

    private func flag(_ value: FSEventStreamEventFlags, contains target: FSEventStreamEventFlags) -> Bool {
        (value & target) != 0
    }

    private func currentPreferences() -> IndexingPreferences {
        preferencesLock.lock()
        defer { preferencesLock.unlock() }
        return preferences
    }

    private func shouldExclude(path: String, isDirectory: Bool?) -> Bool {
        guard currentPreferences().excludeHeavyDirectories else { return false }

        if isExcludedLibraryPath(path) {
            return true
        }

        if containsExcludedDirectoryName(path) {
            return true
        }

        if let isDirectory, isDirectory {
            return defaultExcludedDirectoryNames.contains(URL(fileURLWithPath: path).lastPathComponent)
        }

        return false
    }

    private func isExcludedLibraryPath(_ path: String) -> Bool {
        let prefixes = [
            homeURL.appendingPathComponent("Library/Caches", isDirectory: true).path,
            homeURL.appendingPathComponent("Library/Developer", isDirectory: true).path,
            homeURL.appendingPathComponent("Library/Metadata", isDirectory: true).path
        ]

        for prefix in prefixes where path == prefix || path.hasPrefix(prefix + "/") {
            return true
        }
        return false
    }

    private func containsExcludedDirectoryName(_ path: String) -> Bool {
        for directoryName in defaultExcludedDirectoryNames {
            if path.hasSuffix("/" + directoryName) || path.contains("/" + directoryName + "/") {
                return true
            }
        }
        return false
    }

    private func reportError(_ message: String) {
        updateOnMain { $0.lastErrorMessage = message }
    }

    private func issueSearchID() -> Int {
        searchStateLock.lock()
        defer { searchStateLock.unlock() }
        searchCounter += 1
        latestSearchID = searchCounter
        return latestSearchID
    }

    private func invalidateSearches() {
        searchStateLock.lock()
        latestSearchID += 1
        searchStateLock.unlock()
    }

    private func isLatestSearchID(_ searchID: Int) -> Bool {
        searchStateLock.lock()
        defer { searchStateLock.unlock() }
        return searchID == latestSearchID
    }

    private func updateOnMain(_ update: @escaping (Indexer) -> Void) {
        if Thread.isMainThread {
            update(self)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                update(self)
            }
        }
    }
}
