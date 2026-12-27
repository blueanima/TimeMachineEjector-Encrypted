//
//  CLI.swift
//  TimeMachineEjector Encrypted
//
//  命令行模式（`--cli <command>`）：不弹窗、不发通知、不提供密码参数。
//

import Foundation

enum AppInfo {
    static let fallbackName = "TimeMachineEjector Encrypted"

    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? fallbackName
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }
}

enum CLICommand: Equatable {
    case status
    case backup
    case unlock
    case eject
    case version
    case help
}

enum CLI {
    /// 解析 `--cli` 之后的参数；无参数视为 help，未知命令返回 nil。
    static func parse(_ args: [String]) -> CLICommand? {
        guard let first = args.first else {
            return .help
        }
        switch first.lowercased() {
        case "status":
            return .status
        case "backup":
            return .backup
        case "unlock":
            return .unlock
        case "eject":
            return .eject
        case "version", "--version", "-v":
            return .version
        case "help", "--help", "-h":
            return .help
        default:
            return nil
        }
    }

    /// 执行命令，`output` 每次接收一行完整文本（不含换行）。返回进程退出码。
    static func run(arguments: [String], output: (String) -> Void) async -> Int32 {
        guard let command = parse(arguments) else {
            output("Unknown command: \(arguments.first ?? "")")
            printHelp(output: output)
            return 2
        }
        switch command {
        case .help:
            printHelp(output: output)
            return 0
        case .version:
            output("\(AppInfo.name) \(AppInfo.version) (\(AppInfo.build))")
            return 0
        case .status:
            return await runStatus(output: output)
        case .unlock:
            return await runUnlock(output: output)
        case .eject:
            return await runEject(output: output)
        case .backup:
            return await runBackup(output: output)
        }
    }

    // MARK: - 帮助

    private static func printHelp(output: (String) -> Void) {
        let lines = [
            "用法 / Usage: \(AppInfo.name) --cli <command>",
            "",
            "命令 / Commands:",
            "  status    显示备份盘与 Time Machine 状态 / Show backup disk and Time Machine status",
            "  backup    立即开始备份 / Start a backup now",
            "  unlock    解锁并挂载主备份卷 / Unlock and mount the primary backup volume",
            "  eject     卸载备份盘（可安全拔出） / Eject the backup volume (safe to remove)",
            "  version   显示版本与构建号 / Show version and build",
            "  help      显示本帮助 / Show this help",
            "",
            "示例 / Examples:",
            "  \(AppInfo.name) --cli status",
            "  \(AppInfo.name) --cli backup",
            "",
            "说明 / Notes:",
            "  - 口令不会通过命令行参数传递；缺少密码时请使用菜单「输入卷密码…」。",
            "  - Passphrases are never passed as command line arguments; use the menu item “Enter Volume Password…”.",
        ]
        for line in lines {
            output(line)
        }
    }

    // MARK: - 状态 / 解锁 / 卸载 / 备份

    private static func l10n() -> L10n {
        L10n.current
    }

    /// 只读查询当前主目的地的卷信息，不写偏好、不挂载/卸载。
    private static func currentVolume(for destination: TimeMachine.Destination) async -> Disk.Info? {
        if let mountPoint = destination.mountPoint, !mountPoint.isEmpty, let info = await Disk.info(for: mountPoint) {
            return info
        }
        guard let uuid = Settings.volumeUUIDs[destination.id] else {
            return nil
        }
        return await Disk.info(for: uuid)
    }

    private static func runStatus(output: (String) -> Void) async -> Int32 {
        let l10n = l10n()
        guard let destination = await TimeMachine.currentDestination() else {
            output(l10n.noBackupDisk)
            return 0
        }
        let status = await TimeMachine.status()
        let volume = await currentVolume(for: destination)
        let diskStatus = BackupDiskStatus(destination: destination, status: status, volume: volume, didFailToEject: false)
        output(diskStatus.title(destinationName: destination.name))
        if let encryptionTitle = BackupDiskStatus.encryptionStatusTitle(for: volume) {
            output(encryptionTitle)
        }
        let schedule = TimeMachine.schedule(for: destination.id)
        if let latest = schedule.lastBackupDate {
            output(l10n.latestBackup(date: latest))
        }
        if let days = BackupFreshness.staleDays(lastBackup: schedule.lastBackupDate, interval: schedule.interval, now: .now) {
            output(l10n.staleBackupMenuTitle(days: days))
        }
        output(l10n.permissionStatusText(FullDiskAccess.status()))
        if let failure = Settings.lastFailure {
            output(l10n.failureMenuTitle(code: failure.code, detail: failure.detail))
        }
        return 0
    }

    private static func runUnlock(output: (String) -> Void) async -> Int32 {
        let l10n = l10n()
        guard let destination = await TimeMachine.currentDestination() else {
            output(l10n.noBackupDisk)
            return 1
        }
        guard let uuid = Settings.volumeUUIDs[destination.id], !uuid.isEmpty else {
            output(l10n.failureMenuTitle(code: .volumeUUIDUnknown))
            return 1
        }
        if let failure = await Disk.mountResult(uuid) {
            output(l10n.failureMenuTitle(code: failure.failureCode))
            return 1
        }
        output(l10n.statusLine(name: destination.name, status: l10n.mounted))
        return 0
    }

    private static func runEject(output: (String) -> Void) async -> Int32 {
        let l10n = l10n()
        guard let destination = await TimeMachine.currentDestination() else {
            output(l10n.noBackupDisk)
            return 1
        }
        guard let volume = await currentVolume(for: destination), volume.isMounted else {
            output(l10n.statusLine(name: destination.name, status: l10n.ejected))
            return 0
        }
        let wholeDisk = await Disk.physicalWholeDisk(of: volume)
        if await Disk.unmountDisk(wholeDisk) {
            output(l10n.statusLine(name: destination.name, status: l10n.ejected))
            return 0
        }
        output(l10n.failureMenuTitle(code: .ejectFailed))
        return 1
    }

    private static func runBackup(output: (String) -> Void) async -> Int32 {
        let l10n = l10n()
        guard let destination = await TimeMachine.currentDestination() else {
            output(l10n.noBackupDisk)
            return 1
        }
        guard let uuid = Settings.volumeUUIDs[destination.id], !uuid.isEmpty else {
            output(l10n.failureMenuTitle(code: .volumeUUIDUnknown))
            return 1
        }
        let volume = await currentVolume(for: destination)
        if volume?.isMounted != true {
            if let failure = await Disk.mountResult(uuid) {
                output(l10n.failureMenuTitle(code: failure.failureCode))
                return 1
            }
        }
        if await TimeMachine.startBackup(isAutomatic: false) {
            output(l10n.intentBackupStarted)
            return 0
        }
        output(l10n.failureMenuTitle(code: .backupStartFailed))
        return 1
    }
}
