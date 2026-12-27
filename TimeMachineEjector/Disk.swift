//
//  Disk.swift
//  TimeMachineEjector
//

import Foundation
import os

enum Disk {
    struct Info: Equatable {
        struct PhysicalStore: Decodable, Equatable {
            let deviceIdentifier: String

            enum CodingKeys: String, CodingKey {
                case deviceIdentifier = "APFSPhysicalStore"
            }
        }

        let parentWholeDisk: String
        let volumeUUID: String?
        let deviceIdentifier: String?
        let volumeName: String?
        /// アンマウント中のボリュームでは空文字になる。
        let mountPoint: String?
        let physicalStores: [PhysicalStore]?
        let fileVault: Bool?
        let encryption: Bool?
        let locked: Bool?

        enum CodingKeys: String, CodingKey {
            case parentWholeDisk = "ParentWholeDisk"
            case volumeUUID = "VolumeUUID"
            case deviceIdentifier = "DeviceIdentifier"
            case volumeName = "VolumeName"
            case mountPoint = "MountPoint"
            case physicalStores = "APFSPhysicalStores"
            case fileVault = "FileVault"
            case encryption = "Encryption"
            case locked = "Locked"
        }

        var isMounted: Bool {
            guard let mountPoint else {
                return false
            }
            return !mountPoint.isEmpty
        }

        /// 暗号化されていてロックされている APFS ボリューム。
        var isEncryptedLocked: Bool {
            (fileVault == true || encryption == true) && locked == true
        }
    }

    static func parseInfo(_ data: Data) -> Info? {
        try? PropertyListDecoder().decode(Info.self, from: data)
    }

    /// `target` はマウントポイント・ボリューム UUID・デバイス識別子のいずれでもよい。
    /// UUID ならアンマウント中でも、ディスクが接続されていれば情報が返る。
    static func info(for target: String) async -> Info? {
        guard let result = await Command.diskutil("info", "-plist", target), result.isSuccess else {
            return nil
        }
        return parseInfo(result.output)
    }

    /// APFS のボリュームの ParentWholeDisk は合成されたコンテナなので、物理ストアをたどって実ディスクを求める。
    /// 実ディスクごとアンマウントすれば、Finder の取り出しと同じく同じディスク上の他のボリュームも外れる。
    static func physicalWholeDisk(of info: Info) async -> String {
        guard
            let store = info.physicalStores?.first,
            let storeInfo = await self.info(for: store.deviceIdentifier)
        else {
            return info.parentWholeDisk
        }
        return storeInfo.parentWholeDisk
    }

    /// 物理的な取り出しはしない。ディスクを挿したままにしておけば Back Up Now やスケジュールのバックアップでマウントし直せるため。
    static func unmountDisk(_ wholeDisk: String) async -> Bool {
        guard let result = await Command.diskutil("unmountDisk", wholeDisk) else {
            return false
        }
        if !result.isSuccess {
            AppLogger.error("diskutil unmountDisk \(wholeDisk) failed (\(result.exitStatus)): \(result.errorOutput)")
            return false
        }
        // 挂载状态已变化，失效 info/status/destinationinfo 缓存，下一次 refresh 读到最新状态。
        Command.invalidateCache()
        return true
    }

    /// 挂载（或解锁并挂载）失败的细分类别，用于在界面上展示原因并引导修复。
    enum MountFailure: Equatable {
        case keychainEntryMissing
        case keychainEntryUnreadable
        case unlockFailed
        case sandboxDenied
        case mountFailed
    }

    /// 按口令解锁加密卷的结果（供密码补录窗口使用）。
    enum PassphraseUnlockOutcome: Equatable {
        case success
        case incorrect
        case permissionDenied
        case failed
    }

