//
//  KeychainStore.swift
//  TimeMachineEjector Encrypted
//
//  把备份卷密码写入登录钥匙串。安全约束：
//  - 口令只以原始 `Data` 在内存中流转，不经过 `/usr/bin/security`、hex 文本、命令行参数、日志或剪贴板；
//  - 写入通过 Security.framework 的 `SecItemUpdate` / `SecItemAdd` 完成，授权属于本 app；
//  - 写入后立即读回校验，逐字节一致才算成功；
//  - 日志只记录状态码与成功/失败，不记录口令内容。
//

import Foundation
import os
import Security

/// 密码写入抽象，便于单元测试注入 mock。
protocol PassphraseWriting: Sendable {
    func save(passphrase: Data, volumeUUID: String, volumeName: String?) async -> Bool
}

struct SecurityKeychainWriter: PassphraseWriting {
    private let access: any KeychainAccessing

    init(access: any KeychainAccessing = SystemKeychainAccess()) {
        self.access = access
    }

    func save(passphrase: Data, volumeUUID: String, volumeName: String?) async -> Bool {
        guard !passphrase.isEmpty else {
            AppLogger.error("Keychain save failed: empty passphrase")
            return false
        }
        let status = await access.save(passphrase: passphrase, volumeUUID: volumeUUID, volumeName: volumeName)
        guard status == errSecSuccess else {
            AppLogger.error("Keychain save failed: Security framework returned \(status)")
            return false
        }
        // 读回校验：原始字节必须与输入逐字节一致；比较结果不落日志。
        let lookup = await access.lookup(for: volumeUUID, volumeName: volumeName)
        guard case .found(let stored) = lookup, stored == passphrase else {
            AppLogger.error("Keychain save verification failed for the written passphrase")
            return false
        }
        AppLogger.notice("Keychain save succeeded and verified")
        return true
    }
}
