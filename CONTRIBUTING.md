# 参与 ObfuscatorWorkbench

欢迎提交 Bug 报告、测试样例、翻译和小范围的代码改进。涉及安全漏洞或可能泄露用户数据的问题，请先阅读 [SECURITY.md](SECURITY.md)。

## 开发环境

使用搭载 Apple 芯片、运行 macOS 14 或更高版本的 Mac。安装完整 Xcode，完成首次启动并安装 iOS 平台组件。工程使用 Swift 6 和 Swift Package Manager。无需为测试配置 Apple ID、开发者证书、API Key 或 Node.js。

```bash
swift --version
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
swift build
swift run obf-workbench --help
```

如果电脑上装了多个 Xcode，可以只为本次命令选择一个版本。

```bash
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" bash Scripts/ci.sh
```

## 从哪里改起

| 目录 | 职责 |
| --- | --- |
| `Sources/WorkbenchApp` | SwiftUI 页面、项目状态、环境检测和上传界面 |
| `Sources/WorkbenchCLI` | 参数解析、命令分派和输出格式 |
| `Sources/WorkbenchModels`、`Sources/ProfileStore` | 数据模型、语言资源、SQLite 和快照 |
| `Sources/LanguageEngines`、`Sources/StructureAndRuntime` | 源码分析、方案执行与工程结构 |
| `Sources/ProjectAndAssetSync`、`Sources/BinaryIPAPipeline` | 工程文件、资源和 IPA 处理 |
| `Sources/BuildExporter`、`Sources/AuditAndReport` | Xcode 构建、上传、验包和报告 |
| `Resources` | 图标、词库、检查规则、报告模板及随包组件 |

## 测试

从项目根目录运行与 GitHub Actions 相同的检查。

```bash
bash Scripts/ci.sh
```

脚本会检查 Git 暂存区，构建 GUI 和 CLI，组装本机临时签名的应用，检查包内文件，然后运行 XCTest。使用独立的临时数据库。脚本会更新 `build/ObfuscatorWorkbench.app`，可用 `OBF_BUILD_ROOT` 指定其他输出目录。

开发时可以先跑相关测试。

```bash
swift test --filter LocalizationAndReportTests
swift test --filter DirectIPADeliveryTests
swift test --filter OrchardProbeE2ETests
```

- [测试工程](Tests/Fixtures/ProbeSource) 使用虚构数据。[FixtureSupport](Tests/FixtureSupport/TestFixtures.swift) 在临时目录创建 Swift 示例和两份无签名 IPA。首次运行包测试会调用 Xcode，缺少必需样例时测试失败。
- 上传测试使用临时密钥、模拟 HTTP 服务和模拟命令。请勿将测试改成真实投递。
- 已安装的 `altool` 和 `ibtool` 相关检查可能因本机组件缺失而跳过。CI 汇总会列出跳过项。其余测试遇到跳过时应检查原因。
- 可选的 Node.js 用于交叉验证脚本输出。没有 Node.js 时仍会执行 JavaScriptCore 断言。
- 添加语言文案时，检查 `Localization.swift`、`EnvironmentLabels.swift` 和 `WorkspaceLabels.swift`，保持占位符一致。在窄窗口及浅色、深色模式下检查长文本。应用名称也在 `Scripts/build_app.sh` 的语言资源中。

## 提交更改

1. 从最新的 `main` 创建主题分支。每个 PR 尽量只解决一个问题。
2. 用最小可公开的样例复现问题，添加回归测试。界面改动可附脱敏截图。
3. 选择需要提交的文件，检查差异及新增资源的来源。保留第三方许可和校验信息。
4. 运行下列命令，在 PR 中说明验证范围、跳过项及已知限制。

```bash
git diff --cached --stat
git diff --cached --check
/usr/bin/python3 Scripts/check_distribution.py --staged
bash Scripts/ci.sh
```

`--staged` 只检查即将提交的 Git 文件，不会覆盖未暂存的工作区改动。它检查常见敏感文件和路径，仍需人工核对新增内容。请确认你有权按项目的 [MIT 许可证](LICENSE) 提交原创内容。在 Issue、PR 和测试中遵守 [行为准则](CODE_OF_CONDUCT.md)。
