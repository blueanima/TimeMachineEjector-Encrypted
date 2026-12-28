//
//  Disk.swift
//  TimeMachineEjector
//

import Foundation
import os
import Security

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
    static func mountResult(
        _ volumeUUID: String,
        keychainAccess: any KeychainAccessing = SystemKeychainAccess()
    ) async -> MountFailure? {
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
        return await unlockAndMount(volumeUUID, info: info, keychainAccess: keychainAccess)
    }

    /// 兼容 v1.1 的布尔接口。
    static func mount(
        _ volumeUUID: String,
        keychainAccess: any KeychainAccessing = SystemKeychainAccess()
    ) async -> Bool {
        await mountResult(volumeUUID, keychainAccess: keychainAccess) == nil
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
    private static func unlockAndMount(
        _ volumeUUID: String,
        info: Info,
        keychainAccess: any KeychainAccessing
    ) async -> MountFailure? {
        let lookup = await EncryptedVolumeKeychain.lookup(
            for: volumeUUID,
            volumeName: info.volumeName,
            access: keychainAccess
        )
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

/// 钥匙串查询结果三态：找到原始字节 / 没有条目 / 有条目或系统错误导致不可读。
enum KeychainLookup: Equatable {
    case found(Data)
    case missing
    case unreadable
}

/// 钥匙串读写抽象：真实实现直接使用 Security.framework，单测可注入 mock，不触碰真实钥匙串。
protocol KeychainAccessing: Sendable {
    func lookup(for volumeUUID: String, volumeName: String?) async -> KeychainLookup
    func save(passphrase: Data, volumeUUID: String, volumeName: String?) async -> OSStatus
}

/// 通过 Security.framework 直接读写登录钥匙串中的 generic password。
/// 读取使用 `SecItemCopyMatching` 返回原始 `Data`，不存在 hex 歧义；授权属于本 app 而非 `/usr/bin/security`。
///
/// 条目值格式（description 是唯一判据，绝不用「值像 hex 就解码」的启发式）：
/// - description == `legacyItemDescription`（v1.1 / v1.2.0 经 `/usr/bin/security` 写入）：
///   值是 `hexEncode(口令)` 的 hex 文本，读取时解码为原始字节；
/// - description == `itemDescription`（v1.2.1 起）或无 description（Finder/系统条目）：
///   值就是口令原始字节，直接使用。纯 hex 形似口令（如 `deadbeef`）在这类条目下绝不会被误解码。
struct SystemKeychainAccess: KeychainAccessing {
    /// v1.1 / v1.2.0 的条目标记：值是 hexEncode(口令) 的 hex 文本。
    static let legacyItemDescription = "Encrypted Volume Password"
    /// v1.2.1 起的条目标记：值是口令原始字节。
    static let itemDescription = "Encrypted Volume Password v2"

    /// 主查询按卷 UUID 定位，并同时取回属性与值，供读取时按 description 分流。
    static func lookupQuery(for volumeUUID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: volumeUUID,
            kSecAttrAccount as String: volumeUUID,
            kSecReturnData as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
    }

    /// 卷名 fallback 按旧标记过滤，命中的都是 v1.1 / v1.2.0 条目（hex 文本）。
    /// 必须与 `lookupQuery` 一样取回属性：否则 `SecItemCopyMatching` 只返回纯 `Data`，
    /// 无法按 description 分流，旧条目的 hex 文本会被当作原始口令使用。
    static func fallbackQuery(for volumeName: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrLabel as String: volumeName,
            kSecAttrDescription as String: legacyItemDescription,
            kSecReturnData as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
    }

    /// 更新查询仅以 service/account（卷 UUID）定位，避免卷名变化导致重复条目。
    static func updateQuery(for volumeUUID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: volumeUUID,
            kSecAttrAccount as String: volumeUUID
        ]
    }

    /// 更新属性：写入原始字节，并把 description 升级为 v2 标记（旧条目补录时顺带迁移格式）。
    static func updateAttributes(passphrase: Data) -> [String: Any] {
        [
            kSecValueData as String: passphrase,
            kSecAttrDescription as String: itemDescription
        ]
    }

    static func addAttributes(volumeUUID: String, volumeName: String?, passphrase: Data) -> [String: Any] {
        var attributes = updateQuery(for: volumeUUID)
        attributes[kSecAttrDescription as String] = itemDescription
        if let volumeName, !volumeName.isEmpty {
            attributes[kSecAttrLabel as String] = volumeName
        }
        attributes[kSecValueData as String] = passphrase
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return attributes
    }

    /// 十六进制文本解码为原始字节；长度为奇数、含非 hex 字符或为空时返回 nil。
    static func hexDecode(_ text: String) -> Data? {
        guard !text.isEmpty, text.count % 2 == 0 else {
            return nil
        }
        var bytes = [UInt8]()
        bytes.reserveCapacity(text.count / 2)
        var iterator = text.unicodeScalars.makeIterator()
        while let high = iterator.next(), let low = iterator.next() {
            guard let highValue = hexValue(high), let lowValue = hexValue(low) else {
                return nil
            }
            bytes.append(highValue << 4 | lowValue)
        }
        return Data(bytes)
    }

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar {
        case "0"..."9":
            return UInt8(scalar.value - Unicode.Scalar("0").value)
        case "a"..."f":
            return UInt8(scalar.value - Unicode.Scalar("a").value + 10)
        case "A"..."F":
            return UInt8(scalar.value - Unicode.Scalar("A").value + 10)
        default:
            return nil
        }
    }

    /// 把存储值按条目 description 分流为口令原始字节（确定性判据，见类型注释）。
    /// 旧标记条目在 hex 解码失败时按原文原始字节返回，与 v1.1.0 的 decodePassphrase 兜底语义一致。
    static func passphrase(fromStoredValue value: Data, description: String?) -> Data {
        guard description == legacyItemDescription else {
            return value
        }
        let text = String(decoding: value, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let decoded = hexDecode(text) {
            return decoded
        }
        return value
    }

    /// 把 `SecItemCopyMatching` 的返回值归一化为口令原始字节。
    /// `kSecReturnAttributes = true` 时返回属性字典，按其 description 分流；
    /// 兜底处理纯 `Data` 返回（无属性即视为原始字节）。
    static func passphrase(fromItem item: CFTypeRef?) -> Data? {
        if let data = item as? Data {
            return data
        }
        guard let attributes = item as? [String: Any],
              let data = attributes[kSecValueData as String] as? Data
        else {
            return nil
        }
        let description = attributes[kSecAttrDescription as String] as? String
        return passphrase(fromStoredValue: data, description: description)
    }

    func lookup(for volumeUUID: String, volumeName: String?) async -> KeychainLookup {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var queries = [Self.lookupQuery(for: volumeUUID)]
                if let volumeName, !volumeName.isEmpty {
                    queries.append(Self.fallbackQuery(for: volumeName))
                }
                var sawUnreadable = false
                for query in queries {
                    var item: CFTypeRef?
                    let status = SecItemCopyMatching(query as CFDictionary, &item)
                    switch status {
                    case errSecSuccess:
                        guard let data = Self.passphrase(fromItem: item), !data.isEmpty else {
                            AppLogger.error("Empty keychain entry for encrypted volume \(volumeUUID)")
                            sawUnreadable = true
                            continue
                        }
                        continuation.resume(returning: .found(data))
                        return
                    case errSecItemNotFound:
                        // 只记录状态码，绝不记录口令内容。
                        AppLogger.notice("Keychain lookup for encrypted volume \(volumeUUID) returned \(status)")
                    default:
                        AppLogger.notice("Keychain lookup for encrypted volume \(volumeUUID) returned \(status)")
                        sawUnreadable = true
                    }
                }
                continuation.resume(returning: sawUnreadable ? .unreadable : .missing)
            }
        }
    }

    func save(passphrase: Data, volumeUUID: String, volumeName: String?) async -> OSStatus {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let query = Self.updateQuery(for: volumeUUID)
                let updates = Self.updateAttributes(passphrase: passphrase)
                var status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
                if status == errSecItemNotFound {
                    let attributes = Self.addAttributes(
                        volumeUUID: volumeUUID,
                        volumeName: volumeName,
                        passphrase: passphrase
                    )
                    status = SecItemAdd(attributes as CFDictionary, nil)
                    if status == errSecDuplicateItem {
                        status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
                    }
                }
                continuation.resume(returning: status)
            }
        }
    }
}

