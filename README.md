# TimeMachineEjector Encrypted

[English summary](#english-summary)

一款 macOS 菜单栏小工具：Time Machine 备份完成后自动卸载备份盘；下次备份时，若备份目标是**加密 APFS 卷**，会自动从登录钥匙串读取密码并解锁挂载，让「插入扩展坞 → 立即备份 → 自动卸载 → 安全拔出」形成闭环。

新项目地址：`https://github.com/blueanima/TimeMachineEjector-Encrypted`

## 来源与许可

本项目 fork 自 [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector)（v1.1.0，commit `2b0d901`）。上游代码遵循 MIT License，原版权与署名完整保留：

```
Copyright (c) 2021 Wataru Nagasawa
```

本 fork 的修改部分追加 `Copyright (c) 2026 blueanima`，许可条款见 [LICENSE](LICENSE)。已移除上游 Sparkle 自动更新与 `appcast.xml`，避免后续被上游版本覆盖。

## 新增能力

- **加密 APFS 卷自动解锁挂载**：`diskutil mount <卷 UUID>` 失败且卷处于 `Locked` 时，从登录钥匙串读取该卷的记住密码，把十六进制值解码为原始字节，经 `stdin` 传给 `diskutil apfs unlockVolume <卷 UUID> -stdinpassphrase`，成功后校验 `MountPoint` 非空。
- **中文菜单与状态**：禁用自动卸载 / 立即备份 / 解锁并挂载备份卷 / 登录时启动 / 关于 / 退出；显示备份进度百分比、最近备份时间，以及加密卷的「已加密 · 已锁定 / 已解锁」状态（非加密卷不显示）。
- **手动解锁**：菜单「解锁并挂载备份卷」仅解锁挂载，不启动备份；仅在卷已卸载且为加密锁定状态时可用。
- **卸载侧保持上游行为**：备份真正结束后卸载整个物理盘，不弹出/断电，方便下一次备份重新挂载。

## 使用前提

1. 先在 Finder 中手动解锁一次加密备份卷，并勾选**「在我的钥匙串中记住密码」**；钥匙串条目为 generic password，`service` 与 `account` 均为卷 UUID，`description` 为 `Encrypted Volume Password`。
2. 首次使用时，在「系统设置 → 隐私与安全 → 完全磁盘访问权限」中为本 app 开启权限。否则 `diskutil apfs unlockVolume` 会被 macOS 隐私沙箱拦截，报错 `This operation is restricted by Sandbox ... (-69464)`。
3. 菜单栏选择「立即备份」，或保持自动备份由定时任务触发；结束后菜单显示「已卸载（可安全拔出）」时即可拔出磁盘。

## 构建与测试

需要 macOS 13 及以上、Xcode。当前 bundle id 为 `com.blueanima.TimeMachineEjectorEncrypted`，显示名 `TimeMachineEjector Encrypted`，版本 `1.0.0`。

```sh
xcodebuild -project TimeMachineEjector.xcodeproj -target TimeMachineEjector -configuration Debug build
xcodebuild -project TimeMachineEjector.xcodeproj -scheme TimeMachineEjector -configuration Debug test
```

单元测试使用 mock 的 `diskutil` / `security` 输出，不接触真实磁盘或钥匙串；另有一项用 `/bin/cat` 验证 stdin 原始字节（含 NUL）不截断。若本机 Xcode 的测试宿主连接挂起，可先 `xcodebuild ... build-for-testing`，再用 `xcrun xctest` 直接运行产出的 `.xctest` 包。

## 隐私说明

密码、十六进制值和钥匙串输出**不会**出现在命令行参数或日志中；日志仅记录卷 UUID、命令状态码与可读错误文本。程序不改动备份数据，也不格式化磁盘。

## English summary

Fork of [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector) (v1.1.0, commit `2b0d901`, MIT, Copyright (c) 2021 Wataru Nagasawa) with automatic unlock-and-mount support for encrypted APFS Time Machine volumes. Passphrases are read from the login keychain, hex-decoded to raw bytes, and piped to `diskutil apfs unlockVolume -stdinpassphrase`; no secrets are ever logged or passed on the command line. Chinese menu, encryption status, and a manual unlock item are included. Sparkle auto-updates have been removed.
