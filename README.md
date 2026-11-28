# OCleaner

```sh
brew tap kiennguyen08/tap
brew trust --tap kiennguyen08/tap
brew install --cask ocleaner
```

A lightweight macOS menu bar cleaner, built in Swift with SwiftUI. It needs macOS 13 or later and has no third-party dependencies.

## What ships (v1 + v1.1)

- **Clean tab**: system junk (app caches, logs, temp files older than 24 h, crash reports, saved app state), developer caches (Xcode, pip, npm/Yarn, Gradle, Go, uv, pnpm, Homebrew, simulators, Docker) and the Trash. Every clean shows measured sizes first, asks you to confirm, rescans afterwards and reports the space actually freed.
- **Review tab**: Spotlight-based suggestions (installers, large files, old unused files, old screen recordings, iOS backups, idle `node_modules` and Python venvs). Nothing is pre-selected, and files only ever go to the Trash.
- **Menu (⋯)**: launch at login, a daily background scan, Full Disk Access onboarding and the deletion log (`~/Library/Logs/OCleaner/deletions.log`).

## Build

```sh
./scripts/build-app.sh
open build/OCleaner.app
```

The script builds with `swiftc` directly, so only the Command Line Tools are needed. It works around two Command Line Tools defects on this machine: a broken SwiftPM manifest library and a duplicate `SwiftBridging` modulemap. With full Xcode you can also open `Package.swift`.

Options:

- `SIGN_IDENTITY="Apple Development: you@example.com (TEAMID)"`: sign with Xcode's free Personal Team certificate so Full Disk Access survives rebuilds. The default is ad-hoc signing (`-`), and macOS then asks for Full Disk Access again after every rebuild.
- `OPT="-Onone -g"`: debug build.

Move the app to `/Applications` before you turn on launch at login.

## Share as a DMG

```sh
./scripts/package-dmg.sh
```

This builds the app and writes `build/OCleaner-<version>-<arch>.dmg`, which includes an Applications shortcut for drag-to-install. Set `SKIP_BUILD=1` to package the existing build, and `SIGN_IDENTITY` to sign both the app and the DMG.

The build is ad-hoc signed and not notarized, so macOS blocks the first launch on another Mac. Try to open it once, then click **Open Anyway** in **System Settings › Privacy & Security**. The binary matches the build machine's architecture (arm64 on Apple Silicon).

## Full Disk Access

macOS doesn't let an app request this in code. Open **System Settings › Privacy & Security › Full Disk Access**, add OCleaner, then press **Check again** in the panel.

## Release

```sh
./scripts/release.sh 1.1.0
```

This bumps the version in `Info.plist`, builds the DMG, tags and pushes, creates the GitHub release, and updates the cask in [`Kiennguyen08/homebrew-tap`](https://github.com/Kiennguyen08/homebrew-tap). The tap checkout is expected at `../homebrew-tap`; set `TAP_DIR` if it lives elsewhere.
