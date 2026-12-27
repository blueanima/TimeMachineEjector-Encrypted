//
//  Localization.swift
//  TimeMachineEjector Encrypted
//
//  应用内中英文切换：语言设置、解析规则与集中管理的全部界面文案。
//

import Foundation

/// 实际生效的语言（「跟随系统」解析后的结果）。
enum ResolvedLanguage: String, Equatable {
    case zhHans
    case english

    /// 日期等本地化格式使用的 locale。
    var locale: Locale {
        switch self {
        case .zhHans:
            Locale(identifier: "zh_CN")
        case .english:
            Locale(identifier: "en_US")
        }
    }

    var isChinese: Bool {
        self == .zhHans
    }
}

/// 用户在菜单里可选的语言设置，持久化到 UserDefaults。
enum AppLanguage: String, CaseIterable, Equatable {
    /// 跟随系统（默认）
    case system
    /// 简体中文
    case simplifiedChinese = "zh-Hans"
    /// English
    case english = "en"

    /// UserDefaults 中持久化语言设置的键。
    static let defaultsKey = "appLanguage"

    /// 把存储值解析为语言设置，非法或未知值回退到「跟随系统」。
    static func from(storedValue: String?) -> AppLanguage {
        guard let storedValue else {
            return .system
        }
        return AppLanguage(rawValue: storedValue) ?? .system
    }

    /// 读取 UserDefaults 中的语言设置；未设置时返回「跟随系统」。
    static func stored(in defaults: UserDefaults = .standard) -> AppLanguage {
        from(storedValue: defaults.string(forKey: defaultsKey))
    }

    static func store(_ language: AppLanguage, in defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: defaultsKey)
    }

    /// 解析成实际语言：「跟随系统」时按系统首选语言判断，以 zh 开头即中文，否则英文。
    static func resolve(_ language: AppLanguage, preferredLanguages: [String]) -> ResolvedLanguage {
        switch language {
        case .simplifiedChinese:
            return .zhHans
        case .english:
            return .english
        case .system:
            return systemResolved(preferredLanguages: preferredLanguages)
        }
    }

    /// 系统首选语言的首项以 zh 开头（含 zh-Hans / zh-Hant 等）即中文，否则英文。
    /// 首选语言列表为空时按英文处理。
    static func systemResolved(preferredLanguages: [String]) -> ResolvedLanguage {
        guard let first = preferredLanguages.first else {
            return .english
        }
        return first.lowercased().hasPrefix("zh") ? .zhHans : .english
    }
}

/// 集中管理全部界面文案。显式传入语言，便于单元测试得到确定结果。
struct L10n: Equatable {
    let language: ResolvedLanguage

    init(language: ResolvedLanguage) {
        self.language = language
    }

    /// 当前生效的文案（读取 UserDefaults 设置与系统首选语言）。
    static var current: L10n {
        L10n(language: AppLanguage.resolve(AppLanguage.stored(), preferredLanguages: Locale.preferredLanguages))
    }

    /// 当前生效的实际语言。
    static var currentLanguage: ResolvedLanguage {
        current.language
    }

    private var isChinese: Bool {
        language.isChinese
    }

    /// 「名称 <分隔符> 状态」拼接：中文用全角冒号，英文用半角冒号加空格。
    func statusLine(name: String, status: String) -> String {
        isChinese ? "\(name)：\(status)" : "\(name): \(status)"
    }

    // MARK: - 菜单

    var disableAutoEject: String {
        isChinese ? "禁用自动卸载" : "Disable Auto Eject"
    }

    var backUpNow: String {
        isChinese ? "立即备份" : "Back Up Now"
    }

    var unlockAndMountVolume: String {
        isChinese ? "解锁并挂载备份卷" : "Unlock and Mount Backup Volume"
    }

    var launchAtLogin: String {
        isChinese ? "登录时启动" : "Launch at Login"
    }

    var languageMenu: String {
        isChinese ? "语言" : "Language"
    }

    var permissionsMenuItem: String {
        isChinese ? "权限检查…" : "Permissions…"
    }

    /// 未授权时在菜单里提示需要权限。
    var permissionsMenuItemDenied: String {
        isChinese ? "权限检查…（未授权）" : "Permissions… (Not Granted)"
    }

    func about(appName: String, version: String) -> String {
        isChinese ? "关于 \(appName) \(version)" : "About \(appName) \(version)"
    }

    func quit(appName: String) -> String {
        isChinese ? "退出 \(appName)" : "Quit \(appName)"
    }