    /// `volumeUUID` のボリュームをマウントする。暗号化 APFS ボリュームが Locked のときだけ解錠を試みる。
    /// 返回 nil 表示成功；否则返回具体失败原因。
    static func mountResult(_ volumeUUID: String) async -> MountFailure? {
        let mountResult = await Command.diskutil("mount", volumeUUID)
        if let mountResult {
            if mountResult.isSuccess {
                Command.invalidateCache()
                return nil
            }
            AppLogger.error("diskutil mount \(volumeUUID) failed (\(mountResult.exitStatus)): \(mountResult.errorOutput)")
        } else {
            AppLogger.error("Couldn't run diskutil mount \(volumeUUID)")
        }

        // 暗号化 APFS ボリュームが Locked のときだけ解錠を試みる。それ以外の失敗は従来どおり。
        guard let info = await info(for: volumeUUID), info.isEncryptedLocked else {
            return .mountFailed
        }
        return await unlockAndMount(volumeUUID, info: info)
    }

    /// 兼容 v1.1 的布尔接口。
    static func mount(_ volumeUUID: String) async -> Bool {
        await mountResult(volumeUUID) == nil
    }

    /// 用调用方提供的口令解锁并挂载卷；不读写钥匙串。日志只记状态码与错误文本，不含口令。
    static func unlockWithPassphrase(_ volumeUUID: String, passphrase: Data) async -> PassphraseUnlockOutcome {
        guard let result = await Command.diskutil(["apfs", "unlockVolume", volumeUUID, "-stdinpassphrase"], stdin: passphrase) else {
            AppLogger.error("Couldn't run diskutil apfs unlockVolume for \(volumeUUID)")
            return .failed
        }
        guard result.isSuccess else {
            AppLogger.error("diskutil apfs unlockVolume \(volumeUUID) failed (\(result.exitStatus)): \(result.errorOutput)")
            if FullDiskAccess.isPermissionDeniedError(result.errorOutput) {
                AppLogger.notice("Unlock blocked by privacy sandbox; Full Disk Access is probably missing")
                await MainActor.run {
                    NotificationCenter.default.post(name: .fullDiskAccessDeniedBySystem, object: nil)
                }
                return .permissionDenied
            }
            return .incorrect
        }
        // 解锁成功后挂载状态已变化，失效缓存以保证下方 info 读取与下一次 refresh 拿到最新状态。
        Command.invalidateCache()
        guard let mountedInfo = await info(for: volumeUUID), mountedInfo.isMounted else {
            AppLogger.error("Encrypted volume \(volumeUUID) was unlocked but has no mount point")
            return .failed
        }
        AppLogger.notice("Unlocked encrypted volume \(volumeUUID) with provided passphrase at \(mountedInfo.mountPoint ?? "")")
        return .success
    }

    /// 钥匙串に保存されたパスフレーズを取り出し、stdin 経由で APFS ボリュームを解錠してマウントする。
    private static func unlockAndMount(_ volumeUUID: String, info: Info) async -> MountFailure? {
        let lookup = await EncryptedVolumeKeychain.lookup(for: volumeUUID, volumeName: info.volumeName)
        let passphrase: Data
        switch lookup {
        case .found(let data):
            passphrase = data
        case .missing:
            AppLogger.error("No keychain passphrase for encrypted volume \(volumeUUID); unlock skipped")
            return .keychainEntryMissing
        case .unreadable:
            AppLogger.error("Keychain entry for encrypted volume \(volumeUUID) is unreadable; unlock skipped")
            return .keychainEntryUnreadable
        }
        guard let result = await Command.diskutil(["apfs", "unlockVolume", volumeUUID, "-stdinpassphrase"], stdin: passphrase) else {
            AppLogger.error("Couldn't run diskutil apfs unlockVolume for \(volumeUUID)")
            return .unlockFailed
        }
        if !result.isSuccess {
            AppLogger.error("diskutil apfs unlockVolume \(volumeUUID) failed (\(result.exitStatus)): \(result.errorOutput)")
            // 缺「完全磁盘访问权限」时系统会以隐私沙箱拒绝，需与密码错误区分开
            if FullDiskAccess.isPermissionDeniedError(result.errorOutput) {
                AppLogger.notice("Unlock blocked by privacy sandbox; Full Disk Access is probably missing")
                await MainActor.run {
                    NotificationCenter.default.post(name: .fullDiskAccessDeniedBySystem, object: nil)
                }
                return .sandboxDenied
            }
            return .unlockFailed
        }
        // 解錠成功后挂载状态即将变化，失效缓存以保证下方 info 读取与下一次 refresh 拿到最新状态。
        Command.invalidateCache()
        // 解錠コマンドが成功しても、実際にマウントされるまで成功とみなさない。
        guard let mountedInfo = await Self.info(for: volumeUUID), mountedInfo.isMounted else {
            AppLogger.error("Encrypted volume \(volumeUUID) was unlocked but has no mount point")
            return .mountFailed
        }
        AppLogger.notice("Unlocked and mounted encrypted volume \(volumeUUID) at \(mountedInfo.mountPoint ?? "")")
        return nil
    }

