# ChatShelf

A macOS shelf for ChatGPT, Claude, Codex and Claude Code conversations. Open a tracked conversation in its desktop app, drag chats between collapsible groups, and sort by visits or manual order. Status detection is best effort and can depend on the visible desktop UI and local app caches.

## Download

**[Download ChatShelf 15 for Mac (.zip)](https://github.com/jinwar/ChatShelf/releases/download/v15/ChatShelf-15.zip)** · [All releases](https://github.com/jinwar/ChatShelf/releases)

Requires Apple silicon and macOS 14 or newer. Unzip the archive and copy both ChatShelf.app and ChatShelf Observer.app into Applications. The apps are ad hoc signed and have not been notarized by Apple. macOS may block the first launch.

## Build from source

Use an Apple silicon Mac running macOS 14 or later with a recent Swift compiler and macOS SDK (Xcode 16 or newer). Install Zstandard with the static library and header, for example via `brew install zstd`. For a custom installation, set `ZSTD_PREFIX` to its prefix.

```sh
bash test.sh
bash build.sh
```

Quit ChatShelf before building. The build script creates ad hoc signed apps and installs ChatShelf and ChatShelf Observer together in /Applications. Regular rebuilds preserve the installed helper. To update the helper intentionally, use `bash build-observer.sh --update-observer`. This may require new Accessibility approval.

Open ChatShelf and add a private conversation link. For automatic tracking, enable visit tracking and grant Accessibility to ChatShelf Observer on each Mac. The main app can run without tracking. Local coding sessions may only open on their original computer.

## Sync across Macs

1. On the first Mac open Settings with Command-comma. Create a sync file in a private location such as Google Drive's My Drive.
2. On each additional Mac choose Open Sync File and select that same file. The filename filter starts at `ChatShelf.json`. Edit or clear it to select other JSON filenames.
3. Leave ChatShelf running. It checks the selected path every three seconds. Cloud delivery can take longer. If the file is missing or invalid the app keeps local edits and retries automatically.

Changes to individual fields merge by modification time, with the latest visit preserved. A valid replacement library at the selected path is joined automatically. The replacement takes priority for existing IDs and deletions, and local-only entries are added. Keep the path dedicated to this library. Simultaneous cloud writes may still produce provider conflict copies.

The plain-text sync file contains titles, IDs, groups, ordering, visits, timestamped activity and device names. Removed entries can retain metadata for deletion tracking. Conversation bodies and credentials are excluded. Remote activity expires after two minutes. Display preferences and Accessibility approvals stay local. Settings provides access to local snapshots in `~/Library/Application Support/ChatShelf/Backups`.

The test script uses temporary files and simulated Macs. It does not require a cloud account.
