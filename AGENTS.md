# Drive Viewer

Keep shared UI and interaction changes in sync across the SwiftUI app in `Sources/DriveViewer` and the browser app in `web/app/drive-viewer`. Preserve platform differences such as allocated sizes on macOS, browser file lengths and read-only folders. When changing a shared flow, check both versions and update the matching tests.

Run `swift test -c release` and `(cd web && npm test)`. After editing web assets or VERSION, refresh the offline revision with `node web/revision.mjs`. Use disposable fixtures for cleanup tests.
