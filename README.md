# MacTime · 时限

原生 macOS 使用时间管理项目，当前版本 **0.1.5 开发原型**。应用在后台计时，通过菜单栏沙漏查看剩余时间，或用全局快捷键打开设置。

包含原生应用、时间规则引擎、SQLite 持久化、独立系统服务和 Telegram 接入。**严格登录限制、可靠防绕过和正式签名服务的安装仍待验收。**

## 下载安装

在 [GitHub Releases](https://github.com/liugehao/MacTime/releases/latest) 下载与 Mac 芯片匹配的安装包（macOS 14 或更新版本）：

- `MacTime-arm64.pkg`：Apple Silicon（M 系列）。
- `MacTime-x86_64.pkg`：Intel Mac。
- `User-Guide.md`：[安装及使用指南](Documentation/User-Guide.md)，包含首次设置、日常使用、Telegram、升级与卸载。
- `Uninstall-MacTime.command`：卸载脚本，保留规则、用量和密钥。
- `SHA256SUMS.txt`：下载文件的 SHA-256 校验值。

安装需要管理员授权，安装或升级后请退出登录并重新登录。当前发行包使用临时（ad-hoc）代码签名，安装包未使用 Developer ID 签名，也未经 Apple 公证，macOS Gatekeeper 可能阻止打开。请确认下载来源及校验值，不要关闭系统安全保护。正式签名与公证见下文。

### 发布新版本（维护者）

GitHub Actions 使用 Intel macOS 构建服务器运行原生单元测试，并分别编译打包 Intel 和 Apple Silicon 版本（ARM64 交叉编译）。两个架构都验证二进制架构和应用签名；ARM64 原生运行仍需 Apple Silicon 实机验证。向 GitHub 推送 `v` 开头的版本标签后，两个构建都成功才会自动创建 Release 并上传安装包、使用指南、卸载脚本和校验值。Release 正文使用 [发行说明模板](Documentation/Release-Notes.md) 加上 GitHub 自动生成的版本变更。

更新 `Configuration/Info.plist` 的 `CFBundleShortVersionString` 和 `CFBundleVersion`，提交并推送修改，然后推送与应用版本一致的标签。例如当前应用版本为 `0.1.5`：

```sh
git push origin main
git tag v0.1.5
git push origin v0.1.5
```

在仓库的 **Actions** 页面可查看构建进度，也可以手动运行 `Build and release MacTime`，不推送标签时只构建可下载的工作流产物，不发布 Release。

## 先体验

在 macOS 14 或更新版本上，使用带 Swift 5.10 或更新版本的 Xcode 工具链。在项目目录运行：

```sh
./Scripts/preview.sh
```

首次运行会构建并打开 `dist/MacTime.app`。修改源码后，先运行 `./Scripts/build-app.sh` 重新构建，再启动预览。

1. 设置一个至少 10 字符的管理密码。
2. 在“时间规则”调整每日额度和使用/休息周期。
3. 在“提醒与快捷键”预览提醒、设置快捷键。
4. 检查规则后，勾选“启用时间管控”并保存，才会开始执行限制。
5. 关闭窗口后按 **⌃⌥⌘T** 再次呼出；再次打开同一应用也能找回入口。

预览数据独立保存在 `~/Library/Application Support/MacTime-Preview/`。预览不会安装 root 服务，不提供系统级防退出保护。请先使用未启用状态检查界面与提醒，不要把预览当作无法绕过的锁定。

## 已有功能

- 工作日/休息日额度、指定日期覆盖、允许使用时段和未来 14 天预览。
- 累计使用 X 分钟后连续休息 Y 分钟；跨午夜不清空本轮记录。
- 单个应用额度和共享组额度；前台使用统计、到时请求退出。
- 默认 5/3/1 分钟提醒，可修改；多显示器提醒与基础休息界面。
- 快捷键录制、冲突检测、关闭设置继续后台运行。
- PBKDF2 管理密码、连接绑定的管理会话、系统管理员恢复入口。
- SQLite 事务保存、远程指令去重、异常保存状态提示。
- Telegram Token 验证、扫码绑定、双端短码确认、状态、锁定、加时、临时放行、暂停、恢复和持续停用。
- 独立 root 服务与用户会话组件，使用代码签名约束验证 XPC 对端。

实际完成度与已知限制见 [开发状态与验收](Documentation/开发状态与验收.md)。

## Telegram 绑定

1. 在手机 Telegram 打开官方 [BotFather](https://t.me/BotFather)，发送 `/newbot` 创建专用机器人。
2. 在本软件完成管理验证；将 Bot Token 粘贴到“Telegram”页，勾选专用机器人确认，点击验证。
3. 如需代理，先在该页选择后台代理并保存，再验证 Token。浏览器可访问不代表后台网络已经可用。
4. 点击“生成绑定二维码”，手机扫码后点击 Start，核对手机与 Mac 的六位短码。
5. 在 Mac 重新完成管理验证后确认绑定；出于保护，确认要求最近一分钟内通过密码验证。
6. 在手机发送 `/status` 测试双向通信。

不需要 `api_id`、`api_hash` 或 Telegram 登录验证码。一个机器人只交给一台 Mac 轮询。已有 webhook 的机器人会被拒绝，防止影响其他服务。程序不会显示或输出已保存 Token。

常用命令：

```text
/status
/rules
/lock 30m
/lockin 5m
/cancellock
/unlock
/addtime 30m
/reducetime 30m
/allow 30m
/skipbreak
/pause 30m
/resume
/disable
/help
```

`/allow` 临时覆盖整机规则和当前远程锁，应用额度保留；真实用量继续累计。敏感操作需要手机按钮二次确认。`/unlock` 解除远程锁和主动休息。`/disable` 保留后台服务以便远程恢复，不停止进程。

在私聊发送 `/rules`，或从 `/status` 点“时间规则”。先选择今天、明天、工作日、休息日、星期几或指定日期，再选择要修改的项目。全局提醒可直接从时间规则首页进入。每项提供预设值；点“自定义…”可直接输入值。预览后点“确认执行”保存，点“返回”或“取消”可以退出当前步骤。

选中今天、明天或指定日期后，可以点“设为工作日”或“设为休息日”，整套复制当前的对应默认规则到该日期，并覆盖该日期原有设置。确认时会列出额度、使用与休息时长、允许与禁止时段。也可发送 `/setrule tomorrow use weekend` 或 `/setrule 2031-02-28 use weekday`。

Mac 的“概览”和“时间规则”、Telegram 的 `/status` 和 `/rules` 首页都显示今日已保存的允许和禁止时段、所用规则及当前执行状态。Telegram 保存后也会返回这一状态。

### 收发文字消息

在已绑定的 Telegram 私聊中直接发送文字，或用 `/message 文字` 发给 Mac。在 MacTime 侧栏打开“消息”即可查看最近 30 条来信、发送消息给绑定的 Telegram 管理者。限制界面也提供“Telegram 消息”入口。每条消息最多 1000 字。

如果 Telegram 正在等待规则或时长输入，可用 `/message 文字` 直接发送留言，或从 `/status` 打开“发送消息”。

锁定前的提醒会播放约 3 秒提示音。可在 MacTime 的“提醒与快捷键”中试听或关闭。

也可以用命令直接进入修改确认：

| 命令 | 设置 |
| --- | --- |
| `/setrule weekday daily 120` | 工作日每日额度 120 分钟。填 `0` 表示零额度，填 `unlimited` 表示不限 |
| `/setrule weekend work 45` | 休息日每轮使用 45 分钟 |
| `/setrule today rest 15` | 当天规则每轮连续休息 15 分钟 |
| `/setrule weekday allow 09:00-12:00,14:00-21:00` | 替换工作日允许时段 |
| `/setrule weekend block 00:00-07:00,22:00-24:00` | 替换休息日禁止时段 |
| `/setreminders 5,3,1` | 全局提前 5、3、1 分钟提醒 |

`/setrule` 也支持 `mon` 到 `sun` 和 `YYYY-MM-DD`。时段填 `clear` 清空对应列表。跨午夜的时段按 Mac 时区拆成两段。每日额度和时段保存后生效，每轮使用和休息时长从下一轮生效。

`/reducetime 30m` 经确认后扣减 Mac 当天的总额度，最低为零，并保留实际用量。次日恢复按当日规则计算。今日额度为不限时，可先通过 `/setrule today daily 120` 设置一个有限额度。Mac 的管理快捷操作也提供今日减 15 或 30 分钟。

## 正式系统服务构建

需要自己的 Apple Developer ID Application 签名身份。此项目不会在构建或测试期间安装、批准或启动 root 服务。

```sh
SIGNING_IDENTITY='Developer ID Application: …' ./Scripts/build-pkg.sh
```

如果提供 `INSTALLER_IDENTITY`，安装包也会签名。正式分发还需要提交 Apple 公证；本项目未代替开发者完成该步骤。

安装包把应用安装到 `/Applications/MacTime.app`，文件归属与权限需由管理员保护。程序拒绝从普通用户可写的应用目录注册 root 服务，防止服务程序被替换。

安装后在目标受控账户打开应用，点击注册后台服务，按系统提示批准后台项目，再完成软件首次设置。使用者应是标准账户；系统管理员保留最终停用与恢复权限。

文件与进程划分：

```text
MacTime.app
  Contents/MacOS/MacTime          按需界面、快捷键、会话采集、提醒和限制界面
  Contents/MacOS/MacTimeDaemon    root 规则服务、SQLite、管理验证、Telegram
  Contents/Library/LaunchDaemons  SMAppService 系统服务描述
  Contents/Library/LaunchAgents   目标用户会话启动描述
```

在配置期间前台程序已运行时，launchd 会话进程等待同一用户锁，前台程序结束后接替；始终只有一个活动采集/界面实例。预览与正式模式使用不同的锁和数据。

## 开发与验证

环境：Xcode 工具链、Swift 5.10+、macOS 14+。

```sh
swift build
swift test
./Scripts/build-app.sh
./dist/MacTime.app/Contents/MacOS/MacTime --diagnose
```

Xcode 可直接打开 `Package.swift`。项目无需第三方 Swift 依赖，使用系统 SQLite、Security、AppKit、SwiftUI、ServiceManagement 和 Carbon。

```text
Sources/TimeCore        纯规则、数据模型、通信模型
Sources/ServiceKit      权限、数据保存、后台服务、Telegram
Sources/MacTimeApp      原生设置界面、快捷键、提醒与限制执行
Sources/MacTimeDaemon   系统服务入口
Tests/TimeCoreTests     时间规则与授权回归测试
Configuration          应用与 launchd 配置
Scripts                构建、预览与安装包生成
Documentation          当前验收状态、示例日期配置
```

离线恢复：管理者可在独立管理员账户中通过系统后台项目管理停止服务，或修复安装。不要删除数据库来“解锁”，这会破坏用量与审计记录。当前版本尚未提供正式卸载向导，不能作为完整发行版交付。

## 无需付费证书的本地自用安装

运行 `./Scripts/build-local-pkg.sh` 生成 `dist/MacTime-Local.pkg`。安装包通过管理员授权安装传统 LaunchDaemon/LaunchAgent，无需 Developer ID；本地 XPC 对端通过管理员保护目录中的可执行文件签名哈希校验。安装和升级后需退出登录并重新登录，应用内不需要再注册 SMAppService。

请先在克隆虚拟机中验证。预览与本地服务数据分开，首次设置默认不启用管控。卸载使用 `Scripts/uninstall-local.command`（管理员账户），保留规则、用量和密钥。此方式不提供 Apple 公证，也不代表严格防绕过或登录拦截已经完成。

时间规则支持在工作日、休息日和指定日期分别添加多个允许时段与禁止时段。允许列表为空表示全天可按额度使用；禁止时段优先，开始时间包含、结束时间不包含。跨午夜拆成两段（例如 22:00–24:00、00:00–07:00）。时段设置随“保存并生效”提交，整机临时放行仍可由管理者覆盖时段限制。

主动休息：概览中的“立即休息”无需管理密码，进入全屏休息界面；完成连续休息后等待点击“继续使用”，等待期间不扣时间。已移除空闲暂停设置，解锁期间统一持续计时，包括无键鼠输入的视频播放；锁屏、睡眠和已确认的休息界面暂停扣时。旧配置中的空闲选项仅保留用于数据兼容，不再影响计时。

主动休息可通过限制界面的“结束主动休息，继续使用”提前结束，保留本轮和每日真实用量，不重置休息周期。Telegram `/unlock` 同时解除远程锁和正在进行的主动休息；每日额度、时段和到时强制休息不受影响。到时强制休息仍需管理者使用 `/skipbreak` 并确认。


日常界面：完成配置后启动不自动显示主设置窗口；通过全局快捷键打开。菜单栏沙漏图标支持悬停展开，显示今日和本次剩余、主动休息、小浮窗开关和浮窗透明度滑块（0%–65%）。浮窗显示今日剩余、本次剩余和主动休息，临时放行时显示放行剩余。开关和透明度自动记住，限制期间浮窗隐藏。首次未配置或服务连接失败仍显示设置入口。

Telegram 时长选择：从菜单发送 /allow、/pause、/addtime、/reducetime、/lock、/lockin 时，可直接点选 5/15/30 分钟或 1/2 小时，也可在 5 分钟内回复 45m 等时长；/cancel 取消。按钮绑定当前选择及规则版本，过期或规则变化后拒绝执行。放行、暂停和扣减额度需要二次确认；完整命令继续支持。
