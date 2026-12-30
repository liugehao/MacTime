# MacTime · 时限 — 安装与使用指南

MacTime 是 macOS 使用时间管理工具，支持每日额度、定时休息、应用限额和 Telegram 远程管理。

## 1. 下载与安装

系统要求：macOS 14 Sonoma 或更新版本；安装需要管理员账户授权。

从 [GitHub Releases](https://github.com/liugehao/MacTime/releases/latest) 下载与你的 Mac 芯片匹配的文件。可在苹果菜单 → 关于本机查看芯片或处理器。

| 文件 | 用途 |
| --- | --- |
| MacTime-arm64.pkg | Apple Silicon（M 系列） |
| MacTime-x86_64.pkg | Intel Mac |
| User-Guide.md | 本指南 |
| Uninstall-MacTime.command | 卸载工具 |
| SHA256SUMS.txt | 文件完整性校验值 |

1. 管理者应先在测试账户或测试虚拟机中体验，保留独立管理员账户作为恢复入口。
2. 若运行了开发预览，请先退出，避免与安装版同时运行。
3. 双击匹配的 PKG 安装包，按提示输入管理员账户密码。
4. 安装完成后退出登录，重新登录需要管理的标准用户账户。
5. 在“应用程序”中打开 MacTime（`/Applications/MacTime.app`）。此安装方式使用传统 LaunchDaemon / LaunchAgent，无需点击“注册后台服务”。

当前安装包使用 ad-hoc 应用签名，没有 Developer ID 安装包签名，也未经 Apple 公证。若 macOS 提示无法验证开发者，确认来源与校验值后，可查看系统设置 → 隐私与安全性是否提供针对本次安装的允许打开选项。不要全局关闭 Gatekeeper 或 SIP。

可在终端计算下载文件的 SHA-256 并与 SHA256SUMS.txt 中相应行比较，例如：

```sh
shasum -a 256 ~/Downloads/MacTime-arm64.pkg
```

Intel 版将文件名替换为 MacTime-x86_64.pkg。校验值用于确认文件完整性，不能替代可信来源和 Apple 公证。

## 2. 首次设置

新安装默认不启用时间管控。

1. 打开 MacTime，按提示使用管理员授权完成首次设置。
2. 设置至少 10 字符的管理密码并妥善保管。
3. 在“时间规则”配置工作日、休息日每日可使用时长，以及每轮使用时间、休息时间和允许/禁止时段。
4. 在“提醒与快捷键”检查提示音、提前提醒以及打开设置的快捷键。
5. 确认规则、管理密码与恢复入口可用后，勾选“启用时间管控”，点击“保存并生效”。

建议先设置宽松的规则进行测试，确认基本功能正常后再缩短额度或启用更严格的时段限制。不要对唯一管理员账户启用强制限制。

## 3. 日常使用

- 菜单栏：沙漏图标悬停后显示剩余时间、主动休息和浮窗设置。
- 设置窗口：默认按 Control + Option + Command + T 打开；也可再次打开应用。
- 概览：查看今日额度、本轮时间、当前规则及状态。
- 主动休息：从概览或菜单栏启动；休息完成后可点击“继续使用”。
- 应用限额：可配置单个应用或多个应用共享的额度。
- 关闭设置窗口不会停止后台计时。
- 锁屏、睡眠和已确认的休息界面会暂停使用时间统计。

## 4. Telegram 远程管理（可选）

不使用 Telegram 也能进行本地时间管理。

1. 从 Telegram 官方 [BotFather](https://t.me/BotFather) 创建专用于 MacTime 的机器人（发送 /newbot），取得 Bot Token。
2. 在 MacTime 完成管理验证，打开“Telegram”页，粘贴 Token、确认专用机器人并点击验证。如需要代理，先保存后台代理设置。
3. 点击“生成绑定二维码”，用手机扫码并点击 Start。
4. 核对手机与 Mac 的六位短码，在 Mac 重新完成管理验证并确认绑定。
5. 发送 /status 检查连接；发送 /help 查看支持的指令。

| 指令 | 作用 |
| --- | --- |
| /status | 查看状态 |
| /rules | 查看及调整时间规则 |
| /lock 30m | 远程锁定 30 分钟 |
| /unlock | 解除远程锁及主动休息 |
| /addtime 30m | 增加今日额度 |
| /reducetime 30m | 减少今日额度 |
| /allow 30m | 临时放行 |
| /pause 30m | 暂停管控 |
| /resume | 恢复管控 |
| /disable | 持续停用管控（保留后台连接） |
| /message 文字 | 发送留言 |

敏感操作需要二次确认。临时放行仍会统计实际用量，不等于增加每日额度。不要公开 Bot Token，也不要让多个 MacTime 实例同时使用同一个机器人。更多指令见[项目 README](https://github.com/liugehao/MacTime#telegram-绑定)。

## 5. 升级和卸载

### 升级

从 Releases 下载适合当前 Mac 芯片的新版本安装包，直接安装，然后退出登录并重新登录。升级前建议确认独立管理员账户和恢复入口可用，并备份重要数据。正常升级设计为保留规则、使用记录和密钥，暂不提供自动更新功能。

### 卸载

使用独立管理员账户，从官方 Release 下载 Uninstall-MacTime.command。打开终端并运行：

```sh
/bin/zsh ~/Downloads/Uninstall-MacTime.command
```

按提示输入管理员账户密码。脚本会停止并删除后台服务与应用，保留规则、使用记录和密钥。重新安装后可恢复这些数据；卸载不等同于彻底删除个人数据。

## 6. 常见问题

- 无法连接后台服务：确认已安装 PKG 并重新登录；检查系统设置 → 通用 → 登录项与扩展中的后台项目。不要反复注册 SMAppService。
- 设置窗口不见了：按默认快捷键 Control + Option + Command + T，或者从“应用程序”再次打开 MacTime。
- 管理密码忘记：使用独立管理员账户和应用中的“管理员恢复密码”功能；不要删除数据库来解锁。
- Telegram 无响应：确认 Token、机器人绑定和后台网络/代理正常。浏览器能访问 Telegram 不代表后台服务也能连接。

## 7. 当前已知限制

当前为开发预览性质的发行版。严格的系统登录拦截、防绕过、Apple 签名与公证、不同 macOS 版本及 Intel 机器上的实机兼容性仍需进一步验收。自动化编译和测试通过不代表这些项目已经完成。

问题反馈：[GitHub Issues](https://github.com/liugehao/MacTime/issues)。请附上 macOS 版本、芯片、MacTime 版本及必要截图；不要附上管理密码、Telegram Token 或其他敏感数据。
