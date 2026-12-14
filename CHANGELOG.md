# 变更记录

## 未发布

首次整理为可独立构建的 Swift Package Manager 项目。以下功能随当前源码提供。

- macOS SwiftUI 工作台和 `obf-workbench` 命令行工具，支持简体中文、繁体中文、英语、日语、韩语和德语。
- 项目副本、方案管理、IPA 处理、完整性检查、版本对比、离线报告和崩溃日志还原。
- 环境检测、应用内选择 Xcode、内置 JavaScript 组件及校验修复。
- App Store Connect 团队 API Key 直传与 `altool` 兼容方式。自动化测试使用模拟服务。
- 随仓库提供的 iOS 样例工程、临时测试包、macOS CI、打包脚本和发布前文件检查。

当前打包目标为 macOS 14 及以上的 Apple 芯片 Mac。本地构建使用临时签名，尚未完成 Developer ID 签名和公证。
