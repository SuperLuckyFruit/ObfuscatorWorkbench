<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="480" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<p align="center"><strong>在 Mac 上混淆 iOS 源码、对比 IPA，并将选定的版本上传到 App Store Connect。</strong></p>

<p align="center">
  <a href="#快速开始"><strong>快速开始</strong></a> · <a href="#界面导览"><strong>导览</strong></a> · <a href="#样例报告"><strong>样例</strong></a> · <a href="#上传与环境"><strong>环境</strong></a> · <a href="#常见问题"><strong>常见问题</strong></a>
  <br>
  <sub><strong>简体中文</strong> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.en.md">English</a></sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-dark.zh-Hans.png">
    <img src="docs/images/review-light.zh-Hans.png" width="960" alt="预览改动页面，上方列出原名和预计新名，下方并排显示两份 Swift 代码。">
  </picture>
  <br>
  <sub>左侧是原始代码，右侧是混淆预览。图中使用虚构工程 OrchardVault，预览不会修改源文件。</sub>
</p>

## 快速开始

**构建环境**　Apple 芯片 Mac · macOS 14 或更高版本 · Swift 6 · Xcode

首次打开 Xcode 时，按提示完成组件安装。然后在终端运行以下命令。

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

仓库目前提供源码。脚本生成的 arm64 应用使用本机临时签名，尚未使用 Developer ID 签名，也未经过 Apple 公证。

### 先预览一次改名

1. 在「处理项目」点「选择工程或 IPA」，打开仓库自带的 [ProbeSource 演示工程](Tests/Fixtures/ProbeSource)。也可以拖入自己的工程目录、`.xcodeproj` 或 `.xcworkspace`。
2. 点「预览改动」，选中一个 Swift 类或 Objective-C 方法。在下方切换到「双栏对比」，逐行核对改动。
3. 要保留某个名称，取消勾选对应行。点「返回项目继续」，确认副本的输出位置，再点「生成混淆副本」。默认只修改副本。

**只有 IPA？** 在「检查与对比」中选择「单项检查」，拖入文件即可。想比较两次打包的结果，就选「对比两个版本」，分别放入原版和新版。

## 界面导览

| 生成工程副本 | 处理已有 IPA |
| --- | --- |
| ![处理项目页的原工程、输出位置和处理方案](docs/images/project.zh-Hans.png) | ![IPA 处理设置中的资源选项与签名方式](docs/images/ipa.zh-Hans.png) |
| 在「方案设置」里选择要处理的代码和资源。需要安装包时，打开「同时导出 IPA」。 | 调整内嵌脚本、图片或音视频，选择签名方式，另存为新 IPA。 |

| 检查与对比 | 上传 IPA |
| --- | --- |
| ![两个 IPA 的完整性检查结果和隐私提示](docs/images/compare.zh-Hans.png) | ![上传前查看包标识符、版本号和本机检查结果](docs/images/upload.zh-Hans.png) |
| 检查图片资源、界面连接、工程配置和签名，查看版本差异，导出 HTML、JSON 或 CSV。 | 先在本机核对 Bundle ID、版本和构建号，再选择 API Key 直传或 Apple ID 上传。 |

在「工具箱」里，还可以单独查找可能未使用的图片资源、预览前缀替换，或批量处理图片。

## 样例报告

[样例脚本](Tests/Fixtures/build-ipa.sh)在第二次打包前改了一个类名和一个方法名，同步更新了 JavaScript、JSON 中的引用，还换了一张图片。对比两份 IPA 后，报告列出了 6 个文件的结果。

- **4 个有变化**　主程序 `OrchardProbe`、`pebble.png`、`probe.js`、`references.json`
- **2 个保持不变**　`Info.plist`、`PkgInfo`

在仓库根目录运行以下命令，用 iOS SDK 构建两份未签名的 IPA，在临时目录中生成离线 HTML 报告。无需准备自己的 IPA、证书或 Apple 账号。

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hans diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

展开报告末尾的「逐文件 SHA-256 差异矩阵」，可以核对每个文件在两个版本中的哈希值。

