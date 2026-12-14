# 安全报告

## 维护范围

当前维护 `main` 分支。项目还没有承诺长期支持的稳定版本。报告问题时请提供可复现的提交号、macOS 和 Xcode 版本。

## 私下报告

如果仓库的 **Security** 页面提供 **Report a vulnerability**，请使用 [GitHub 私密漏洞报告](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/security/advisories/new)。如果该入口不可用，请通过邀请你加入项目的私下渠道联系维护者 [@SuperLuckyFruit](https://github.com/SuperLuckyFruit)。没有现成渠道时，可在 Issue 中仅请求建立私下联络，不要公开问题细节。

请说明受影响的功能、触发条件、预期结果和实际影响。优先使用最小化的虚构工程。维护者会先确认复现条件，再协调修复和披露时间。

**请勿发送** 真实 IPA、客户源码、`.p8`、`.p12`、描述文件、Apple ID、App 专用密码、访问令牌、未脱敏日志或完整映射表。如果凭据已经外泄，请先在签发服务中撤销或轮换，再通过安全渠道联系维护者。

## 本机使用

- 仅打开可信的工程和安装包。工程构建脚本和嵌入的脚本可能运行代码。请用独立副本处理未经验证的输入。
- 默认数据目录为 `~/Library/Application Support/ObfuscatorWorkbench/`。工程记录、映射、快照、报告和日志可能包含内部名称、签名信息或文件路径。
- 上传界面可能记住 Apple ID、Key ID、Issuer ID、钥匙串条目名称和私钥路径。共享电脑上请核对这些信息。请将私钥保存在仓库外。
- API 访问检查会向 Apple 查询应用信息，实际上传会发送安装包。修复 JavaScript 组件会从 jsDelivr 获取固定版本，并在写入前校验 SHA-256。
- 本地构建采用临时签名。对外分发前，请完成 [发布检查](docs/RELEASING.md)。
