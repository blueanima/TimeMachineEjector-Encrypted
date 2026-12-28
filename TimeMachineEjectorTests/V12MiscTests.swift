//
//  V12MiscTests.swift
//  TimeMachineEjectorTests
//
//  v1.2：通知去重策略、多目的地菜单模型、诊断信息脱敏、日志环形缓冲、
//  更新检查（stub 不联网）、URL scheme、CLI 解析。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V12MiscTests: XCTestCase {
    private static let uuid1 = "321747EB-A237-41A1-9454-741905ECC5D6"
    private static let uuid2 = "11111111-2222-3333-4444-555555555555"
    private static let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - NotificationPolicy

    func testNotificationPolicyDeduplicatesWithinWindow() {
        var lastSent: [String: Date] = [:]
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(NotificationPolicy.shouldNotify(key: "a", now: t0, lastSent: &lastSent))
        XCTAssertEqual(lastSent["a"], t0)
        // 同一 key 在窗口内不再通知
        XCTAssertFalse(NotificationPolicy.shouldNotify(key: "a", now: t0.addingTimeInterval(60), lastSent: &lastSent))
        XCTAssertFalse(NotificationPolicy.shouldNotify(key: "a", now: t0.addingTimeInterval(29 * 60), lastSent: &lastSent))
        // 不同 key 独立
        XCTAssertTrue(NotificationPolicy.shouldNotify(key: "b", now: t0.addingTimeInterval(60), lastSent: &lastSent))
        // 满 30 分钟窗口后可再次通知
        XCTAssertTrue(NotificationPolicy.shouldNotify(key: "a", now: t0.addingTimeInterval(30 * 60), lastSent: &lastSent))
        XCTAssertEqual(lastSent["a"], t0.addingTimeInterval(30 * 60))
        // 自定义窗口
        var custom: [String: Date] = [:]
        XCTAssertTrue(NotificationPolicy.shouldNotify(key: "k", now: t0, lastSent: &custom, dedupeWindow: 10))
        XCTAssertFalse(NotificationPolicy.shouldNotify(key: "k", now: t0.addingTimeInterval(5), lastSent: &custom, dedupeWindow: 10))
        XCTAssertTrue(NotificationPolicy.shouldNotify(key: "k", now: t0.addingTimeInterval(10), lastSent: &custom, dedupeWindow: 10))
    }

    // MARK: - OtherDestinationMenuModel

    private func destination(id: String, name: String, mountPoint: String?, last: Int) -> TimeMachine.Destination {
        TimeMachine.Destination(id: id, name: name, mountPoint: mountPoint, lastDestination: last)
    }

    func testPrimaryDestinationSelectionAndExtras() {
        let d1 = destination(id: "A", name: "One", mountPoint: nil, last: 0)
        let d2 = destination(id: "B", name: "Two", mountPoint: "/Volumes/Two", last: 1)
        let d3 = destination(id: "C", name: "Three", mountPoint: nil, last: 0)

        XCTAssertEqual(OtherDestinationMenuModel.primaryDestination(from: [d1, d2, d3]), d2)
        XCTAssertEqual(OtherDestinationMenuModel.extras(from: [d1, d2, d3]), [d1, d3])

        // 没有 lastDestination == 1 时取第一个
        let noPrimary = [d1, d3]
        XCTAssertEqual(OtherDestinationMenuModel.primaryDestination(from: noPrimary), d1)
        XCTAssertEqual(OtherDestinationMenuModel.extras(from: noPrimary), [d3])

        XCTAssertNil(OtherDestinationMenuModel.primaryDestination(from: []))
        XCTAssertEqual(OtherDestinationMenuModel.extras(from: []), [])
        // 单个目的地没有附加项
        XCTAssertEqual(OtherDestinationMenuModel.extras(from: [d2]), [])
    }

    func testOtherDestinationMenuRowsChineseAndEnglish() {
        let lockedVolume = Disk.Info(
            parentWholeDisk: "disk8",
            volumeUUID: Self.uuid1,
            mountPoint: "",
            physicalStores: nil,
            volumeName: "Photos",
            fileVault: true,
            encryption: true,
            locked: true
        )
        let photos = destination(id: "A", name: "Photos", mountPoint: nil, last: 0)
        let offsite = destination(id: "C", name: "Offsite", mountPoint: nil, last: 0)
        let snapshots = [
            OtherDestinationSnapshot(destination: photos, volume: lockedVolume),
            OtherDestinationSnapshot(destination: offsite, volume: nil),
        ]

        let zhRows = OtherDestinationMenuModel.build(snapshots: snapshots, volumeUUIDs: ["A": Self.uuid1], language: .zhHans)
        XCTAssertEqual(zhRows.map(\.kind), [.status, .encryption, .unlockAction, .separator, .status, .unlockAction])
        XCTAssertEqual(zhRows[0].title, "Photos：已卸载（可安全拔出）")
        XCTAssertFalse(zhRows[0].isEnabled)
        XCTAssertEqual(zhRows[1].title, "Photos：已加密 · 已锁定")
        XCTAssertFalse(zhRows[1].isEnabled)
        XCTAssertEqual(zhRows[2].title, "解锁并挂载")
        XCTAssertTrue(zhRows[2].isEnabled)
        XCTAssertEqual(zhRows[2].action, .unlock(destinationID: "A"))
        XCTAssertEqual(zhRows[3].kind, .separator)
        XCTAssertEqual(zhRows[4].title, "Offsite：未连接")
        XCTAssertEqual(zhRows[5].title, "解锁并挂载")
        XCTAssertFalse(zhRows[5].isEnabled)
        XCTAssertNil(zhRows[5].action)

        let enRows = OtherDestinationMenuModel.build(snapshots: snapshots, volumeUUIDs: ["A": Self.uuid1], language: .english)
        XCTAssertEqual(enRows[0].title, "Photos: Ejected (Safe to Remove)")
        XCTAssertEqual(enRows[1].title, "Photos: Encrypted · Locked")
        XCTAssertEqual(enRows[2].title, "Unlock and Mount")
        XCTAssertEqual(enRows[4].title, "Offsite: Not Connected")
        XCTAssertEqual(enRows[2].action, .unlock(destinationID: "A"))
    }

    func testOtherDestinationUnlockRequiresMatchingRecordedUUIDAndLockedVolume() {
        let photos = destination(id: "A", name: "Photos", mountPoint: nil, last: 0)

        // UUID 未记录 → 禁用
        let lockedVolume = Disk.Info(
            parentWholeDisk: "disk8",
            volumeUUID: Self.uuid1,
            mountPoint: "",
            physicalStores: nil,
            volumeName: "Photos",
            fileVault: true,
            encryption: true,
            locked: true
        )
        var rows = OtherDestinationMenuModel.build(
            snapshots: [OtherDestinationSnapshot(destination: photos, volume: lockedVolume)],
            volumeUUIDs: [:],
            language: .english
        )
        XCTAssertEqual(rows.last?.kind, .unlockAction)
        XCTAssertFalse(rows.last?.isEnabled ?? true)
        XCTAssertNil(rows.last?.action)

        // UUID 不匹配 → 禁用
        rows = OtherDestinationMenuModel.build(
            snapshots: [OtherDestinationSnapshot(destination: photos, volume: lockedVolume)],
            volumeUUIDs: ["A": Self.uuid2],
            language: .english
        )
        XCTAssertFalse(rows.last?.isEnabled ?? true)

        // 卷已解锁（未锁定）→ 禁用
        let unlockedVolume = Disk.Info(
            parentWholeDisk: "disk8",
            volumeUUID: Self.uuid1,
            mountPoint: "",
            physicalStores: nil,
            volumeName: "Photos",
            fileVault: true,
            encryption: true,
            locked: false
        )
        rows = OtherDestinationMenuModel.build(
            snapshots: [OtherDestinationSnapshot(destination: photos, volume: unlockedVolume)],
            volumeUUIDs: ["A": Self.uuid1],
            language: .english
        )
        XCTAssertFalse(rows.last?.isEnabled ?? true)
        XCTAssertNil(rows.last?.action)

        // 未加密卷不显示加密行
        let plainVolume = Disk.Info(parentWholeDisk: "disk8", volumeUUID: Self.uuid1, mountPoint: "", physicalStores: nil, volumeName: "Photos")
        rows = OtherDestinationMenuModel.build(
            snapshots: [OtherDestinationSnapshot(destination: photos, volume: plainVolume)],
            volumeUUIDs: ["A": Self.uuid1],
            language: .english
        )
        XCTAssertEqual(rows.map(\.kind), [.status, .unlockAction])
        XCTAssertFalse(rows.last?.isEnabled ?? true)
    }

    // MARK: - DiagnosticsReport

    func testDiagnosticsReportContainsAllFieldsAndRedacts() {
        let failure = BackupFailure(code: .ejectFailed, date: Self.fixedDate, detail: ["Other", "Extra"])
        let logs = (0..<60).map { "entry-\($0) /Users/ra/Library/\(Self.uuid1)" }
        let input = DiagnosticsReport.Input(
            appName: "TimeMachineEjector Encrypted",
            version: "1.2.0",
            build: "8",
            osVersion: "macOS 15.0 (24A335)",
            bundleID: "com.blueanima.TimeMachineEjectorEncrypted",
            language: "system",
            isDisabled: true,
            keepMountedAfterBackup: true,
            launchAtLogin: true,
            notificationsEnabled: false,
            fda: .granted,
            destinationsCount: 2,
            activeDestinationName: "DATA-\(Self.uuid1)",
            diskStatus: "ejected",
            volumeEncrypted: true,
            volumeLocked: true,
            volumeMounted: false,
            latestBackup: Self.fixedDate,
            staleDays: 3,
            lastFailure: failure,
            logs: logs
        )

        let report = DiagnosticsReport.make(input)

        XCTAssertTrue(report.contains("App: TimeMachineEjector Encrypted"))
        XCTAssertTrue(report.contains("Version: 1.2.0 (8)"))
        XCTAssertTrue(report.contains("OS: macOS 15.0 (24A335)"))
        XCTAssertTrue(report.contains("Bundle ID: com.blueanima.TimeMachineEjectorEncrypted"))
        XCTAssertTrue(report.contains("Language: system"))
        XCTAssertTrue(report.contains("Auto Eject Disabled: true"))
        XCTAssertTrue(report.contains("Keep Mounted After Backup: true"))
        XCTAssertTrue(report.contains("Launch at Login: true"))
        XCTAssertTrue(report.contains("Notifications: false"))
        XCTAssertTrue(report.contains("Full Disk Access: granted"))
        XCTAssertTrue(report.contains("Destinations: 2"))
        XCTAssertTrue(report.contains("Active Destination: DATA-<UUID>"))
        XCTAssertTrue(report.contains("Disk Status: ejected"))
        XCTAssertTrue(report.contains("Volume: encrypted, locked, unmounted"))
        XCTAssertTrue(report.contains("Latest Backup: 2023-11-14T22:13:20Z"))
        XCTAssertTrue(report.contains("Stale Days: 3"))
        XCTAssertTrue(report.contains("Last Failure: ejectFailed (2023-11-14T22:13:20Z) detail: Other, Extra"))
        XCTAssertTrue(report.contains("Recent Logs (50):"))
        // 只保留最近 50 条
        XCTAssertFalse(report.contains("entry-0 "))
        XCTAssertTrue(report.contains("entry-10 "))
        XCTAssertTrue(report.contains("entry-59 "))
        // 脱敏
        XCTAssertFalse(report.contains(Self.uuid1))
        XCTAssertTrue(report.contains("/Users/<user>/Library/<UUID>"))
    }

    func testDiagnosticsEmptyStateAndNoLogs() {
        var input = DiagnosticsReport.Input()
        input.appName = "TimeMachineEjector Encrypted"
        input.version = "1.2.0"
        input.build = "8"
        input.osVersion = "macOS"
        input.bundleID = "id"
        input.language = "en"
        input.diskStatus = "noDestination"
        let report = DiagnosticsReport.make(input)
        XCTAssertTrue(report.contains("Active Destination: none"))
        XCTAssertTrue(report.contains("Volume: unknown, unknown, unknown"))
        XCTAssertTrue(report.contains("Latest Backup: none"))
        XCTAssertTrue(report.contains("Stale Days: none"))
        XCTAssertTrue(report.contains("Last Failure: none"))
        XCTAssertTrue(report.contains("Recent Logs (0):"))
    }

    func testRedactUUIDUserPathAndLongHex() {
        let uuidMixed = "321747eb-a237-41a1-9454-741905ecc5d6"
        let longHex = "0123456789abcdef0123456789abcdef01234567"
        let text = "uuid=\(Self.uuid1) mixed=\(uuidMixed) path=/Users/alice/Library/Application Support/app hex=\(longHex) word=deadbeef"
        let redacted = DiagnosticsReport.redact(text)
        XCTAssertFalse(redacted.contains(Self.uuid1))
        XCTAssertFalse(redacted.contains(uuidMixed))
        XCTAssertTrue(redacted.contains("uuid=<UUID>"))
        XCTAssertTrue(redacted.contains("mixed=<UUID>"))
        XCTAssertTrue(redacted.contains("path=/Users/<user>/Library/Application Support/app"))
        XCTAssertTrue(redacted.contains("hex=<HEX>"))
        // 普通短英文单词不被误伤
        XCTAssertTrue(redacted.contains("word=deadbeef"))
        // 幂等
        XCTAssertEqual(DiagnosticsReport.redact(redacted), redacted)
        // 恰好 32 位 hex 也脱敏
        XCTAssertEqual(DiagnosticsReport.redact("abcdef0123456789abcdef0123456789"), "<HEX>")
        // 31 位不脱敏
        let shortHex = "abcdef0123456789abcdef012345678"
        XCTAssertEqual(DiagnosticsReport.redact(shortHex), shortHex)
    }

    // MARK: - AppLogger 环形缓冲

    func testAppLoggerKeepsRecentMessagesOnly() {
        AppLogger.clearRecentMessages()
        XCTAssertEqual(AppLogger.recentMessages(), [])
        for index in 0..<60 {
            AppLogger.notice("ring-test-\(index)")
        }
        let recent = AppLogger.recentMessages()
        XCTAssertEqual(recent.count, 50)
        XCTAssertEqual(recent.first, "ring-test-10")
        XCTAssertEqual(recent.last, "ring-test-59")
        XCTAssertFalse(recent.contains("ring-test-0"))
        AppLogger.clearRecentMessages()
        XCTAssertEqual(AppLogger.recentMessages(), [])
    }

    // MARK: - SemanticVersion

    func testSemanticVersionParsing() {
        XCTAssertEqual(SemanticVersion("v1.2.0"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(SemanticVersion("1.2.0"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(SemanticVersion("V1.2"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(SemanticVersion("  1.10.3 "), SemanticVersion(major: 1, minor: 10, patch: 3))
        XCTAssertNil(SemanticVersion("1"))
        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("v"))
        XCTAssertNil(SemanticVersion("1.2.3.4"))
        XCTAssertNil(SemanticVersion("1.2.x"))
        XCTAssertNil(SemanticVersion("1..2"))
        XCTAssertNil(SemanticVersion("-1.2.0"))
        XCTAssertNil(SemanticVersion("1.2.-3"))
        XCTAssertNil(SemanticVersion("abc"))
    }

    func testSemanticVersionComparisonAndDescription() {
        XCTAssertGreaterThan(SemanticVersion("1.10.0")!, SemanticVersion("1.9.9")!)
        XCTAssertGreaterThan(SemanticVersion("2.0.0")!, SemanticVersion("1.99.99")!)
        XCTAssertGreaterThan(SemanticVersion("1.2.1")!, SemanticVersion("1.2.0")!)
        XCTAssertEqual(SemanticVersion("1.2.0"), SemanticVersion("v1.2"))
        XCTAssertFalse(SemanticVersion("1.2.0")! > SemanticVersion("1.2.0")!)
        XCTAssertEqual(SemanticVersion("v1.2.3")?.description, "1.2.3")
        let sorted = ["1.2.0", "1.10.0", "1.9.9", "0.9.9"].compactMap { SemanticVersion($0) }.sorted()
        XCTAssertEqual(sorted.map(\.description), ["0.9.9", "1.2.0", "1.9.9", "1.10.0"])
    }

    // MARK: - UpdateChecker

    private static let releaseJSON = """
        {"tag_name":"v1.3.0","html_url":"https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/tag/v1.3.0","body":"Fixed things","draft":false}
        """

    func testParseRelease() {
        let release = UpdateChecker.parseRelease(data: Data(Self.releaseJSON.utf8))
        XCTAssertEqual(release?.tagName, "v1.3.0")
        XCTAssertEqual(release?.htmlURL.absoluteString, "https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/tag/v1.3.0")
        XCTAssertEqual(release?.notes, "Fixed things")

        let noBody = UpdateChecker.parseRelease(data: Data(#"{"tag_name":"v1.3.0","html_url":"https://example.com/"}"#.utf8))
        XCTAssertEqual(noBody?.tagName, "v1.3.0")
        XCTAssertNil(noBody?.notes)

        XCTAssertNil(UpdateChecker.parseRelease(data: Data("not json".utf8)))
        XCTAssertNil(UpdateChecker.parseRelease(data: Data(#"{"tag_name":"v1.3.0"}"#.utf8)))
    }

    private func httpResponse(_ code: Int) -> URLResponse {
        HTTPURLResponse(url: UpdateChecker.releaseAPIURL, statusCode: code, httpVersion: nil, headerFields: nil)!
    }

    func testUpdateCheckAvailableSameOlder() async {
        let current = SemanticVersion("1.2.0")!
        let newer = await UpdateChecker.check(current: current) { _ in
            (Data(Self.releaseJSON.utf8), self.httpResponse(200))
        }
        guard case .updateAvailable(let latest, let url) = newer else {
            return XCTFail("应检测到新版本: \(newer)")
        }
        XCTAssertEqual(latest.description, "1.3.0")
        XCTAssertEqual(url.absoluteString, "https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/tag/v1.3.0")

        let sameData = Data(#"{"tag_name":"v1.2.0","html_url":"https://example.com/release"}"#.utf8)
        let same = await UpdateChecker.check(current: current) { _ in (sameData, self.httpResponse(200)) }
        XCTAssertEqual(same, .upToDate(current: current))

        let olderData = Data(#"{"tag_name":"v1.0.0","html_url":"https://example.com/release"}"#.utf8)
        let older = await UpdateChecker.check(current: current) { _ in (olderData, self.httpResponse(200)) }
        XCTAssertEqual(older, .upToDate(current: current))
    }

    func testUpdateCheckFailures() async {
        let current = SemanticVersion("1.2.0")!

        let httpError = await UpdateChecker.check(current: current) { _ in
            (Data(Self.releaseJSON.utf8), self.httpResponse(500))
        }
        guard case .failed(let httpMessage) = httpError else {
            return XCTFail("应返回失败: \(httpError)")
        }
        XCTAssertTrue(httpMessage.contains("500"))

        let malformed = await UpdateChecker.check(current: current) { _ in
            (Data("not json".utf8), self.httpResponse(200))
        }
        guard case .failed(let malformedMessage) = malformed else {
            return XCTFail("应返回失败: \(malformed)")
        }
        XCTAssertFalse(malformedMessage.isEmpty)

        let badTag = await UpdateChecker.check(current: current) { _ in
            (Data(#"{"tag_name":"nightly","html_url":"https://example.com/"}"#.utf8), self.httpResponse(200))
        }
        guard case .failed = badTag else {
            return XCTFail("非法 tag 应失败: \(badTag)")
        }

        let thrown = await UpdateChecker.check(current: current) { _ in
            throw URLError(.notConnectedToInternet)
        }
        guard case .failed(let thrownMessage) = thrown else {
            return XCTFail("抛错应失败: \(thrown)")
        }
        XCTAssertFalse(thrownMessage.isEmpty)
        XCTAssertFalse(thrownMessage.contains("HTTP"))
    }

    func testUpdateCheckRequestHeaders() async {
        let current = SemanticVersion("1.2.0")!
        var captured: URLRequest?
        _ = await UpdateChecker.check(current: current) { request in
            captured = request
            return (Data(Self.releaseJSON.utf8), self.httpResponse(200))
        }
        XCTAssertEqual(captured?.url, UpdateChecker.releaseAPIURL)
        XCTAssertEqual(captured?.httpMethod, "GET")
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "User-Agent"), "TimeMachineEjector-Encrypted/1.2.0")
    }

    // MARK: - DeepLink

    func testDeepLinkParseAllCommandsAndInvalidInputs() {
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://backup")!), .backup)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://unlock")!), .unlock)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://eject")!), .eject)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://status")!), .status)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://selfcheck")!), .selfcheck)

        // 大小写、尾斜杠、query、无 host 的 path 形式
        XCTAssertEqual(DeepLink.parse(URL(string: "TMEJECTOR://Unlock/")!), .unlock)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://status?x=1")!), .status)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector:///backup")!), .backup)
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector:///selfcheck/")!), .selfcheck)

        XCTAssertNil(DeepLink.parse(URL(string: "https://backup")!))
        XCTAssertNil(DeepLink.parse(URL(string: "tmejector://")!))
        XCTAssertNil(DeepLink.parse(URL(string: "tmejector://unknown")!))
        XCTAssertNil(DeepLink.parse(URL(string: "tmejector:///")!))
        // host 存在时忽略后面的额外 path 段
        XCTAssertEqual(DeepLink.parse(URL(string: "tmejector://backup/extra")!), .backup)
        XCTAssertNil(DeepLink.parse(URL(string: "tmejector://unknown/extra")!))
    }

    // MARK: - CLI

    func testCLIParseAllCommands() {
        XCTAssertEqual(CLI.parse([]), .help)
        XCTAssertEqual(CLI.parse(["help"]), .help)
        XCTAssertEqual(CLI.parse(["--help"]), .help)
        XCTAssertEqual(CLI.parse(["-h"]), .help)
        XCTAssertEqual(CLI.parse(["status"]), .status)
        XCTAssertEqual(CLI.parse(["backup"]), .backup)
        XCTAssertEqual(CLI.parse(["unlock"]), .unlock)
        XCTAssertEqual(CLI.parse(["eject"]), .eject)
        XCTAssertEqual(CLI.parse(["version"]), .version)
        XCTAssertEqual(CLI.parse(["--version"]), .version)
        XCTAssertEqual(CLI.parse(["STATUS"]), .status)
        XCTAssertNil(CLI.parse(["bogus"]))
        XCTAssertNil(CLI.parse(["unknown"]))
    }

    func testCLIRunHelpVersionAndUnknownCommand() async {
        var helpLines: [String] = []
        let helpCode = await CLI.run(arguments: ["help"]) { helpLines.append($0) }
        XCTAssertEqual(helpCode, 0)
        let help = helpLines.joined(separator: "\n")
        for keyword in ["status", "backup", "unlock", "eject", "version", "help", "--cli"] {
            XCTAssertTrue(help.contains(keyword), "帮助缺少 \(keyword)")
        }

        var versionLines: [String] = []
        let versionCode = await CLI.run(arguments: ["version"]) { versionLines.append($0) }
        XCTAssertEqual(versionCode, 0)
        XCTAssertEqual(versionLines.count, 1)
        XCTAssertFalse(versionLines[0].isEmpty)

        var emptyLines: [String] = []
        let emptyCode = await CLI.run(arguments: []) { emptyLines.append($0) }
        XCTAssertEqual(emptyCode, 0)
        XCTAssertTrue(emptyLines.joined(separator: "\n").contains("Usage"))

        var unknownLines: [String] = []
        let unknownCode = await CLI.run(arguments: ["bogus"]) { unknownLines.append($0) }
        XCTAssertNotEqual(unknownCode, 0)
        let unknown = unknownLines.joined(separator: "\n")
        XCTAssertTrue(unknown.contains("Unknown command: bogus"))
        XCTAssertTrue(unknown.contains("Usage"))
    }

    // MARK: - PermissionReturnWatcher（关闭系统设置后自动回到前台并刷新权限状态）

    /// 系统设置退出通知触发刷新与置前；已授权后停止轮询但保留退出监听（等待窗口关闭时统一注销）。
    @MainActor
    func testSystemSettingsExitRefreshesAndBringsAppToFront() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()

        watcher.startWatching(initialStatus: .denied)
        XCTAssertTrue(watcher.isObservingTermination)
        XCTAssertTrue(watcher.isPolling)
        XCTAssertEqual(harness.terminationRegistrations, 1)
        XCTAssertEqual(harness.pollingRegistrations, 1)

        harness.setStatus(.granted)
        harness.triggerSystemSettingsExit()

        XCTAssertEqual(harness.refreshCount, 1, "退出系统设置后必须刷新权限状态")
        XCTAssertEqual(harness.foregroundCount, 1, "退出系统设置后必须把应用/权限窗口带回前台")
        XCTAssertFalse(watcher.isPolling, "已授权后无需继续轮询")
        XCTAssertTrue(watcher.isObservingTermination, "退出监听保留到窗口关闭/应用退出时统一注销")
        XCTAssertEqual(harness.pollingStopCount, 1)
    }

    /// 系统设置只关窗口不退出进程：轮询兜底发现 denied→granted，刷新并置前，随后停止轮询。
    @MainActor
    func testPollingDetectsGrantedAndBringsAppToFront() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()
        watcher.startWatching(initialStatus: .denied)

        // 状态未变化：轮询不产生任何回调，继续轮询
        harness.tick()
        XCTAssertEqual(harness.refreshCount, 0)
        XCTAssertEqual(harness.foregroundCount, 0)
        XCTAssertTrue(watcher.isPolling)

        harness.setStatus(.granted)
        harness.tick()

        XCTAssertEqual(harness.refreshCount, 1)
        XCTAssertEqual(harness.foregroundCount, 1)
        XCTAssertFalse(watcher.isPolling, "授权到位后停止轮询")
        XCTAssertTrue(watcher.isObservingTermination)
    }

    /// 轮询发现状态变化但尚未授权（如 unknown→denied）：只刷新，不置前，继续轮询。
    @MainActor
    func testPollingRefreshOnlyWhenStillNotGranted() {
        let harness = PermissionWatcherHarness(status: .unknown)
        let watcher = harness.makeWatcher()
        watcher.startWatching(initialStatus: .unknown)

        harness.setStatus(.denied)
        harness.tick()

        XCTAssertEqual(harness.refreshCount, 1)
        XCTAssertEqual(harness.foregroundCount, 0, "未授权时不抢焦点")
        XCTAssertTrue(watcher.isPolling)

        // 同一状态再次轮询不重复刷新
        harness.tick()
        XCTAssertEqual(harness.refreshCount, 1)
    }

    /// 窗口关闭（onClose → stop）后停止轮询并注销系统设置退出监听，不留泄漏。
    @MainActor
    func testStopCancelsPollingAndObserver() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()
        watcher.startWatching(initialStatus: .denied)

        watcher.stop()

        XCTAssertFalse(watcher.isPolling)
        XCTAssertFalse(watcher.isObservingTermination)
        XCTAssertEqual(harness.pollingStopCount, 1)
        XCTAssertEqual(harness.terminationStopCount, 1)

        // 已注销的退出回调不再产生任何动作
        harness.triggerSystemSettingsExit()
        harness.tick()
        XCTAssertEqual(harness.refreshCount, 0)
        XCTAssertEqual(harness.foregroundCount, 0)
    }

    /// 重复点击「打开系统设置」不重复注册监听与轮询；stop 之后再次点击可重新开始。
    @MainActor
    func testRepeatedStartWatchingDoesNotRegisterTwice() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()

        watcher.startWatching(initialStatus: .denied)
        watcher.startWatching(initialStatus: .denied)
        watcher.startWatching(initialStatus: .denied)

        XCTAssertEqual(harness.terminationRegistrations, 1, "重复点击不得重复注册退出监听")
        XCTAssertEqual(harness.pollingRegistrations, 1, "重复点击不得重复启动轮询")
        XCTAssertEqual(harness.pollingStopCount, 0)

        watcher.stop()
        watcher.startWatching(initialStatus: .denied)
        XCTAssertEqual(harness.terminationRegistrations, 2, "stop 后再次点击需重新注册")
        XCTAssertEqual(harness.pollingRegistrations, 2)
    }

    /// 系统设置退出时仍未授权：刷新并置前，但继续轮询兜底（用户可能马上回来授权）。
    @MainActor
    func testSystemSettingsExitWhileStillDeniedKeepsPolling() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()
        watcher.startWatching(initialStatus: .denied)

        harness.triggerSystemSettingsExit()

        XCTAssertEqual(harness.refreshCount, 1)
        XCTAssertEqual(harness.foregroundCount, 1)
        XCTAssertTrue(watcher.isPolling)
    }

    /// 应用内其他入口已刷新过状态（record）时，轮询不重复上报同一变化。
    @MainActor
    func testRecordSuppressesDuplicateRefresh() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()
        watcher.startWatching(initialStatus: .denied)

        watcher.record(status: .granted)
        harness.setStatus(.granted)
        harness.tick()

        XCTAssertEqual(harness.refreshCount, 0)
        XCTAssertEqual(harness.foregroundCount, 0)
    }

    /// 外部刷新已确认授权到位（record(.granted)）时停止轮询，且不触发额外刷新/置前回调；
    /// record(.denied) 不改变轮询状态。
    @MainActor
    func testRecordGrantedStopsPollingWithoutCallbacks() {
        let harness = PermissionWatcherHarness(status: .denied)
        let watcher = harness.makeWatcher()
        watcher.startWatching(initialStatus: .denied)
        XCTAssertTrue(watcher.isPolling)

        // record(.denied) 不改变轮询状态
        watcher.record(status: .denied)
        XCTAssertTrue(watcher.isPolling)
        XCTAssertEqual(harness.pollingStopCount, 0)
        XCTAssertEqual(harness.refreshCount, 0)

        // record(.granted)：停止轮询，但不产生额外回调（刷新由调用方自己完成）
        watcher.record(status: .granted)
        XCTAssertFalse(watcher.isPolling, "外部已确认授权到位后不应继续空转轮询")
        XCTAssertEqual(harness.pollingStopCount, 1)
        XCTAssertEqual(harness.refreshCount, 0)
        XCTAssertEqual(harness.foregroundCount, 0)
        XCTAssertTrue(watcher.isObservingTermination, "退出监听保留到窗口关闭/应用退出")

        // 已停止后迟到的 tick 不再产生动作
        harness.setStatus(.granted)
        harness.tick()
        XCTAssertEqual(harness.refreshCount, 0)
    }

    /// 系统设置 bundle id 为 macOS 13+（含 macOS 26）的 com.apple.systempreferences。
    func testSystemSettingsBundleIdentifier() {
        XCTAssertEqual(PermissionReturnWatcher.systemSettingsBundleID, "com.apple.systempreferences")
        XCTAssertEqual(PermissionReturnWatcher.defaultPollInterval, 1.0)
    }
}

/// `PermissionReturnWatcher` 单测夹具：用闭包注入手动触发的「系统设置退出」与轮询，
/// 不依赖真实 `NSWorkspace` 通知与真实计时器。
@MainActor
private final class PermissionWatcherHarness {
    private(set) var status: FullDiskAccessStatus
    private(set) var refreshCount = 0
    private(set) var foregroundCount = 0
    private(set) var terminationRegistrations = 0
    private(set) var pollingRegistrations = 0
    private(set) var terminationStopCount = 0
    private(set) var pollingStopCount = 0

    private var terminationHandler: (@MainActor () -> Void)?
    private var pollingHandler: (@MainActor () -> Void)?

    init(status: FullDiskAccessStatus) {
        self.status = status
    }

    func setStatus(_ status: FullDiskAccessStatus) {
        self.status = status
    }

    func makeWatcher() -> PermissionReturnWatcher {
        PermissionReturnWatcher(
            pollInterval: 1.0,
            statusProvider: { [weak self] in self?.status ?? .unknown },
            observeTermination: { [weak self] handler in
                guard let self else { return {} }
                self.terminationRegistrations += 1
                self.terminationHandler = handler
                return { [weak self] in self?.terminationStopCount += 1 }
            },
            startPolling: { [weak self] _, handler in
                guard let self else { return {} }
                self.pollingRegistrations += 1
                self.pollingHandler = handler
                return { [weak self] in self?.pollingStopCount += 1 }
            },
            onRefresh: { [weak self] in self?.refreshCount += 1 },
            onReturnToForeground: { [weak self] in self?.foregroundCount += 1 }
        )
    }

    func triggerSystemSettingsExit() {
        terminationHandler?()
    }

    func tick() {
        pollingHandler?()
    }
}
