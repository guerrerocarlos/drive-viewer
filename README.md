# Drive Viewer

Drive Viewer is a native macOS 14+ app for exploring disk usage. It uses SwiftUI and Swift 6, with no external dependencies. Scans run locally, read filesystem metadata, and keep results in memory. Scanning and previewing changes leave your files untouched. Confirming Apply permanently deletes the items you queued.

## Build and run

With Xcode and its command line tools installed, run these commands in the project directory.

```sh
swift test -c release
./build.sh
open "dist/Drive Viewer.app"
```

The build script generates the icon and ad hoc signs the bundle for local use. It does not notarize the app. Open `Package.swift` in Xcode to work on the project. To launch directly into a scan when the app is closed, use `open "dist/Drive Viewer.app" --args --scan /Applications`.

## Explore a drive

1. Click **Scan** beside a local drive, choose a folder with **⌘O**, or drop a folder into the window. You can stop a scan with **⌘.**. Cancelling a rescan keeps the previous result.
2. Read the map from the center out. Each ring adds a level of folders and files. Each slice spans the fraction of the current folder’s allocated space used by that item. The list uses matching colors and includes empty files and folders. Use the minus and plus buttons to show one to eight levels.
3. Point to a slice or list row to see the path and size. Click a folder to explore it, a striped slice to list smaller items, or the center to go up. You can also click the breadcrumb path or use **⌘[**, **⌘]** and **⌘↑**.
4. **Largest Files** shows up to 200 regular files across the current subtree. **⌘F** searches names across the same subtree and returns the largest 200 matching folders and files. Clear the field to return to browsing.
5. Click a file to select it. **⇧⌘F** reveals the selected file or current folder in Finder. Right-click a row to reveal it or copy its path. Use **⌘R** to rescan the original location, or **⌘D** to choose a drive.

## Live scanning

The map grows as the scanner finds files. Hover over a slice or a row in **Largest so far** to inspect it, or click to pin its size and path. Click the center or the unpin button to release it. The live preview shows up to five levels, grouping smaller items into striped slices. Sizes and rankings reflect the data found so far. The completed map sorts folders by size and enables navigation and deletion. Very short scans may go straight to the results.

## Preview and apply deletions

Press **Delete** while inspecting a file or folder, or right-click its row and choose **Delete…**. Check the exact path before choosing **Yes**. The item stays on disk and is marked in the list. Queuing a parent replaces pending entries inside it so their sizes count once.

The bottom bar displays the drive’s measured free space and an animated estimate of what would be free after applying pending deletions. The estimate excludes multiply linked files. Select the pending count or **Apply** to review paths, undo individual entries, or clear everything.

**The final Apply permanently removes the listed files and folder contents, bypassing Trash.** Closing the app discards pending changes. The app checks scanned names and file identities before removal. Changes to a folder or a disconnected drive may prevent deletion. Items are processed individually, so some may be removed even if another fails. Affected totals are updated and free space is measured again. Rescan to pick up unrelated filesystem changes.

## Understanding totals

- The drive picker shows volume capacity and available space reported by macOS. The map totals allocated file blocks in decimal units. It includes hidden files, package contents and symbolic links themselves. It does not follow links inside the tree or descend onto other mounted filesystems.
- Files with multiple hard links are charged once, to the first path encountered. Duplicate links remain visible. On the startup disk the scanner also checks directory identities to avoid counting the writable Data volume twice.
- APFS clones may share blocks, and snapshots, directory storage and filesystem overhead are outside the file totals. A file's displayed size is not a guarantee of how much space deleting it would recover.
- Scans are snapshots of a changing filesystem. A **skipped** indicator opens a sample of up to 40 affected paths and errors. Unreadable contents are excluded. For protected areas, you can grant Drive Viewer Full Disk Access under **System Settings → Privacy & Security**, then reopen it and rescan. Some system files can remain inaccessible.