    /// 解析 `diskutil list -plist <wholeDisk>` 输出，找出同一物理盘上其它已挂载卷名。
    /// 排除 `excludingMountPoint` / `excludingVolumeName` 对应的卷；按出现顺序去重。
    static func parseOtherMountedVolumes(
        _ data: Data,
        excludingMountPoint: String?,
        excludingVolumeName: String?
    ) -> [String] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return []
        }
        var names: [String] = []
        var seen = Set<String>()

        func visit(_ object: Any) {
            if let dictionary = object as? [String: Any] {
                if let mountPoint = dictionary["MountPoint"] as? String, !mountPoint.isEmpty {
                    let rawName = (dictionary["VolumeName"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let name = rawName.isEmpty
                        ? URL(fileURLWithPath: mountPoint).lastPathComponent
                        : rawName
                    let excludedByMountPoint = excludingMountPoint.map { $0 == mountPoint } ?? false
                    let excludedByName = excludingVolumeName.map { !$0.isEmpty && ($0 == rawName || $0 == name) } ?? false
                    if !excludedByMountPoint, !excludedByName, !name.isEmpty, !seen.contains(name) {
                        seen.insert(name)
                        names.append(name)
                    }
                }
                for (_, value) in dictionary {
                    visit(value)
                }
            } else if let array = object as? [Any] {
                for item in array {
                    visit(item)
                }
            }
        }

        visit(plist)
        return names
    }

    /// 查询同一物理盘上其它已挂载卷（用于卸载失败时提示占用的卷名）。
    static func otherMountedVolumes(
        onPhysicalDisk wholeDisk: String,
        excludingMountPoint: String?,
        excludingVolumeName: String?
    ) async -> [String] {
        guard let result = await Command.diskutil(["list", "-plist", wholeDisk]) else {
            AppLogger.error("Couldn't run diskutil list -plist \(wholeDisk)")
            return []
        }
        guard result.isSuccess else {
            AppLogger.error("diskutil list -plist \(wholeDisk) failed (\(result.exitStatus)): \(result.errorOutput)")
            return []
        }
        return parseOtherMountedVolumes(
            result.output,
            excludingMountPoint: excludingMountPoint,
            excludingVolumeName: excludingVolumeName
        )
    }
}

/// 顶层别名：便于调用方直接使用 `DiskMountFailure` / `PassphraseUnlockOutcome`。
typealias DiskMountFailure = Disk.MountFailure
typealias PassphraseUnlockOutcome = Disk.PassphraseUnlockOutcome

/// 钥匙串查询结果三态：找到并解码成功 / 没有条目 / 有条目或命令失败导致不可读。
enum KeychainLookup: Equatable {
    case found(Data)
    case missing
    case unreadable
}

/// 暗号化 APFS ボリュームのパスフレーズをログイン钥匙串から読み出す。
/// パスフレーズ本体はログに出さず、復号後のバイト列だけを呼び出し元へ返す。
enum EncryptedVolumeKeychain {
    /// 查询并解码（兼容旧接口）。
    static func passphrase(for volumeUUID: String, volumeName: String?) async -> Data? {
        if case .found(let data) = await lookup(for: volumeUUID, volumeName: volumeName) {
            return data
        }
        return nil
    }

