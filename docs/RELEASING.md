# 发布流程

源码仓库和应用安装包分开管理。请先在私有仓库完成验证。公开仓库、创建标签、发布 Release 和向 Apple 提交应用都需要维护者单独决定。现有 CI 没有这些权限。

## 1. 核对源码

- 检查 `LICENSE` 的年份、权利人以及 [第三方声明](../THIRD_PARTY_NOTICES.md)。确认新增代码、素材、演示图片、词库、规则和模板的来源与再分发授权。
- 确认版本号、构建号和 [变更记录](../CHANGELOG.md) 一致。应用版本和构建号在 [build_app.sh](../Scripts/build_app.sh) 中设置。
- 使用 `git status --short` 确认工作区状态，检查提交作者邮箱和历史。检查脚本只覆盖当前文件，无法找出已从工作树删除的历史凭据。
- 从即将发布的提交重新检出干净副本，运行 `bash Scripts/ci.sh`。记录 Swift、Xcode 和 iOS SDK 版本，查看跳过项和失败原因。
- 在 GitHub 上确认对应提交的 CI 通过。按仓库方案配置 `main` 的合并检查。确认对外公开后再启用[私密漏洞报告](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository)和[推送保护](https://docs.github.com/en/code-security/concepts/secret-security/push-protection)。切换可见性前再次查看历史、Actions 日志和附件。

## 2. 本机预览包

```bash
bash Scripts/package_preview.sh
cd dist
shasum -a 256 -c ObfuscatorWorkbench-*-macOS-arm64-adhoc.zip.sha256
```

脚本重新构建应用，以临时签名打包本机预览版。它会在临时目录解压归档，验证签名、文件内容和常见敏感信息，再写入 `dist/`。此包只用于本地验证。它没有 Developer ID 签名或 Apple 公证。版本和构建号不变时，重新打包会替换同名预览文件。

## 3. 面向普通用户的构建

使用专用的受保护构建环境。先确认分发身份和 Bundle ID。按 Apple 的 [Developer ID 分发与公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 操作。

1. 在签名前完成全部资源复制，核对 `Contents/Resources/LICENSE`、第三方许可、六种语言和 JavaScript 组件校验值。
2. 使用 Developer ID Application 身份签署应用，启用 Hardened Runtime 并加入安全时间戳。签名项目及权限清单应与实际包结构匹配。
3. 使用 `notarytool` 提交公证并等待成功。将公证票据附加到应用后重新验证，最后再压缩并计算 SHA-256。
4. 在另一台符合要求的 Mac 上，从实际下载入口验证签名、Gatekeeper、首次启动、语言切换、样例扫描和本机验包。先确认没有开发者工具时的提示，再检查装有 Xcode 的流程。
5. 由维护者在 [GitHub Releases](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases) 选择已验证的提交，附上按版本和架构命名的安装包、校验文件、最低系统要求和已知限制。首个试用版本可标为预发布。

普通 Pull Request 的 CI 仅需读取源码。不要将签名密钥、公证凭据或 App Store Connect 密钥放进测试任务。[GitHub Actions 安全指南](https://docs.github.com/en/actions/reference/security/secure-use)
