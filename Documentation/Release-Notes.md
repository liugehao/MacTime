## 下载与安装

系统要求：macOS 14 或更新版本。

- **MacTime-arm64.pkg**：Apple Silicon（M 系列芯片）
- **MacTime-x86_64.pkg**：Intel Mac
- **User-Guide.md**：随本次发行附带的完整安装及使用指南。
- **Uninstall-MacTime.command**：卸载脚本（保留规则和记录）
- **SHA256SUMS.txt**：文件完整性校验值

安装需要管理员授权。安装或升级完成后，请退出登录并重新登录。新安装默认不启用时间管控。

## 签名与当前限制

应用使用免费的 ad-hoc 签名，安装包没有 Developer ID 签名或 Apple 公证，Gatekeeper 可能阻止打开。请确认下载来源、核对校验值，不要全局关闭系统安全保护。

当前是开发预览性质的发行版。GitHub CI 在 Intel macOS 上运行单元测试并交叉编译 ARM64 安装包，两个架构均校验二进制和签名；ARM64 的原生运行、严格防绕过、系统登录拦截及跨机型实机兼容性仍需验证。建议先在独立测试账户或虚拟机体验，并保留管理员恢复入口。

## 版本变更

以下变更记录由 GitHub 根据版本自动生成。
