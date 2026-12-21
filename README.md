# ChatShelf

A macOS shelf for ChatGPT, Claude, Codex and Claude Code conversations. Open a tracked conversation in its desktop app, drag chats between collapsible groups, and sort by visits or manual order. Status detection is best effort and can depend on the visible desktop UI and local app caches.

## Download

**[Download ChatShelf 18 for Mac (.zip)](https://github.com/jinwar/ChatShelf/releases/download/v18/ChatShelf-18.zip)** · [All releases](https://github.com/jinwar/ChatShelf/releases)

Requires Apple silicon and macOS 14 or newer. Unzip the archive and move ChatShelf.app into Applications. This single app includes the visit observer. It is self-signed and has not been notarized by Apple. macOS may block the first launch.

## Build from source

Use an Apple silicon Mac running macOS 14 or later with a recent Swift compiler and macOS SDK (Xcode 16 or newer). Install Zstandard with the static library and header, for example via `brew install zstd`. For a custom installation, set `ZSTD_PREFIX` to its prefix.

```sh
bash test.sh
bash build.sh
```

Quit ChatShelf before building. The build script installs ChatShelf.app in /Applications. Use `bash build.sh --build-only` to build without installing.

Open ChatShelf and add a private conversation link. For automatic visit and status tracking, enable tracking and grant Accessibility to **ChatShelf** on each Mac. This allows the app to read window and control information from supported apps. You can pause tracking from the tracking menu. Local coding sessions may only open on their original computer.

When upgrading from v15, quit the old app and remove ChatShelf Observer.app from Applications. The standalone helper is no longer required. Your list and sync settings are preserved. The old helper's Accessibility permission does not transfer to ChatShelf. When upgrading from an ad hoc build such as v16, you may need to grant Accessibility again. The same signing identity preserved approval in a local v17-to-v18 upgrade test.

## Optional persistent signing for local builds

Run `bash setup-signing.sh` once before `bash build.sh` on the Mac that builds your updates. The setup script creates a dedicated self-signed certificate for code signing. It imports the key into the login Keychain as non-exportable, allows /usr/bin/codesign to use it, and removes the temporary files. It leaves system trust settings unchanged.

Builds automatically use the certificate fingerprint stored in `~/Library/Application Support/ChatShelf/signing.sha1`. Keep the same signing key and app identifier for future builds. If you switch from an ad hoc build, grant Accessibility again. Replacing the certificate or switching back to an ad hoc download can require another approval. Local signing does not provide Apple notarization.

## Sync across Macs

1. On the first Mac open Settings with Command-comma. Create a sync file in a private location such as Google Drive's My Drive.
2. On each additional Mac choose Open Sync File and select that same file. The filename filter starts at `ChatShelf.json`. Edit or clear it to select other JSON filenames.
3. Leave ChatShelf running. It checks the selected path every three seconds. Cloud delivery can take longer. If the file is missing or invalid the app keeps local edits and retries automatically.

Changes to individual fields merge by modification time, with the latest visit preserved. A valid replacement library at the selected path is joined automatically. The replacement takes priority for existing IDs and deletions, and local-only entries are added. Keep the path dedicated to this library. Simultaneous cloud writes may still produce provider conflict copies.

The plain-text sync file contains titles, IDs, groups, ordering, visits, timestamped activity and device names. Removed entries can retain metadata for deletion tracking. Conversation bodies and credentials are excluded. Remote activity expires after two minutes. Display preferences and Accessibility approvals stay local. Settings provides access to local snapshots in `~/Library/Application Support/ChatShelf/Backups`.

The test script uses temporary files and simulated Macs. It does not require a cloud account.