/// 暗号化 APFS ボリュームのパスフレーズをログイン钥匙串から読み出す。
/// パスフレーズ本体はログに出さず、取得した生バイト列だけを呼び出し元へ返す。
enum EncryptedVolumeKeychain {
    /// 兼容旧接口：返回原始口令字节。
    static func passphrase(
        for volumeUUID: String,
        volumeName: String?,
        access: any KeychainAccessing = SystemKeychainAccess()
    ) async -> Data? {
        if case .found(let data) = await lookup(for: volumeUUID, volumeName: volumeName, access: access) {
            return data
        }
        return nil
    }

    /// 查询登录钥匙串。`errSecItemNotFound` 视为 missing；
    /// 有条目但数据为空或其它系统错误视为 unreadable。
    static func lookup(
        for volumeUUID: String,
        volumeName: String?,
        access: any KeychainAccessing = SystemKeychainAccess()
    ) async -> KeychainLookup {
        await access.lookup(for: volumeUUID, volumeName: volumeName)
    }

    /// 仅用于测试/诊断断言的十六进制展示；钥匙串读写不再经过 hex 文本。
    static func hexEncode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

extension Disk.Info: Decodable {
    /// 既存の 4 引数初期化を維持しつつ、暗号化関連のプロパティを省略できる初期化子。
    init(
        parentWholeDisk: String,
        volumeUUID: String?,
        mountPoint: String?,
        physicalStores: [PhysicalStore]?,
        volumeName: String? = nil,
        fileVault: Bool? = nil,
        encryption: Bool? = nil,
        locked: Bool? = nil
    ) {
        self.parentWholeDisk = parentWholeDisk
        self.volumeUUID = volumeUUID
        self.mountPoint = mountPoint
        self.physicalStores = physicalStores
        self.volumeName = volumeName
        self.fileVault = fileVault
        self.encryption = encryption
        self.locked = locked
    }
}
