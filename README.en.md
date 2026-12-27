# TimeMachineEjector Encrypted

[简体中文](README.md) · [Download](#download) · [FAQ](#faq) · [Changelog](#changelog)

A tiny macOS menu bar utility that ejects your Time Machine backup disk once a backup finishes — and, when the backup target is an **encrypted APFS volume**, automatically reads the passphrase from your login keychain and unlocks/mounts it before the next backup. The whole loop — connect the disk → unlock → back up → auto-eject → unplug safely — runs without typing a passphrase.

> A fork of [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector) (v1.1.0, MIT). It keeps the upstream "eject after backup" behavior and adds encrypted-volume auto-unlock, English/Chinese language switching, and a Full Disk Access check with guided setup.

## Screenshots

| 中文菜单 | English Menu |
| --- | --- |
| ![Chinese menu](screenshots/menu-zh.png) | ![English menu](screenshots/menu-en.png) |

If Full Disk Access has not been granted, a guided window pops up at launch:

| Not Granted (English) | 未授权提示（中文） |
| --- | --- |
| ![Permission guide (English)](screenshots/permission-window-en.png) | ![权限引导（中文）](screenshots/permission-window-zh.png) |

Once access is granted, the window status turns green automatically:

| Granted (English) | 已授权（中文） |
| --- | --- |
| ![Granted (English)](screenshots/permission-window-granted-en.png) | ![已授权（中文）](screenshots/permission-window-granted-zh.png) |

## Features

- **Auto unlock & mount encrypted APFS volumes**: when the backup volume is Locked, the app reads its passphrase from the login keychain, passes it to `diskutil apfs unlockVolume` via stdin, verifies the mount point, and then starts the backup.
- **Auto eject after backup**: once the backup has really finished, the whole physical disk is unmounted (not powered off), ready to be replugged for the next backup. The menu then shows "Ejected (Safe to Remove)".
- **Manual unlock**: the "Unlock and Mount Backup Volume" menu item only unlocks and mounts — it does not start a backup. Enabled only while the volume is ejected and encrypted-locked.
- **Clear status at a glance**: backup state and percentage (`Backing Up… 42%`), latest backup time, and encryption status (`DATA: Encrypted · Locked`).
- **Full Disk Access check & guided setup**: on launch the app checks whether Full Disk Access is granted. If not, a window explains why it is needed and walks through three steps, with a button that opens the exact System Settings page. Returning from System Settings refreshes the status to "Granted"; "Permissions…" in the menu opens the window at any time.
- **English / Chinese switching**: "Language" in the menu offers Follow System / 简体中文 / English. Every menu item, status line, permission-window text, and date format updates immediately and the choice is persisted.
- **No auto-update**: the upstream Sparkle updater and appcast are removed, so this fork will not be overwritten by upstream releases.

## Download

Get the latest build from [GitHub Releases](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/latest) (current version: **v1.1.0**):

| File | Notes |
| --- | --- |
| [`TimeMachineEjector-Encrypted-v1.1.0.dmg`](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/download/v1.1.0/TimeMachineEjector-Encrypted-v1.1.0.dmg) | Recommended. Open it and drag the app into your Applications folder |
| [`TimeMachineEjector-Encrypted-v1.1.0.zip`](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/download/v1.1.0/TimeMachineEjector-Encrypted-v1.1.0.zip) | Unzips to `TimeMachineEjector Encrypted.app` |

Requirements: macOS 13 or later (developed and tested on macOS 27.3 / Apple Silicon).

> **About Gatekeeper on first launch**: the build is signed with an Apple Development certificate and is not notarized by Apple. On another Mac, macOS may warn that the developer cannot be verified. Go to System Settings → Privacy & Security and click **Open Anyway**, or right-click the app and choose **Open**. The app also needs Full Disk Access; follow the in-app guide.

## Installation & First-Time Setup

1. Open the dmg and drag `TimeMachineEjector Encrypted.app` into Applications (or unzip the archive and move the app there).
2. Launch the app from Applications. Its icon appears in the menu bar (it has no Dock icon).
3. **Grant Full Disk Access**: if it is not granted yet, the app shows a guide window automatically.
   - Click **Open System Settings** to jump to Privacy & Security → Full Disk Access.
   - Find `TimeMachineEjector Encrypted` in the list and turn its switch on. If it is not listed, click **+** and pick this app from Applications.
   - Return to the guide window — the status becomes **Granted** automatically. If macOS asks you to reopen the app, quit and launch it again.
4. **Prepare the keychain password for your encrypted backup volume** (one time only):
   - In Finder, unlock the encrypted Time Machine backup volume once and tick **Remember password in my keychain**.
   - The keychain item is a generic password: both `service` and `account` are the volume UUID, and `description` is `Encrypted Volume Password`.
5. From now on, use **Back Up Now** from the menu, or let scheduled checks start automatic backups.

## Usage

The menu bar icon (an external-drive symbol with a Time Machine badge while a backup is running) contains:

| Menu item | Description |
| --- | --- |
| Disable Auto Eject | When ticked, all automatic eject and scheduled-backup logic is paused |
| Back Up Now | Unlocks/mounts the volume first if it is ejected, then starts a backup |
| Status line (indented) | e.g. `DATA: Not Connected`, `DATA: Ejected (Safe to Remove)`, `DATA: Backing Up… 42%`, `DATA: Mounted`, `DATA: Eject Failed` |
| Latest backup | e.g. `Latest backup: Today at 12:57 AM`; the date format follows the UI language |
| Encrypted volume status | e.g. `DATA: Encrypted · Locked` / `DATA: Encrypted · Unlocked` (hidden for unencrypted volumes) |
| Unlock and Mount Backup Volume | Unlocks and mounts only — no backup; enabled only while the volume is ejected and encrypted-locked |
| Launch at Login | Start automatically after logging in |
| Permissions… | Opens the permission guide window; shows as "Permissions… (Not Granted)" when access is missing |
| Language ▸ | Follow System / 简体中文 / English |
| About TimeMachineEjector Encrypted 1.1.0 | Opens the project's GitHub page |
| Quit | Quits the app (⌘Q) |

### Language switching

Menu **Language** → choose **Follow System**, **简体中文**, or **English**. All menu items, status lines, and the permission window refresh immediately in the new language, and the choice is saved. Under Follow System, the app picks Chinese when the system's preferred language starts with `zh`, and English otherwise.

### Full Disk Access

Unlocking an encrypted volume with `diskutil apfs unlockVolume` requires Full Disk Access. Without it, the macOS privacy sandbox rejects the operation (error `-69464`, `This operation is restricted by Sandbox`).

- The app checks on launch. If access is missing, it shows the guide window with three steps and an **Open System Settings** button. Grant access in System Settings, then return to the app: the status refreshes to **Granted** automatically.
- Tick **Don't Ask Again** in the guide window to skip the automatic prompt; you can still open it manually from **Permissions…** in the menu.
- If Back Up Now or a manual unlock fails because of the sandbox, the guide window is also shown, so the failure is not mistaken for a wrong passphrase.

## How It Works

1. Before a backup the app runs `diskutil mount <volume UUID>`. If that fails and `diskutil info -plist` reports the volume as `FileVault`/`Encryption` and `Locked`, it enters the unlock flow.
2. It reads the passphrase with `security find-generic-password -s <volume UUID> -a <volume UUID> -w` (falling back to lookup by volume name and the `Encrypted Volume Password` description).
3. If the stored value is even-length hex text it is decoded to raw bytes (preserving NUL and any other byte); otherwise it is used as UTF-8 text.
4. The raw bytes are sent to `diskutil apfs unlockVolume <volume UUID> -stdinpassphrase` over stdin — never on the command line and never written to disk.
5. The app re-reads the volume info, verifies that `MountPoint` is non-empty, and only then starts the backup. After the backup ends, the whole physical disk is unmounted and the volume returns to Locked.

## Build & Test

Requires macOS 13 or later and Xcode. Bundle id `com.blueanima.TimeMachineEjectorEncrypted`, display name `TimeMachineEjector Encrypted`, version `1.1.0`.

```sh
# Build
xcodebuild -project TimeMachineEjector.xcodeproj -target TimeMachineEjector -configuration Debug build

# Run unit tests (59 tests: parsing, bilingual status/text, encrypted unlock, three-state permission probe, migration, persistence)
xcodebuild -project TimeMachineEjector.xcodeproj -scheme TimeMachineEjector -configuration Debug test
```

Unit tests use mocked `diskutil` / `security` output and an injected permission probe; they never touch real disks, keychains, or system permissions.

If the test host hangs on your machine, build for testing first and run the resulting bundle directly:

```sh
xcodebuild -project TimeMachineEjector.xcodeproj -scheme TimeMachineEjector -configuration Debug -derivedDataPath build build-for-testing
xcrun xctest "build/Build/Products/Debug/TimeMachineEjector Encrypted.app/Contents/PlugIns/TimeMachineEjectorTests.xctest"
```

(In some environments, copy `TimeMachineEjector Encrypted.debug.dylib` and `__preview.dylib` from the app into `.xctest/Contents/Frameworks/` and ad-hoc re-sign it first.)

### Scripts

Both scripts support `--help`:

- `./scripts/install.sh` — builds Release and replaces `/Applications/TimeMachineEjector Encrypted.app` (`--no-launch` only installs).
- `./scripts/package.sh` — builds Release and produces a publishable zip and dmg in `dist/` (`--skip-dmg` produces only the zip), verifies the signature and version, and prints SHA-256 checksums.

## FAQ

**Unlock fails with `-69464` / `This operation is restricted by Sandbox`?**
Full Disk Access is missing. Open **Permissions…** from the menu, follow the guide, then retry. If it still fails after granting access, quit and relaunch the app.

**No encryption status is shown, or "Unlock and Mount Backup Volume" is greyed out?**
The encryption status appears only when the backup volume is connected and encrypted APFS. The manual unlock item is enabled only while the volume is ejected and locked. When no volume is connected, the status line shows "Not Connected".

**"Back Up Now" does nothing?**
It is enabled only while the backup volume is connected and in the Mounted, Ejected (Safe to Remove), or Eject Failed state. If unlocking fails, the backup is aborted; without Full Disk Access the guide window appears, and with no volume connected the status line shows "Not Connected".

**Why do I need to "Remember password" in Finder first?**
The app does not store passwords and has no password prompt. It only reads the keychain entry that Finder itself created.

**Does the app modify my backups or erase disks?**
No. It only mounts/unlocks and ejects volumes, and calls `tmutil` to query status and start backups.

## Privacy

- Passphrases and hex values never appear in command-line arguments, logs, or any file. Logs contain only volume UUIDs, command exit codes, readable error text, and permission state names.
- The app uploads nothing (the "About" menu item only opens the project's GitHub page).
- No telemetry and no auto-update component.

## Changelog

### v1.1.0 — 2026-12-27

- Added in-app English/Chinese switching (Follow System / 简体中文 / English); all menus, status lines, permission window text, and date formats are bilingual and persisted.
- Added a Full Disk Access check at launch with a guided setup window (three steps, open System Settings, check again, don't ask again); automatic prompt when unlock is rejected by the sandbox; new "Permissions…" menu item.
- Added `scripts/package.sh` producing zip and dmg release artifacts.
- Unit tests expanded to 59.

### v1.0.0 — 2026-12-26

- Forked from wata/TimeMachineEjector v1.1.0 (MIT, commit `2b0d901`).
- Added automatic unlock and mount for encrypted APFS backup volumes, a manual unlock menu item, encrypted-volume status, backup progress percentage, and a Chinese menu/status.
- New bundle id `com.blueanima.TimeMachineEjectorEncrypted`, with one-time migration of the cached volume UUIDs from `dev.wata.TimeMachineEjector`.
- Removed the Sparkle auto-updater and appcast.

## Credits & License

Forked from [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector) (v1.1.0, commit `2b0d901`). The upstream code is MIT-licensed and its copyright notice is preserved:

```
Copyright (c) 2021 Wataru Nagasawa
```

Modifications in this fork add `Copyright (c) 2026 blueanima`. See [LICENSE](LICENSE) for the full text.