<details>
<summary>只想扫描源码，导出一份 JSON 清单？</summary>

下面的命令只读取演示工程。数据库和包含代码符号、资源及风险提示的 `scan.json` 都保存在临时目录中。

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hans scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang zh-Hans --help
```

</details>

## 上传与环境

**用团队 API Key 直传已签名的 IPA，无需安装 Xcode。** 从源码构建工作台、打包 iOS 工程和通过 Apple ID 上传时需要 Xcode。

| 要做什么 | 需要准备什么 |
| --- | --- |
| 读取 IPA、查看基本包信息 | 使用 macOS 自带的解包工具，无需登录 Apple 账号 |
| API Key 直传 | App Store Connect 团队密钥的 Key ID、Issuer ID 和 `.p8` 私钥 |
| Apple ID 上传或调用 Apple 验证 | 含 `altool` 的完整 Xcode。使用 Apple ID 时还需要 App 专用密码 |
| 从工程构建并导出 IPA | Xcode、iOS SDK 和匹配的签名材料 |

选择「API Key 直传」后，可以先点「检查账号与 App」。这一步只联网查询权限，不会提交 IPA。

<details>
<summary>找不到 altool，或 Mac 上装了多个 Xcode？</summary>

打开「环境管理」。已安装完整 Xcode 时，点「修复环境」或「选择 Xcode…」，再点「重新检测」。选定的 Xcode 只对工作台生效。只有 Command Line Tools 时，请从安装入口获取完整 Xcode，首次启动并完成组件安装。

</details>

## 常见问题

<details>
<summary>为什么打开 IPA 后，方案设置里只有少量选项？</summary>

IPA 里的代码已经编译。要调整类名、方法名、文件名或目录名等依赖源码的选项，请切换到对应的工程，再打开「方案设置」→「高级设置」。需要排除某些名称时，打开同一面板里的「保留原名的规则」。

</details>

<details>
<summary>混淆后的崩溃日志怎么读？</summary>

为每个发布版本保存名称对照表和对应的 dSYM。在「检查与对比」→「还原崩溃日志」中选择 `.crash` 或 `.ips`，按需提供该版本的 JSON 对照表或 dSYM。

</details>

<details>
<summary>哪些数据留在本机？什么时候会联网？</summary>

- 源码扫描、基础验包和版本对比可离线完成。项目记录与映射默认保存在 `~/Library/Application Support/ObfuscatorWorkbench/`。
- 应用自带 JavaScript 处理组件，无需安装 Node.js。主动修复组件时，工作台从 jsDelivr 下载指定版本并校验 SHA-256。
- 查询账号权限、调用 Apple 验证和上传会联网。分享报告或日志前请删除内部名称、个人路径和签名信息。请勿在 Issue 或 PR 中附上真实 IPA、密钥或证书。

</details>

<details>
<summary>怎么切换语言？</summary>

打开「外观与语言」，可选择简体中文、繁體中文、English、日本語、한국어 或 Deutsch。命令行在子命令前加 `--lang`，例如 `--lang zh-Hant`。

</details>

## 参与项目

遇到问题或有改进想法？[提交缺陷报告或功能建议](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose)。涉及安全和隐私的问题，请按[安全报告说明](SECURITY.md)私下联系。

运行 `bash Scripts/ci.sh` 可在本机执行与 [GitHub Actions](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml) 相同的构建和测试。测试使用临时生成的 IPA 和模拟上传服务。

[贡献指南](CONTRIBUTING.md) · [行为准则](CODE_OF_CONDUCT.md) · [变更记录](CHANGELOG.md) · [发布流程](docs/RELEASING.md) · [版本发布](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases)

仅处理自己拥有或获准处理的项目。使用命令行原地修改前请备份。静态检查无法保证 App Store 审核结果，发布前请在目标设备上实测。

自有代码采用 [MIT 许可证](LICENSE)。内置组件保留各自许可，详见[第三方声明](THIRD_PARTY_NOTICES.md)。
