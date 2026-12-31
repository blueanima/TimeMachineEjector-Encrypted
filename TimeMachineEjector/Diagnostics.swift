//
//  Diagnostics.swift
//  TimeMachineEjector Encrypted
//
//  复制诊断信息：纯文本、英文键名便于排查，输出前统一脱敏（UUID / 用户目录 / 长 hex）。
//

import Foundation

enum DiagnosticsReport {
    struct Input {
        var appName: String = "TimeMachineEjector Encrypted"
        var version: String = ""
        var build: String = ""
        var osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString
        var bundleID: String = ""
        var language: String = AppLanguage.system.rawValue
        var isDisabled: Bool = false
        var keepMountedAfterBackup: Bool = false
        var launchAtLogin: Bool = false
        var notificationsEnabled: Bool = true
        var fda: FullDiskAccessStatus = .unknown
        var destinationsCount: Int = 0
        var activeDestinationName: String?
        var diskStatus: String = ""
        var volumeEncrypted: Bool?
        var volumeLocked: Bool?
        var volumeMounted: Bool?
        var latestBackup: Date?
        var staleDays: Int?
        var lastFailure: BackupFailure?
        var logs: [String] = []
        /// v1.4.0：系统通知授权状态（与应用内通知开关独立，便于排查「开关开着但系统已拒绝」）。
        var notificationAuthorization: NotificationAuthorizationState = .unknown
    }

    static func make(_ input: Input) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = []
        lines.append("App: \(input.appName)")
        lines.append("Version: \(input.version) (\(input.build))")
        lines.append("OS: \(input.osVersion)")
        lines.append("Bundle ID: \(input.bundleID)")
        lines.append("Language: \(input.language)")
        lines.append("Auto Eject Disabled: \(input.isDisabled)")
        lines.append("Keep Mounted After Backup: \(input.keepMountedAfterBackup)")
        lines.append("Launch at Login: \(input.launchAtLogin)")
        lines.append("Notifications: \(input.notificationsEnabled)")
        lines.append("Notification Authorization: \(input.notificationAuthorization.logName)")
        lines.append("Full Disk Access: \(input.fda.logName)")
        lines.append("Destinations: \(input.destinationsCount)")
        lines.append("Active Destination: \(input.activeDestinationName ?? "none")")
        lines.append("Disk Status: \(input.diskStatus)")

        let encrypted = input.volumeEncrypted.map { $0 ? "encrypted" : "unencrypted" } ?? "unknown"
        let locked = input.volumeLocked.map { $0 ? "locked" : "unlocked" } ?? "unknown"
        let mounted = input.volumeMounted.map { $0 ? "mounted" : "unmounted" } ?? "unknown"
        lines.append("Volume: \(encrypted), \(locked), \(mounted)")

        lines.append("Latest Backup: \(input.latestBackup.map { iso.string(from: $0) } ?? "none")")
        lines.append("Stale Days: \(input.staleDays.map(String.init) ?? "none")")

        if let failure = input.lastFailure {
            var line = "Last Failure: \(failure.code.rawValue) (\(iso.string(from: failure.date)))"
            if let detail = failure.detail, !detail.isEmpty {
                line += " detail: \(detail.joined(separator: ", "))"
            }
            lines.append(line)
        } else {
            lines.append("Last Failure: none")
        }

        let recentLogs = Array(input.logs.suffix(50))
        lines.append("Recent Logs (\(recentLogs.count)):")
        for log in recentLogs {
            lines.append("  \(log)")
        }

        return redact(lines.joined(separator: "\n"))
    }

    /// 脱敏：UUID 样式字符串 → `<UUID>`；`/Users/<name>` → `/Users/<user>`；≥32 位连续纯十六进制串 → `<HEX>`。
    static func redact(_ text: String) -> String {
        let patterns: [(pattern: String, replacement: String)] = [
            ("[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", "<UUID>"),
            ("/Users/[^/\\s\"']+", "/Users/<user>"),
            ("[0-9A-Fa-f]{32,}", "<HEX>"),
        ]
        var result = text
        for entry in patterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: entry.replacement)
        }
        return result
    }
}
