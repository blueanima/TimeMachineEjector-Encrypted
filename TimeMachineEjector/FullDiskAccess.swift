//
//  FullDiskAccess.swift
//  TimeMachineEjector Encrypted
//
//  完全磁盘访问权限（Full Disk Access）的三态检测。
//  不使用 AXIsProcessTrusted（那是辅助功能权限），而是尝试读取受 TCC 保护的数据库文件。
//

import Foundation

/// 完全磁盘访问权限状态。探测失败时保守取 `unknown`，避免误弹引导窗口。
enum FullDiskAccessStatus: Equatable {
    case granted
    case denied
    case unknown

    /// 仅用于日志，不含任何敏感信息。
    var logName: String {
        switch self {
        case .granted:
            "granted"
        case .denied:
            "denied"
        case .unknown:
            "unknown"
        }
    }
}

/// 权限检测。检测逻辑与文件读取解耦，便于单元测试注入。
enum FullDiskAccess {
    /// 需要「完全磁盘访问权限」才能读取的文件。不同 macOS 版本路径不同，逐个探测：
    /// - 用户 TCC 数据库（macOS 15 及更早）
    /// - 信息数据库、Safari 历史（长期受 TCC 保护）
    /// - 系统 TCC 数据库
    static let protectedPaths: [String] = [
        "\(NSHomeDirectory())/Library/Application Support/com.apple.TCC/TCC.db",
        "\(NSHomeDirectory())/Library/Messages/chat.db",
        "\(NSHomeDirectory())/Library/Safari/History.db",
        "/Library/Application Support/com.apple.TCC/TCC.db",
    ]

    /// 探测结果：返回 0 表示读取成功，其余为 POSIX errno。
    /// 默认读取真实受保护文件；单元测试传入闭包即可覆盖三种状态。
    static func status(probe: (String) -> Int32 = readProtectedFile) -> FullDiskAccessStatus {
        var sawDenied = false
        for path in protectedPaths {
            switch probe(path) {
            case 0:
                // 任意一个受保护文件可读，即已获得权限
                return .granted
            case EPERM, EACCES:
                sawDenied = true
            default:
                // 该路径不存在等情况，继续探测下一个
                continue
            }
        }
        // 有受保护文件明确被拒 → 未授权；全都探测不到 → 保守取未知，不弹引导窗口
        return sawDenied ? .denied : .unknown
    }

    /// 尝试打开并读取受保护文件 1 个字节：返回 0 表示成功，其余为 errno。
    /// 只记录 errno，不记录文件内容。
    static func readProtectedFile(_ path: String) -> Int32 {
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else {
            let code = errno
            AppLogger.notice("Full disk access probe: open failed with errno \(code)")
            return code
        }
        defer {
            close(descriptor)
        }
        var buffer = [UInt8](repeating: 0, count: 1)
        let count = read(descriptor, &buffer, buffer.count)
        guard count >= 0 else {
            let code = errno
            AppLogger.notice("Full disk access probe: read failed with errno \(code)")
            return code
        }
        return 0
    }
    /// `diskutil apfs unlockVolume` 因隐私沙箱被拒绝时的错误文本（例如 -69464）。
    /// 命中时说明更可能是缺权限，而不是密码错误。
    static func isPermissionDeniedError(_ output: String) -> Bool {
        let lowered = output.lowercased()
        return lowered.contains("-69464") || lowered.contains("restricted by sandbox")
    }
}

/// 「系统设置 → 隐私与安全性 → 完全磁盘访问权限」的深链，新系统优先，旧系统回退。
enum SystemSettingsLink {
    static let fullDiskAccessURLs: [String] = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
    ]
}

extension Notification.Name {
    /// `Disk` 检测到解锁被隐私沙箱拒绝时发出，用于联动弹出权限引导窗口。
    static let fullDiskAccessDeniedBySystem = Notification.Name("FullDiskAccessDeniedBySystem")
}
