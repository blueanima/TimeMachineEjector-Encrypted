//
//  AppDelegate.swift
//  TimeMachineEjector Encrypted
//
//  Created by Wataru Nagasawa on 2021/10/04.
//

import AppKit
import Cocoa
import os

/// 菜单打开期间的轮询间隔：备份进行中 1s 实时刷新进度，静止态 3s 降低 fork 频率。
enum MenuPollingInterval {
    static let backupInProgress: Duration = .seconds(1)
    static let idle: Duration = .seconds(3)

    static func interval(isBackupInProgress: Bool) -> Duration {
        isBackupInProgress ? backupInProgress : idle
    }
}

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 快捷指令（App Intents）等外部入口共享的实例。
    static weak var shared: AppDelegate?

    // backupd 未启动时避免「正在启动备份…」一直停留，超过该时间即放弃
    private static let backupStartTimeout: TimeInterval = 60
    // 定时检查可容忍几分钟偏差，避免频繁调用 diskutil / tmutil
    private static let scheduleCheckInterval: Duration = .seconds(5 * 60)
    // 菜单关闭时也在备份期间刷新，结束后及时把图标恢复为可拔出状态
    private static let backupRefreshInterval: Duration = .seconds(15)
    // 元数据里读不到时使用的应用名（不随语言变化）
    private static let fallbackAppName = "TimeMachineEjector Encrypted"

    private let backupMonitor = BackupMonitor()
    private lazy var statusItem: NSStatusItem = {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = makeStatusImage()
        return statusItem
    }()

    // 菜单项一次性创建；动作在 setupMenu 里绑定，标题与勾选状态由 applyLocalization() 统一设置，
    // 这样切换语言后所有菜单项（含状态行）都能立即变成新语言。
    private let disableAutoEjectItem = NSMenuItem()
    private let keepMountedItem = NSMenuItem()
    private let backUpNowItem = NSMenuItem()
    private let enterTimeMachineItem = NSMenuItem()
    private let diskItem = NSMenuItem()
    private let staleBackupItem = NSMenuItem()
    private let encryptionStatusItem = NSMenuItem()
    private let failureItem = NSMenuItem()
    private let unlockItem = NSMenuItem()
    private let enterPassphraseItem = NSMenuItem()
    private let ejectNowItem = NSMenuItem()
    private let otherDestinationsItem = NSMenuItem()
    private let launchAtLoginItem = NSMenuItem()
    private let notificationsItem = NSMenuItem()
    private let languageItem = NSMenuItem()
    private let checkForUpdatesItem = NSMenuItem()
    private let checkUpdatesOnLaunchItem = NSMenuItem()
    private let aboutItem = NSMenuItem()
    private let quitItem = NSMenuItem()
    private var languageItems: [NSMenuItem] = []
    /// 菜单项索引（`setupMenu()` 填充），用于按隐藏状态静默处理分隔符。
    private var menuItemsByKind: [MainMenuModel.ItemKind: NSMenuItem] = [:]
    /// `MainMenuModel.entries` 中的分隔符，按出现顺序；索引与 `separatorVisibility(hidden:)` 一一对应。
    private var separatorItems: [NSMenuItem] = []

    private var destination: TimeMachine.Destination?
    private var allDestinations: [TimeMachine.Destination] = []
    private var currentVolume: Disk.Info?
    private var diskStatus = BackupDiskStatus.noDestination
    private var didFailToEject = false
    // 点「立即备份」或定时备份开始后、backupd 进入 Running 前的时刻
    private var backupRequestDate: Date?
    private var menuRefreshTask: Task<Void, Never>?
    private var backupRefreshTask: Task<Void, Never>?
    // 上一次尝试定时备份的时刻；挂载或启动失败后，下一次间隔前不再重试
    private var scheduledBackupAttemptDate: Date?
    /// v1.3.6：上一次 refresh 观测到的磁盘状态，用于检测外部挂载边沿；nil 表示尚未建立基线。
    private var lastObservedDiskStatus: BackupDiskStatus?
    /// v1.4.0：本应用备份流程（含定时检查的 60s 兜底、手动解锁、进入时间机器、补录口令）的嵌套深度。
    private let backupFlow = BackupFlowDepth()
    private var isStartingBackupByApp: Bool { backupFlow.isActive }
    /// v1.4.0：当前挂载会话的备份处理状态（每次外部挂载只触发一次，卸载后结束会话）。
    private var mountBackupSession = MountBackupSessionTracker()
    /// v1.4.0：refresh() 末尾副作用的执行器（计划由 BackupRefreshPlanner 纯逻辑计算）。
    private lazy var refreshPlanExecutor: BackupRefreshPlanExecutor = {
        let executor = BackupRefreshPlanExecutor()
        executor.handleBackupFinish = { [weak self] wasBackupRunningBeforeUpdate, isRunning in
            guard let self else { return }
            // 优先使用 BackupMonitor 记住的 MachineStorePath，否则用主目的地挂载点 / 当前卷挂载点。
            let fallbackPath = self.lastBackupMachineStorePath
                ?? self.destination?.mountPoint
                ?? self.currentVolume?.mountPoint
            await self.handleBackupFinished(
                path: fallbackPath ?? "",
                isRunning: isRunning,
                wasBackupRunningBeforeUpdate: wasBackupRunningBeforeUpdate,
                source: .runningEdge
            )
        }
        executor.dispatchMountCheck = { [weak self] in
            guard let self else { return }
            AppLogger.notice("External mount edge detected; checking scheduled backup immediately")
            await self.startScheduledBackupIfDue(trigger: .mount)
        }
        executor.canDispatchMountCheck = { [weak self] in
            guard let self else { return false }
            // 完成处理触发的嵌套 refresh() 可能已改变观测状态，此时放弃本次派发，避免备份刚结束就重入。
            return self.lastObservedDiskStatus == self.diskStatus
        }
        return executor
    }()
    private var scheduleTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    /// v1.4.0：外部卷挂载通知协调器（幂等注册/移除、回调触发 refresh，可单测）。
    private var mountObserverCoordinator: MountObserverCoordinator?
    /// v1.4.0：最近查询到的系统通知授权状态，供「关于」窗口与诊断信息使用。
    private var notificationAuthorizationState: NotificationAuthorizationState = .unknown
    // 完全磁盘访问权限状态与引导窗口
    private var fullDiskAccessStatus: FullDiskAccessStatus = .unknown
    private var permissionController: PermissionWindowController?
    // 当前权限窗口是否由启动自动弹出（决定第三个按钮显示「稍后」还是「关闭」）
    private var permissionWindowShowsLater = false
    private var activationObserver: NSObjectProtocol?
    private var permissionDeniedObserver: NSObjectProtocol?
    /// 监听系统设置退出与权限状态变化，把应用与权限引导窗口自动带回前台。
    private var permissionReturnWatcher: PermissionReturnWatcher?

    // MARK: v1.2 状态
    /// 最近一次失败（启动时从 Settings 恢复）。
    private var lastFailure: BackupFailure?
    private var staleDays: Int?
    private var failureController: FailureGuideWindowController?
    private var selfCheckController: SelfCheckWindowController?
    private var passphraseController: PassphraseWindowController?
    /// v1.3.3 权限检查 / 自检 / 诊断信息 / 项目主页的集中入口
    private var aboutController: AboutWindowController?
    private var pendingUnlock: PendingUnlock?
    /// 密码写入实现（单测可替换为 mock）。
    private var passphraseWriter: any PassphraseWriting = SecurityKeychainWriter()
    /// 打开 Time Machine 浏览界面的实现。默认走 `NSWorkspace` 启动系统 App；
    /// 单测可替换为替身，避免真的打开界面。
    var timeMachineOpener: @MainActor () -> Void = AppDelegate.openTimeMachineApp
    private var userNotificationService: UserNotificationService?
    private var failureNotificationTimes: [String: Date] = [:]
    private var backupFinishedNotified = false
    private var wasBackupRunning = false
    /// v1.3.5：本次备份会话是否已由通知路径或边沿兜底路径处理完成；`isRunning` 上升沿时重置。
    private var backupCompletionHandled = false
    /// v1.3.5：BackupMonitor 最近一次记住的 MachineStorePath，供边沿兜底路径解析物理盘。
    private var lastBackupMachineStorePath: String?
    private var backupActivity: NSObjectProtocol?
    private var otherSnapshots: [OtherDestinationSnapshot] = []
    private var currentOtherRows: [OtherDestinationMenuModel.Row] = []
    /// 上次刷新附加目的地时的输入快照（id|挂载点|缓存 UUID），用于跳过重复的 Disk.info 查询。
    private var lastOtherQueryKey: [String]?
    /// 本次 refresh 计算出的 Time Machine 计划，供 applyStatusTitles / 诊断信息复用，避免重复读 UserDefaults。
    private var currentSchedule: TimeMachine.Schedule?
    private var availableUpdateVersion: SemanticVersion?
    private var availableUpdateURL: URL?
    private var isCheckingUpdate = false
    private var launchUpdateTask: Task<Void, Never>?

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? Self.fallbackAppName
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // CLI 模式：不建菜单、不启动定时器、不弹窗，执行命令后直接退出
        if let cliIndex = CommandLine.arguments.firstIndex(of: "--cli") {
            let arguments = Array(CommandLine.arguments[(cliIndex + 1)...])
            Task {
                let code = await CLI.run(arguments: arguments) { line in
                    FileHandle.standardOutput.write(Data((line + "\n").utf8))
                }
                exit(code)
            }
            return
        }

        Self.shared = self
        if !isRunningTests {
            // 仅真实运行开启只读命令缓存；单元测试保持关闭以免污染 mock 注入。
            CommandCache.enabled = true
            lastFailure = Settings.lastFailure
        }
        setupMenu()
        start()
        observePermissionEvents()
        checkFullDiskAccessOnLaunch()
        refreshNotificationAuthorizationState()
        scheduleUpdateCheckOnLaunch()
    }

    /// URL scheme（tmejector://…）入口。
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !isRunningTests else { return }
        for url in urls {
            guard let command = DeepLink.parse(url) else {
                AppLogger.notice("Ignored unknown deep link")
                continue
            }
            handleDeepLink(command)
        }
    }

    /// 应用退出时注销权限返回监听的观察者与定时器，避免泄漏。
    func applicationWillTerminate(_ notification: Notification) {
        permissionReturnWatcher?.stop()
        mountObserverCoordinator?.stop()
        mountObserverCoordinator = nil
    }

    private func handleDeepLink(_ command: DeepLinkCommand) {
        switch command {
        case .backup:
            Task { [weak self] in
                guard let self else { return }
                await startBackup(isAutomatic: false)
            }
        case .unlock:
            Task { [weak self] in
                await self?.unlockCurrentVolume()
            }
        case .eject:
            Task { [weak self] in
                await self?.ejectCurrentVolume()
            }
        case .status:
            copyDiagnostics(nil)
        case .selfcheck:
            showSelfCheck(nil)
        }
    }

    private func start() {
        Task { [weak self] in
            guard let self else { return }
            await refresh()
            if !isRunningTests {
                await checkStaleBackup()
            }
        }

        // v1.3.6：外部卷挂载时立即 refresh()，由挂载边沿检测即刻判断是否需要强制备份。
        // 5 分钟定时检查的前置 refresh() 保留为通知漏发时的兜底；测试环境不注册真实挂载观察。
        if !isRunningTests, mountObserverCoordinator == nil {
            let coordinator = MountObserverCoordinator { [weak self] in
                Task { [weak self] in
                    await self?.refresh()
                }
            }
            coordinator.start()
            mountObserverCoordinator = coordinator
        }

        guard !Settings.isDisabled else { return }

        backupMonitor.start { [weak self] path in
            guard let self else { return }
            self.lastBackupMachineStorePath = path
            // waitUntilIdle() 已确认 tmutil status 的 Running=0，因此 isRunning 传 false。
            // 通知路径不依赖「运行→结束」边沿，显式传入当前值即可。
            await self.handleBackupFinished(
                path: path,
                isRunning: false,
                wasBackupRunningBeforeUpdate: self.wasBackupRunning,
                source: .notification
            )
        }
        startSchedule()
    }

    private func stop() {
        backupMonitor.stop()
        stopSchedule()
        mountObserverCoordinator?.stop()
        mountObserverCoordinator = nil
        endBackupActivity()
    }

    private func startSchedule() {
        stopSchedule()
        // 单元测试以本 app 为宿主启动，避免每次测试都挂载真实磁盘并触发备份
        guard !isRunningTests else { return }
        scheduleTask = Task { [weak self] in
            var trigger: ScheduledBackupPolicy.Trigger = .launch
            while !Task.isCancelled {
                guard let self else { return }
                await startScheduledBackupIfDue(trigger: trigger)
                await checkStaleBackup()
                try? await Task.sleep(for: Self.scheduleCheckInterval)
                trigger = .timer
            }
        }
        // 睡眠期间可能已错过预定时刻，唤醒后立即检查一次
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { [weak self] in
                guard let self else { return }
                await startScheduledBackupIfDue(trigger: .wake)
                await checkStaleBackup()
            }
        }
    }

    private func stopSchedule() {
        scheduleTask?.cancel()
        scheduleTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = nil
    }

    private func setupMenu() {
        let menu = NSMenu()
        menu.delegate = self

        // 状态说明缩进排在「立即备份」下方，便于和禁用状态区分
        diskItem.indentationLevel = 2
        staleBackupItem.indentationLevel = 2
        encryptionStatusItem.indentationLevel = 2
        failureItem.indentationLevel = 2
        staleBackupItem.isHidden = true
        encryptionStatusItem.isHidden = true
        failureItem.isHidden = true
        otherDestinationsItem.isHidden = true
        // v1.3.4：三项手动兜底项按需显示，初始隐藏，由 applyStatusTitles() 按可用性打开
        unlockItem.isHidden = true
        enterPassphraseItem.isHidden = true
        ejectNowItem.isHidden = true

        disableAutoEjectItem.action = #selector(AppDelegate.toggleDisable(_:))
        keepMountedItem.action = #selector(AppDelegate.toggleKeepMounted(_:))
        backUpNowItem.action = #selector(AppDelegate.backUpNow(_:))
        enterTimeMachineItem.action = #selector(AppDelegate.enterTimeMachine(_:))
        staleBackupItem.action = #selector(AppDelegate.showSelfCheck(_:))
        failureItem.action = #selector(AppDelegate.showFailureGuide(_:))
        unlockItem.action = #selector(AppDelegate.unlockVolume(_:))
        enterPassphraseItem.action = #selector(AppDelegate.showPassphraseWindow(_:))
        ejectNowItem.action = #selector(AppDelegate.ejectNow(_:))
        launchAtLoginItem.action = #selector(AppDelegate.toggleLaunchAtLogin(_:))
        notificationsItem.action = #selector(AppDelegate.toggleNotifications(_:))
        checkForUpdatesItem.action = #selector(AppDelegate.checkForUpdatesAction(_:))
        checkUpdatesOnLaunchItem.action = #selector(AppDelegate.toggleCheckUpdatesOnLaunch(_:))
        aboutItem.action = #selector(AppDelegate.showAbout(_:))
        quitItem.action = #selector(AppDelegate.quit(_:))
        quitItem.keyEquivalent = "q"
        let targetedItems: [NSMenuItem] = [
            disableAutoEjectItem, keepMountedItem, backUpNowItem, enterTimeMachineItem, staleBackupItem, failureItem,
            unlockItem, enterPassphraseItem, ejectNowItem, otherDestinationsItem, launchAtLoginItem,
            notificationsItem, checkForUpdatesItem, checkUpdatesOnLaunchItem, aboutItem, quitItem,
        ]
        for item in targetedItems {
            item.target = self
        }

        // 「语言 / Language」子菜单：跟随系统 / 简体中文 / English
        let languageMenu = NSMenu()
        languageItems = AppLanguage.allCases.map { option in
            let item = NSMenuItem(title: "", action: #selector(AppDelegate.selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            languageMenu.addItem(item)
            return item
        }
        languageItem.submenu = languageMenu

        // 菜单条目顺序由 MainMenuModel 唯一定义；权限检查 / 自检 / 诊断信息已并入「关于」窗口
        let itemByKind: [MainMenuModel.ItemKind: NSMenuItem] = [
            .disableAutoEject: disableAutoEjectItem,
            .keepMounted: keepMountedItem,
            .backUpNow: backUpNowItem,
            .enterTimeMachine: enterTimeMachineItem,
            .diskStatus: diskItem,
            .staleBackup: staleBackupItem,
            .encryptionStatus: encryptionStatusItem,
            .failure: failureItem,
            .unlock: unlockItem,
            .enterPassphrase: enterPassphraseItem,
            .ejectNow: ejectNowItem,
            .otherDestinations: otherDestinationsItem,
            .launchAtLogin: launchAtLoginItem,
            .notifications: notificationsItem,
            .language: languageItem,
            .checkForUpdates: checkForUpdatesItem,
            .checkUpdatesOnLaunch: checkUpdatesOnLaunchItem,
            .about: aboutItem,
            .quit: quitItem,
        ]
        var separators: [NSMenuItem] = []
        for entry in MainMenuModel.entries {
            switch entry {
            case .separator:
                let separator = NSMenuItem.separator()
                separators.append(separator)
                menu.addItem(separator)
            case .item(let kind):
                if let item = itemByKind[kind] {
                    menu.addItem(item)
                }
            }
        }
        menuItemsByKind = itemByKind
        separatorItems = separators
        statusItem.menu = menu

        applyLocalization()
        applyStatusTitles()
    }

    /// 按当前语言设置刷新全部菜单项标题与勾选状态。
    private func applyLocalization() {
        let l10n = L10n.current

        disableAutoEjectItem.title = l10n.disableAutoEject
        disableAutoEjectItem.state = Settings.isDisabled ? .on : .off
        keepMountedItem.title = l10n.keepMountedAfterBackup
        keepMountedItem.state = Settings.keepMountedAfterBackup ? .on : .off
        backUpNowItem.title = l10n.backUpNow
        enterTimeMachineItem.title = l10n.enterTimeMachine
        unlockItem.title = l10n.unlockAndMountVolume
        enterPassphraseItem.title = l10n.enterPassphraseMenu
        ejectNowItem.title = l10n.ejectNow
        otherDestinationsItem.title = l10n.otherDestinationsMenu
        launchAtLoginItem.title = l10n.launchAtLogin
        launchAtLoginItem.state = Settings.isLaunchAtLoginEnabled ? .on : .off
        notificationsItem.title = l10n.notificationsMenu
        notificationsItem.state = Settings.notificationsEnabled ? .on : .off
        checkForUpdatesItem.title = availableUpdateVersion.map { l10n.updateAvailableMenu(version: $0.description) } ?? l10n.checkForUpdates
        checkUpdatesOnLaunchItem.title = l10n.checkForUpdatesOnLaunch
        checkUpdatesOnLaunchItem.state = Settings.checkForUpdatesOnLaunch ? .on : .off
        aboutItem.title = l10n.about(appName: appName, version: appVersion)
        quitItem.title = l10n.quit(appName: appName)

        languageItem.title = l10n.languageMenu
        languageItem.submenu?.title = l10n.languageMenu
        let stored = AppLanguage.stored()
        for (item, option) in zip(languageItems, AppLanguage.allCases) {
            item.title = l10n.languageOption(option)
            item.state = option == stored ? .on : .off
        }
        aboutController?.refreshLocalization()
    }

    /// 按当前语言刷新动态状态文案：磁盘状态（含最近备份合并行）、加密卷状态、失败项、
    /// 三项手动兜底项的显隐与状态栏图标。
    private func applyStatusTitles() {
        let l10n = L10n.current
        let language = l10n.language
        let schedule = currentSchedule ?? destination.map { TimeMachine.schedule(for: $0.id) }
        let latestBackupDate = schedule?.lastBackupDate
        // v1.3.4：状态与最近备份合并为一行
        let latestBackupTitle = latestBackupDate.map { BackupDiskStatus.latestBackupTitle($0, language: language) }
        diskItem.title = diskStatus.statusSummaryTitle(
            destinationName: destination?.name,
            latestBackup: latestBackupTitle,
            language: language
        )
        staleDays = BackupFreshness.staleDays(
            lastBackup: latestBackupDate,
            interval: schedule?.interval ?? TimeMachine.Schedule.defaultInterval,
            now: .now
        )
        staleBackupItem.title = staleDays.map { l10n.staleBackupMenuTitle(days: $0) } ?? ""
        staleBackupItem.isHidden = staleDays == nil
        let encryptionTitle = BackupDiskStatus.encryptionStatusTitle(for: currentVolume, language: language)
        encryptionStatusItem.title = encryptionTitle ?? ""
        encryptionStatusItem.isHidden = encryptionTitle == nil
        failureItem.title = lastFailure.map { l10n.failureMenuTitle(code: $0.code, detail: $0.detail) } ?? ""
        failureItem.isHidden = lastFailure == nil
        // v1.3.4：三项手动兜底项按需显示（可用才出现，不可用则隐藏，不占菜单位置）
        let availability = manualActionAvailability
        unlockItem.isHidden = !availability.isAvailable(.unlock)
        enterPassphraseItem.isHidden = !availability.isAvailable(.enterPassphrase)
        ejectNowItem.isHidden = !availability.isAvailable(.ejectNow)
        applySeparatorVisibility()
        applyStatusIcon(language: language)
    }

    /// 三项手动兜底项的显示 / 可用性（单一事实来源：`applyStatusTitles()` 的 `isHidden`
    /// 与 `validateMenuItem(_:)` 都取自 `MainMenuModel.manualActionAvailability`）。
    private var manualActionAvailability: MainMenuModel.ManualActionAvailability {
        MainMenuModel.manualActionAvailability(
            diskStatus: diskStatus,
            destination: destination,
            volumeUUID: destination.flatMap { Settings.volumeUUIDs[$0.id] },
            volume: currentVolume
        )
    }

    /// 按 `MainMenuModel.separatorVisibility(hidden:)` 静默处理分隔符：
    /// 相邻条目全部隐藏的分隔符一并隐藏，避免菜单出现空组或连续分隔线。
    private func applySeparatorVisibility() {
        let hidden = Set(menuItemsByKind.compactMap { kind, item in item.isHidden ? kind : nil })
        let visibility = MainMenuModel.separatorVisibility(hidden: hidden)
        for (index, separator) in separatorItems.enumerated() where index < visibility.count {
            separator.isHidden = !visibility[index]
        }
    }

    /// 菜单栏图标：备份中显示进度文字与 Time Machine 徽章；异常时显示感叹号徽章。
    private func applyStatusIcon(language: ResolvedLanguage) {
        guard let button = statusItem.button else { return }
        let state = StatusIconState.make(
            diskStatus: diskStatus,
            hasFailure: lastFailure != nil,
            isStale: staleDays != nil,
            appName: appName,
            language: language
        )
        button.image = NSImage(systemSymbolName: state.symbolName, accessibilityDescription: state.accessibilityDescription)
        button.imagePosition = state.title.isEmpty ? .imageOnly : .imageLeading
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        button.title = state.title
    }

    private func refresh() async {
        let destinations = await TimeMachine.destinations() ?? []
        allDestinations = destinations
        let destination = OtherDestinationMenuModel.primaryDestination(from: destinations)
        let status = await TimeMachine.status()
        let volume = await volume(of: destination)
        currentVolume = volume
        // 未挂载时先前的卸载失败已解除（手动取出、拔线等）
        if volume?.isMounted != true {
            didFailToEject = false
        }
        let isRunning = status?.isRunning == true
        if isRunning {
            backupRequestDate = nil
            if !wasBackupRunning {
                backupFinishedNotified = false
                backupCompletionHandled = false
                lastBackupMachineStorePath = nil
            }
            // 备份实际开始运行：清除上一次失败（钥匙串保存失败除外，直到成功保存）
            if let failure = lastFailure, failure.code != .keychainSaveFailed {
                clearFailure()
            }
        }
        // 必须在更新 wasBackupRunning 之前捕获旧值，供 BackupRefreshPlanner / handleBackupFinished 使用；
        // 随后 eject() 内的嵌套 refresh() 不会重复触发。
        let wasBackupRunningBeforeUpdate = wasBackupRunning
        wasBackupRunning = isRunning
        let isStartingBackup = backupRequestDate.map { Date.now.timeIntervalSince($0) < Self.backupStartTimeout } ?? false
        self.destination = destination
        // schedule 在本次 refresh 内只算一次，供 applyStatusTitles / 诊断信息复用。
        currentSchedule = destination.map { TimeMachine.schedule(for: $0.id) }
        // v1.3.6：必须在覆盖上一次观测状态前捕获挂载边沿；随后 startScheduledBackupIfDue
        // 内的嵌套 refresh() 不会再次识别同一边沿。
        let previousDiskStatus = lastObservedDiskStatus
        diskStatus = BackupDiskStatus(
            destination: destination,
            status: status,
            volume: volume,
            didFailToEject: didFailToEject,
            isStartingBackup: isStartingBackup,
            lastProgress: diskStatus.progress
        )
        // v1.4.0：refresh() 末尾要执行的副作用由 BackupRefreshPlanner 纯逻辑统一计算
        // （运行→结束边沿兜底完成处理 + 外部挂载边沿备份检查），AppDelegate 只按计划执行。
        let refreshPlan = BackupRefreshPlanner.plan(BackupRefreshInput(
            wasBackupRunningBeforeUpdate: wasBackupRunningBeforeUpdate,
            isRunning: isRunning,
            previousDiskStatus: previousDiskStatus,
            currentDiskStatus: diskStatus,
            isStartingBackupByApp: isStartingBackupByApp,
            schedule: currentSchedule,
            lastAttempt: scheduledBackupAttemptDate,
            now: .now,
            mountSession: mountBackupSession
        ))
        mountBackupSession = refreshPlan.mountSession
        lastObservedDiskStatus = diskStatus
        await refreshOtherDestinations(destinations)
        applyStatusTitles()
        updateBackupActivity()
        refreshUntilBackupFinishes()
        // 重新校验已打开菜单中各菜单项的有效状态
        statusItem.menu?.update()
        await refreshPlanExecutor.execute(
            refreshPlan,
            wasBackupRunningBeforeUpdate: wasBackupRunningBeforeUpdate,
            isRunning: isRunning
        )
    }

    /// 刷新附加备份目的地的快照并按需重建「其他备份卷」子菜单（签名变化时才重建，避免闪烁）。
    /// 输入快照去抖：附加目的地的 (id, 挂载点, 缓存 UUID) 集合未变时跳过 Disk.info 查询，复用上次快照。
    private func refreshOtherDestinations(_ destinations: [TimeMachine.Destination]) async {
        let extras = OtherDestinationMenuModel.extras(from: destinations)
        guard !extras.isEmpty else {
            if !otherSnapshots.isEmpty || !currentOtherRows.isEmpty {
                otherSnapshots = []
                currentOtherRows = []
                otherDestinationsItem.submenu = nil
            }
            otherDestinationsItem.isHidden = true
            lastOtherQueryKey = nil
            applySeparatorVisibility()
            return
        }

        // UserDefaults 的 volumeUUIDs 字典只读一次；循环内新增的映射同步到局部变量并持久化。
        var volumeUUIDs = Settings.volumeUUIDs
        let queryKey = extras.map { dest -> String in
            let mountPoint = dest.mountPoint ?? ""
            let uuid = volumeUUIDs[dest.id] ?? ""
            return "\(dest.id)|\(mountPoint)|\(uuid)"
        }
        var snapshots: [OtherDestinationSnapshot]
        if queryKey != lastOtherQueryKey {
            var fresh: [OtherDestinationSnapshot] = []
            for dest in extras {
                var info: Disk.Info?
                if let mountPoint = dest.mountPoint, !mountPoint.isEmpty, let mountedInfo = await Disk.info(for: mountPoint) {
                    if let uuid = mountedInfo.volumeUUID, volumeUUIDs[dest.id] != uuid {
                        volumeUUIDs[dest.id] = uuid
                        Settings.volumeUUIDs[dest.id] = uuid
                    }
                    info = mountedInfo
                } else if let uuid = volumeUUIDs[dest.id] {
                    info = await Disk.info(for: uuid)
                }
                fresh.append(OtherDestinationSnapshot(destination: dest, volume: info))
            }
            snapshots = fresh
            otherSnapshots = fresh
            lastOtherQueryKey = queryKey
        } else {
            snapshots = otherSnapshots
        }

        otherDestinationsItem.isHidden = false
        applySeparatorVisibility()
        let rows = OtherDestinationMenuModel.build(
            snapshots: snapshots,
            volumeUUIDs: volumeUUIDs,
            language: L10n.currentLanguage
        )
        guard rows != currentOtherRows || otherDestinationsItem.submenu == nil else { return }
        currentOtherRows = rows
        rebuildOtherDestinationsMenu(rows)
    }

    private func rebuildOtherDestinationsMenu(_ rows: [OtherDestinationMenuModel.Row]) {
        let menu = NSMenu()
        for row in rows {
            switch row.kind {
            case .separator:
                menu.addItem(.separator())
            case .status, .encryption:
                let item = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            case .unlockAction:
                let item = NSMenuItem(title: row.title, action: #selector(AppDelegate.unlockOtherDestination(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = row.isEnabled
                if case .unlock(let destinationID) = row.action {
                    item.representedObject = destinationID
                }
                menu.addItem(item)
            }
        }
        otherDestinationsItem.submenu = menu
    }

    /// SF Symbols 按菜单栏标准尺寸绘制，并自动跟随浅色/深色外观
    private func makeStatusImage() -> NSImage? {
        let l10n = L10n.current
        let description = l10n.statusAccessibilityDescription(appName: appName, status: diskStatus.statusText(language: l10n.language))
        return NSImage(systemSymbolName: diskStatus.symbolName, accessibilityDescription: description)
    }

    /// 平时仅在打开菜单或定时检查时刷新；备份期间即使菜单关闭也持续刷新，结束后停止。
    private func refreshUntilBackupFinishes() {
        guard diskStatus.isBackupInProgress, backupRefreshTask == nil else { return }
        backupRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.backupRefreshInterval)
                guard let self else { return }
                await refresh()
                guard diskStatus.isBackupInProgress else { break }
            }
            self?.backupRefreshTask = nil
        }
    }

    private func volume(of destination: TimeMachine.Destination?) async -> Disk.Info? {
        guard let destination else {
            return nil
        }
        if let mountPoint = destination.mountPoint, let info = await Disk.info(for: mountPoint) {
            if let uuid = info.volumeUUID, Settings.volumeUUIDs[destination.id] != uuid {
                Settings.volumeUUIDs[destination.id] = uuid
            }
            return info
        }
        guard let uuid = Settings.volumeUUIDs[destination.id] else {
            return nil
        }
        return await Disk.info(for: uuid)
    }

    // MARK: - 失败记录

    private func recordFailure(_ code: BackupFailure.Code, detail: [String]? = nil, now: Date = .now) {
        let failure = BackupFailure(code: code, date: now, detail: detail)
        lastFailure = failure
        Settings.lastFailure = failure
        // 只记录类别与数量，不记录卷 UUID/密码等敏感信息
        AppLogger.notice("Recorded failure: \(code.rawValue) (detail count: \(failure.detail?.count ?? 0))")
        applyStatusTitles()
        notifyFailureIfNeeded(failure, now: now)
    }

    private func clearFailure() {
        guard lastFailure != nil || Settings.lastFailure != nil else { return }
        lastFailure = nil
        Settings.lastFailure = nil
        applyStatusTitles()
    }

    private func notifyFailureIfNeeded(_ failure: BackupFailure, now: Date) {
        guard !isRunningTests, Settings.notificationsEnabled else { return }
        let detailKey = (failure.detail ?? []).joined(separator: ",")
        let key = "failure:\(failure.code.rawValue):\(detailKey)"
        guard NotificationPolicy.shouldNotify(key: key, now: now, lastSent: &failureNotificationTimes) else {
            return
        }
        let text = L10n.current.failureNotification(failure)
        notificationService()?.post(
            id: "failure-\(failure.code.rawValue)",
            title: text.title,
            body: text.body,
            userInfo: ["open": "failure"]
        )
    }

    private func notificationService() -> UserNotificationService? {
        guard !isRunningTests else { return nil }
        if let userNotificationService {
            return userNotificationService
        }
        let service = UserNotificationService()
        service.onOpen = { [weak self] open in
            guard let self else { return }
            switch open {
            case "failure":
                if self.lastFailure != nil {
                    self.showFailureGuide(nil)
                } else {
                    self.showSelfCheck(nil)
                }
            case "update":
                if let url = self.availableUpdateURL {
                    NSWorkspace.shared.open(url)
                }
            case "selfcheck":
                self.showSelfCheck(nil)
            default:
                break
            }
        }
        userNotificationService = service
        return service
    }

    // MARK: - 卸载 / 备份

    /// 卸载整块物理盘。失败时记录 `ejectFailed`（含同盘其它已挂载卷名）；成功时清除失败记录。
    @discardableResult
    private func eject(_ path: String) async -> Bool {
        // 卸载前拿不到 UUID，先刷新确保已记住
        await refresh()
        guard let volume = await Disk.info(for: path), volume.isMounted else {
            Logger.app.notice("\(path, privacy: .public) is already unmounted")
            return true
        }
        let wholeDisk = await Disk.physicalWholeDisk(of: volume)
        let others = await Disk.otherMountedVolumes(
            onPhysicalDisk: wholeDisk,
            excludingMountPoint: volume.mountPoint,
            excludingVolumeName: volume.volumeName
        )
        let isEjected = await Disk.unmountDisk(wholeDisk)
        didFailToEject = !isEjected
        if isEjected {
            Logger.app.notice("Ejected \(wholeDisk, privacy: .public) (\(path, privacy: .public))")
            clearFailure()
            // 挂载状态已变化，强制下一次刷新重新查询附加目的地。
            lastOtherQueryKey = nil
        } else {
            Logger.app.error("Couldn't eject \(wholeDisk, privacy: .public) (\(path, privacy: .public)); other volumes: \(others.count)")
            recordFailure(.ejectFailed, detail: others.isEmpty ? nil : others)
        }
        await refresh()
        return isEjected
    }

    /// 统一的备份完成处理入口：BackupMonitor 通知路径与 refresh() 边沿兜底路径共用。
    /// 由 `BackupCompletionPolicy` 决策，并以 `backupCompletionHandled` 保证同一次备份至多处理一次。
    private func handleBackupFinished(
        path: String,
        isRunning: Bool,
        wasBackupRunningBeforeUpdate: Bool,
        source: BackupCompletionPolicy.Source
    ) async {
        let state = BackupCompletionPolicy.makeState(
            wasBackupRunningBeforeUpdate: wasBackupRunningBeforeUpdate,
            isRunning: isRunning,
            wasHandled: backupCompletionHandled,
            isDisabled: Settings.isDisabled,
            keepMountedAfterBackup: Settings.keepMountedAfterBackup,
            hasDestination: destination != nil,
            hasMountedVolume: currentVolume?.isMounted == true
        )
        let action = BackupCompletionPolicy.decide(source: source, state: state, path: path)
        switch action {
        case .none:
            return
        case .keepMounted(let keptPath):
            // 置位后再刷新/通知，避免后续路径重复处理。
            backupCompletionHandled = true
            // v1.4.0：备份已处理，本次挂载会话不再重复触发挂载备份（keepMounted 也不循环）。
            mountBackupSession.markHandled()
            await refresh()
            Logger.app.notice("Backup finished; keeping \(keptPath, privacy: .public) mounted")
            notifyBackupFinished(keptMounted: true)
        case .eject(let ejectPath):
            backupCompletionHandled = true
            mountBackupSession.markHandled()
            if source == .runningEdge {
                Logger.app.notice("Backup ended without notification; running-edge fallback for \(ejectPath, privacy: .public)")
            }
            let ejected = await eject(ejectPath)
            if ejected {
                notifyBackupFinished(keptMounted: false)
            }
        }
    }

    private func notifyBackupFinished(keptMounted: Bool) {
        guard !isRunningTests, Settings.notificationsEnabled, !backupFinishedNotified else { return }
        backupFinishedNotified = true
        let name = destination?.name ?? L10n.current.backupVolumeFallbackName
        let text = L10n.current.backupFinishedNotification(destinationName: name, keptMounted: keptMounted)
        notificationService()?.post(
            id: "backup-finished",
            title: text.title,
            body: text.body,
            userInfo: ["open": "selfcheck"]
        )
    }

    @discardableResult
    private func startBackup(isAutomatic: Bool) async -> Bool {
        guard let destination, diskStatus.canStartBackup else { return false }
        // v1.3.6：标记本应用发起的备份流程，期间嵌套 refresh() 观察到的挂载是自挂载，不算外部挂载边沿。
        backupFlow.enter()
        defer { backupFlow.leave() }
        let needsMount = diskStatus == .ejected
        backupRequestDate = .now
        await refresh()
        if needsMount {
            guard let uuid = Settings.volumeUUIDs[destination.id], !uuid.isEmpty else {
                Logger.app.error("Couldn't mount \(destination.name, privacy: .public) before backing up")
                backupRequestDate = nil
                recordFailure(.volumeUUIDUnknown)
                await refresh()
                return false
            }
            if let failure = await Disk.mountResult(uuid) {
                Logger.app.error("Couldn't mount \(destination.name, privacy: .public) before backing up")
                backupRequestDate = nil
                recordFailure(failure.failureCode)
                let volumeName = (await Disk.info(for: uuid))?.volumeName ?? currentVolume?.volumeName
                await refresh()
                if failure == .keychainEntryMissing || failure == .keychainEntryUnreadable {
                    presentPassphraseWindow(pending: PendingUnlock(
                        destinationID: destination.id,
                        volumeUUID: uuid,
                        volumeName: volumeName,
                        action: .backup
                    ))
                }
                return false
            }
            // 挂载成功后卷状态已变化，强制下一次刷新重新查询附加目的地。
            lastOtherQueryKey = nil
            clearFailure()
        }
        Logger.app.notice("Starting backup to \(destination.name, privacy: .public)")
        didFailToEject = false
        let started = await TimeMachine.startBackup(isAutomatic: isAutomatic)
        if started {
            // v1.4.0：本次挂载会话已触发备份，不再重复触发挂载边沿备份。
            mountBackupSession.markHandled()
        } else {
            recordFailure(.backupStartFailed)
        }
        await refresh()
        return started
    }

    /// v1.3.6：挂载边沿或定时轮询到点时立即强制发起备份（不带 `--auto`）。
    /// 已卸载时先挂载，已挂载时直接启动；同一间隔内由 `scheduledBackupAttemptDate` 限流。
    /// 为便于事后用 `log show` 追踪，这一路径保留 notice 级别日志。
    private func startScheduledBackupIfDue(trigger: ScheduledBackupPolicy.Trigger) async {
        let triggerName = trigger.logName
        guard !Settings.isDisabled else {
            Logger.app.notice("Scheduled backup check (\(triggerName, privacy: .public)) skipped: disabled")
            return
        }
        // 覆盖整个定时路径（含 60s 兜底卸载）：期间的嵌套 refresh 不把自挂载/启动态当外部边沿。
        backupFlow.enter()
        defer { backupFlow.leave() }
        await refresh()
        // 备份中、启动中、未连接、无目的地均跳过；已挂载与已卸载（含卸载失败）都允许到点主动发起
        guard let destination, ScheduledBackupPolicy.canCheckSchedule(diskStatus) else {
            Logger.app.notice("Scheduled backup check (\(triggerName, privacy: .public)) skipped: disk status is \(String(describing: self.diskStatus), privacy: .public)")
            return
        }
        let schedule = TimeMachine.schedule(for: destination.id)
        let lastBackup = schedule.lastBackupDate?.description ?? "unknown"
        let lastAttempt = scheduledBackupAttemptDate?.description ?? "none"
        if trigger == .mount {
            // v1.4.0：同一挂载会话只触发一次（已由档期/备份处理过则跳过）。
            guard mountBackupSession.isPending else {
                Logger.app.notice("Scheduled backup check (mount) skipped: mount session already handled")
                return
            }
        }
        let isDue: Bool
        switch trigger {
        case .mount:
            // v1.4.0：每次外部挂载都备份——系统自动备份开启、会话未处理、距上次备份/尝试 ≥ 10 分钟。
            isDue = ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule,
                at: .now,
                lastAttempt: scheduledBackupAttemptDate
            )
        case .launch, .timer, .wake:
            // 原有 24h 到点定时检查作为兜底。
            isDue = ScheduledBackupPolicy.isDue(
                schedule: schedule,
                at: .now,
                lastAttempt: scheduledBackupAttemptDate
            )
        }
        guard isDue else {
            Logger.app.notice("Scheduled backup check (\(triggerName, privacy: .public)): not due (automatic: \(schedule.isAutomatic), interval: \(schedule.interval)s, debounce: \(Int(ScheduledBackupPolicy.mountBackupDebounce))s, last backup: \(lastBackup, privacy: .public), last attempt: \(lastAttempt, privacy: .public))")
            return
        }
        Logger.app.notice("Scheduled backup check (\(triggerName, privacy: .public)): due (interval: \(schedule.interval)s, last backup: \(lastBackup, privacy: .public), last attempt: \(lastAttempt, privacy: .public))")
        scheduledBackupAttemptDate = .now
        // v1.4.0：已触发备份，标记本次挂载会话已处理。
        mountBackupSession.markHandled()
        let mode = ScheduledBackupPolicy.startMode(for: trigger)
        await startBackup(isAutomatic: ScheduledBackupPolicy.usesAutomaticFlag(mode))
        Logger.app.notice("Scheduled backup requested (mode: \(mode == .forced ? "forced" : "auto", privacy: .public)). Disk status is \(String(describing: self.diskStatus), privacy: .public)")
        // 强制启动若仍未能进入 backupd，等待同样时长后若仍空闲则重新卸载，避免盘一直挂着
        try? await Task.sleep(for: .seconds(Self.backupStartTimeout))
        await refresh()
        guard diskStatus == .connected, let mountPoint = self.destination?.mountPoint else {
            Logger.app.notice("Scheduled backup started or disk is no longer idle. Disk status is \(String(describing: self.diskStatus), privacy: .public)")
            return
        }
        if Settings.keepMountedAfterBackup {
            recordFailure(.backupNotStarted)
            Logger.app.notice("Scheduled backup didn't start. Keeping \(mountPoint, privacy: .public) mounted (keep mounted after backup is on).")
            return
        }
        Logger.app.notice("Scheduled backup didn't start. Ejecting \(mountPoint, privacy: .public) again.")
        let ejected = await eject(mountPoint)
        if ejected {
            // 卸载成功会清除失败记录，这里重新记录「备份未开始」以便用户看到原因
            recordFailure(.backupNotStarted)
        }
        Logger.app.notice("Re-eject finished. Disk status is \(String(describing: self.diskStatus), privacy: .public)")
    }

    // MARK: - 手动解锁 / 密码补录

    private func unlockCurrentVolume() async {
        // 手动解锁只挂载、不启动备份；抬高深度以覆盖末尾 refresh()，避免自挂载被当成外部挂载边沿。
        backupFlow.enter()
        defer { backupFlow.leave() }
        guard let destination else { return }
        guard let uuid = Settings.volumeUUIDs[destination.id], !uuid.isEmpty else {
            recordFailure(.volumeUUIDUnknown)
            return
        }
        let volumeName = currentVolume?.volumeName ?? destination.name
        await performUnlock(
            uuid: uuid,
            destinationID: destination.id,
            volumeName: volumeName,
            pendingAction: .unlockOnly,
            presentPassphraseOnMissing: true
        )
        await refresh()
    }

    /// 通用的解锁并挂载入口：失败记录对应原因；钥匙串缺密码/不可读时可打开补录窗口。
    @discardableResult
    private func performUnlock(
        uuid: String,
        destinationID: String,
        volumeName: String?,
        pendingAction: PendingUnlock.Action,
        presentPassphraseOnMissing: Bool
    ) async -> Bool {
        // 所有显式解锁挂载（手动解锁、进入 Time Machine、其他备份卷）都经此入口；
        // 覆盖 diskutil mount 及调用方后续 refresh()，使其不被误判为外部盘挂载边沿。
        // 外部盘物理插入不经过本方法，因此不会受影响。
        backupFlow.enter()
        defer { backupFlow.leave() }
        if let failure = await Disk.mountResult(uuid) {
            recordFailure(failure.failureCode)
            if presentPassphraseOnMissing, failure == .keychainEntryMissing || failure == .keychainEntryUnreadable {
                presentPassphraseWindow(pending: PendingUnlock(
                    destinationID: destinationID,
                    volumeUUID: uuid,
                    volumeName: volumeName,
                    action: pendingAction
                ))
            }
            return false
        }
        // 挂载/解锁成功后卷状态已变化，强制下一次刷新重新查询附加目的地。
        lastOtherQueryKey = nil
        clearFailure()
        return true
    }

    private func presentPassphraseWindow(pending: PendingUnlock) {
        guard !isRunningTests else { return }
        pendingUnlock = pending
        let controller = passphraseController ?? PassphraseWindowController()
        controller.onSubmit = { [weak self] passphrase in
            guard let self else { return .failed }
            return await self.submitPassphrase(passphrase)
        }
        controller.onCancel = { [weak self] in
            self?.pendingUnlock = nil
        }
        passphraseController = controller
        controller.show(pending: pending)
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// 校验并保存补录的口令。口令只以字节形式在内存中流转，绝不写日志。
    private func submitPassphrase(_ passphrase: String) async -> PassphraseSubmitResult {
        // 口令补录解锁成功后会挂载卷并 refresh()，同样属于应用发起的挂载而非外部插入。
        backupFlow.enter()
        defer { backupFlow.leave() }
        guard let pending = pendingUnlock else { return .failed }
        guard let passphraseData = passphrase.data(using: .utf8), !passphraseData.isEmpty else {
            return .incorrect
        }
        let outcome = await Disk.unlockWithPassphrase(pending.volumeUUID, passphrase: passphraseData)
        switch outcome {
        case .success:
            let saved = await passphraseWriter.save(
                passphrase: passphraseData,
                volumeUUID: pending.volumeUUID,
                volumeName: pending.volumeName
            )
            clearFailure()
            if saved {
                AppLogger.notice("Passphrase saved to keychain after unlock")
            } else {
                AppLogger.error("Unlocked the volume but couldn't save the passphrase to keychain")
                recordFailure(.keychainSaveFailed)
            }
            pendingUnlock = nil
            // 解锁成功后卷状态已变化，强制下一次刷新重新查询附加目的地。
            lastOtherQueryKey = nil
            await refresh()
            // 补录成功后按上下文继续：仅解锁 / 立即备份 / 进入 Time Machine。
            await EnterTimeMachine.performFollowUp(
                pending.followUp,
                open: { [weak self] in self?.timeMachineOpener() },
                startBackup: { [weak self] in await self?.startBackup(isAutomatic: false) }
            )
            return saved ? .success : .saveFailed
        case .incorrect:
            AppLogger.notice("Passphrase unlock failed: incorrect passphrase")
            return .incorrect
        case .permissionDenied:
            recordFailure(.sandboxDenied)
            updateFullDiskAccess(promptIfNeeded: false)
            showPermissionWindow(showsLater: false)
            return .permissionDenied
        case .failed:
            AppLogger.error("Passphrase unlock failed")
            recordFailure(.unlockFailed)
            return .failed
        }
    }

    private func showPassphraseWindowForCurrentVolume() {
        guard !isRunningTests, let destination else { return }
        Task { [weak self] in
            guard let self else { return }
            guard let uuid = Settings.volumeUUIDs[destination.id], !uuid.isEmpty else {
                recordFailure(.volumeUUIDUnknown)
                return
            }
            let info = await Disk.info(for: uuid)
            presentPassphraseWindow(pending: PendingUnlock(
                destinationID: destination.id,
                volumeUUID: uuid,
                volumeName: info?.volumeName ?? currentVolume?.volumeName,
                action: .unlockOnly
            ))
        }
    }

    // MARK: - 自检

    @objc private func showSelfCheck(_ sender: Any?) {
        guard !isRunningTests else { return }
        let controller = selfCheckController ?? SelfCheckWindowController()
        controller.onRerun = { [weak self] in
            self?.runSelfCheckAndPresent()
        }
        controller.onEnterPassphrase = { [weak self] in
            self?.showPassphraseWindowForCurrentVolume()
        }
        selfCheckController = controller
        controller.presentChecking()
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        runSelfCheckAndPresent()
    }

    private func runSelfCheckAndPresent() {
        guard let controller = selfCheckController else { return }
        controller.setRunning(true)
        Task { [weak self] in
            guard let self else { return }
            await refresh()
            let dependencies = SelfCheckDependencies.live(isBackupInProgress: { [weak self] in
                await MainActor.run {
                    self?.diskStatus.isBackupInProgress ?? false
                }
            })
            let report = await SelfCheck.run(dependencies: dependencies)
            controller.show(report: report)
        }
    }

    // MARK: - 失败引导

    @objc private func showFailureGuide(_ sender: Any?) {
        guard !isRunningTests else { return }
        guard let failure = lastFailure else { return }
        let controller = failureController ?? FailureGuideWindowController()
        controller.onPrimaryAction = { [weak self] action in
            self?.handleFailurePrimaryAction(action)
        }
        failureController = controller
        controller.show(failure: failure)
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func handleFailurePrimaryAction(_ action: FailurePrimaryAction) {
        switch action {
        case .none:
            break
        case .openFDA:
            openFullDiskAccessSettings()
        case .enterPassphrase:
            showPassphraseWindowForCurrentVolume()
        case .runSelfCheck:
            showSelfCheck(nil)
        }
    }

    // MARK: - 诊断信息 / 更新检查

    private func makeDiagnosticsReport() -> String {
        let schedule = currentSchedule ?? destination.map { TimeMachine.schedule(for: $0.id) }
        var input = DiagnosticsReport.Input()
        input.appName = appName
        input.version = appVersion
        input.build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        input.osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        input.bundleID = Bundle.main.bundleIdentifier ?? ""
        input.language = AppLanguage.stored().rawValue
        input.isDisabled = Settings.isDisabled
        input.keepMountedAfterBackup = Settings.keepMountedAfterBackup
        input.launchAtLogin = Settings.isLaunchAtLoginEnabled
        input.notificationsEnabled = Settings.notificationsEnabled
        input.fda = fullDiskAccessStatus
        input.destinationsCount = allDestinations.isEmpty ? (destination == nil ? 0 : 1) : allDestinations.count
        input.activeDestinationName = destination?.name
        input.diskStatus = diskStatus.diagnosticName
        input.volumeEncrypted = currentVolume.map { $0.fileVault == true || $0.encryption == true }
        input.volumeLocked = currentVolume.map { $0.locked == true }
        input.volumeMounted = currentVolume.map { $0.isMounted }
        input.latestBackup = schedule?.lastBackupDate
        input.staleDays = staleDays
        input.lastFailure = lastFailure
        input.notificationAuthorization = notificationAuthorizationState
        input.logs = AppLogger.recentMessages()
        return DiagnosticsReport.make(input)
    }

    @objc private func copyDiagnostics(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            // 复制前先刷新一次，避免用户在 FDA 授权后尚未触发 refresh/激活回调时
            // 读到启动初始值（fullDiskAccessStatus=unknown、allDestinations=空）。
            updateFullDiskAccess(promptIfNeeded: false)
            await refresh()
            let report = makeDiagnosticsReport()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            aboutController?.showDiagnosticsCopied()
            AppLogger.notice("Diagnostics copied to clipboard")
        }
    }

    private func scheduleUpdateCheckOnLaunch() {
        guard !isRunningTests, Settings.checkForUpdatesOnLaunch else { return }
        launchUpdateTask?.cancel()
        launchUpdateTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self?.checkForUpdates(manual: false)
        }
    }

    private func checkForUpdates(manual: Bool) async {
        guard !isRunningTests, !isCheckingUpdate else { return }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        let l10n = L10n.current
        let versionString = appVersion.isEmpty ? "0.0.0" : appVersion
        let current = SemanticVersion(versionString) ?? SemanticVersion(major: 0, minor: 0, patch: 0)
        var retriesDone = 0
        while !Task.isCancelled {
            let result = await UpdateChecker.check(current: current)
            switch result {
            case .updateAvailable(let latest, let url):
                availableUpdateVersion = latest
                availableUpdateURL = url
                applyLocalization()
                if manual {
                    presentAlert(
                        title: l10n.updateAlertTitle(version: latest.description),
                        message: l10n.updateAlertMessage(notes: nil),
                        primaryTitle: l10n.openReleasePage,
                        primaryAction: { NSWorkspace.shared.open(url) }
                    )
                } else if Settings.notificationsEnabled {
                    notificationService()?.post(
                        id: "update-available",
                        title: l10n.updateAvailableNotificationTitle,
                        body: l10n.updateAvailableNotificationBody(version: latest.description),
                        userInfo: ["open": "update"]
                    )
                }
                return
            case .upToDate(let version):
                if manual {
                    presentAlert(
                        title: l10n.upToDateAlertTitle,
                        message: l10n.updateUpToDateMessage(version: version.description)
                    )
                }
                return
            case .failed(let message):
                AppLogger.error("Update check failed: \(message)")
                if manual {
                    presentAlert(
                        title: l10n.updateFailedAlertTitle,
                        message: l10n.updateFailedMessage(reason: message)
                    )
                    return
                }
                // v1.4.0：自动检查失败最多重试 1 次（延迟 10 秒）；重试仍失败则静默记日志。
                guard UpdateRetryPolicy.shouldRetry(manual: manual, retriesAlreadyDone: retriesDone) else {
                    return
                }
                retriesDone += 1
                AppLogger.notice("Retrying update check in \(Int(UpdateRetryPolicy.retryDelaySeconds))s (retry \(retriesDone))")
                do {
                    try await Task.sleep(for: UpdateRetryPolicy.retryDelay)
                } catch {
                    // launchUpdateTask 取消时中断重试
                    return
                }
            }
        }
    }

    private func presentAlert(
        title: String,
        message: String,
        primaryTitle: String? = nil,
        primaryAction: (() -> Void)? = nil
    ) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let primaryTitle {
            alert.addButton(withTitle: primaryTitle)
            alert.addButton(withTitle: L10n.current.cancel)
        } else {
            alert.addButton(withTitle: L10n.current.okButton)
        }
        let response = alert.runModal()
        if response == .alertFirstButtonReturn, let primaryAction {
            primaryAction()
        }
    }

    // MARK: - 备份期间防睡眠

    private func updateBackupActivity() {
        guard !isRunningTests else { return }
        if diskStatus.isBackupInProgress {
            if backupActivity == nil {
                backupActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleSystemSleepDisabled, .userInitiated],
                    reason: "Time Machine backup in progress"
                )
                AppLogger.notice("Preventing idle sleep during backup")
            }
        } else {
            endBackupActivity()
        }
    }

    private func endBackupActivity() {
        guard let backupActivity else { return }
        ProcessInfo.processInfo.endActivity(backupActivity)
        self.backupActivity = nil
        AppLogger.notice("Ended backup sleep-prevention activity")
    }

    // MARK: - 备份超期

    private func checkStaleBackup(now: Date = .now) async {
        guard !isRunningTests, Settings.notificationsEnabled else { return }
        guard !diskStatus.isBackupInProgress, let days = staleDays else { return }
        if let last = Settings.lastStaleNotificationDate, now.timeIntervalSince(last) < 24 * 3600 {
            return
        }
        Settings.lastStaleNotificationDate = now
        let name = destination?.name ?? L10n.current.backupVolumeFallbackName
        let text = L10n.current.staleBackupNotification(days: days, destinationName: name)
        notificationService()?.post(
            id: "stale-backup",
            title: text.title,
            body: text.body,
            userInfo: ["open": "selfcheck"]
        )
        AppLogger.notice("Sent stale backup notification (\(days) day(s))")
    }

    // MARK: - 快捷指令（App Intents）

    func intentBackUpNow() async -> String {
        let l10n = L10n.current
        await refresh()
        guard destination != nil else {
            return l10n.intentNoDestination
        }
        guard diskStatus.canStartBackup else {
            return l10n.intentCannotBackupNow(status: diskStatus.statusText())
        }
        let started = await startBackup(isAutomatic: false)
        if started {
            return l10n.intentBackupStarted
        }
        let reason = lastFailure.map { l10n.failureMenuTitle(code: $0.code, detail: $0.detail) }
            ?? l10n.failureMenuTitle(code: .backupStartFailed)
        return l10n.intentBackupFailed(reason: reason)
    }

    func intentUnlockBackupVolume() async -> String {
        let l10n = L10n.current
        await refresh()
        guard let destination else {
            return l10n.intentNoDestination
        }
        guard let uuid = Settings.volumeUUIDs[destination.id], !uuid.isEmpty else {
            recordFailure(.volumeUUIDUnknown)
            return l10n.intentUnlockFailed(reason: l10n.failureMenuTitle(code: .volumeUUIDUnknown))
        }
        let unlocked = await performUnlock(
            uuid: uuid,
            destinationID: destination.id,
            volumeName: currentVolume?.volumeName ?? destination.name,
            pendingAction: .unlockOnly,
            presentPassphraseOnMissing: false
        )
        await refresh()
        if unlocked {
            return l10n.intentUnlocked
        }
        let reason = lastFailure.map { l10n.failureMenuTitle(code: $0.code, detail: $0.detail) }
            ?? l10n.failureMenuTitle(code: .unlockFailed)
        return l10n.intentUnlockFailed(reason: reason)
    }

    func intentEjectBackupVolume() async -> String {
        let l10n = L10n.current
        await refresh()
        guard let destination else {
            return l10n.intentNoDestination
        }
        let mountedPath = currentVolume?.isMounted == true ? currentVolume?.mountPoint : nil
        guard let path = mountedPath ?? destination.mountPoint, !path.isEmpty else {
            return l10n.intentNothingToEject
        }
        let ejected = await eject(path)
        if ejected {
            return l10n.intentEjectSucceeded
        }
        let reason = lastFailure.map { l10n.failureMenuTitle(code: $0.code, detail: $0.detail) }
            ?? l10n.failureMenuTitle(code: .ejectFailed)
        return l10n.intentEjectFailed(reason: reason)
    }

    func intentStatusSummary() async -> String {
        await refresh()
        let l10n = L10n.current
        guard let destination else {
            return l10n.intentNoDestination
        }
        var lines = [diskStatus.title(destinationName: destination.name)]
        if let latest = TimeMachine.schedule(for: destination.id).lastBackupDate {
            lines.append(l10n.latestBackup(date: latest))
        }
        if let failure = lastFailure {
            lines.append(l10n.failureMenuTitle(code: failure.code, detail: failure.detail))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 完全磁盘访问权限

    /// 监听应用重新激活与沙箱拒绝通知，用于即时更新权限状态。
    private func observePermissionEvents() {
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                updateFullDiskAccess(promptIfNeeded: false)
                // 从系统设置打开/关闭通知后返回应用，同步刷新通知授权状态。
                refreshNotificationAuthorizationState()
            }
        }
        permissionDeniedObserver = NotificationCenter.default.addObserver(
            forName: .fullDiskAccessDeniedBySystem,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                updateFullDiskAccess(promptIfNeeded: true)
            }
        }
    }

    /// 启动时检查一次；未授权且未勾选「不再自动提示」时弹出引导窗口。
    private func checkFullDiskAccessOnLaunch() {
        // 单元测试以本 app 为宿主运行，避免弹窗干扰测试
        guard !isRunningTests else { return }
        updateFullDiskAccess(promptIfNeeded: true)
    }

    private func updateFullDiskAccess(promptIfNeeded: Bool) {
        let status = FullDiskAccess.status()
        if status != fullDiskAccessStatus {
            AppLogger.notice("Full disk access status changed to \(status.logName)")
        }
        fullDiskAccessStatus = status
        // 同步给返回监听，避免下一次轮询把同一变化重复上报
        permissionReturnWatcher?.record(status: status)
        // 同步「关于」窗口中的权限状态展示
        aboutController?.update(status: status)
        permissionController?.update(status: status, showsLater: permissionWindowShowsLater)
        // 授权恢复后清除因沙箱被拒导致的失败提示
        if status == .granted, lastFailure?.code == .sandboxDenied {
            clearFailure()
        }
        guard promptIfNeeded, status == .denied, !Settings.suppressFullDiskAccessPrompt else { return }
        showPermissionWindow(showsLater: true)
    }

    // MARK: - 系统通知授权状态（v1.4.0）

    /// 异步查询系统通知授权状态并更新「关于」窗口与诊断信息；不阻塞主线程 UI 或测试。
    /// - Parameter presentAlertIfDenied: 为 true 且查询结果为 denied 时，弹出提示并提供「打开通知设置」。
    private func refreshNotificationAuthorizationState(presentAlertIfDenied: Bool = false) {
        guard !isRunningTests else { return }
        Task { [weak self] in
            guard let self else { return }
            let state = await self.notificationService()?.fetchAuthorizationState() ?? .unknown
            self.notificationAuthorizationState = state
            self.aboutController?.updateNotifications(state)
            if presentAlertIfDenied, state == .denied {
                self.presentNotificationDeniedAlert()
            }
        }
    }

    /// 系统通知被拒时的提示：说明原因并提供「打开通知设置」按钮。
    private func presentNotificationDeniedAlert() {
        guard !isRunningTests else { return }
        let l10n = L10n.current
        presentAlert(
            title: l10n.notificationDeniedAlertTitle,
            message: l10n.notificationDeniedAlertMessage(appName: appName),
            primaryTitle: l10n.openNotificationSettings,
            primaryAction: { [weak self] in
                self?.openNotificationSettings()
            }
        )
    }

    /// 打开「系统设置 → 通知」，新系统优先，旧系统回退。
    private func openNotificationSettings() {
        for string in NotificationSettingsLink.urls {
            guard let url = URL(string: string) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }
        AppLogger.error("Couldn't open System Settings for Notifications")
    }

    /// 打开权限引导窗口；`showsLater` 为 true 表示启动自动弹出（第三个按钮显示「稍后」）。
    private func showPermissionWindow(showsLater: Bool) {
        let controller = permissionController ?? PermissionWindowController()
        controller.onOpenSettings = { [weak self] in
            self?.openFullDiskAccessSettings()
        }
        controller.onRecheck = { [weak self] in
            guard let self else { return }
            updateFullDiskAccess(promptIfNeeded: false)
        }
        controller.onClose = { [weak self] in
            // 窗口关闭后停止返回监听与轮询，避免泄漏与空转
            self?.permissionReturnWatcher?.stop()
        }
        permissionController = controller
        permissionWindowShowsLater = showsLater
        controller.update(status: fullDiskAccessStatus, showsLater: showsLater)
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// 直达「系统设置 → 隐私与安全性 → 完全磁盘访问权限」。
    private func openFullDiskAccessSettings() {
        for string in SystemSettingsLink.fullDiskAccessURLs {
            guard let url = URL(string: string) else { continue }
            if NSWorkspace.shared.open(url) {
                // 系统设置可能已在运行：退出或仅关闭窗口后，应用与权限引导窗口需要自动回到前台并刷新状态
                startWatchingForPermissionReturn()
                return
            }
        }
        AppLogger.error("Couldn't open System Settings for Full Disk Access")
    }

    /// 开始监听系统设置退出（通知）与权限状态变化（轮询兜底）。
    /// 应用是 LSUIElement 菜单栏程序，系统设置关闭后不会自动激活本应用，
    /// 因此不能只依赖 `didBecomeActive`。
    private func startWatchingForPermissionReturn() {
        let watcher = permissionReturnWatcher ?? PermissionReturnWatcher(
            statusProvider: { FullDiskAccess.status() },
            onRefresh: { [weak self] in
                self?.updateFullDiskAccess(promptIfNeeded: false)
            },
            onReturnToForeground: { [weak self] in
                self?.bringPermissionFlowToFront()
            }
        )
        permissionReturnWatcher = watcher
        // 重复点击「打开系统设置」时复用同一监听与轮询，不重复注册
        watcher.startWatching(initialStatus: fullDiskAccessStatus)
    }

    /// 把应用与权限引导窗口带回前台（`makeKeyAndOrderFront` 仅在引导窗口存在时调用）。
    private func bringPermissionFlowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        permissionController?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - 菜单动作

    @objc private func toggleDisable(_ sender: NSMenuItem) {
        Settings.isDisabled.toggle()
        Settings.isDisabled ? stop() : start()
        sender.state = Settings.isDisabled ? .on : .off
    }

    @objc private func toggleKeepMounted(_ sender: NSMenuItem) {
        Settings.keepMountedAfterBackup.toggle()
        sender.state = Settings.keepMountedAfterBackup ? .on : .off
    }

    @objc private func backUpNow(_ sender: NSMenuItem) {
        Task { [weak self] in
            guard let self else { return }
            await startBackup(isAutomatic: false)
        }
    }

    /// 进入 Time Machine 浏览界面（时间轴 + 恢复文件）。
    @objc private func enterTimeMachine(_ sender: NSMenuItem) {
        Task { [weak self] in
            await self?.enterTimeMachineFlow()
        }
    }

    /// 「进入时间机器」入口判定所需的当前状态快照。
    private var enterTimeMachineContext: EnterTimeMachine.Context {
        EnterTimeMachine.Context(
            destination: destination,
            volume: currentVolume,
            diskStatus: diskStatus,
            volumeUUID: destination.flatMap { Settings.volumeUUIDs[$0.id] }
        )
    }

    /// 进入 Time Machine 浏览界面：备份卷已挂载时直接进入；已卸载但可识别时先解锁/挂载，成功后再进入。
    /// 实测备份卷未挂载时 Time Machine.app 不显示界面（进程随即退出），所以必须先确保挂载。
    private func enterTimeMachineFlow() async {
        // 覆盖解锁挂载与解锁闭包内的 refresh()；仅打开浏览界面不应触发定时/挂载备份。
        backupFlow.enter()
        defer { backupFlow.leave() }
        let plan = EnterTimeMachine.plan(enterTimeMachineContext)
        let outcome = await EnterTimeMachine.perform(
            plan: plan,
            open: { [weak self] in self?.timeMachineOpener() },
            unlock: { [weak self] uuid, destinationID in
                guard let self else { return false }
                let volumeName = self.currentVolume?.volumeName ?? self.destination?.name
                // 复用既有解锁/挂载流程：失败时记录原因，钥匙串缺密码/不可读时弹出补录窗口
                let mounted = await self.performUnlock(
                    uuid: uuid,
                    destinationID: destinationID,
                    volumeName: volumeName,
                    pendingAction: .enterTimeMachine,
                    presentPassphraseOnMissing: true
                )
                await self.refresh()
                return mounted
            }
        )
        // 只记录路径与结果，不含卷密码或钥匙串内容
        switch outcome {
        case .unavailable:
            Logger.app.notice("Enter Time Machine skipped: no usable backup volume")
        case .opened:
            Logger.app.notice("Entered Time Machine browser")
        case .notOpened:
            Logger.app.notice("Enter Time Machine skipped: backup volume wasn't mounted")
        }
    }

    /// 通过 `NSWorkspace` 打开系统 Time Machine 浏览界面（时间轴 + 恢复文件）。
    @MainActor
    static func openTimeMachineApp() {
        let url = URL(fileURLWithPath: EnterTimeMachine.appPath)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                AppLogger.error("Couldn't open Time Machine: \(error.localizedDescription)")
            } else {
                AppLogger.notice("Opened Time Machine browser")
            }
        }
    }

    /// 手动解锁并挂载加密卷，不启动备份。
    @objc private func unlockVolume(_ sender: NSMenuItem) {
        Task { [weak self] in
            await self?.unlockCurrentVolume()
        }
    }

    @objc private func showPassphraseWindow(_ sender: NSMenuItem) {
        showPassphraseWindowForCurrentVolume()
    }

    @objc private func ejectNow(_ sender: NSMenuItem) {
        Task { [weak self] in
            await self?.ejectCurrentVolume()
        }
    }

    private func ejectCurrentVolume() async {
        let mountedPath = currentVolume?.isMounted == true ? currentVolume?.mountPoint : nil
        guard let path = mountedPath ?? destination?.mountPoint, !path.isEmpty else { return }
        await eject(path)
    }

    @objc private func unlockOtherDestination(_ sender: NSMenuItem) {
        guard let destinationID = sender.representedObject as? String,
              let uuid = Settings.volumeUUIDs[destinationID], !uuid.isEmpty else {
            return
        }
        let volumeName = otherSnapshots.first(where: { $0.destination.id == destinationID })?.volume?.volumeName
        Task { [weak self] in
            guard let self else { return }
            // 覆盖 performUnlock 与其后的 refresh()，避免手动解锁其它备份卷触发挂载边沿检查。
            backupFlow.enter()
            defer { backupFlow.leave() }
            await performUnlock(
                uuid: uuid,
                destinationID: destinationID,
                volumeName: volumeName,
                pendingAction: .unlockOnly,
                presentPassphraseOnMissing: true
            )
            await refresh()
        }
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        Settings.isLaunchAtLoginEnabled.toggle()
        sender.state = Settings.isLaunchAtLoginEnabled ? .on : .off
    }

    @objc private func toggleNotifications(_ sender: NSMenuItem) {
        Settings.notificationsEnabled.toggle()
        sender.state = Settings.notificationsEnabled ? .on : .off
        guard Settings.notificationsEnabled else { return }
        notificationService()?.requestAuthorizationIfNeeded()
        // v1.4.0：系统授权为 denied 时提示用户到系统设置开启（仅切换为开时提示，不每次启动弹窗）。
        refreshNotificationAuthorizationState(presentAlertIfDenied: true)
    }

    @objc private func toggleCheckUpdatesOnLaunch(_ sender: NSMenuItem) {
        Settings.checkForUpdatesOnLaunch.toggle()
        sender.state = Settings.checkForUpdatesOnLaunch ? .on : .off
        if Settings.checkForUpdatesOnLaunch {
            scheduleUpdateCheckOnLaunch()
        } else {
            launchUpdateTask?.cancel()
            launchUpdateTask = nil
        }
    }

    @objc private func checkForUpdatesAction(_ sender: NSMenuItem) {
        Task { [weak self] in
            await self?.checkForUpdates(manual: true)
        }
    }

    /// 切换界面语言：写入偏好后立即刷新菜单、状态文案与各已打开窗口。
    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String, let language = AppLanguage(rawValue: rawValue) else {
            return
        }
        Settings.appLanguage = language
        applyLocalization()
        applyStatusTitles()
        permissionController?.updateLocalization()
        failureController?.updateLocalization()
        selfCheckController?.updateLocalization()
        passphraseController?.updateLocalization()
        // 日期等本地化文案由 refresh 再确认一次
        Task { [weak self] in
            guard let self else { return }
            await refresh()
        }
    }

    /// 打开「关于」主窗口：权限检查、运行自检、复制诊断信息与项目主页均收归于此。
    @objc private func showAbout(_ sender: Any?) {
        guard !isRunningTests else { return }
        let controller = aboutController ?? AboutWindowController()
        controller.onPermissions = { [weak self] in
            self?.showPermissions(nil)
        }
        controller.onSelfCheck = { [weak self] in
            self?.showSelfCheck(nil)
        }
        controller.onCopyDiagnostics = { [weak self] in
            self?.copyDiagnostics(nil)
        }
        controller.onOpenGitHub = { [weak self] in
            self?.openGitHub(nil)
        }
        controller.onOpenNotificationSettings = { [weak self] in
            self?.openNotificationSettings()
        }
        controller.onClose = { [weak self] in
            self?.aboutController = nil
        }
        aboutController = controller
        controller.update(status: fullDiskAccessStatus)
        controller.updateNotifications(notificationAuthorizationState)
        controller.refreshLocalization()
        refreshNotificationAuthorizationState()
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func showPermissions(_ sender: Any?) {
        updateFullDiskAccess(promptIfNeeded: false)
        showPermissionWindow(showsLater: false)
    }

    @objc private func openGitHub(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://github.com/blueanima/TimeMachineEjector-Encrypted")!)
    }

    @objc private func quit(_ sender: NSMenuItem) {
        NSApplication.shared.terminate(self)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menuRefreshTask?.cancel()
        menuRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await refresh()
                // 备份中保持 1s 刷新以实时更新进度；静止态降为 3s，减少 fork 次数。
                let interval = MenuPollingInterval.interval(isBackupInProgress: self.diskStatus.isBackupInProgress)
                try? await Task.sleep(for: interval)
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        menuRefreshTask?.cancel()
        menuRefreshTask = nil
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(AppDelegate.backUpNow(_:)):
            return diskStatus.canStartBackup
        case #selector(AppDelegate.enterTimeMachine(_:)):
            // 已挂载（含卸载失败、备份中）可直接进入；已卸载但记录过卷 UUID 时可先解锁/挂载再进入；
            // 无备份目的地、未连接、或缺少卷 UUID 时禁用。判定集中在 EnterTimeMachine.plan，
            // 与点击后的行为保持同一套语义。
            return EnterTimeMachine.isEnabled(enterTimeMachineContext)
        // 三项手动兜底项：显隐与可用性同一判定（隐藏的条目必然不可用）
        case #selector(AppDelegate.unlockVolume(_:)):
            return manualActionAvailability.isAvailable(.unlock)
        case #selector(AppDelegate.showPassphraseWindow(_:)):
            return manualActionAvailability.isAvailable(.enterPassphrase)
        case #selector(AppDelegate.ejectNow(_:)):
            return manualActionAvailability.isAvailable(.ejectNow)
        case #selector(AppDelegate.unlockOtherDestination(_:)):
            guard let destinationID = menuItem.representedObject as? String,
                  let snapshot = otherSnapshots.first(where: { $0.destination.id == destinationID }),
                  let uuid = Settings.volumeUUIDs[destinationID],
                  !uuid.isEmpty,
                  snapshot.volume?.volumeUUID == uuid,
                  snapshot.volume?.isEncryptedLocked == true
            else {
                return false
            }
            return true
        default:
            return true
        }
    }
}
