//
//  AppDelegate.swift
//  TimeMachineEjector Encrypted
//
//  Created by Wataru Nagasawa on 2021/10/04.
//

import Cocoa
import os

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // backupd 未启动时避免「正在启动备份…」一直停留，超过该时间即放弃
    private static let backupStartTimeout: TimeInterval = 60
    // 菜单打开期间按此间隔刷新，保证备份进度百分比实时更新
    private static let menuRefreshInterval: Duration = .seconds(1)
    // 定时检查可容忍几分钟偏差，避免频繁调用 diskutil / tmutil
    private static let scheduleCheckInterval: Duration = .seconds(5 * 60)
    // 菜单关闭时也在备份期间刷新，结束后及时把图标恢复为可拔出状态
    private static let backupRefreshInterval: Duration = .seconds(15)

    private let backupMonitor = BackupMonitor()
    private lazy var statusItem: NSStatusItem = {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = makeStatusImage()
        return statusItem
    }()
    private lazy var diskItem = makeMenuItem(title: diskStatus.title(destinationName: nil), selector: nil)
    private lazy var latestBackupItem: NSMenuItem = {
        let item = makeMenuItem(title: "", selector: nil)
        item.isHidden = true
        return item
    }()
    private lazy var encryptionStatusItem: NSMenuItem = {
        let item = makeMenuItem(title: "", selector: nil)
        item.isHidden = true
        return item
    }()
    private lazy var unlockItem = makeMenuItem(title: "解锁并挂载备份卷", selector: #selector(AppDelegate.unlockVolume(_:)))
    private var destination: TimeMachine.Destination?
    private var currentVolume: Disk.Info?
    private var diskStatus = BackupDiskStatus.noDestination
    private var didFailToEject = false
    // 点「立即备份」或定时备份开始后、backupd 进入 Running 前的时刻
    private var backupRequestDate: Date?
    private var menuRefreshTask: Task<Void, Never>?
    private var backupRefreshTask: Task<Void, Never>?
    // 上一次尝试定时备份的时刻；挂载或启动失败后，下一次间隔前不再重试
    private var scheduledBackupAttemptDate: Date?
    private var scheduleTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        setupMenu()
        start()
    }

    private func start() {
        Task { [weak self] in
            guard let self else { return }
            await refresh()
        }

        guard !Settings.isDisabled else { return }

        backupMonitor.start { [weak self] path in
            guard let self else { return }
            await eject(path)
        }
        startSchedule()
    }

    private func stop() {
        backupMonitor.stop()
        stopSchedule()
    }

    private func startSchedule() {
        stopSchedule()
        // 单元测试以本 app 为宿主启动，避免每次测试都挂载真实磁盘并触发备份
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        scheduleTask = Task { [weak self] in
            var trigger = "launch"
            while !Task.isCancelled {
                guard let self else { return }
                await startScheduledBackupIfDue(trigger: trigger)
                try? await Task.sleep(for: Self.scheduleCheckInterval)
                trigger = "timer"
            }
        }
        // 睡眠期间可能已错过预定时刻，唤醒后立即检查一次
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { [weak self] in
                guard let self else { return }
                await startScheduledBackupIfDue(trigger: "wake")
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
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ""
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        menu.addItem(makeMenuItem(title: "禁用自动卸载", selector: #selector(AppDelegate.toggleDisable(_:)), isOn: Settings.isDisabled))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "立即备份", selector: #selector(AppDelegate.backUpNow(_:))))
        // 状态说明缩进排在「立即备份」下方，便于和禁用状态区分
        diskItem.indentationLevel = 2
        latestBackupItem.indentationLevel = 2
        encryptionStatusItem.indentationLevel = 2
        menu.addItem(diskItem)
        menu.addItem(latestBackupItem)
        menu.addItem(encryptionStatusItem)
        menu.addItem(.separator())
        menu.addItem(unlockItem)
        menu.addItem(makeMenuItem(title: "登录时启动", selector: #selector(AppDelegate.toggleLaunchAtLogin(_:)), isOn: Settings.isLaunchAtLoginEnabled))
        menu.addItem(makeMenuItem(title: "关于 \(name) \(version)", selector: #selector(AppDelegate.openGitHub(_:))))
        menu.addItem(makeMenuItem(title: "退出 \(name)", selector: #selector(AppDelegate.quit(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func makeMenuItem(title: String, selector: Selector?, target: AnyObject? = nil, isOn: Bool? = nil, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: keyEquivalent)
        item.target = target
        if let isOn {
            item.state = isOn ? .on : .off
        }
        return item
    }

    private func refresh() async {
        let destination = await TimeMachine.currentDestination()
        let status = await TimeMachine.status()
        let volume = await volume(of: destination)
        currentVolume = volume
        // 未挂载时先前的卸载失败已解除（手动取出、拔线等）
        if volume?.isMounted != true {
            didFailToEject = false
        }
        if status?.isRunning == true {
            backupRequestDate = nil
        }
        let isStartingBackup = backupRequestDate.map { Date.now.timeIntervalSince($0) < Self.backupStartTimeout } ?? false
        self.destination = destination
        diskStatus = BackupDiskStatus(destination: destination, status: status, volume: volume, didFailToEject: didFailToEject, isStartingBackup: isStartingBackup, lastProgress: diskStatus.progress)
        diskItem.title = diskStatus.title(destinationName: destination?.name)
        let latestBackupDate = destination.flatMap { TimeMachine.schedule(for: $0.id).lastBackupDate }
        latestBackupItem.title = latestBackupDate.map { BackupDiskStatus.latestBackupTitle($0) } ?? ""
        latestBackupItem.isHidden = latestBackupDate == nil
        let encryptionTitle = BackupDiskStatus.encryptionStatusTitle(for: volume)
        encryptionStatusItem.title = encryptionTitle ?? ""
        encryptionStatusItem.isHidden = encryptionTitle == nil
        statusItem.button?.image = makeStatusImage()
        refreshUntilBackupFinishes()
        // 重新校验已打开菜单中各菜单项的有效状态
        statusItem.menu?.update()
    }

    /// SF Symbols 按菜单栏标准尺寸绘制，并自动跟随浅色/深色外观
    private func makeStatusImage() -> NSImage? {
        NSImage(systemSymbolName: diskStatus.symbolName, accessibilityDescription: "TimeMachineEjector Encrypted: \(diskStatus.title(destinationName: destination?.name))")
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

    private func eject(_ path: String) async {
        guard !Settings.isDisabled else { return }
        // 卸载后拿不到 UUID，先确保已记住
        await refresh()
        guard let volume = await Disk.info(for: path), volume.isMounted else {
            Logger.app.notice("\(path, privacy: .public) is already unmounted")
            return
        }
        let wholeDisk = await Disk.physicalWholeDisk(of: volume)
        let isEjected = await Disk.unmountDisk(wholeDisk)
        didFailToEject = !isEjected
        if isEjected {
            Logger.app.notice("Ejected \(wholeDisk, privacy: .public) (\(path, privacy: .public))")
        } else {
            Logger.app.error("Couldn't eject \(wholeDisk, privacy: .public) (\(path, privacy: .public))")
        }
        await refresh()
    }

    private func startBackup(isAutomatic: Bool) async {
        guard let destination, diskStatus.canStartBackup else { return }
        let needsMount = diskStatus == .ejected
        backupRequestDate = .now
        await refresh()
        if needsMount {
            guard let uuid = Settings.volumeUUIDs[destination.id], await Disk.mount(uuid) else {
                Logger.app.error("Couldn't mount \(destination.name, privacy: .public) before backing up")
                backupRequestDate = nil
                await refresh()
                return
            }
        }
        Logger.app.notice("Starting backup to \(destination.name, privacy: .public)")
        didFailToEject = false
        await TimeMachine.startBackup(isAutomatic: isAutomatic)
        await refresh()
    }

    /// 已卸载的磁盘 Time Machine 不会自行挂载，因此按设定的频率在到点时先挂载再开始备份。
    /// 为便于事后用 `log show` 追踪，这一路径保留 notice 级别日志。
    private func startScheduledBackupIfDue(trigger: String) async {
        guard !Settings.isDisabled else {
            Logger.app.notice("Scheduled backup check (\(trigger, privacy: .public)) skipped: disabled")
            return
        }
        await refresh()
        // 备份中、启动中、未连接、已挂载（Time Machine 会自行开始）均跳过
        guard let destination, diskStatus == .ejected else {
            Logger.app.notice("Scheduled backup check (\(trigger, privacy: .public)) skipped: disk status is \(String(describing: self.diskStatus), privacy: .public)")
            return
        }
        let schedule = TimeMachine.schedule(for: destination.id)
        let lastBackup = schedule.lastBackupDate?.description ?? "unknown"
        let lastAttempt = scheduledBackupAttemptDate?.description ?? "none"
        guard schedule.isDue(at: .now, lastAttempt: scheduledBackupAttemptDate) else {
            Logger.app.notice("Scheduled backup check (\(trigger, privacy: .public)): not due (automatic: \(schedule.isAutomatic), interval: \(schedule.interval)s, last backup: \(lastBackup, privacy: .public), last attempt: \(lastAttempt, privacy: .public))")
            return
        }
        Logger.app.notice("Scheduled backup check (\(trigger, privacy: .public)): due (interval: \(schedule.interval)s, last backup: \(lastBackup, privacy: .public), last attempt: \(lastAttempt, privacy: .public))")
        scheduledBackupAttemptDate = .now
        await startBackup(isAutomatic: true)
        Logger.app.notice("Scheduled backup requested. Disk status is \(String(describing: self.diskStatus), privacy: .public)")
        // --auto 下 backupd 可能因条件不满足而不启动；等待同样时长后若仍空闲则重新卸载
        try? await Task.sleep(for: .seconds(Self.backupStartTimeout))
        await refresh()
        guard diskStatus == .connected, let mountPoint = self.destination?.mountPoint else {
            Logger.app.notice("Scheduled backup started or disk is no longer idle. Disk status is \(String(describing: self.diskStatus), privacy: .public)")
            return
        }
        Logger.app.notice("Scheduled backup didn't start. Ejecting \(mountPoint, privacy: .public) again.")
        await eject(mountPoint)
        Logger.app.notice("Re-eject finished. Disk status is \(String(describing: self.diskStatus), privacy: .public)")
    }

    @objc private func toggleDisable(_ sender: NSMenuItem) {
        Settings.isDisabled.toggle()
        Settings.isDisabled ? stop() : start()
        sender.state = Settings.isDisabled ? .on : .off
    }

    @objc private func backUpNow(_ sender: NSMenuItem) {
        Task { [weak self] in
            guard let self else { return }
            await startBackup(isAutomatic: false)
        }
    }

    /// 手动解锁并挂载加密卷，不启动备份。复用 Disk.mount 的同一解锁路径。
    @objc private func unlockVolume(_ sender: NSMenuItem) {
        Task { [weak self] in
            guard let self, let destination else { return }
            guard let uuid = Settings.volumeUUIDs[destination.id] else { return }
            _ = await Disk.mount(uuid)
            await refresh()
        }
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        Settings.isLaunchAtLoginEnabled.toggle()
        sender.state = Settings.isLaunchAtLoginEnabled ? .on : .off
    }

    @objc private func openGitHub(_ sender: NSMenuItem) {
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
                try? await Task.sleep(for: Self.menuRefreshInterval)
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
        case #selector(AppDelegate.unlockVolume(_:)):
            guard diskStatus == .ejected,
                  let destination,
                  let uuid = Settings.volumeUUIDs[destination.id],
                  !uuid.isEmpty,
                  uuid == currentVolume?.volumeUUID,
                  currentVolume?.isEncryptedLocked == true
            else {
                return false
            }
            return true
        default:
            return true
        }
    }
}
