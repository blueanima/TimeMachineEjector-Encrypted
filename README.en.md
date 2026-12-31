# TimeMachineEjector Encrypted

[简体中文](README.md) · [Download](#download) · [FAQ](#faq) · [Changelog](#changelog)

A tiny macOS menu bar utility that ejects your Time Machine backup disk once a backup finishes — and, when the backup target is an **encrypted APFS volume**, automatically reads the passphrase from your login keychain and unlocks/mounts it before the next backup. The whole loop — connect the disk → unlock → back up → auto-eject → unplug safely — runs without typing a passphrase.

> A fork of [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector) (v1.1.0, MIT). It keeps the upstream "eject after backup" behavior and adds encrypted-volume auto-unlock, English/Chinese language switching, a Full Disk Access check with guided setup, visible failure reasons with guided fixes, a first-run self-check, system notifications, multi-destination support, and a URL scheme / command-line entry.

## Screenshots

| 中文菜单 | English Menu |
| --- | --- |
| ![Chinese menu](screenshots/menu-zh.png) | ![English menu](screenshots/menu-en.png) |

**Run Self-Check…** in the **About** window checks whether everything is ready (Full Disk Access, backup destination, volume UUID, keychain passphrase, unlock capability, launch at login, automatic backups):

| Run Self-Check (English) | 运行自检（中文） |
| --- | --- |
| ![Self-check (English)](screenshots/selfcheck-en.png) | ![自检（中文）](screenshots/selfcheck-zh.png) |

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
- **Auto eject after backup**: once the backup has really finished, the whole physical disk is unmounted (not powered off), ready to be replugged for the next backup. The menu then shows "Ejected (Safe to Remove)". `backupd`'s new-backup notification is the first-line trigger, backed up by a `tmutil status` "running → finished" edge fallback: auto eject still happens if the system never posts the notification. Both paths share one idempotent completion handler and only fire on a genuine backup-finish edge, so manually mounted volumes are never ejected by mistake.
- **Back up on every external mount** (v1.4.0): on every external backup-disk mount edge the app immediately forces `tmutil startbackup` (without `--auto`) instead of waiting for macOS to schedule one. A mount session triggers at most once, with a 10-minute minimum debounce (since the last backup / last attempt), and it respects the system's Automatic Backups switch (nothing is started while it is off); a new disk with no snapshot history also triggers. The original 24-hour due-time scheduled check is kept as a fallback (a disk kept mounted for over 24 hours without a backup is still started). Self-mounts, manual unlocks, Enter Time Machine and passphrase recovery never trigger it.
- **Manual unlock**: the "Unlock and Mount Backup Volume" menu item only unlocks and mounts — it does not start a backup. Enabled only while the volume is ejected and encrypted-locked. Together with "Enter Volume Password…" and "Eject Now" it is a fallback: since v1.3.4 these items are shown on demand and hidden (instead of greyed out) whenever they are not available.
- **Clear status at a glance**: a single line shows backup state, percentage and the latest backup (e.g. `DATA: Not Connected · Latest backup: Yesterday at 6:52 PM`, `DATA: Backing Up… 42% · Latest backup: Today at 12:57 AM`), plus a separate line for encryption status (`DATA: Encrypted · Locked`).
- **Full Disk Access check & guided setup**: on launch the app checks whether Full Disk Access is granted. If not, a window explains why it is needed and walks through three steps, with a button that opens the exact System Settings page. Returning from System Settings refreshes the status to "Granted"; **Permissions** in the About window opens the window at any time.
- **Visible failure reasons**: when unlock/mount/eject fails, the menu shows the concrete reason (e.g. "Keychain passphrase missing", "Blocked by the privacy sandbox", "Another volume on the same disk is in use"), and clicking it opens a guide window with steps and a one-click action.
- **First-run self-check**: "Run Self-Check…" in the About window verifies each requirement (Full Disk Access, destination, volume UUID, keychain passphrase, unlock, launch at login, automatic backups) and points out what is missing.
- **Keychain passphrase recovery**: when the keychain has no passphrase for the backup volume, a secure input dialog appears; enter it once and it is verified and saved to the keychain, so automatic backups need no further typing.
- **System notifications**: local notifications for backup finished / failed / overdue (switchable), tapping one opens the relevant guide. The About window shows the system notification authorization status and offers an **Open Notification Settings** entry when notifications are denied; turning notifications on from the menu also hints to enable them in System Settings.
- **Progress & alert badge**: the menu bar icon shows the backup percentage (`42%`) and an alert badge on failure or overdue.
- **Multiple destinations**: with more than one Time Machine destination, "Other Backup Volumes" lists each volume's state and manual unlock (automatic backups still target the current primary destination).
- **English / Chinese switching**: "Language" in the menu offers Follow System / 简体中文 / English. Every menu item, status line, window text, and date format updates immediately and the choice is persisted.
- **URL scheme & CLI**: supports `tmejector://backup|unlock|eject|status|selfcheck` and a `--cli` command-line entry for scripting and Shortcuts.
- **Update check**: optional "Check for Updates on Launch" (off by default) or a manual "Check for Updates…" that queries GitHub Releases directly, with no third-party dependency. A failed automatic check retries silently at most once (after 10 seconds); a failed manual check still shows the alert and does not retry.
- **No auto-update**: the upstream Sparkle updater and appcast are removed, so this fork will not be overwritten by upstream releases.

## Download

Get the latest build from [GitHub Releases](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/latest) (current version: **v1.4.0**):

| File | Notes |
| --- | --- |
| [`TimeMachineEjector-Encrypted-v1.4.0.dmg`](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/download/v1.4.0/TimeMachineEjector-Encrypted-v1.4.0.dmg) | Recommended. Open it and drag the app into your Applications folder |
| [`TimeMachineEjector-Encrypted-v1.4.0.zip`](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/download/v1.4.0/TimeMachineEjector-Encrypted-v1.4.0.zip) | Unzips to `TimeMachineEjector Encrypted.app` |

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

The menu bar icon (the Time Machine symbol matching the new app icon, with an exclamation badge on errors) contains:

| Menu item | Description |
| --- | --- |
| Disable Auto Eject | When ticked, all automatic eject and scheduled-backup logic is paused |
| Keep Mounted After Backup | When ticked, the disk stays mounted after a backup finishes (handy for copying files) |
| Back Up Now | Unlocks/mounts the volume first if it is ejected, then starts a backup |
| Enter Time Machine | Opens the system Time Machine browser (timeline + file restore): enters directly when the volume is mounted; when ejected, unlocks/mounts it first and enters once it is mounted |
| Status line (indented) | Single line with backup state and latest backup (merged into one line since v1.3.4): e.g. `DATA: Not Connected · Latest backup: Yesterday at 6:52 PM`, `DATA: Ejected (Safe to Remove)`, `DATA: Backing Up… 42% · Latest backup: Today at 12:57 AM`, `DATA: Mounted`, `DATA: Eject Failed`; the date format follows the UI language, and the line shows only the state when there is no latest backup |
| Backup overdue | highlighted when no backup for 7 days (or 2 backup intervals) |
| Encrypted volume status | e.g. `DATA: Encrypted · Locked` / `DATA: Encrypted · Unlocked` (hidden for unencrypted volumes) |
| Last failure | shows the most recent failure reason; clicking opens the guide window |
| Unlock and Mount Backup Volume | Fallback manual unlock: unlocks and mounts only — no backup; enabled only while the volume is ejected and encrypted-locked (hidden instead of greyed out since v1.3.4) |
| Enter Volume Password… | enter the passphrase once and save it to the keychain when it is missing; shown only while the recorded volume UUID matches the volume in place and the volume is encrypted-locked (shown on demand since v1.3.4) |
| Eject Now | manually eject the backup disk; shown only while mounted and not backing up (shown on demand since v1.3.4) |
| Other Backup Volumes ▸ | lists each destination's state and manual unlock when there are several |
| Launch at Login | Start automatically after logging in |
| Notifications | toggles backup-finished/failed/overdue notifications |
| Language ▸ | Follow System / 简体中文 / English |
| Check for Updates… | manually check GitHub for a newer version |
| Check for Updates on Launch | tick to check automatically at launch (off by default) |
| About TimeMachineEjector Encrypted 1.4.0 | Opens the About window: app icon, version, Full Disk Access status and system notification authorization status, with four buttons — **Permissions**, **Run Self-Check…**, **Copy Diagnostics**, and **Project Home**; when notifications are denied, a hint and an **Open Notification Settings** button appear as well (since v1.3.3, permissions, self-check and diagnostics live here instead of separate menu items) |
| Quit | Quits the app (⌘Q) |

### Language switching

Menu **Language** → choose **Follow System**, **简体中文**, or **English**. All menu items, status lines, and the permission window refresh immediately in the new language, and the choice is saved. Under Follow System, the app picks Chinese when the system's preferred language starts with `zh`, and English otherwise.

### Full Disk Access

Unlocking an encrypted volume with `diskutil apfs unlockVolume` requires Full Disk Access. Without it, the macOS privacy sandbox rejects the operation (error `-69464`, `This operation is restricted by Sandbox`).

- The app checks on launch. If access is missing, it shows the guide window with three steps and an **Open System Settings** button. Grant access in System Settings, then return to the app: the status refreshes to **Granted** automatically.
- Tick **Don't Ask Again** in the guide window to skip the automatic prompt; you can still open it manually from **Permissions** in the About window.
- If Back Up Now or a manual unlock fails because of the sandbox, the guide window is also shown, so the failure is not mistaken for a wrong passphrase.

### URL scheme & command line

Once installed, operations can be triggered via URL scheme (macOS registers it via LaunchServices after the app is opened from Finder once):

```
open "tmejector://backup"      # back up now
open "tmejector://unlock"      # unlock and mount the backup volume
open "tmejector://eject"       # eject now
open "tmejector://status"      # copy diagnostics
open "tmejector://selfcheck"   # run self-check
```

Or run the executable with `--cli` (no menu, no dialogs, no notifications):

```sh
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli status
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli backup
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli unlock
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli eject
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli version
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli help
```

`status` is read-only. Passphrases are never passed on the command line (and there is no `password` command).

## How It Works

1. Before a backup the app runs `diskutil mount <volume UUID>`. If that fails and `diskutil info -plist` reports the volume as `FileVault`/`Encryption` and `Locked`, it enters the unlock flow.
2. It reads the passphrase directly via Security.framework's `SecItemCopyMatching` (preferring `service`/`account` = volume UUID, falling back to the volume name and `Encrypted Volume Password` description). Authorization belongs to this app rather than `/usr/bin/security`. On first access macOS may show a keychain permission prompt; choose **Always Allow** so later automatic backups unlock unattended.
3. The query returns raw `Data` with no hex decoding: printable passphrases such as `12345678` or `deadbeef` are sent verbatim, and binary bytes (including NUL) are preserved.
4. The raw bytes are sent to `diskutil apfs unlockVolume <volume UUID> -stdinpassphrase` over stdin — never on the command line and never written to disk.
5. The app re-reads the volume info, verifies that `MountPoint` is non-empty, and only then starts the backup. After the backup ends, the whole physical disk is unmounted and the volume returns to Locked.

## Build & Test

Requires macOS 13 or later and Xcode. Bundle id `com.blueanima.TimeMachineEjectorEncrypted`, display name `TimeMachineEjector Encrypted`, version `1.4.0` (build 17).

```sh
# Build
xcodebuild -project TimeMachineEjector.xcodeproj -target TimeMachineEjector -configuration Debug build

# Run unit tests (294 tests: parsing, bilingual status/text, menu bar icon state, encrypted unlock & keychain value-format compatibility, three-state permission probe, migration, persistence, failure guide, self-check, notification authorization & guidance, update check & failure retry, URL scheme, CLI, performance cache, Enter Time Machine entry, simplified menu & About window, merged status line & on-demand manual items, backup-finish edge fallback eject, back up on every external mount, refresh plan & wiring)
xcodebuild -project TimeMachineEjector.xcodeproj -scheme TimeMachineEjector -configuration Debug test
```

Unit tests use mocked `diskutil` output, injected keychain access, and an injected permission probe; they never touch real disks, keychains, or system permissions.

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
Full Disk Access is missing. Open **Permissions** in the About window, follow the guide, then retry. If it still fails after granting access, quit and relaunch the app.

**No encryption status is shown, or "Unlock and Mount Backup Volume" is missing?**
The encryption status appears only when the backup volume is connected and encrypted APFS. The manual unlock item appears only while the volume is ejected and locked (since v1.3.4 unavailable items are hidden rather than greyed out). When no volume is connected, the status line shows "Not Connected".

**"Back Up Now" does nothing?**
It is enabled only while the backup volume is connected and in the Mounted, Ejected (Safe to Remove), or Eject Failed state. If unlocking fails, the backup is aborted; without Full Disk Access the guide window appears, and with no volume connected the status line shows "Not Connected".

**The backup has finished, but the backup disk is still mounted?**
Since v1.3.5, in addition to `backupd`'s new-backup notification, the app triggers a one-shot eject on the `tmutil status` Running=1 → Running=0 edge; both paths share the same idempotent completion handling and never eject twice. If the disk stays mounted, check that **Keep Mounted After Backup** and **Disable Auto Eject** are off and that no other process is holding the volume (see **Copy Diagnostics** and system logs).

**The disk was mounted, but no backup started right away?**
Since v1.4.0 every external mount edge immediately forces `tmutil startbackup` (10-minute debounce, once per mount session) as long as the system Automatic Backups switch is on; while it is off the app starts nothing. A new disk with no snapshot history also triggers. When a disk stays mounted for over 24 hours without a backup, the 24-hour due-time scheduled check still starts one as a fallback; if backupd has not started within 60 seconds, the disk is ejected again and a "backup did not start" failure is recorded. Self-mounts, manual unlocks, Enter Time Machine and passphrase recovery never trigger a mount backup.

**Not receiving system notifications?**
Open the About window and check the notification status line. If it reads "Notifications: Not Authorized", the in-app switch is on but macOS has denied notifications for the app; click **Open Notification Settings** (or toggle Notifications on from the menu and follow the prompt) to allow the app in System Settings → Notifications. Diagnostics also show the state (e.g. `Notification Authorization: denied`).

**Does a failed update check retry automatically?**
A failed automatic check (Check for Updates on Launch) retries silently once after 10 seconds; if it still fails, it only logs. A failed manual "Check for Updates…" still shows the failure alert and does not retry.

**Why do I need to "Remember password" in Finder first?**
The app does not store passwords and has no password prompt (except the "Enter Volume Password…" recovery dialog). It only reads the keychain entry that Finder itself created. On first access macOS may ask for permission; choose **Always Allow** for this app rather than granting access to `/usr/bin/security`.

**Does the app modify my backups or erase disks?**
No. It only mounts/unlocks and ejects volumes, and calls `tmutil` to query status and start backups.

## Privacy

- Passphrases and hex values never appear in command-line arguments, logs, or any file. Logs contain only volume UUIDs, command exit codes, readable error text, and permission state names.
- The app uploads nothing (**Project Home** in the About window only opens the project's GitHub page).
- No telemetry and no auto-update component.

## Changelog

### v1.4.0 — 2026-12-31

Inspection improvements (notification authorization guidance, testable wiring layer, back up on every external mount, limited retry for failed update checks):

- **Notification authorization guidance**: added `NotificationAuthorizationState` and `UserNotificationService.fetchAuthorizationState()` (queries system notification settings only outside tests). The About window now shows a notification authorization status line next to Full Disk Access; when denied it also shows a hint and an **Open Notification Settings** button (deep link `x-apple.systempreferences:com.apple.Notifications-Settings.extension`, falling back to `com.apple.preference.notifications`). Turning Notifications on from the menu while the system status is denied pops an alert with an Open Notification Settings action. Diagnostics gain a `Notification Authorization` line. Launch only queries the status and never shows a popup.
- **Testable wiring layer**: added `BackupRefreshPlanner` (`BackupRefreshInput` / `BackupRefreshPlan` / `BackupRefreshPlanExecutor`) so the completion-edge and mount-backup side effects at the end of `refresh()` are a pure plan that AppDelegate merely executes; added `MountBackupSessionTracker`, `BackupFlowDepth`, and `MountObserverCoordinator` with an injectable notification center. Added unit tests for idempotent registration, removal on stop, callback triggering, flow-depth suppression of external mount edges, and the plan-executor wiring contract.
- **Back up on every external mount**: a mount edge immediately forces `tmutil startbackup` (without `--auto`); once per mount session, 10-minute minimum debounce (`ScheduledBackupPolicy.mountBackupDebounce`), respecting the system Automatic Backups switch, and a new disk with no snapshot history also triggers. The 24-hour due-time scheduled check stays as a fallback; if a backup still has not started within 60 seconds the disk is ejected again and "backup did not start" is recorded. Self-mounts, manual unlocks, Enter Time Machine and passphrase recovery never trigger it.
- **Limited retry for failed update checks**: added `UpdateRetryPolicy`; a failed automatic check retries at most once (after 10 seconds, cancellable with `launchUpdateTask`, guarded by `isCheckingUpdate`), and a second failure only logs. A failed manual check keeps the existing alert and never retries.
- Version bumped to `1.4.0` (build 17); unit tests added/updated, total unit tests expanded to 294.

### v1.3.6 — 2026-12-30

Check on mount whether a backup is due and, if so, start a forced backup immediately:

- Background: field diagnosis showed macOS can delay a backup by ~28 minutes after the disk mounts (e.g. mounted 19:05, backupd started 19:33:42). This release switches to "check on mount and force a backup when due".
- `refresh()` now detects an external mount edge and checks the schedule immediately, without waiting for the 5-minute timer loop. Mounts/ejects performed by the app itself are excluded via a flow-depth marker, avoiding false edges and duplicate triggers.
- Scheduled/mount checks allow `.connected` (already mounted) as well as `.ejected`/`.ejectFailed` (needs mounting), so an already-mounted disk is also proactively backed up when due. All scheduled/mount paths now call `tmutil startbackup` without `--auto`, preventing backupd from silently skipping due to power or similar conditions (still gated by the system Automatic Backups switch and due cadence).
- Keeps `max(lastBackupDate, lastAttempt) + interval` throttling and the 60-second idle re-eject fallback: the daily-once cadence is respected and repeated replugs in one day never trigger duplicate backups. v1.3.5 completion handling and running-edge fallback eject semantics are unchanged.
- Fixed the v1.3.5 running-edge fallback wiring: `handleBackupFinished` now takes `wasBackupRunningBeforeUpdate` captured before `refresh()` overwrites `wasBackupRunning` and builds its state through `BackupCompletionPolicy.makeState`, so the edge is no longer lost; manual unlock, Enter Time Machine and passphrase recovery are marked as app-initiated mounts so they are never mistaken for an external mount edge.
- Added the `ScheduledBackupPolicy` pure decision logic, `BackupCompletionPolicy.makeState`, and 22 unit tests; total unit tests expanded to 256.

### v1.3.5 — 2026-12-30

Fixed the issue where a finished backup did not auto-eject when backupd did not post a new-backup notification:

- Root cause: auto eject was driven solely by `com.apple.backupd.NewSystemBackupAvailableNotification`. When a backup was interrupted, did not commit a new snapshot, or the system did not post the notification, the app never ejected even though it had already observed `tmutil status` Running drop from 1 to 0.
- Added a "running → finished" edge fallback in `refresh()` that feeds into the same completion handler as the notification path (disabled switch, Keep Mounted After Backup, completion-notification de-duplication, and failure recording are identical). It fires only once on a genuine edge, so manually unlocked/mounted volumes, menu refreshes, and static mounts are never ejected by mistake.
- Both paths are de-duplicated with a per-session "completion handled" flag (reset on the `isRunning` rising edge): if the notification arrives first the edge skips, and if the edge ejects first a late notification only keeps the `BackupMonitor` logs without repeating the eject or completion notification. Whole-physical-disk resolution is unchanged.
- Added 17 unit tests covering the edge truth table, idempotent de-duplication and gating conditions; total unit tests expanded to 234.

### v1.3.4 — 2026-12-29

Even simpler menu bar: one merged status line, on-demand manual fallbacks:

- The two status lines are merged into one: "volume name: state" and "latest backup" are joined with ` · `, e.g. `DATA: Not Connected · Latest backup: Yesterday at 6:52 PM` (`DATA：未连接 · 最近备份：昨天 18:52` in Chinese). With no latest backup only the state is shown; with no backup destination the line still reads "No Backup Disk".
- **Unlock and Mount Backup Volume**, **Enter Volume Password…**, and **Eject Now** are now shown on demand: they appear only when they are actually usable and are otherwise hidden instead of being permanently greyed out. The automatic unlock → backup → auto eject flow is unchanged.
- Visibility and enabled state come from one shared check, so a hidden item is never selectable; when a whole group of items is hidden, the neighbouring separators collapse, so the menu shows neither empty groups nor double separators.
- Added 32 unit tests for the merged status line, the availability truth tables of the three manual items, and separator handling; total unit tests expanded to 217.

### v1.3.3 — 2026-12-29

Simplified menu bar & About window:

- Removed **Permissions…**, **Run Self-Check…**, and **Copy Diagnostics** from the menu bar without adding any new menu item. All three capabilities now live in the **About** window opened from **About TimeMachineEjector Encrypted 1.3.3**.
- The About window shows the app icon, app name, version `1.3.3 (build 13)`, a short description, and the current Full Disk Access status (Granted / Not Granted / Unknown), refreshed on permission and language changes.
- Four buttons are available: **Permissions**, **Run Self-Check…**, **Copy Diagnostics** (with a brief "Copied to Clipboard" confirmation), and **Project Home** (preserving the previous About menu's GitHub link).
- Failure-guide self-check, `tmejector://status|selfcheck`, and `--cli` capabilities remain unchanged.
- Added 8 unit tests for the simplified menu and About window; total unit tests expanded to 185.

### v1.3.2 — 2026-12-29

Icon unification:

- The menu bar icon now matches the app icon's Time Machine symbol (Apple SF Symbol `externaldrive.fill.badge.timemachine`: external backup drive with a clock loop arrow): the same symbol in both normal and backup states, with progress (`…` / `42%`) still shown next to the icon during backup.
- Error states (last operation failed, backup overdue, or eject failed) still show the exclamation badge (`externaldrive.fill.badge.exclamationmark`).
- Still rendered as a system template image that inverts automatically with macOS Light/Dark appearance; no color bitmap added.
- Added 9 menu bar icon state unit tests; total unit tests expanded to 177.

### v1.3.1 — 2026-12-29

Icon refresh:

- Adopted a macOS Liquid Glass style icon: a light blue glass highlight base with a translucent, dimensional symbol and soft glow.
- Kept the Time Machine theme: the native "external backup drive with clock loop arrow" symbol remains the centerpiece for clearer recognition and a closer match to system apps.

### v1.3.0 — 2026-12-28

New feature:

- New "Enter Time Machine" menu item (right after "Back Up Now"): when the backup volume is mounted, clicking it opens the system Time Machine browser (timeline + file restore) directly.
- When the backup volume is "Ejected (Safe to Remove)" or encrypted-and-locked, clicking it unlocks and mounts the volume first and enters the browser right after the mount succeeds; if the mount fails, the failure is recorded as usual and nothing opens.
- When the keychain has no passphrase or the entry is unreadable, the existing passphrase recovery dialog is shown; once saved, Time Machine opens automatically.
- The item is greyed out when no backup disk is configured, the backup disk isn't connected, or the backup volume UUID hasn't been recorded yet.
- Unit tests expanded to 168.

### v1.2.1 — 2026-12-28

Security and correctness fixes:

- Keychain reads/writes now go through the Security framework (`SecItemAdd` / `SecItemUpdate` / `SecItemCopyMatching`): authorization belongs to the app itself, and passphrases are never passed via `/usr/bin/security` or command-line arguments; they reach `diskutil` only as raw bytes over stdin.
- Passphrases that merely look like hex (e.g. `12345678`, `deadbeef`) can no longer be mis-decoded: the item description is the sole determinant of the value format.
- Compatible with keychain entries saved by the v1.2.0 recovery dialog (values stored as hex text): they are decoded automatically on read and upgraded to raw bytes the next time the passphrase is re-entered — **no manual action needed**. Finder/system-created entries are used as raw bytes directly.
- Fixed a crash where an early-exiting `diskutil` child process could raise SIGPIPE while the passphrase was being written to stdin (`F_SETNOSIGPIPE`).
- Fixed the permission guide window's "Open System Settings": after System Settings quits or its window closes, the app and guide window return to the foreground automatically and refresh the authorization status (no longer relying on an activation notification that never fires; notification plus polling fallback).
- Unit tests expanded to 153.

### v1.2.0 — 2026-12-27

- Added visible failure reasons: when unlock/mount/eject fails, the menu shows the concrete reason and clicking it opens a guide window with steps and a one-click action (11 failure types).
- Added a first-run self-check ("Run Self-Check…") that verifies Full Disk Access, destination, volume UUID, keychain passphrase, unlock, launch at login, and automatic backups.
- Added keychain passphrase recovery: when the keychain has no passphrase, a secure dialog enters it once, verifies it, and saves it so automatic backups need no further typing.
- Added system notifications (backup finished / failed / overdue, switchable) that open the relevant guide when tapped.
- Added menu bar progress percentage with an alert badge, backup-overdue reminders, multi-destination "Other Backup Volumes", and safe-eject hints listing other volumes in use.
- Added "Eject Now", "Keep Mounted After Backup", redacted diagnostics copy, and an update check (manual / on-launch, off by default).
- Added a URL scheme (`tmejector://`), App Intents (Shortcuts), and a `--cli` command-line entry.
- Performance: idle menu polling throttled, short-lived cache for read-only commands, and de-bounced extra-destination queries.
- Unit tests expanded to 132.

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