    /// 查询登录钥匙串。`security find-generic-password` 退出码 44 视为 missing；
    /// 有条目但输出为空/解码失败或其它非 0 退出码视为 unreadable。
    static func lookup(for volumeUUID: String, volumeName: String?) async -> KeychainLookup {
        var queries: [[String]] = [
            ["find-generic-password", "-s", volumeUUID, "-a", volumeUUID, "-w"]
        ]
        if let volumeName, !volumeName.isEmpty {
            queries.append(["find-generic-password", "-l", volumeName, "-D", "Encrypted Volume Password", "-w"])
        }
        var sawUnreadable = false
        for arguments in queries {
            guard let result = await Command.security(arguments) else {
                AppLogger.notice("Couldn't run keychain lookup for encrypted volume \(volumeUUID)")
                sawUnreadable = true
                continue
            }
            // ステータスコードと有無だけを扱い、出力内容はログに残さない。
            guard result.isSuccess else {
                AppLogger.notice("Keychain lookup for encrypted volume \(volumeUUID) returned \(result.exitStatus)")
                if result.exitStatus != 44 {
                    sawUnreadable = true
                }
                continue
            }
            let stored = String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stored.isEmpty else {
                AppLogger.error("Empty keychain entry for encrypted volume \(volumeUUID)")
                sawUnreadable = true
                continue
            }
            if let decoded = decodePassphrase(stored) {
                return .found(decoded)
            }
            sawUnreadable = true
        }
        return sawUnreadable ? .unreadable : .missing
    }

    /// 把原始字节编码为小写两位十六进制（NUL 字节保留为 `00`）。
    static func hexEncode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// 钥匙串に保存された 16 進文字列を生バイトへ戻す。
    /// 16 進として不正な文字列は、将来の保存形式変更に備えて原文の UTF-8 バイトとして扱う。
    static func decodePassphrase(_ stored: String) -> Data? {
        guard stored.count % 2 == 0, stored.utf8.allSatisfy({ isHexDigit($0) }) else {
            return stored.data(using: .utf8)
        }
        var bytes = [UInt8]()
        bytes.reserveCapacity(stored.count / 2)
        var index = stored.startIndex
        while index < stored.endIndex {
            let next = stored.index(index, offsetBy: 2)
            guard let byte = UInt8(stored[index..<next], radix: 16) else {
                return stored.data(using: .utf8)
            }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

extension Disk.Info: Decodable {
    /// 既存の 4 引数初期化を維持しつつ、暗号化関連のプロパティを省略できる初期化子。
    init(
        parentWholeDisk: String,
        volumeUUID: String?,
        mountPoint: String?,
        physicalStores: [PhysicalStore]?,
        deviceIdentifier: String? = nil,
        volumeName: String? = nil,
        fileVault: Bool? = nil,
        encryption: Bool? = nil,
        locked: Bool? = nil
    ) {
        self.parentWholeDisk = parentWholeDisk
        self.volumeUUID = volumeUUID
        self.mountPoint = mountPoint
        self.physicalStores = physicalStores
        self.deviceIdentifier = deviceIdentifier
        self.volumeName = volumeName
        self.fileVault = fileVault
        self.encryption = encryption
        self.locked = locked
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        parentWholeDisk = try container.decode(String.self, forKey: .parentWholeDisk)
        volumeUUID = try container.decodeIfPresent(String.self, forKey: .volumeUUID)
        deviceIdentifier = try container.decodeIfPresent(String.self, forKey: .deviceIdentifier)
        volumeName = try container.decodeIfPresent(String.self, forKey: .volumeName)
        mountPoint = try container.decodeIfPresent(String.self, forKey: .mountPoint)
        physicalStores = try container.decodeIfPresent([PhysicalStore].self, forKey: .physicalStores)
        fileVault = try container.decodeIfPresent(Bool.self, forKey: .fileVault)
        encryption = try container.decodeIfPresent(Bool.self, forKey: .encryption)
        locked = try container.decodeIfPresent(Bool.self, forKey: .locked)
    }
}
