# InstantSearch MVP Plan (Beginner-Friendly, Decision-Complete)

## Summary
Build a native macOS SwiftUI app named **InstantSearch** that scans the user’s Home folder, stores filename + basic metadata in SQLite, and returns matches instantly while typing. The MVP prioritizes the simplest reliable path: built-in `sqlite3` (no external dependencies), initial full scan + automatic incremental updates via **FSEvents**, a single search window, and open-in-Finder behavior.

## Public Interfaces and Types (to implement)

1. `SearchResult` (model)
- Fields: `name: String`, `fullPath: String`, `isDirectory: Bool`, `size: Int64`, `modifiedAt: Date`

2. `Database` (SQLite wrapper)
- `init(dbPath: String) throws`
- `func migrate() throws`
- `func upsert(_ item: IndexedFile) throws`
- `func delete(path: String) throws`
- `func search(query: String, limit: Int) throws -> [SearchResult]`
- `func beginTransaction()/commit()/rollback()` (for batch indexing speed)

3. `Indexer` (indexing + file-change watching)
- `func startIndexing()`
- `func search(query: String) -> [SearchResult]`
- Internals:
  - full scan of `NSHomeDirectory()`
  - metadata extraction (`name`, `path`, `isDirectory`, `size`, `modifiedDate`)
  - FSEvents stream for incremental updates

4. `ContentView` (SwiftUI UI)
- Search text field with debounce
- Results list (name, path, modified date)
- “Open” action (`NSWorkspace.shared.open(url)`)

---

## Milestone 1: Create Xcode Project

### Why it matters
Creates the macOS app shell and run target so you can compile and iterate quickly.

### Exact tasks
1. Open **Xcode**.
2. Click **File → New → Project…**
3. Choose **macOS → App** → **Next**.
4. Fill:
- Product Name: `InstantSearch`
- Team: your personal team (or leave default)
- Organization Identifier: `com.yourname`
- Interface: `SwiftUI`
- Language: `Swift`
- Use Core Data: **unchecked**
- Include Tests: **checked**
5. Save location: `/Users/tharusha/Projects/Swift/InstantSearch`
6. In project navigator, select project root → target `InstantSearch` → **General** tab.
7. Under **Frameworks, Libraries, and Embedded Content**, click `+` and add `libsqlite3.tbd`.

### Deliverables
- Xcode project/workspace files
- Default app target runnable with `⌘R`

### Estimated time (beginner)
- 20–30 minutes

---

## Milestone 2: Create Core Files and Structure

### Why it matters
Defines clear separation of concerns so UI, indexing, and storage stay maintainable.

### Exact tasks
Create these files via **File → New → File… → Swift File** in the `InstantSearch` group:

1. `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/InstantSearchApp.swift`
2. `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/ContentView.swift`
3. `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Models.swift`
4. `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Database.swift`
5. `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Indexer.swift`
6. `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Debouncer.swift` (small helper)

### Deliverables
- File scaffolding with compile-ready type definitions

### Estimated time (beginner)
- 25–40 minutes

---

## Milestone 3: Implement SQLite Storage Layer

### Why it matters
SQLite gives fast indexed lookups and persistence across app launches.

### Exact tasks
1. In `Database.swift`, `import SQLite3`.
2. Open DB at:
- `~/Library/Application Support/InstantSearch/index.sqlite`
3. Ensure directory exists via `FileManager.default.createDirectory(...)`.
4. Run schema migration on startup:

SQL schema:
- `files(path TEXT PRIMARY KEY, name TEXT NOT NULL, lower_name TEXT NOT NULL, is_directory INTEGER NOT NULL, size INTEGER NOT NULL, modified_at REAL NOT NULL)`
- Index: `CREATE INDEX IF NOT EXISTS idx_files_lower_name ON files(lower_name);`

5. Implement prepared statements:
- Upsert with `INSERT INTO ... ON CONFLICT(path) DO UPDATE ...`
- Delete by path
- Search:
  - Normalize query to lowercase
  - Use `LIKE '%query%'` on `lower_name`
  - Order by `is_directory DESC, modified_at DESC`
  - `LIMIT 200`

### Deliverables
- `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Database.swift` with schema + CRUD + search

### Estimated time (beginner)
- 1.5–2.5 hours

---

## Milestone 4: Implement Indexer (Initial Scan + Live Updates)

### Why it matters
This is the app engine: fast file enumeration and fresh index updates.

