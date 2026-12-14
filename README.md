<p align="center">
  <img src="Resources/AppIcon/ObfuscatorWorkbench.iconset/icon_128x128@2x.png" width="96" height="96" alt="ObfuscatorWorkbench 图标">
</p>
<h1 align="center">ObfuscatorWorkbench</h1>

<p align="center">在 Mac 上处理 iOS 工程副本、检查 IPA、对比打包结果，并将选定版本上传到 App Store Connect。</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.en.md">English</a>
</p>

<p align="center">
  macOS 14+ · Apple 芯片 · Swift 6 · <a href="LICENSE">MIT</a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml">构建与测试</a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases">版本发布</a>
</p>

![在处理项目页选择原工程、输出副本和处理方案](docs/images/project.zh-Hans.png)

## 第一次使用

当前提供源码和本地构建脚本。需要一台 Apple 芯片 Mac，以及带有 Swift 6 工具链的 Xcode。首次使用请先打开 Xcode，完成组件安装。

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

脚本生成 arm64 应用，采用本机临时签名。它尚未经过 Developer ID 签名和 Apple 公证。GitHub 自动生成的 Source code 压缩包只包含源码。

1. 打开「处理项目」，选择自己的工程目录、`.xcodeproj`、`.xcworkspace` 或已有 IPA。也可用 [ProbeSource](Tests/Fixtures/ProbeSource) 体验源码流程。
2. 确认输出位置。首次使用建议保留工程副本，先点「预览改动」，再生成副本。
3. 进入「检查与对比」，检查结果或与原版本对照。准备发布前，仍需在目标设备上验证应用功能。
4. 只有需要提交版本时才进入「上传 IPA」。可先做本机检查，核对标识符、版本和签名。

## 功能与环境

| 使用场景 | 可以做什么 | 所需环境 |
| --- | --- | --- |
| 源码工程 | 扫描 Swift 和 Objective-C，按方案处理符号、脚本和资源，保留原名规则并预览变化 | 编译和导出 iOS 应用需要 Xcode 及 iOS SDK |
| 已有 IPA | 检查包结构，调整包内脚本、图片和音视频，生成新的 IPA | 重新分发需要匹配的签名材料 |
| 检查与对比 | 查看完整性、隐私提示、版本差异，导出离线 HTML、JSON 和 CSV，使用映射还原崩溃日志 | 本机可做基础检查，部分诊断需要开发者工具 |
| 上传 IPA | 使用团队 API Key 直传，或通过 Apple ID 和 App 专用密码上传 | 直传需要联网和团队密钥，Apple ID 及 Apple 验证需要含 `altool` 的 Xcode |
| 环境管理 | 检测依赖、选择 Xcode、打开安装入口、修复组件并重新检测 | 只有相应功能缺少依赖时才需安装 |

**为什么 IPA 的方案设置里选项较少？** 成品 IPA 已经过编译。只有选择源码工程，才会出现依赖源文件和工程结构的设置。将 IPA 切换为对应的工程目录，即可查看源码方案。

工作台提供简体中文、繁體中文、English、日本語、한국어 和 Deutsch，可在「外观与语言」切换。

<details>
<summary>查看版本对比示例</summary>

![使用演示数据检查两个 IPA 版本的完整性](docs/images/compare.zh-Hans.png)

</details>

## 命令行快速体验

这组命令只扫描仓库自带的演示工程。数据库和扫描结果都写入临时目录，无需 Apple 账号。

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" scan Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --help
```

如果需要显式指定语言，在子命令前加入 `--lang zh-Hant` 等参数。更多用法见 [开发与贡献指南](CONTRIBUTING.md)。

## 数据与联网

- 项目记录和映射默认保存在 `~/Library/Application Support/ObfuscatorWorkbench/`。报告、映射和日志可能含内部名称、文件路径或签名信息，请妥善保管。
- 源码扫描、基础验包和对比可在本机完成。JavaScript 组件已随应用提供，无需 Node.js。主动修复该组件会从 jsDelivr 下载指定版本并检查 SHA-256。
- 查询 App Store Connect 权限、Apple 验证和实际上传会联网。请勿在 Issue 或 PR 中附上真实 IPA、私钥、证书或完整日志。
- 只处理自己拥有或获准处理的项目。静态检查无法保证 App Store 审核结果。使用命令行原地修改功能前，请备份工程。

## 参与项目

运行 `bash Scripts/ci.sh` 可构建应用并执行测试。测试包由仓库内的样例工程临时生成，上传测试使用模拟服务。

[贡献指南](CONTRIBUTING.md) · [行为准则](CODE_OF_CONDUCT.md) · [安全报告](SECURITY.md) · [变更记录](CHANGELOG.md) · [发布流程](docs/RELEASING.md)

自有代码使用 [MIT 许可证](LICENSE)。内置组件保留各自许可，详见 [第三方声明](THIRD_PARTY_NOTICES.md)。