    /// 语言子菜单三项；「简体中文」「English」为语言自称，不随界面语言变化。
    func languageOption(_ option: AppLanguage) -> String {
        switch option {
        case .system:
            isChinese ? "跟随系统" : "Follow System"
        case .simplifiedChinese:
            "简体中文"
        case .english:
            "English"
        }
    }

    // MARK: - 备份状态

    var noBackupDisk: String {
        isChinese ? "无备份磁盘" : "No Backup Disk"
    }

    var startingBackup: String {
        isChinese ? "正在启动备份…" : "Starting Backup…"
    }

    func backingUp(progress: Int) -> String {
        isChinese ? "正在备份… \(progress)%" : "Backing Up… \(progress)%"
    }

    var mounted: String {
        isChinese ? "已挂载" : "Mounted"
    }

    var ejected: String {
        isChinese ? "已卸载（可安全拔出）" : "Ejected (Safe to Remove)"
    }

    var ejectFailed: String {
        isChinese ? "卸载失败" : "Eject Failed"
    }

    var notConnected: String {
        isChinese ? "未连接" : "Not Connected"
    }

    /// 状态栏图标的无障碍描述；应用名不翻译，冒号风格跟随语言。
    func statusAccessibilityDescription(appName: String, status: String) -> String {
        statusLine(name: appName, status: status)
    }

    // MARK: - 最近备份

    var latestBackupPrefix: String {
        isChinese ? "最近备份：" : "Latest backup: "
    }

    /// 最近备份时间（今日/昨日使用相对表述），日期 locale 跟随语言。
    func latestBackup(date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return latestBackupPrefix + formatter.string(from: date)
    }

    // MARK: - 加密卷状态

    var backupVolumeFallbackName: String {
        isChinese ? "备份卷" : "Backup Volume"
    }

    var encryptedLocked: String {
        isChinese ? "已加密 · 已锁定" : "Encrypted · Locked"
    }

    var encryptedUnlocked: String {
        isChinese ? "已加密 · 已解锁" : "Encrypted · Unlocked"
    }

    func encryptionStatus(name: String, locked: Bool) -> String {
        statusLine(name: name, status: locked ? encryptedLocked : encryptedUnlocked)
    }

    // MARK: - 完全磁盘访问权限引导

    var permissionWindowTitle: String {
        isChinese ? "完全磁盘访问权限" : "Full Disk Access"
    }

    var permissionHeadline: String {
        isChinese ? "需要开启完全磁盘访问权限" : "Full Disk Access Is Required"
    }

    var permissionExplanation: String {
        isChinese
            ? "解锁加密的 Time Machine 备份卷时，本应用需要读取登录钥匙串中保存的密码。未开启「完全磁盘访问权限」时，macOS 会拦截解锁操作，备份无法开始。"
            : "To unlock an encrypted Time Machine backup volume, this app reads the passphrase saved in your login keychain. Without Full Disk Access, macOS blocks the unlock and backups cannot start."
    }

    var permissionStepsTitle: String {
        isChinese ? "三步完成授权" : "Grant Access in Three Steps"
    }

    var permissionSteps: [String] {
        if isChinese {
            return [
                "① 点击下方「打开系统设置」，进入「隐私与安全性 → 完全磁盘访问权限」。",
                "② 在列表中找到 TimeMachineEjector Encrypted 并打开右侧开关；若列表中找不到，点击 + 号，在「应用程序」里选择本应用后确认。",
                "③ 回到本窗口，状态会自动变为「已授权」。若系统提示需要重新打开应用，请退出后重新启动本应用。",
            ]
        }
        return [
            "① Click “Open System Settings” below to open Privacy & Security → Full Disk Access.",
            "② Find TimeMachineEjector Encrypted in the list and turn its switch on. If it is not listed, click + and pick this app from Applications.",
            "③ Return to this window — the status becomes Granted automatically. If macOS asks you to reopen the app, quit and launch it again.",
        ]
    }

    func permissionStatusText(_ status: FullDiskAccessStatus) -> String {
        switch status {
        case .granted:
            isChinese ? "当前状态：已授权" : "Status: Granted"
        case .denied:
            isChinese ? "当前状态：未授权" : "Status: Not Granted"
        case .unknown:
            isChinese ? "当前状态：未知（无法检测）" : "Status: Unknown (Could Not Detect)"
        }
    }

    var openSystemSettings: String {
        isChinese ? "打开系统设置" : "Open System Settings"
    }

    var recheckPermission: String {
        isChinese ? "重新检测" : "Check Again"
    }

    var laterButton: String {
        isChinese ? "稍后" : "Later"
    }

    var closeButton: String {
        isChinese ? "关闭" : "Close"
    }

    var suppressPermissionPrompt: String {
        isChinese ? "不再自动提示" : "Don't Ask Again"
    }
}
