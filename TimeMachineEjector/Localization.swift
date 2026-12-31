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

    /// 菜单状态行内多段文案之间的连接符（中英文一致）：两侧各一个空格。
    static let statusSummarySeparator = " · "

    /// v1.3.4 菜单状态行：把状态文案与可选的最近备份文案合并成一行。
    /// 没有最近备份（nil 或空串）时只返回状态文案。
    func statusSummary(status: String, latestBackup: String?) -> String {
        guard let latestBackup, !latestBackup.isEmpty else {
            return status
        }
        return status + L10n.statusSummarySeparator + latestBackup
    }

    // MARK: - 菜单

    var disableAutoEject: String {
        isChinese ? "禁用自动卸载" : "Disable Auto Eject"
    }

    var backUpNow: String {
        isChinese ? "立即备份" : "Back Up Now"
    }

    /// 「进入时间机器」入口：打开系统 Time Machine 浏览界面（时间轴 + 恢复文件）。
    var enterTimeMachine: String {
        isChinese ? "进入时间机器" : "Enter Time Machine"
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

    // MARK: - 关于窗口（v1.3.3）

    var aboutDescription: String {
        pick(
            "为加密 Time Machine 备份卷提供自动解锁、备份与完成后自动卸载。",
            "Automatically unlocks encrypted Time Machine backup volumes, runs backups, and ejects the disk when done."
        )
    }

    func aboutVersion(version: String, build: String) -> String {
        pick("版本 \(version) (build \(build))", "Version \(version) (build \(build))")
    }

    var aboutPermissionsButton: String {
        pick("权限检查", "Permissions")
    }

    var aboutGitHubButton: String {
        pick("项目主页", "Project Home")
    }

    var aboutDiagnosticsCopied: String {
        pick("已复制到剪贴板", "Copied to Clipboard")
    }

    // MARK: - 关于窗口：系统通知授权状态（v1.4.0）

    /// 「关于」窗口中的通知授权状态行，与完全磁盘访问权限状态行并列。
    func notificationStatusText(_ state: NotificationAuthorizationState) -> String {
        switch state {
        case .authorized:
            pick("系统通知：已授权", "Notifications: Authorized")
        case .denied:
            pick("系统通知：未授权", "Notifications: Not Authorized")
        case .notDetermined:
            pick("系统通知：尚未请求", "Notifications: Not Requested Yet")
        case .provisional:
            pick("系统通知：临时允许", "Notifications: Provisional")
        case .ephemeral:
            pick("系统通知：临时授权", "Notifications: Ephemeral")
        case .unknown:
            pick("系统通知：未知（无法检测）", "Notifications: Unknown (Could Not Detect)")
        }
    }

    /// 系统通知被拒时的引导提示（仅在 denied 状态展示）。
    var notificationDeniedHint: String {
        pick(
            "系统通知已被关闭：请到「系统设置 → 通知」中允许本应用发送通知。",
            "Notifications are turned off. Allow this app in System Settings → Notifications."
        )
    }

    /// 「打开通知设置」按钮文案。
    var openNotificationSettings: String {
        pick("打开通知设置", "Open Notification Settings")
    }

    /// 菜单中从关到开切换系统通知、但系统授权为 denied 时的提示标题。
    var notificationDeniedAlertTitle: String {
        pick("系统通知未授权", "Notifications Are Not Allowed")
    }

    /// 菜单中从关到开切换系统通知、但系统授权为 denied 时的提示正文。
    func notificationDeniedAlertMessage(appName: String) -> String {
        pick(
            "「\(appName)」的系统通知已在系统设置中关闭。请到「系统设置 → 通知」中开启，才能收到备份完成与失败提醒。",
            "Notifications for \(appName) are turned off in System Settings. Turn them on in System Settings → Notifications to receive backup finished and failure alerts."
        )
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

    // MARK: - v1.2 菜单与通用文案

    private func pick(_ chinese: String, _ english: String) -> String {
        isChinese ? chinese : english
    }

    var ejectNow: String {
        pick("立即卸载", "Eject Now")
    }

    var keepMountedAfterBackup: String {
        pick("备份后保持挂载", "Keep Mounted After Backup")
    }

    var enterPassphraseMenu: String {
        pick("输入卷密码…", "Enter Volume Password…")
    }

    var runSelfCheck: String {
        pick("运行自检…", "Run Self-Check…")
    }

    var copyDiagnostics: String {
        pick("复制诊断信息", "Copy Diagnostics")
    }

    var notificationsMenu: String {
        pick("系统通知", "Notifications")
    }

    var otherDestinationsMenu: String {
        pick("其他备份卷", "Other Backup Volumes")
    }

    var unlockAndMountShort: String {
        pick("解锁并挂载", "Unlock and Mount")
    }

    var cancel: String {
        pick("取消", "Cancel")
    }

    var okButton: String {
        pick("好", "OK")
    }

    var openReleasePage: String {
        pick("打开发布页面", "Open Release Page")
    }

    var checkForUpdates: String {
        pick("检查更新…", "Check for Updates…")
    }

    func updateAvailableMenu(version: String) -> String {
        pick("有新版本 \(version)…", "Update Available: \(version)…")
    }

    var checkForUpdatesOnLaunch: String {
        pick("启动时检查更新", "Check for Updates on Launch")
    }

    // MARK: - 失败原因与引导

    private func failureShortReason(_ code: BackupFailure.Code, detail: [String]?) -> String {
        switch code {
        case .volumeUUIDUnknown:
            return pick("未记录备份卷 UUID", "volume UUID not recorded")
        case .keychainEntryMissing:
            return pick("钥匙串中没有卷密码", "passphrase missing from Keychain")
        case .keychainEntryUnreadable:
            return pick("无法读取钥匙串中的密码", "Keychain passphrase unreadable")
        case .keychainEntryInvalid:
            return pick("钥匙串中的密码无法解锁该卷", "saved passphrase can't unlock the volume")
        case .sandboxDenied:
            return pick("被系统沙箱拦截（缺完全磁盘访问权限）", "blocked by sandbox (Full Disk Access missing)")
        case .mountFailed:
            return pick("备份卷挂载失败", "couldn't mount the backup volume")
        case .unlockFailed:
            return pick("加密卷解锁失败", "couldn't unlock the encrypted volume")
        case .ejectFailed:
            if let detail, !detail.isEmpty {
                let names = detail.joined(separator: isChinese ? "、" : ", ")
                return pick(
                    "卸载失败（同一磁盘的其它卷正在使用：\(names)）",
                    "eject failed (other volumes on the same disk in use: \(names))"
                )
            }
            return pick("卸载失败", "eject failed")
        case .backupStartFailed:
            return pick("无法启动备份", "couldn't start the backup")
        case .backupNotStarted:
            return pick("备份未开始", "backup didn't start")
        case .keychainSaveFailed:
            return pick("密码未能保存到钥匙串", "passphrase not saved to Keychain")
        }
    }

    /// 菜单行短标题。
    func failureMenuTitle(code: BackupFailure.Code, detail: [String]? = nil) -> String {
        let prefix = pick("⚠︎ 上次失败：", "⚠︎ Last failure: ")
        return prefix + failureShortReason(code, detail: detail)
    }

    var failureStepsTitle: String {
        pick("处理步骤", "How to Fix")
    }

    private func failureGuideDetails(_ failure: BackupFailure) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let dateText = formatter.string(from: failure.date)
        var lines = [pick("记录时间：\(dateText)", "Recorded: \(dateText)")]
        if failure.code != .ejectFailed, let detail = failure.detail, !detail.isEmpty {
            lines.append(pick(
                "相关卷：\(detail.joined(separator: "、"))",
                "Related volumes: \(detail.joined(separator: ", "))"
            ))
        }
        return lines
    }

    /// 失败引导窗口的完整文案（中/英各一套）。
    func failureGuide(_ failure: BackupFailure) -> FailureGuide {
        let details = failureGuideDetails(failure)
        let stepsTitle = failureStepsTitle

        func make(
            _ title: String,
            _ headline: String,
            _ explanation: String,
            _ steps: [String],
            _ action: FailurePrimaryAction,
            _ buttonTitle: String?
        ) -> FailureGuide {
            FailureGuide(
                title: title,
                headline: headline,
                explanation: explanation,
                details: details,
                stepsTitle: stepsTitle,
                steps: steps,
                primaryAction: action,
                primaryButtonTitle: buttonTitle
            )
        }

        switch failure.code {
        case .volumeUUIDUnknown:
            return make(
                pick("未记录备份卷 UUID", "Backup Volume UUID Not Recorded"),
                pick("需要先记录备份卷的 UUID", "The Backup Volume UUID Has Not Been Recorded Yet"),
                pick("应用尚未记住备份盘的卷 UUID，因此找不到要解锁并挂载的卷。", "The app hasn't recorded the backup volume's UUID yet, so it can't tell which volume to unlock and mount."),
                [
                    pick("① 确认备份盘已连接。", "① Make sure the backup disk is connected."),
                    pick("② 点下方「运行自检…」并重新检查，或在访达中手动挂载一次该备份卷。", "② Run the self-check again below, or mount the backup volume once in Finder."),
                    pick("③ 挂载一次后 UUID 会自动被记录，之后再重试解锁或备份即可。", "③ Mounting it once records the UUID automatically; then retry unlock or backup."),
                ],
                .runSelfCheck,
                runSelfCheck
            )
        case .keychainEntryMissing:
            return make(
                pick("钥匙串中没有备份卷密码", "Passphrase Missing from Keychain"),
                pick("登录钥匙串中找不到该加密卷的密码", "No Passphrase for This Encrypted Volume in Your Login Keychain"),
                pick("解锁加密备份卷需要卷密码，但登录钥匙串里没有保存它。", "Unlocking the encrypted backup volume needs its passphrase, but none is saved in your login Keychain."),
                [
                    pick("① 点下方「输入卷密码…」，输入一次卷密码并保存到登录钥匙串。", "① Click “Enter Volume Password…” below and enter the passphrase once to save it in your login Keychain."),
                    pick("② 也可以在访达中手动解锁该卷时勾选「在我的钥匙串中记住密码」。", "② You can also tick “Remember this password in my keychain” when unlocking the volume manually in Finder."),
                    pick("③ 保存成功后，之后的自动备份无需再次输入。", "③ Once saved, later automatic backups won't ask for it again."),
                ],
                .enterPassphrase,
                enterPassphraseMenu
            )
        case .keychainEntryUnreadable:
            return make(
                pick("无法读取钥匙串中的密码", "Keychain Passphrase Unreadable"),
                pick("登录钥匙串中的密码条目无法读取", "The Saved Keychain Entry Could Not Be Read"),
                pick("登录钥匙串里虽然有该卷的条目，但无法读取或内容为空。", "The login Keychain has an entry for this volume, but it couldn't be read or is empty."),
                [
                    pick("① 点下方「输入卷密码…」重新输入并覆盖保存。", "① Click “Enter Volume Password…” below to re-enter and overwrite it."),
                    pick("② 若仍失败，打开「钥匙串访问」检查登录钥匙串是否已锁定或损坏。", "② If it still fails, open Keychain Access and check whether the login keychain is locked or damaged."),
                    pick("③ 完成后可运行自检验证密码是否能读取。", "③ Run the self-check afterwards to confirm the passphrase is readable."),
                ],
                .enterPassphrase,
                enterPassphraseMenu
            )
        case .keychainEntryInvalid:
            return make(
                pick("钥匙串中的密码无法解锁该卷", "Saved Passphrase Can't Unlock the Volume"),
                pick("登录钥匙串里保存的密码已过期或与该卷不匹配", "The Passphrase in Your Login Keychain Is Outdated or Doesn't Match"),
                pick("使用登录钥匙串中保存的密码解锁失败，卷密码可能已经更改。", "Unlocking with the passphrase stored in your login Keychain failed; the volume passphrase may have changed."),
                [
                    pick("① 点下方「输入卷密码…」重新输入当前的卷密码并覆盖保存。", "① Click “Enter Volume Password…” below to enter the current passphrase and overwrite the saved one."),
                    pick("② 确认输入时没有开启大写锁定或使用错误的输入法。", "② Make sure Caps Lock is off and the correct keyboard layout is selected."),
                    pick("③ 完成后可运行自检验证。", "③ Run the self-check afterwards to verify."),
                ],
                .enterPassphrase,
                enterPassphraseMenu
            )
        case .sandboxDenied:
            return make(
                pick("缺少完全磁盘访问权限", "Full Disk Access Required"),
                pick("解锁操作被系统隐私沙箱拦截", "Unlock Blocked by the Privacy Sandbox"),
                pick("macOS 拒绝了本应用解锁加密卷（隐私沙箱拦截），通常是因为尚未授予「完全磁盘访问权限」。", "macOS blocked the app from unlocking the encrypted volume (privacy sandbox). Full Disk Access is probably not granted yet."),
                [
                    pick("① 点下方「打开系统设置」，进入「隐私与安全性 → 完全磁盘访问权限」。", "① Click “Open System Settings” below and go to Privacy & Security → Full Disk Access."),
                    pick("② 在列表中找到 TimeMachineEjector Encrypted 并打开右侧开关（找不到时点 + 号添加）。", "② Find TimeMachineEjector Encrypted in the list and turn its switch on (click + to add it if missing)."),
                    pick("③ 回到应用重试解锁，或运行自检确认权限已就绪。", "③ Return to the app and retry unlock, or run a self-check to confirm access."),
                ],
                .openFDA,
                openSystemSettings
            )
        case .mountFailed:
            return make(
                pick("备份卷挂载失败", "Couldn't Mount the Backup Volume"),
                pick("系统未能挂载备份卷", "macOS Couldn't Mount the Backup Volume"),
                pick("挂载备份卷失败，可能是备份盘连接不稳定或卷状态异常。", "Mounting the backup volume failed; the disk connection may be unstable or the volume may be in an unexpected state."),
                [
                    pick("① 检查备份盘的数据线与接口，必要时重新插拔。", "① Check the backup disk's cable and port; reconnect it if needed."),
                    pick("② 打开「运行自检…」查看具体是哪一步失败。", "② Run the self-check to see which step failed."),
                    pick("③ 稍后重试解锁或备份；如仍失败，可在「磁盘工具」中检查该磁盘。", "③ Retry unlock or backup later; if it still fails, check the disk in Disk Utility."),
                ],
                .runSelfCheck,
                runSelfCheck
            )
        case .unlockFailed:
            return make(
                pick("加密卷解锁失败", "Couldn't Unlock the Encrypted Volume"),
                pick("使用保存的密码解锁加密卷失败", "Unlocking the Encrypted Volume with the Saved Passphrase Failed"),
                pick("登录钥匙串中的密码可能不正确，或解锁操作被系统拒绝。", "The passphrase in your login Keychain may be incorrect, or the unlock was refused by the system."),
                [
                    pick("① 点下方「输入卷密码…」重新输入当前密码并保存。", "① Click “Enter Volume Password…” below to re-enter the current passphrase and save it."),
                    pick("② 确认没有其它程序正在占用该备份盘。", "② Make sure no other app is using the backup disk."),
                    pick("③ 运行自检确认权限、钥匙串与解锁能力。", "③ Run a self-check to verify access, Keychain and unlock capability."),
                ],
                .enterPassphrase,
                enterPassphraseMenu
            )
        case .ejectFailed:
            if let detail = failure.detail, !detail.isEmpty {
                let names = detail.joined(separator: isChinese ? "、" : ", ")
                return make(
                    pick("备份盘卸载失败", "Couldn't Eject the Backup Disk"),
                    pick("同一磁盘上的其它卷仍在使用", "Other Volumes on the Same Disk Are Still in Use"),
                    pick("同一物理磁盘上的其它卷正在被使用：\(names)。请关闭相关文件或程序后重试。", "Other volumes on the same physical disk are in use: \(names). Close related files or apps and try again."),
                    [
                        pick("① 关闭正在使用以下卷的文件或程序：\(names)。", "① Close files or apps using these volumes: \(names)."),
                        pick("② 在菜单中选择「立即卸载」重试。", "② Choose “Eject Now” from the menu to retry."),
                        pick("③ 若仍失败，请退出登录或安全关机后再拔出备份盘。", "③ If it still fails, sign out or shut down safely before unplugging the disk."),
                    ],
                    .none,
                    nil
                )
            }
            return make(
                pick("备份盘卸载失败", "Couldn't Eject the Backup Disk"),
                pick("系统未能卸载备份盘", "macOS Couldn't Eject the Backup Disk"),
                pick("可能有程序或文件正在使用备份盘。", "An app or file may still be using the backup disk."),
                [
                    pick("① 关闭正在使用备份盘的文件或程序（访达窗口、终端、备份工具等）。", "① Close files or apps using the backup disk (Finder windows, Terminal, backup tools, etc.)."),
                    pick("② 在菜单中选择「立即卸载」重试。", "② Choose “Eject Now” from the menu to retry."),
                    pick("③ 若仍失败，请退出登录或安全关机后再拔出备份盘。", "③ If it still fails, sign out or shut down safely before unplugging the disk."),
                ],
                .none,
                nil
            )
        case .backupStartFailed:
            return make(
                pick("无法启动备份", "Couldn't Start Backup"),
                pick("Time Machine 未能开始备份", "Time Machine Couldn't Start the Backup"),
                pick("调用 tmutil startbackup 失败，备份没有开始。", "The tmutil startbackup command failed, so the backup didn't start."),
                [
                    pick("① 确认备份盘已连接并已挂载。", "① Make sure the backup disk is connected and mounted."),
                    pick("② 打开「运行自检…」检查备份目的地与磁盘状态。", "② Run the self-check to inspect the destination and disk status."),
                    pick("③ 稍后再次点击「立即备份」重试。", "③ Try “Back Up Now” again in a moment."),
                ],
                .runSelfCheck,
                runSelfCheck
            )
        case .backupNotStarted:
            return make(
                pick("备份没有开始", "Backup Didn't Start"),
                pick("已挂载等待，但 Time Machine 未在时限内开始备份", "The Disk Was Ready, but Time Machine Didn't Start a Backup in Time"),
                pick("备份盘已挂载并等待，但 Time Machine 在 60 秒内没有开始备份，可能电源或计划条件不满足。", "The backup disk was mounted and waiting, but Time Machine didn't start within 60 seconds — power or schedule conditions may not be met."),
                [
                    pick("① 检查「系统设置 → 时间机器」：自动备份已开启且选中了正确的备份盘。", "① Check System Settings → Time Machine: automatic backups are on and the right disk is selected."),
                    pick("② 若使用笔记本，连接电源适配器后重试。", "② On a laptop, connect the power adapter and try again."),
                    pick("③ 点击「立即备份」手动开始，或运行自检排查。", "③ Use “Back Up Now” to start manually, or run a self-check."),
                ],
                .runSelfCheck,
                runSelfCheck
            )
        case .keychainSaveFailed:
            return make(
                pick("密码未能保存到钥匙串", "Passphrase Not Saved to Keychain"),
                pick("备份卷已解锁，但密码没有写入登录钥匙串", "The Volume Was Unlocked, but the Passphrase Wasn't Saved to Your Login Keychain"),
                pick("把卷密码写入登录钥匙串失败；下次自动备份可能还需要重新输入。", "Saving the passphrase to your login Keychain failed; the next automatic backup may ask for it again."),
                [
                    pick("① 运行自检确认钥匙串与解锁状态。", "① Run a self-check to verify Keychain and unlock status."),
                    pick("② 点「输入卷密码…」重新输入并保存一次。", "② Click “Enter Volume Password…” to enter and save it again."),
                    pick("③ 检查「钥匙串访问」中登录钥匙串是否已锁定或已损坏。", "③ Check Keychain Access to see whether the login keychain is locked or damaged."),
                ],
                .runSelfCheck,
                runSelfCheck
            )
        }
    }

    /// 失败通知标题与正文。
    func failureNotification(_ failure: BackupFailure) -> NotificationText {
        let reason = failureShortReason(failure.code, detail: failure.detail)
        return NotificationText(
            title: pick("备份需要处理", "Backup Needs Attention"),
            body: pick("\(reason)。点按查看处理方法。", "\(reason). Tap for steps to fix it.")
        )
    }

    // MARK: - 系统通知文案

    func backupFinishedNotification(destinationName: String, keptMounted: Bool) -> NotificationText {
        if keptMounted {
            return NotificationText(
                title: pick("备份完成（保持挂载）", "Backup Complete (Kept Mounted)"),
                body: pick("\(destinationName) 备份已完成，备份卷保持挂载。", "\(destinationName) finished backing up and stays mounted.")
            )
        }
        return NotificationText(
            title: pick("备份完成", "Backup Complete"),
            body: pick("\(destinationName) 备份已完成，备份盘已安全卸载。", "\(destinationName) finished backing up and has been ejected safely.")
        )
    }

    func staleBackupMenuTitle(days: Int) -> String {
        if isChinese {
            return "⚠︎ 已 \(days) 天未备份"
        }
        return "⚠︎ No backup for \(days) \(days == 1 ? "day" : "days")"
    }

    func staleBackupNotification(days: Int, destinationName: String) -> NotificationText {
        if isChinese {
            return NotificationText(
                title: "备份已超期",
                body: "「\(destinationName)」已 \(days) 天没有完成备份。请连接备份盘并运行自检，或立即备份。"
            )
        }
        return NotificationText(
            title: "Backup Overdue",
            body: "“\(destinationName)” hasn't been backed up for \(days) \(days == 1 ? "day" : "days"). Connect the backup disk and run a self-check, or back up now."
        )
    }

    var accessibilityFailureSuffix: String {
        pick("，上次操作失败", ", last operation failed")
    }

    var accessibilityStaleSuffix: String {
        pick("，备份已超期", ", backup overdue")
    }

    // MARK: - 自检

    var selfCheckWindowTitle: String {
        pick("运行自检", "Run Self-Check")
    }

    var selfCheckExplanation: String {
        pick(
            "检查完全磁盘访问权限、备份目的地、加密卷密码与钥匙串、解锁能力等配置是否就绪。",
            "Checks whether Full Disk Access, the backup destination, the Keychain passphrase, unlock capability and related settings are ready."
        )
    }

    var selfCheckInProgress: String {
        pick("正在检查…", "Checking…")
    }

    var selfCheckRerunButton: String {
        pick("重新检查", "Check Again")
    }

    func selfCheckSummary(passed: Int, failed: Int, warning: Int, skipped: Int) -> String {
        if isChinese {
            var text = "\(passed) 项通过 · \(failed) 项需处理 · \(warning) 项警告"
            if skipped > 0 {
                text += " · \(skipped) 项跳过"
            }
            return text
        }
        var text = "\(passed) passed · \(failed) need attention · \(warning) \(warning == 1 ? "warning" : "warnings")"
        if skipped > 0 {
            text += " · \(skipped) skipped"
        }
        return text
    }

    func selfCheckItemTitle(_ id: SelfCheckItem.ID) -> String {
        switch id {
        case .fda:
            pick("完全磁盘访问权限", "Full Disk Access")
        case .destination:
            pick("备份目的地", "Backup Destination")
        case .volumeUUID:
            pick("备份卷 UUID", "Backup Volume UUID")
        case .keychain:
            pick("钥匙串卷密码", "Keychain Passphrase")
        case .unlock:
            pick("解锁并挂载测试", "Unlock and Mount Test")
        case .launchAtLogin:
            pick("登录时启动", "Launch at Login")
        case .autoBackup:
            pick("自动备份", "Automatic Backups")
        }
    }

    func selfCheckFDADetail(_ status: FullDiskAccessStatus) -> String {
        switch status {
        case .granted:
            pick("已授权", "Granted")
        case .denied:
            pick("未授权：请开启完全磁盘访问权限", "Not granted — turn on Full Disk Access")
        case .unknown:
            pick("无法检测权限状态", "Couldn't detect the permission status")
        }
    }

    var selfCheckDestinationMissing: String {
        pick("未配置：请先在系统设置中添加时间机器备份磁盘", "Not configured — add a Time Machine backup disk in System Settings")
    }

    func selfCheckDestinationConfigured(name: String) -> String {
        pick("已配置：\(name)", "Configured: \(name)")
    }

    var selfCheckUUIDRecorded: String {
        pick("已记录", "Recorded")
    }

    var selfCheckUUIDRecordedNotConnected: String {
        pick("已记录 · 备份盘未连接，无法测试解锁", "Recorded · backup disk not connected, unlock test skipped")
    }

    var selfCheckUUIDNotRecorded: String {
        pick("尚未记录：请连接备份盘并在访达中挂载一次", "Not recorded yet — connect the backup disk and mount it once in Finder")
    }

    var selfCheckKeychainFound: String {
        pick("已找到保存的密码", "Passphrase found in Keychain")
    }

    var selfCheckKeychainMissing: String {
        pick("钥匙串中没有该卷的密码：请点「输入卷密码…」保存一次", "No passphrase for this volume in Keychain — use “Enter Volume Password…” to save one")
    }

    var selfCheckKeychainUnreadable: String {
        pick("钥匙串条目无法读取：请重新输入密码", "Keychain entry is unreadable — enter the passphrase again")
    }

    var selfCheckKeychainUnencrypted: String {
        pick("未加密卷，无需密码", "Volume is not encrypted; no passphrase needed")
    }

    var selfCheckUnlockPassedMounted: String {
        pick("备份卷已挂载", "Backup volume is mounted")
    }

    var selfCheckUnlockPassed: String {
        pick("解锁并挂载成功", "Unlocked and mounted successfully")
    }

    func selfCheckUnlockFailed(detail: String) -> String {
        pick("解锁失败：\(detail)", "Unlock failed: \(detail)")
    }

    func unlockFailureReason(_ failure: DiskMountFailure) -> String {
        switch failure {
        case .keychainEntryMissing:
            pick("钥匙串中没有密码", "passphrase missing from Keychain")
        case .keychainEntryUnreadable:
            pick("钥匙串条目无法读取", "Keychain entry unreadable")
        case .unlockFailed:
            pick("密码不正确或解锁被拒绝", "incorrect passphrase or unlock refused")
        case .sandboxDenied:
            pick("缺少完全磁盘访问权限", "Full Disk Access missing")
        case .mountFailed:
            pick("卷未能挂载", "volume couldn't be mounted")
        }
    }

    var selfCheckSkipNoDestination: String {
        pick("未配置备份目的地", "No backup destination configured")
    }

    var selfCheckSkipNoUUID: String {
        pick("尚未记录备份卷 UUID", "Backup volume UUID not recorded yet")
    }

    var selfCheckSkipNotConnected: String {
        pick("备份盘未连接", "Backup disk is not connected")
    }

    var selfCheckSkipNotEncrypted: String {
        pick("未加密卷，无需解锁", "Not an encrypted volume; no unlock needed")
    }

    var selfCheckSkipNoPassphrase: String {
        pick("钥匙串中没有密码，无法测试解锁", "No passphrase in Keychain; can't test unlock")
    }

    var selfCheckSkipBackupInProgress: String {
        pick("备份进行中，跳过解锁测试", "Backup in progress; unlock test skipped")
    }

    var selfCheckSkipFullDiskAccess: String {
        pick("缺少完全磁盘访问权限，跳过解锁测试", "Full Disk Access missing; unlock test skipped")
    }

    var selfCheckSkipNotLocked: String {
        pick("卷当前未锁定，无需解锁", "Volume is not locked")
    }

    var selfCheckLaunchEnabled: String {
        pick("已启用", "Enabled")
    }

    var selfCheckLaunchDisabled: String {
        pick("未启用（可选）", "Disabled (optional)")
    }

    var selfCheckAutoBackupEnabled: String {
        pick("已开启", "Enabled")
    }

    var selfCheckAutoBackupDisabled: String {
        pick("未开启自动备份：请在时间机器设置中开启", "Automatic backups are off — turn them on in Time Machine settings")
    }

    // MARK: - 密码补录窗口

    var passphraseWindowTitle: String {
        pick("输入备份卷密码", "Enter Backup Volume Password")
    }

    var passphraseHeadline: String {
        pick("需要输入备份卷密码", "Backup Volume Passphrase Required")
    }

    func passphraseExplanation(volumeName: String?, action: PendingUnlock.Action) -> String {
        let name = volumeName?.isEmpty == false ? volumeName! : pick("备份卷", "the backup volume")
        let base: String
        if isChinese {
            base = "输入「\(name)」的密码。验证通过后会保存到登录钥匙串，之后自动备份无需再次输入。"
        } else {
            base = "Enter the passphrase for “\(name)”. Once verified it is saved in your login Keychain, so later automatic backups won't ask again."
        }
        switch action {
        case .unlockOnly:
            return base
        case .backup:
            return base + pick("保存后将立即开始备份。", " The backup starts right after it is saved.")
        case .enterTimeMachine:
            return base + pick("保存后将立即进入时间机器。", " Time Machine opens right after it is saved.")
        }
    }

    var passphraseFieldPlaceholder: String {
        pick("卷密码", "Volume Passphrase")
    }

    var passphraseSubmitButton: String {
        pick("解锁并保存", "Unlock and Save")
    }

    var passphraseVerifying: String {
        pick("正在验证…", "Verifying…")
    }

    var passphraseErrorEmpty: String {
        pick("请输入密码。", "Enter the passphrase.")
    }

    var passphraseErrorIncorrect: String {
        pick("密码不正确，无法解锁该卷。请重试。", "Incorrect passphrase — couldn't unlock the volume. Try again.")
    }

    var passphraseErrorPermissionDenied: String {
        pick("系统拒绝了操作：缺少完全磁盘访问权限。", "Blocked by the system: Full Disk Access is missing.")
    }

    var passphraseErrorFailed: String {
        pick("解锁失败，请检查备份盘连接后重试。", "Unlock failed. Check the backup disk connection and try again.")
    }

    // MARK: - 更新检查

    func updateAlertTitle(version: String) -> String {
        pick("发现新版本 \(version)", "Update Available: \(version)")
    }

    func updateAlertMessage(notes: String?) -> String {
        if let notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return pick("更新说明：\n\(notes)", "Release Notes:\n\(notes)")
        }
        return pick("是否前往发布页面下载新版本？", "Open the release page to download the new version?")
    }

    var upToDateAlertTitle: String {
        pick("当前已是最新版本", "You're Up to Date")
    }

    func updateUpToDateMessage(version: String) -> String {
        pick("当前已是最新版本（\(version)）。", "You are running the latest version (\(version)).")
    }

    var updateFailedAlertTitle: String {
        pick("检查更新失败", "Update Check Failed")
    }

    func updateFailedMessage(reason: String) -> String {
        pick("检查更新失败：\(reason)", "Couldn't check for updates: \(reason)")
    }

    var updateAvailableNotificationTitle: String {
        pick("发现新版本", "Update Available")
    }

    func updateAvailableNotificationBody(version: String) -> String {
        pick("新版本 \(version) 已发布，点击查看发布页面。", "Version \(version) is available. Click to open the release page.")
    }

    // MARK: - 快捷指令对话框

    var intentNotReady: String {
        pick("应用尚未就绪，请稍后重试。", "The app isn't ready yet. Please try again.")
    }

    var intentNoDestination: String {
        pick("尚未配置备份磁盘。", "No backup disk is configured.")
    }

    func intentCannotBackupNow(status: String) -> String {
        pick("当前无法开始备份（\(status)）。", "Can't start a backup right now (\(status)).")
    }

    var intentBackupStarted: String {
        pick("已请求立即开始备份。", "Requested a backup now.")
    }

    func intentBackupFailed(reason: String) -> String {
        pick("无法启动备份：\(reason)", "Couldn't start the backup: \(reason)")
    }

    var intentUnlocked: String {
        pick("备份卷已解锁并挂载。", "The backup volume is unlocked and mounted.")
    }

    func intentUnlockFailed(reason: String) -> String {
        pick("无法解锁备份卷：\(reason)", "Couldn't unlock the backup volume: \(reason)")
    }

    var intentEjectSucceeded: String {
        pick("备份盘已卸载，可安全拔出。", "The backup disk is ejected and safe to remove.")
    }

    func intentEjectFailed(reason: String) -> String {
        pick("无法卸载备份盘：\(reason)", "Couldn't eject the backup disk: \(reason)")
    }

    var intentNothingToEject: String {
        pick("备份卷当前未挂载。", "The backup volume is not mounted.")
    }
}

/// 通知标题与正文（中/英由 L10n 生成，便于单测）。
struct NotificationText: Equatable {
    let title: String
    let body: String
}
