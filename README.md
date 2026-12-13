# Drive Viewer

[Open Drive Viewer in your browser](https://carlosguerrero.com/app/drive-viewer) or install the native Mac app below.

The native macOS 14+ app is designed for exploring disk usage. It uses SwiftUI and Swift 6, with no external dependencies. Scans run locally, read filesystem metadata, and keep results in memory. Scanning and previewing changes leave your files untouched. Confirming Apply permanently deletes the items you queued.

## Install on Apple Silicon

On macOS 14 or later with [Homebrew](https://brew.sh), paste this command into Terminal.

```sh
brew install guerrerocarlos/tap/drive-viewer && drive-viewer
```

Review the [formula](https://github.com/guerrerocarlos/homebrew-tap/blob/main/Formula/drive-viewer.rb) if Homebrew asks for trust. The app is ad hoc signed and has no Apple notarization. The command opens Drive Viewer. On first launch, the Homebrew app adds a shortcut to `/Applications`, falling back to `~/Applications` if the shared folder isn’t writable. The shortcut follows upgrades. Existing apps and shortcuts stay in place. To restore the icon, choose **Drive Viewer → Add to Applications**. If you already use the shortcut cask, keep it to manage your existing shortcut. When uninstalling the formula, move the app-created shortcut to the Trash. To upgrade, quit the app and run `brew upgrade guerrerocarlos/tap/drive-viewer`.

## Web app

Drop a drive or folder on the empty workspace, or click to choose a folder. If your browser blocks a protected drive, use **Download for Mac** for installation instructions. A web worker builds the map from file metadata and keeps the results in memory. File contents and names stay on your device. Once the footer says **Offline ready**, you can reopen the app without a connection. On Mac, **Download for Apple Silicon** opens the native Homebrew instructions. Other platforms offer **Download web app**.

The top path and copy button follow the current folder or selected file. Staged items and their contents turn dark gray. The lower left shows the total for the entire scan. When items are staged, it subtracts their combined size and shows the projected remainder in green. **Undo** reverses the latest staging action, including reinstating earlier selections inside a folder. **Discard all** clears the queue. Neither changes the files. After you confirm the green **Apply** button, a spinner shows the path being checked or deleted. The new total reflects successful deletions.

A failed item leaves its containing folders in place. The web app continues with other verified items, lists all failed paths and reasons, and automatically rescans after a partial failure. It never automatically retries removal. **Copy failures** copies the report locally. The browser reports the file sizes actually removed. Measuring the volume’s free-space change and clearing file locks require the Mac app.

Desktop Chrome and Edge support dropping a folder, rescanning and requesting write permission at the final **Apply** step. Review the relative paths carefully. Deletion bypasses Trash and can partially succeed if permissions or files change mid-operation. The app checks names, file sizes and modification times before removal. Avoid folders containing links to other locations. Browsers with only a directory file picker get read-only exploration. Empty folders may be absent in this mode.

Select **Trash** above the map to explore the drive’s visible macOS Trash. **File sizes** explains the gap between the browser total and the disk usage in Finder. The browser can restrict access to drive roots and protected folders. It reports file lengths and paths relative to the selected folder. Estimated savings can differ from actual disk space recovered. Use the Mac app for allocated sizes, volume free space and Finder integration.

### Web development

With Node 22 and Chrome installed, run these commands from the project root.

```sh
cd web
npm ci
node revision.mjs
npm test
```

The tests run a local server and use a disposable Chrome profile for file operations. After changing the app or VERSION, refresh the offline revision with `node web/revision.mjs` from the project root. Copy both `web/app/drive-viewer/` and `web/app/drive-viewer-sw.js` to the website’s `public/app/` directory. The website builds the installer and deploys via W7S. To test an existing deployment, run `TEST_URL=https://carlosguerrero.com/app/drive-viewer npm test` from `web/`.

## Build and run on Mac

With Xcode and its command line tools installed, run these commands in the project directory.

```sh
swift test -c release
./build.sh
open "dist/Drive Viewer.app"
```

To package an Apple Silicon release, run `./Scripts/package-macos.sh` after a clean build. Publish the verified archive and `SHA256SUMS.txt` from `dist/` with the `drive-viewer-v<VERSION>` release in the public Homebrew tap, then update the formula and cask pins.

The build script generates the icon and ad hoc signs the bundle for local use. It does not notarize the app. Open `Package.swift` in Xcode to work on the project. To launch directly into a scan when the app is closed, use `open "dist/Drive Viewer.app" --args --scan /Applications`.

## Explore a drive

1. Click **Scan** beside a local drive, choose a folder with **⌘O**, or drop a folder into the window. You can stop a scan with **⌘.**. Cancelling a rescan keeps the previous result.
2. Read the map from the center out. Each ring adds a level of folders and files. Each slice spans the fraction of the current folder’s allocated space used by that item. The list uses matching colors and includes empty files and folders. Use the minus and plus buttons to show one to eight levels.
3. Point to a slice or list row to see its size. Select an item to show its path and copy button at the top. Click a folder to explore it, a striped slice to list smaller items, or the center to go up. You can also click the breadcrumb path or use **⌘[**, **⌘]** and **⌘↑**.
4. **Largest Files** shows up to 200 regular files across the current subtree. **⌘F** searches names across the same subtree and returns the largest 200 matching folders and files. Clear the field to return to browsing.
5. Click a file to select it. **⇧⌘F** reveals the selected file or current folder in Finder. Right-click a row to reveal it or copy its path. Use **⌘R** to rescan the original location, or **⌘D** to choose a drive.

## Live scanning

The map grows as the scanner finds files. Hover over a slice or a row in **Largest so far** to inspect it, or click to pin its size and path. Click the center or the unpin button to release it. The live preview shows up to five levels, grouping smaller items into striped slices. Sizes and rankings reflect the data found so far. The completed map sorts folders by size and enables navigation and deletion. Very short scans may go straight to the results.

## Preview and apply deletions

Use **Delete…** for the selected file or current folder, press **Delete** while inspecting an item, or choose **Delete…** from its context menu. Check the exact path before choosing **Yes**. The item stays on disk and is marked in the list. Queuing a parent replaces pending entries inside it so their sizes count once.

Both apps show the entire scan total at the bottom left. Staged items turn dark gray. The green calculation subtracts estimated savings and shows the projected remainder, even while you explore another folder. **Undo** reverses the latest staging action and restores earlier selections inside that folder. **Discard all** clears the queue. Select the pending count or **Apply** to review paths. A spinner shows the path being checked or deleted after confirmation.

The Mac app uses allocated space and excludes multiply linked files from estimated savings. Select **On disk** for measured free space. The browser uses file lengths and shows cleanup controls only when the folder supports them.

**Apply permanently removes eligible items, bypassing Trash.** Closing the app discards pending changes. Before deleting anything the app checks the selection for user-locked regular files. If it finds any, review their paths and choose one of the following.

- **Cancel** returns to the map without modifying files.
- **Skip locked files** keeps the listed files and removes other eligible items.
- **Unlock and delete** authorizes removing the user lock only from the reviewed files during deletion. Other eligible items are also deleted. Drive Viewer does not unlock symbolic links, folders, files with multiple hard links, or system-immutable files. If unlinking fails after clearing a lock, the app attempts to restore the lock and reports any failure.

File identities and directory contents are checked again before removal. The result shows counts, the measured change in volume free space and a copyable list of failed paths and reasons. Other activity on the drive can affect the measurement. After partial failures the app automatically rescans without retrying deletion.

## Understanding totals

- The drive picker shows volume capacity and available space reported by macOS. Select **On disk** to compare file lengths, allocated space and macOS Trash. The map totals allocated file and folder blocks in decimal units. It includes hidden files, package contents and symbolic links themselves. It does not follow links inside the tree or descend onto other mounted filesystems.
- Scan a drive root to see **macOS Trash** (`.Trashes`). The Trash shortcut opens the real folder. Readable items count once, and protected contents are excluded. The Trash container itself cannot be queued for deletion.
- Files with multiple hard links are charged once, to the first path encountered. Duplicate links remain visible. On the startup disk the scanner also checks directory identities to avoid counting the writable Data volume twice.
- APFS clones may share blocks, and snapshots and filesystem overhead can fall outside the map. A file's displayed size is not a guarantee of how much space deleting it would recover.
- Scans are snapshots of a changing filesystem. A **skipped** indicator opens a sample of up to 40 affected paths and errors. Unreadable contents are excluded. For protected areas, you can grant Drive Viewer Full Disk Access under **System Settings → Privacy & Security**, then reopen it and rescan. Some system files can remain inaccessible.
