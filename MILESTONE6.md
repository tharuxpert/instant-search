# Milestone 6: Permissions, Run, and Validation

This file is the exact runbook for your current MVP.

## 1) Should you delete App Sandbox?

Yes, for this MVP you should disable App Sandbox.

Why:
- Your app indexes the entire Home folder automatically.
- With App Sandbox enabled, Home-wide crawling is restricted unless you switch to user-picked folders + security-scoped bookmarks.
- Disabling sandbox is the fastest path for local development and testing.

What is already done in this repo:
- `ENABLE_APP_SANDBOX = NO` for Debug and Release in `InstantSearch.xcodeproj/project.pbxproj`.

If Xcode UI still shows old values:
1. Quit Xcode.
2. Re-open `/Users/tharusha/Projects/Swift/InstantSearch/InstantSearch.xcodeproj`.
3. Go to target `InstantSearch` -> `Signing & Capabilities`.
4. Remove `App Sandbox` capability if it still appears enabled.

## 2) Run the app (Xcode)

1. Open project in Xcode.
2. Select scheme `InstantSearch`.
3. Press `Cmd + R` (or Product -> Run).
4. Wait for indexing status in the top row.
5. Type part of a filename from your Home folder.
6. Double-click a result to open it, or use `Reveal in Finder`.

## 3) Full Disk Access (manual user action)

Home-folder indexing usually works without this, but protected locations may fail.

To grant during development:
1. Open `System Settings`.
2. Go to `Privacy & Security`.
3. Open `Full Disk Access`.
4. Enable access for `Xcode`.
5. Quit and relaunch Xcode.
6. Run `InstantSearch` again.

For a distributed app build, grant access to the app binary instead of Xcode.

## 4) CLI build validation

Run in Terminal:

```bash
cd /Users/tharusha/Projects/Swift/InstantSearch
xcodebuild -scheme InstantSearch -destination 'platform=macOS' build
```

Expected result: `BUILD SUCCEEDED`.

## 5) Validate SQLite DB exists and has schema

Run in Terminal after launching the app once:

```bash
DB="$HOME/Library/Application Support/InstantSearch/index.sqlite"
ls -l "$DB"
sqlite3 "$DB" ".schema files"
sqlite3 "$DB" "SELECT COUNT(*) FROM files;"
```

Expected:
- DB file exists.
- `files` table is present.
- row count increases as indexing runs.

## 6) Common beginner errors and fixes

1. `No such module 'SQLite3'`
- Fix: ensure `libsqlite3.tbd` is linked in target `General` -> `Frameworks, Libraries, and Embedded Content`.

2. App launches but almost no results
- Fix: disable `App Sandbox` for MVP.
- Optional: grant `Full Disk Access` to Xcode.

3. Build fails after file edits with many Swift errors
- Fix: `Product -> Clean Build Folder` (`Shift + Cmd + K`), then build again.

4. UI does not update while indexing
- Fix: confirm app is not paused in debugger and run again.
- Current code publishes updates on main thread.

5. Search returns empty for obvious filenames
- Fix: wait for initial indexing to progress (`Indexing X items...`).
- Try a short lowercase substring (search is case-insensitive by filename).

6. Double-click/open does nothing
- Fix: verify file still exists at shown path (it may have been moved/deleted).
- Use `Reveal in Finder` to confirm path resolution.

7. `xcodebuild` succeeds but Xcode UI still shows stale behavior
- Fix: quit Xcode, delete DerivedData for this project, reopen project.
- DerivedData path starts with `~/Library/Developer/Xcode/DerivedData/InstantSearch-...`.

## 7) Quick manual smoke test

With app running, execute:

```bash
touch ~/instantsearch_demo_file.txt
mv ~/instantsearch_demo_file.txt ~/instantsearch_demo_renamed.txt
rm ~/instantsearch_demo_renamed.txt
```

Search for `instantsearch_demo` after each command and confirm:
- create appears
- rename updates
- delete disappears
