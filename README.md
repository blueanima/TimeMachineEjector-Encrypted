# TimeMachineEjector Encrypted

[English](README.en.md) · [下载](#下载) · [常见问题](#常见问题) · [更新日志](#更新日志)

一款 macOS 菜单栏小工具：Time Machine 备份完成后自动卸载备份盘；下次备份时，如果备份目标是**加密 APFS 卷**，会自动从登录钥匙串读取密码完成解锁挂载，让「接上备份盘 → 自动解锁 → 备份 → 自动卸载 → 安全拔出」形成完整闭环，全程无需手动输入密码。

> 本项目 fork 自 [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector)（v1.1.0，MIT）。在保留其「备份完自动卸载」能力的基础上，新增加密卷自动解锁、中英文切换、完全磁盘访问权限检查与引导式说明、失败原因引导、首次自检、系统通知、多备份盘支持、URL scheme 与命令行入口。

## 截图

| 中文菜单 | English Menu |
| --- | --- |
| ![中文菜单](screenshots/menu-zh.png) | ![English menu](screenshots/menu-en.png) |

「关于」窗口中的「运行自检…」会逐项检查配置是否就绪（完全磁盘访问权限、备份目的地、卷 UUID、钥匙串密码、解锁能力、登录启动、自动备份）：

| 运行自检（中文） | Run Self-Check (English) |
| --- | --- |
| ![自检（中文）](screenshots/selfcheck-zh.png) | ![Self-check (English)](screenshots/selfcheck-en.png) |

启动时若未授予「完全磁盘访问权限」，会自动弹出三步指引窗口：

| 未授权提示（中文） | Not Granted (English) |
| --- | --- |
| ![权限引导（中文）](screenshots/permission-window-zh.png) | ![Permission guide (English)](screenshots/permission-window-en.png) |

授权完成后，窗口状态会自动变为「已授权」（绿色）：

| 已授权（中文） | Granted (English) |
| --- | --- |
| ![已授权（中文）](screenshots/permission-window-granted-zh.png) | ![Granted (English)](screenshots/permission-window-granted-en.png) |

## 功能

- **加密 APFS 卷自动解锁挂载**：备份前若备份卷处于锁定（Locked）状态，自动从登录钥匙串读取该卷密码，通过 stdin 交给 `diskutil apfs unlockVolume`，成功后校验挂载点再开始备份。
- **备份结束自动卸载**：备份真正结束后卸载整个物理盘（不弹出、不断电），方便下次备份重新挂载；卸载完成后菜单显示「已卸载（可安全拔出）」。以 `backupd` 的新备份通知为第一时间通道，并叠加 `tmutil status`「运行→结束」边沿兜底：即使系统未发出通知也会自动卸载，两条路径共用同一幂等完成处理，且仅在真正的备份结束边沿触发，不会误卸载手动挂载的卷。
- **每次外部挂载都备份**（v1.4.0）：检测到外部备份盘挂载边沿后立即强制发起 `tmutil startbackup`（不带 `--auto`），不再等 macOS 自行调度；同一挂载会话只触发一次，10 分钟最短防抖（距上次备份/上次尝试），并尊重系统「自动备份」开关（关闭时不主动备份）；新盘/无快照历史同样触发。保留原有 24 小时到点定时检查作为兜底（盘持续挂载超过 24 小时仍未备份时也会发起）。本应用自挂载、手动解锁、进入时间机器与补录口令不会触发。
- **手动解锁**：菜单「解锁并挂载备份卷」只解锁挂载、不启动备份；仅在卷已卸载且处于加密锁定状态时可用。该入口与「输入卷密码…」「立即卸载」都属于兜底手段，v1.3.4 起按需显示：不可用时直接隐藏，不再常驻灰显占位。
- **状态一目了然**：菜单内以一行显示备份状态、进度百分比与最近备份（如 `DATA：未连接 · 最近备份：昨天 18:52`、`DATA：正在备份… 42% · 最近备份：今天 00:57`），另以单独一行显示加密卷状态（`DATA：已加密 · 已锁定`）。
- **权限检查与指引式引导**：启动时检查「完全磁盘访问权限」，未授权时弹出窗口说明原因并提供三步操作指引，可一键打开系统设置的对应页面；授权后切回应用会自动刷新为「已授权」；「关于」窗口中的「权限检查」可随时查看。
- **失败原因可见**：解锁/挂载/卸载失败时，菜单显示具体原因（如「找不到钥匙串密码」「被系统隐私沙箱拦截」「磁盘上其它卷正在使用」），点击弹出引导窗口给出处理步骤与一键操作。
- **首次自检**：「关于」窗口中的「运行自检…」逐项检查配置是否就绪，失败项给出明确指引；也用于快速排查「我装了但没自动跑」的问题。
- **钥匙串密码补录**：当钥匙串里没有备份卷密码时，弹出安全输入框，输入一次、验证通过后自动写入登录钥匙串，之后自动备份无需再输入。
- **系统通知**：备份完成、备份失败、备份超期时发本地通知（可开关），点击通知直达对应引导；「关于」窗口显示系统通知授权状态，被系统拒绝时提供「打开通知设置」入口，从菜单重新开启通知时也会提示到系统设置开启。
- **备份进度与异常角标**：菜单栏图标旁显示备份进度百分比（`42%`），异常或备份超期时显示警示角标。
- **多备份盘支持**：多个 Time Machine 备份目的地时，菜单「其他备份卷」列出各自状态与手动解锁入口（自动备份仍作用于当前主目的地）。
- **中英文切换**：菜单「语言 / Language」可选「跟随系统 / 简体中文 / English」，所有菜单、状态、窗口文案与日期格式即时切换，并持久化保存。
- **URL scheme 与命令行**：支持 `tmejector://backup|unlock|eject|status|selfcheck` 与 `--cli` 命令行入口，便于脚本化与快捷指令集成。
- **更新检查**：可选「启动时检查更新」（默认关闭）或手动「检查更新…」，直接查询 GitHub Releases，无第三方依赖；自动检查失败时最多静默重试 1 次（延迟 10 秒），手动检查失败仍弹窗提示、不重试。
- **无自动更新**：已移除上游的 Sparkle 自动更新与 appcast，不会被上游版本覆盖。

## 下载

从 [GitHub Releases](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/latest) 下载最新版本（当前 **v1.4.0**）：

| 文件 | 说明 |
| --- | --- |
| [`TimeMachineEjector-Encrypted-v1.4.0.dmg`](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/download/v1.4.0/TimeMachineEjector-Encrypted-v1.4.0.dmg) | 推荐。打开后把应用拖入「应用程序」文件夹即可 |
| [`TimeMachineEjector-Encrypted-v1.4.0.zip`](https://github.com/blueanima/TimeMachineEjector-Encrypted/releases/download/v1.4.0/TimeMachineEjector-Encrypted-v1.4.0.zip) | 解压后得到 `TimeMachineEjector Encrypted.app` |

系统要求：macOS 13 及以上（在 macOS 27.3 / Apple Silicon 上开发与实测）。

> **关于首次打开被系统拦截**：安装包使用 Apple Development 证书签名、未做 Apple 公证。在其他 Mac 上首次打开时，macOS 可能提示「无法验证开发者」。请到「系统设置 → 隐私与安全性」点击「仍要打开」，或右键应用选择「打开」。应用运行需要「完全磁盘访问权限」，请按应用内的引导开启。

## 安装与首次设置

1. 打开 dmg，将 `TimeMachineEjector Encrypted.app` 拖入「应用程序」文件夹（或解压 zip 后把应用拖入）。
2. 从「应用程序」启动应用，图标会出现在菜单栏（不显示 Dock 图标）。
3. **授权完全磁盘访问权限**：若尚未授权，应用会自动弹出引导窗口。
   - 点击「打开系统设置」，进入「隐私与安全性 → 完全磁盘访问权限」。
   - 在列表中找到 `TimeMachineEjector Encrypted` 并打开右侧开关；如果列表里没有，点击 `+` 号，从「应用程序」中选择本应用后确认。
   - 回到引导窗口，状态会自动变为「已授权」。若系统要求重新打开应用，请退出后再次启动。
4. **准备加密备份卷的钥匙串密码**（只需一次）：
   - 先在 Finder 中手动解锁一次加密的 Time Machine 备份卷，并勾选**「在我的钥匙串中记住密码」**。
   - 钥匙串条目为 generic password：`service` 与 `account` 均为卷的 UUID，`description` 为 `Encrypted Volume Password`。
5. 之后即可通过菜单「立即备份」发起备份，或保持自动备份由定时检查触发。

## 使用

菜单栏图标（与新应用图标同款的时间机器符号；异常时显示感叹号徽章）包含：

| 菜单项 | 说明 |
| --- | --- |
| 禁用自动卸载 | 勾选后不执行任何自动卸载与定时备份逻辑 |
| 备份后保持挂载 | 勾选后备份完成不自动卸载，便于临时拷贝文件 |
| 立即备份 | 备份卷已卸载时先解锁/挂载再启动备份 |
| 进入时间机器 | 打开系统 Time Machine 浏览界面（时间轴 + 恢复文件）：已挂载时直接进入；未挂载时先解锁/挂载，成功后再进入 |
| 状态行（缩进） | 单行显示备份状态与最近备份（v1.3.4 起两行合并为一行）：如 `DATA：未连接 · 最近备份：昨天 18:52`、`DATA：已卸载（可安全拔出）`、`DATA：正在备份… 42% · 最近备份：今天 00:57`、`DATA：已挂载`、`DATA：卸载失败`；日期格式跟随界面语言，没有最近备份时只显示状态 |
| 备份超期提醒 | 超过 7 天（或 2 个备份间隔）未备份时高亮提示 |
| 加密卷状态 | 如 `DATA：已加密 · 已锁定` / `DATA：已加密 · 已解锁`（非加密卷不显示） |
| 上次失败 | 显示最近一次失败原因，点击弹出引导窗口 |
| 解锁并挂载备份卷 | 兜底手动解锁：仅解锁挂载，不启动备份；仅在卷已卸载且为加密锁定状态时可用（v1.3.4 起不可用时隐藏，不占菜单位置） |
| 输入卷密码… | 钥匙串缺密码时手动输入一次并保存到钥匙串；仅当备份卷在位且与记录的卷 UUID 一致、处于加密锁定状态时显示（v1.3.4 起按需显示） |
| 立即卸载 | 手动卸载备份盘；仅在已挂载且非备份中时显示（v1.3.4 起按需显示） |
| 其他备份卷 ▸ | 多个目的地时列出各卷状态与手动解锁 |
| 登录时启动 | 开机登录后自动运行 |
| 系统通知 | 开关备份完成/失败/超期通知 |
| 语言 ▸ | 跟随系统 / 简体中文 / English |
| 检查更新… | 手动检查 GitHub 是否有新版本 |
| 启动时检查更新 | 勾选后启动时自动检查（默认关闭） |
| 关于 TimeMachineEjector Encrypted 1.4.0 | 打开「关于」主窗口：查看应用图标/版本、完全磁盘访问权限与系统通知授权状态，内含「权限检查」「运行自检…」「复制诊断信息」「项目主页」四个按钮；系统通知被拒时额外显示引导提示与「打开通知设置」按钮（v1.3.3 起权限检查、自检与诊断信息已并入此窗口，不再单独占用菜单栏） |
| 退出 | 退出应用（⌘Q） |

### 语言切换

菜单「语言 / Language」→ 选择「跟随系统」「简体中文」或「English」。切换后菜单、状态行、权限引导窗口立即按新语言刷新；设置会保存，「跟随系统」会按系统首选语言自动选择中文或英文（首选语言以 `zh` 开头即中文，否则英文）。

### 完全磁盘访问权限

解锁加密卷时，`diskutil apfs unlockVolume` 需要「完全磁盘访问权限」。没有权限时 macOS 隐私沙箱会拒绝该操作（错误 `-69464`，`This operation is restricted by Sandbox`）。

- 应用启动时会自动检测；未授权则弹出引导窗口，列出三步操作与「打开系统设置」按钮；从系统设置授权后切回应用，状态会自动刷新为「已授权」。
- 引导窗口可勾选「不再自动提示」，之后仍可通过「关于」窗口中的「权限检查」手动打开。
- 若「立即备份」或手动解锁因沙箱限制失败，应用也会弹出权限引导窗口，避免误以为是密码错误。

### URL scheme 与命令行

安装后可通过 URL scheme 触发操作（首次安装后需由系统 LaunchServices 注册，直接从 Finder 打开一次应用即可）：

```
open "tmejector://backup"      # 立即备份
open "tmejector://unlock"      # 解锁并挂载备份卷
open "tmejector://eject"       # 立即卸载
open "tmejector://status"      # 复制诊断信息
open "tmejector://selfcheck"   # 运行自检
```

也可通过可执行文件以 `--cli` 运行（不会显示菜单、不弹窗、不发通知）：

```sh
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli status
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli backup
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli unlock
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli eject
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli version
"/Applications/TimeMachineEjector Encrypted.app/Contents/MacOS/TimeMachineEjector Encrypted" --cli help
```

命令行 `status` 为只读查询；口令绝不通过命令行参数传递（也不提供 `password` 命令）。

## 工作方式

1. 备份前尝试 `diskutil mount <卷 UUID>`；若失败且 `diskutil info -plist` 显示卷为 `FileVault`/`Encryption` 且 `Locked`，进入解锁流程。
2. 通过 Security.framework 的 `SecItemCopyMatching` 直接读取登录钥匙串（优先按 `service`/`account` = 卷 UUID，找不到时按卷名与 `Encrypted Volume Password` 描述回退），授权属于本 app 而非 `/usr/bin/security`。首次读取该钥匙串条目时 macOS 可能弹出权限请求，选择「始终允许」即可让后续自动备份无感解锁。
3. 读取结果直接是原始 `Data`，不做十六进制解码：`12345678`、`deadbeef` 这类可打印口令按原文逐字节发送，NUL 等二进制字节同样完整保留。
4. 通过 stdin 把原始字节传给 `diskutil apfs unlockVolume <卷 UUID> -stdinpassphrase`（不经过命令行参数，不落盘）。
5. 重新读取卷信息确认 `MountPoint` 非空后才开始备份；备份结束后卸载整个物理盘，卷回到锁定状态。

## 构建与测试

需要 macOS 13 及以上、Xcode。bundle id 为 `com.blueanima.TimeMachineEjectorEncrypted`，显示名为 `TimeMachineEjector Encrypted`，版本 `1.4.0`（build 17）。

```sh
# 构建
xcodebuild -project TimeMachineEjector.xcodeproj -target TimeMachineEjector -configuration Debug build

# 运行单元测试（294 项：解析、状态与文案双语、菜单栏图标状态、加密卷解锁与钥匙串值格式兼容、权限三态、迁移与持久化、失败引导、自检、通知授权与引导、更新检查与失败重试、URL scheme、CLI、性能缓存、进入时间机器入口、菜单栏精简与关于窗口、状态行合并与手动项按需显示、备份结束边沿兜底卸载、每次外部挂载备份规则、refresh 计划与接线）
xcodebuild -project TimeMachineEjector.xcodeproj -scheme TimeMachineEjector -configuration Debug test
```

单元测试使用 mock 的 `diskutil` 输出、注入的钥匙串访问与权限探测闭包，不接触真实磁盘、钥匙串或系统权限。

若本机 Xcode 的测试宿主连接挂起，可先 `xcodebuild ... -scheme TimeMachineEjector -configuration Debug -derivedDataPath build build-for-testing`，再直接运行产出的测试包：

```sh
xcrun xctest "build/Build/Products/Debug/TimeMachineEjector Encrypted.app/Contents/PlugIns/TimeMachineEjectorTests.xctest"
```

（个别环境下需先把 app 内的 `TimeMachineEjector Encrypted.debug.dylib` 与 `__preview.dylib` 复制到 `.xctest/Contents/Frameworks/` 并重新 ad-hoc 签名。）

### 脚本

`scripts/` 下的脚本均支持 `--help`：

- `./scripts/install.sh`：构建 Release 并替换 `/Applications/TimeMachineEjector Encrypted.app`（`--no-launch` 可只安装不启动）。
- `./scripts/package.sh`：构建 Release 并在 `dist/` 生成可发布的 zip 与 dmg（`--skip-dmg` 可只生成 zip），同时校验签名与版本并打印 sha256。

## 常见问题

**解锁失败，错误 `-69464` / `This operation is restricted by Sandbox`？**
缺少「完全磁盘访问权限」。通过「关于」窗口中的「权限检查」按引导授权后重试；授权后仍失败时退出并重新启动应用。

**菜单里没有显示加密状态，或「解锁并挂载备份卷」不见了？**
加密卷状态只在备份卷已连接且为加密 APFS 卷时显示；手动解锁项只在卷已卸载且处于锁定状态时才出现（v1.3.4 起不可用时隐藏而不是灰显）。卷未连接时状态行显示「未连接」。

**点击「立即备份」后没有反应？**
「立即备份」仅在备份卷已连接且处于「已挂载」「已卸载（可安全拔出）」或「卸载失败」状态时可用。若解锁失败，本次备份会中止；未授权时会弹出权限引导窗口，卷未连接时状态行显示「未连接」。

**备份已结束，但备份盘还挂着没有自动卸载？**
v1.3.5 起除 `backupd` 的新备份通知外，还会在 `tmutil status` 从 Running=1 变为 Running=0 时触发一次边沿兜底卸载；两条路径共用同一幂等完成处理，不会重复卸载。若仍保持挂载，请确认未勾选「备份后保持挂载」「禁用自动卸载」，且卷未被其他进程占用（可查看「复制诊断信息」与系统日志）。

**盘挂载后没有立刻开始备份？**
v1.4.0 起每次外部挂载边沿都会立即强制发起 `tmutil startbackup`（10 分钟防抖，同一挂载会话只触发一次），只要系统「自动备份」开关开启；关闭自动备份时不会主动备份。新盘/无快照历史同样会触发。盘持续挂载超过 24 小时仍未备份时，仍会由 24 小时到点定时检查兜底发起；发起后若 60 秒内备份仍未启动，会重新卸载并记录「备份未开始」。本应用自挂载、手动解锁、进入时间机器与补录口令不会触发挂载备份。

**收不到系统通知？**
打开「关于」窗口查看「系统通知」状态行：若显示「系统通知：未授权」，说明应用内通知开关虽开启但系统已拒绝本应用通知，点击「打开通知设置」（或从菜单重新打开「系统通知」按提示）到「系统设置 → 通知」中允许本应用即可。诊断信息中也会显示对应状态（如 `Notification Authorization: denied`）。

**检查更新失败后会自动重试吗？**
自动检查（启动时检查更新）失败后会静默重试 1 次（延迟 10 秒），重试仍失败只记录日志、不打扰；手动「检查更新…」失败仍会弹出失败提示，不自动重试。

**为什么需要先在 Finder 里「记住密码」？**
应用不保存密码，也不弹密码输入框；它只读取登录钥匙串中由 Finder 写入的那条密码记录（若确实没有，可通过「输入卷密码…」补录）。首次访问该条目时 macOS 会弹权限请求，请选择「始终允许」授权给本应用，而不是 `/usr/bin/security`。

**应用会修改我的备份数据或格式化磁盘吗？**
不会。应用只执行挂载/解锁与卸载操作，并调用 `tmutil` 查看状态与启动备份。

## 隐私

- 密码与十六进制值不会出现在命令行参数、日志或任何文件中；日志只记录卷 UUID、命令状态码、错误文本与权限状态名。
- 应用不联网上传任何数据（「关于」窗口中的「项目主页」仅打开项目 GitHub 页面）。
- 应用不收集遥测，也不含自动更新组件。

## 更新日志

### v1.4.0 — 2026-12-31

巡检改进（通知授权引导、接线层可测试性、每次外部挂载都备份、更新检查失败有限重试）：

- **通知授权引导**：新增 `NotificationAuthorizationState` 与 `UserNotificationService.fetchAuthorizationState()`（仅非测试环境查询系统通知设置）；「关于」窗口新增系统通知授权状态行，与完全磁盘访问权限状态行并列，状态为 denied 时显示引导提示与「打开通知设置」按钮（深链 `x-apple.systempreferences:com.apple.Notifications-Settings.extension`，旧系统回退 `com.apple.preference.notifications`）；菜单从关到开切换「系统通知」时若系统授权为 denied，弹出提示并提供打开通知设置；诊断信息新增 `Notification Authorization` 行。启动时只查询状态、不弹窗。
- **接线层可测试性**：新增 `BackupRefreshPlanner`（`BackupRefreshInput` / `BackupRefreshPlan` / `BackupRefreshPlanExecutor`），把 `refresh()` 末尾的完成处理边沿与挂载备份检查副作用抽成纯计划，AppDelegate 只按计划执行；新增 `MountBackupSessionTracker`、`BackupFlowDepth` 与可注入通知中心的 `MountObserverCoordinator`；补齐注册幂等、stop 移除、回调触发、流程深度屏蔽外部边沿、计划执行器接线契约等单测。
- **每次外部挂载都备份**：外部挂载边沿到达即强制发起 `tmutil startbackup`（不带 `--auto`）；同一挂载会话只触发一次，10 分钟最短防抖（`ScheduledBackupPolicy.mountBackupDebounce`），尊重系统「自动备份」开关，新盘/无快照历史同样触发；保留 24 小时到点定时检查作为兜底，60 秒未启动仍重新卸载并记录「备份未开始」；本应用自挂载/手动解锁/进入时间机器/补录口令不触发。
- **更新检查失败有限重试**：新增 `UpdateRetryPolicy`；自动检查失败后最多重试 1 次（延迟 10 秒，可随 `launchUpdateTask` 取消，受 `isCheckingUpdate` 防重入），重试仍失败则静默记日志；手动检查保持现有失败弹窗、不重试。
- 版本升至 `1.4.0`（build 17），新增/更新单元测试，单元测试增至 294 项。

### v1.3.6 — 2026-12-30

盘挂载即检查是否到备份时间，到点立刻主动发起强制备份：

- 背景：现场排查发现备份盘挂载后 macOS 可能延迟约 28 分钟才自行启动备份（如 19:05 挂载、19:33:42 才启动）。本版改为「挂载即查到点并强制备份」。
- 在 `refresh()` 中检测外部挂载边沿，一旦从「未挂载」变为「已挂载」便立即执行到点检查，不再等待 5 分钟定时轮询；本应用自身挂载/卸载流程通过深度标记排除，避免假边沿与重复触发。
- 定时/挂载检查允许 `.connected`（已挂载）与 `.ejected`/`.ejectFailed`（需挂载），已挂载状态下到点也主动发起；统一改用不带 `--auto` 的 `tmutil startbackup` 强制启动，避免 backupd 因电源等条件静默不启动（仍以系统「自动备份」开关和到点节奏为前提）。
- 沿用 `max(lastBackupDate, lastAttempt) + interval` 限流与 60 秒兜底重新卸载，尊重每日一次节奏，不因一天内多次插拔而重复备份；v1.3.5 的完成处理与边沿兜底卸载语义不变。
- 修复 v1.3.5 边沿兜底卸载接线：`handleBackupFinished` 显式接收 `refresh()` 覆盖前捕获的 `wasBackupRunningBeforeUpdate` 并经 `BackupCompletionPolicy.makeState` 构造状态，避免边沿信息被覆盖导致兜底卸载失效；手动解锁 / 进入 Time Machine / 口令补录期间标记应用自挂载流程，不被误识别为外部挂载边沿。
- 新增 `ScheduledBackupPolicy` 纯决策逻辑、`BackupCompletionPolicy.makeState` 与 22 项单元测试，单元测试增至 256 项。

### v1.3.5 — 2026-12-30

修复 backupd 未发出新备份通知时备份结束不自动卸载的问题：

- 根因：自动卸载此前只由 `com.apple.backupd.NewSystemBackupAvailableNotification` 驱动；当备份中断、未提交新快照或系统未发出该通知时，即使应用已通过 `tmutil status` 观测到 Running 从 1 落 0，也不会触发卸载，卷一直保持挂载。
- 新增「备份运行→结束」边沿兜底自动卸载：`refresh()` 在 `wasBackupRunning == true && !isRunning` 时汇入与通知路径同一套完成处理（禁用开关、备份后保持挂载、完成通知去重、失败记录一致）；仅在真正边沿触发一次，手动解锁挂载查看备份文件、打开菜单或静态挂载均不会误卸载。
- 两条路径通过「本次备份已处理」标记幂等去重（`isRunning` 上升沿重置）：通知先到则边沿跳过，边沿先卸载则迟到通知只保留 `BackupMonitor` 日志、不重复卸载与通知；卸载目标整盘解析逻辑不变。
- 新增 17 项边沿真值表、幂等去重与开关条件单元测试，单元测试增至 234 项。

### v1.3.4 — 2026-12-29

菜单栏再精简：状态合并为一行，手动兜底项按需显示：

- 状态行由两行合并为一行：「卷名：状态」与「最近备份」用 ` · ` 连接，如 `DATA：未连接 · 最近备份：昨天 18:52`（英文 `DATA: Not Connected · Latest backup: Yesterday 6:52 PM`）；没有最近备份时只显示状态，无备份目的地时仍显示「无备份磁盘」。
- 「解锁并挂载备份卷」「输入卷密码…」「立即卸载」三项手动兜底项改为按需显示：条件满足才出现在菜单里，不满足则隐藏、不再常驻灰显占位；自动解锁 → 备份 → 自动卸载的主流程不变。
- 显隐与可用性取自同一套判定，隐藏的条目必然不可用；整组条目都被隐藏时，相邻分隔线自动合并，菜单不会出现空组或连续分隔线。
- 新增状态行合并、三项手动项显隐真值表与分隔符处理单元测试 32 项，单元测试增至 217 项。

### v1.3.3 — 2026-12-29

菜单栏精简与「关于」主窗口：

- 菜单栏移除「权限检查…」「运行自检…」「复制诊断信息」三项，不新增任何菜单项；这三项能力完整并入点击「关于 TimeMachineEjector Encrypted 1.3.3」打开的「关于」主窗口。
- 「关于」窗口展示应用图标、应用名与版本 `1.3.3 (build 13)`、简短说明，以及当前完全磁盘访问权限状态（已授权 / 未授权 / 未知，随权限变化与语言切换即时刷新）。
- 「关于」窗口提供「权限检查」「运行自检…」「复制诊断信息」「项目主页」四个按钮；复制成功后显示「已复制到剪贴板」简短反馈；「项目主页」保留原「关于」菜单打开 GitHub 页面的入口。
- 失败引导中的「运行自检…」、URL scheme `tmejector://status|selfcheck` 与 `--cli` 底层能力保持不变。
- 新增菜单栏精简与「关于」窗口单元测试 8 项，单元测试增至 185 项。

### v1.3.2 — 2026-12-29

图标统一：

- 菜单栏图标与应用图标统一为时间机器符号（Apple SF Symbol `externaldrive.fill.badge.timemachine`：外置备份盘 + 时钟回环箭头）：正常态与备份中显示同一图标，备份中继续在图标旁显示进度（`…` / `42%`）。
- 异常态（最近一次操作失败、备份超期或卸载失败）仍显示感叹号徽章（`externaldrive.fill.badge.exclamationmark`）。
- 继续使用系统模板图，随 macOS 浅色/深色外观自动反色，不引入彩色位图。
- 新增菜单栏图标状态单元测试 9 项，单元测试增至 177 项。

### v1.3.1 — 2026-12-29

图标焕新：

- 采用 macOS 液态玻璃（Liquid Glass）风格图标：浅蓝玻璃高光底色配合半透明立体图形与柔和光晕。
- 保留时间机器主题：以系统原生「外置备份盘 + 时钟回环箭头」符号为主体，辨识度更高，也更贴合系统应用风格。

### v1.3.0 — 2026-12-28

新增功能：

- 新增「进入时间机器」菜单项（紧跟「立即备份」）：备份卷已挂载时点击直接进入系统 Time Machine 浏览界面（时间轴 + 恢复文件）。
- 备份卷处于「已卸载（可安全拔出）」或加密锁定状态时，点击会先自动解锁并挂载，挂载成功后自动进入浏览界面；挂载失败则照常记录失败原因且不打开。
- 钥匙串缺密码或条目不可读时，弹出既有的密码补录窗口；补录保存成功后自动进入时间机器。
- 未配置备份盘、备份盘未连接、或尚未记录备份卷 UUID 时，入口置灰不可用。
- 单元测试增至 168 项。

### v1.2.1 — 2026-12-28

安全与正确性修复：

- 钥匙串读写改为 Security.framework（`SecItemAdd` / `SecItemUpdate` / `SecItemCopyMatching`）：授权归属本 app，不再经 `/usr/bin/security` 与命令行参数传递；口令只以原始字节经 stdin 交给 `diskutil`。
- 形似十六进制的正常口令（如 `12345678`、`deadbeef`）不再有被误解码的风险：条目 description 是唯一的值格式判据。
- 兼容 v1.2.0 补录写入的钥匙串条目（值以 hex 文本保存）：读取时自动解码使用，用户补录时自动升级为原始字节格式，**无需任何手动操作**；Finder/系统写入的条目按原始字节直接使用。
- 修复向 `diskutil` 写入口令时子进程提前退出可能触发 SIGPIPE 导致应用退出的问题（`F_SETNOSIGPIPE`）。
- 修复权限引导窗口的「打开系统设置」：退出或关闭系统设置后，应用与权限窗口自动回到前台并即时刷新授权状态（不再依赖不会触发的应用激活通知；通知 + 轮询兜底）。
- 单元测试增至 153 项。

### v1.2.0 — 2026-12-27

- 新增失败原因可见：解锁/挂载/卸载失败时菜单显示具体原因，点击弹出引导窗口给出处理步骤与一键操作（11 类失败）。
- 新增首次自检（「运行自检…」）：逐项检查完全磁盘访问权限、备份目的地、卷 UUID、钥匙串密码、解锁能力、登录启动与自动备份。
- 新增钥匙串密码补录：钥匙串缺密码时弹出安全输入框，输入一次、验证后写入钥匙串，之后自动备份无需再输入。
- 新增系统通知：备份完成、失败、超期本地通知（可开关），点击直达引导。
- 新增菜单栏备份进度百分比与异常角标、备份超期提醒、多备份盘「其他备份卷」、卸载安全提示（同盘其它卷正在使用时列出）。
- 新增「立即卸载」「备份后保持挂载」、诊断信息复制（脱敏）、更新检查（手动/启动时，默认关闭）。
- 新增 URL scheme（`tmejector://`）、App Intents（快捷指令）与 `--cli` 命令行入口。
- 性能优化：菜单打开静止态轮询降频、只读命令短时缓存、附加目的地查询去抖。
- 单元测试增至 132 项。

### v1.1.0 — 2026-12-27

- 新增应用内中英文切换（跟随系统 / 简体中文 / English），菜单、状态、权限窗口与日期格式全部双语化并持久化。
- 新增启动时「完全磁盘访问权限」检查与指引式引导窗口（三步说明、打开系统设置、重新检测、不再自动提示）；解锁被沙箱拒绝时联动提示；菜单新增「权限检查…」。
- 新增打包脚本 `scripts/package.sh`，发布 zip 与 dmg 安装包。
- 单元测试增至 59 项。

### v1.0.0 — 2026-12-26

- 基于 wata/TimeMachineEjector v1.1.0（MIT，commit `2b0d901`）创建 fork。
- 新增加密 APFS 备份卷自动解锁挂载、手动解锁菜单项、加密卷状态、备份进度百分比、中文菜单与状态文案。
- 新 bundle id `com.blueanima.TimeMachineEjectorEncrypted`，一次性迁移旧 `dev.wata.TimeMachineEjector` 的卷 UUID 缓存。
- 移除 Sparkle 自动更新与 appcast。

## 来源与许可

本项目 fork 自 [wata/TimeMachineEjector](https://github.com/wata/TimeMachineEjector)（v1.1.0，commit `2b0d901`）。上游代码遵循 MIT License，原版权与署名完整保留：

```
Copyright (c) 2021 Wataru Nagasawa
```

本 fork 的修改部分追加 `Copyright (c) 2026 blueanima`，完整条款见 [LICENSE](LICENSE)。