### Exact tasks
1. In `Indexer.swift`, create:
- `final class Indexer: ObservableObject`
- `@Published var results: [SearchResult] = []`
- `@Published var isIndexing: Bool = false`
2. Implement `startIndexing()`:
- Resolve root: `URL(fileURLWithPath: NSHomeDirectory())`
- Enumerate recursively using `FileManager.enumerator(...)`
- Requested keys:
  - `.isDirectoryKey`, `.fileSizeKey`, `.contentModificationDateKey`, `.nameKey`, `.pathKey`
- Skip hidden files/directories (optional in MVP but recommended for speed)
- Batch DB writes inside transactions (e.g., commit every 500–1000 entries)
3. Implement `search(query:) -> [SearchResult]`:
- Pass query to `Database.search(...)`
- Return empty if query is blank
4. Implement FSEvents watcher:
- Watch root `NSHomeDirectory()`
- On callbacks, for changed paths:
  - If file exists, upsert metadata
  - If deleted, remove path from DB
5. Choice rationale (brief in comments):
- **FSEvents** is chosen because it watches whole directory trees efficiently on macOS, unlike many `DispatchSource` handles for deep recursion.

### Deliverables
- `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Indexer.swift` with full scan + incremental updates

### Estimated time (beginner)
- 2–4 hours

---

## Milestone 5: Build SwiftUI Search Window

### Why it matters
Creates the user-facing live-search experience.

### Exact tasks
1. In `InstantSearchApp.swift`, create `@StateObject private var indexer = Indexer()` and inject into `ContentView`.
2. In `ContentView.swift`:
- Add `TextField("Search files…", text: $query)`
- Add debounce (e.g., 200 ms) using Combine or helper class
- On debounced query change, call indexer search and update list
- `List(results)` row fields:
  - filename
  - full path
  - modified date formatted
- Add button/context menu:
  - `NSWorkspace.shared.activateFileViewerSelecting([url])` for Finder reveal
  - Optionally `NSWorkspace.shared.open(url)` for open file
3. Show indexing state text:
- “Indexing Home folder…” while initial scan is running.

### Deliverables
- `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/InstantSearchApp.swift`
- `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/ContentView.swift`
- `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch/Debouncer.swift`

### Estimated time (beginner)
- 1.5–3 hours

---

## Milestone 6: Permissions, Run, and Validation

### Why it matters
Avoids common “it compiles but doesn’t find files” confusion.

### Exact tasks
1. Run app from Xcode: **Product → Run** (`⌘R`).
2. Test by typing known filenames from Home folder.
3. If protected folders fail:
- Requires manual user action:
  - **System Settings → Privacy & Security → Full Disk Access**
  - Add app:
    - During development, add **Xcode**
    - For archived app, add built app binary
4. Keep MVP root to Home folder to minimize permission issues.
5. Verification command (Terminal, project root):
```bash
cd /Users/tharusha/Projects/Swift/InstantSearch
xcodebuild -scheme InstantSearch -destination 'platform=macOS' build
```

### Deliverables
- Working searchable app launched from Xcode
- Successful command-line build log

### Estimated time (beginner)
- 45–90 minutes

---

## Milestone 7: Optional Stretch Goals (after MVP)

### Why it matters
Adds polish without risking MVP stability.

### Stretch goals
1. Keyboard navigation (up/down + Enter open)
2. Global hotkey (requires Accessibility permission if using event taps)
3. Ranking improvements (prefix matches before contains)
4. FTS5 content search in SQLite (index file contents separately)
5. Memory caps + batched queue architecture for millions of files
6. Packaging (.dmg), signing, notarization

### Estimated time (beginner)
- 1–3 days total (depending on goals)

---

## Testing and Acceptance Criteria

### Functional tests
1. First launch starts indexing automatically.
2. Query returns matching filenames within ~50–150 ms on moderate index sizes.
3. Each row shows: filename, full path, modified date.
4. Open/reveal action works from selected row.
5. Renaming/creating/deleting files under Home updates index (after FSEvents callback).

### Edge cases
1. Empty query shows no results (or recent files if you choose that UX).
2. Special characters in filenames do not crash search.
3. Deleted files disappear from results.
4. Directories are shown with `isDirectory = true`.

### Performance checks
1. Batch inserts significantly faster than per-row commits.
2. Search query uses indexed lowercase name column.
3. UI remains responsive while indexing (work on background queue, publish on main queue).

---

## Assumptions and Defaults Chosen

1. App name: `InstantSearch`.
2. MVP scope: **filename-only search** (no content indexing yet).
3. Root path: `NSHomeDirectory()` only.
4. Storage: built-in `sqlite3` via `libsqlite3.tbd`; no third-party package.
5. Live updates: FSEvents-based incremental updates after initial scan.
6. macOS target: current Xcode default for a new macOS SwiftUI app.
7. No global hotkey in MVP (kept as stretch goal due extra permission complexity).
