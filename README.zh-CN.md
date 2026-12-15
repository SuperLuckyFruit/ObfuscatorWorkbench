<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="560" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<h3 align="center">在 Mac 上混淆 iOS 工程、对比 IPA，上传到 App Store Connect。</h3>

<p align="center">
  <img src="docs/images/hero.png" width="100%" alt="预览、混淆、发布。蓝绿色玻璃立方体悬浮在两扇代码窗口之间。">
</p>

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip"><strong>下载预览版</strong></a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256">SHA-256</a>
</p>

<p align="center">自己决定哪些 Swift 和 Objective-C 名称要改，哪些要保留。先预览，再生成工程副本，打包后还可以对比新旧 IPA。</p>

<p align="center">
  <a href="#快速开始"><strong>开始</strong></a> · <a href="#界面导览"><strong>导览</strong></a> · <a href="#23-个混淆开关"><strong>23 个开关</strong></a> · <a href="#样例报告"><strong>样例</strong></a> · <a href="#常见问题"><strong>问答</strong></a>
  <br>
  <a href="README.md">English</a> · <strong>简体中文</strong> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <a href="#star-history"><img src="docs/images/badge-stars.svg" alt="GitHub Stars" height="22"></a>
  <a href="#快速开始"><img src="docs/images/platform.svg" alt="macOS 14+ · Apple silicon" height="22"></a>
  <a href="LICENSE"><img src="docs/images/badge-license.svg" alt="MIT License" height="22"></a>
  <a href="#界面导览"><img src="docs/images/badge-compatibility.svg" alt="Swift · Objective-C · IPA" height="22"></a>
  <a href="#23-个混淆开关"><img src="docs/images/badge-options.svg" alt="23 个混淆开关" height="22"></a>
  <a href="CHANGELOG.md"><img src="docs/images/badge-version.svg" alt="1.0.0-preview.1" height="22"></a>
</p>

## 快速开始

**需要搭载 Apple 芯片、运行 macOS 14 或更高版本的 Mac。** 点击上方的「下载预览版」，解压 ZIP 后打开 `ObfuscatorWorkbench.app`。

预览版使用本机临时签名，尚未经过 Apple 公证。如果 macOS 阻止打开，可以用 Xcode 从源码构建。

<details>
<summary>怎么校验下载包，或从源码构建？</summary>

把 ZIP 和 **SHA-256** 校验文件放在同一个文件夹。在这个文件夹里打开终端，运行 `shasum -a 256 -c ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256`，确认结果为 `OK` 后再打开应用。

从源码构建需要带 Swift 6 的 Xcode。先打开一次 Xcode，完成组件安装，再在终端运行以下命令。

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

</details>

1. **打开工程。** 在「处理项目」点「选择工程或 IPA」，选中工程目录、`.xcodeproj` 或 `.xcworkspace`。也可以用仓库自带的 [ProbeSource 演示工程](Tests/Fixtures/ProbeSource) 试一遍。
2. **先看改名效果。** 点「预览改动」，切换到「双栏对比」。左侧是原代码，右侧是预览。想保留某个名称，取消勾选对应行即可。
3. **生成副本。** 点「返回项目继续」，确认输出目录，再点「生成混淆副本」。默认方案会保留原工程。

**手头只有两个 IPA？** 打开「检查与对比」→「对比两个版本」，分别选中旧包和新包。点「开始对比」，再看「版本差异」。

## 界面导览

| 从工程生成副本 | 处理已有 IPA |
| --- | --- |
| ![原工程、输出位置和处理方案](docs/images/project.zh-Hans.png) | ![IPA 资源选项和签名方式](docs/images/ipa.zh-Hans.png) |
| 选择处理方案和输出位置。想一起打包，打开「同时导出 IPA」。 | 调整脚本、图片或音视频，选择签名方式，另存为新 IPA。 |

| 检查与对比 | 上传 IPA |
| --- | --- |
| ![两个安装包的完整性检查结果和隐私提示](docs/images/compare.zh-Hans.png) | ![上传前的本机检查和账号选项](docs/images/upload.zh-Hans.png) |
| 检查资源和签名，比较两个版本，导出 HTML、JSON 或 CSV 报告。 | 先在本机核对 Bundle ID、版本和构建号，再决定是否上传给 Apple。 |

截图使用演示数据。「工具箱」还可以查找可能未使用的图片、预览前缀替换和批量处理图片。

## 23 个混淆开关

先打开**源码工程**。按下面的路径展开「高级设置」，向下滚过命名设置就能看到三个分组。

**处理项目** → **方案设置** → **处理设置** → **高级设置** → **处理内容**

**怎么只看到 3 个开关？** 打开成品 IPA 时，这个面板只显示内嵌脚本、音视频和图片。切换到对应的 Xcode 源码工程，才能看到全部 23 项。

![深色模式下的 23 个混淆开关，含 7 项名称处理、8 项代码处理、8 项工程与资源处理。](docs/images/options.zh-Hans.png)

每组右上角都显示已勾选的数量。图中名称选了 **6/7**，代码选了 **3/8**，工程和资源选了 **5/8**，合计启用 14 项。选好后点「应用更改」保存。

<details>
<summary>展开 23 个开关的完整名称，顺序与界面一致</summary>

**符号与语法树重命名 · 7**

1. 改名：类名 / 结构体 / 协议
2. 改名：方法名 / 函数名
3. 改名：属性与字段
4. 改名：函数内局部变量
5. 保护 JSON 接口字段不变（自动补齐 Codable 映射）
6. 自动修正忽略目录中对已改名类的引用
7. 混淆国际化 .strings 键名并同步调用点

**代码结构与运行时加固 · 8**

8. 加密代码中的明文字符串（运行时自动还原）
9. 拆分长函数（将大函数拆分为子函数）
10. 打乱类内方法定义顺序
11. 打乱函数执行顺序（增加反编译阅读难度）
12. 插入逼真辅助业务代码（防止被编译器优化删掉）
13. 微调源码 UIColor/Color 颜色数值
14. 清理源码注释
15. 移除调试信息

**工程资源与跨端同步 · 8**

16. 改名：源码文件名与图片目录
17. 刷新 Xcode 工程与界面文件内部 ID
18. 调整图片文件
19. 调整音视频文件
20. 处理内嵌脚本
21. 压缩 HTML / CSS / JS
22. 优先使用随附的 javascript-obfuscator
23. 对离线 H5/JSON 网页资源做 AES-256-GCM 加密

</details>

## 样例报告

在「检查与对比」里选中同一款 App 的新旧两个安装包（IPA），工具会逐个比较文件内容。即使两张图片都叫 `pebble.png`，也能看出图片是否换过。

[演示工程](Tests/Fixtures/ProbeSource)的报告显示 **4 / 6**，意思是 **6 个文件中有 4 个改过，2 个没变**。这次没有新增或删除文件。

| 文件 | 新版改了什么 |
| --- | --- |
| 图片 | <img src="Tests/Fixtures/ProbeSource/pebble.png" alt="旧图为渐变色块" width="20" height="20" align="middle"> 16×16 → <img src="Resources/VisualAssets/Brand/app_logo.png" alt="新图为工作台图标" width="20" height="20" align="middle"> 512×512 像素 |
| 主程序 | 一个类和一个方法改了名。 |
| 脚本 | 记录的方法名也跟着改了。 |
| 配置 | 配置文件里的类名和方法名都更新了。 |

如果你换了图，报告却显示 `pebble.png` 没变，说明新版 IPA 里还是原图。可以先检查打包时复制的是哪张图片。

<details>
<summary>在本机生成这份 IPA 对比报告</summary>

安装好 Xcode 和 iOS SDK 后，在仓库根目录运行以下命令。[打包脚本](Tests/Fixtures/build-ipa.sh)会生成两个未签名的示例 IPA，全程无需登录 Apple 账号。报告保存在临时目录里，生成后会在浏览器中打开。

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hans diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

展开报告末尾的「逐文件 SHA-256 差异矩阵」，看「状态」这一列。

- `modified` 表示内容有变化。按上表的顺序，分别是 `pebble.png`、`OrchardProbe`、`probe.js` 和 `references.json`。
- `unchanged` 表示内容相同，对应 `Info.plist` 和 `PkgInfo`。

</details>

<details>
<summary>没有 IPA 时，直接扫描源码并导出清单（JSON）</summary>

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hans scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang zh-Hans --help
```

打开临时目录里的 `scan.json`，可以查看演示工程中的类名、方法名、资源文件和风险提示。

</details>

## 上传与环境

| 要做什么 | 需要准备什么 |
| --- | --- |
| 查看 IPA 或对比两个版本 | 安装好工作台的 Mac。基础检查可离线完成。 |
| 用「API Key 直传」上传已签名的 IPA | App Store Connect 团队密钥的 Key ID、Issuer ID 和 `.p8` 私钥。无需安装 Xcode。 |
| 通过 Apple ID 上传或调用 Apple 验证 | 含 `altool` 的完整 Xcode。使用 Apple ID 时还需要 App 专用密码。 |
| 从工程导出 IPA | Xcode、iOS SDK 和匹配的签名材料。 |

选择「API Key 直传」后，可以先点「检查账号与 App」。这一步会联网查询权限，不会提交 IPA。

## 常见问题

<details>
<summary>某些名称必须保留，在哪里设置？</summary>

在「预览改动」里取消勾选对应行，或进入「方案设置」→「保留原名的规则」添加规则。每次发布时请保存该版本的名称对照表。

</details>

<details>
<summary>混淆后的崩溃日志怎么读？</summary>

在「检查与对比」→「还原崩溃日志」中打开 `.crash` 或 `.ips` 文件，按需提供对应版本的 JSON 对照表或 dSYM。

</details>

<details>
<summary>找不到 altool，或电脑上装了多个 Xcode？</summary>

打开「环境管理」。如果只有命令行工具，先安装完整 Xcode。点「修复环境」或「选择 Xcode…」，再点「重新检测」。选择结果只对工作台生效。

</details>

<details>
<summary>哪些数据留在本机？什么时候会联网？</summary>

源码扫描、基础验包和版本对比可离线完成。项目记录与映射默认保存在 `~/Library/Application Support/ObfuscatorWorkbench/`。应用自带 JavaScript 组件。主动修复组件时，工作台会从 jsDelivr 下载指定版本并校验 SHA-256。查询账号权限、调用 Apple 验证和上传也会联网。

</details>

<details>
<summary>怎么切换语言？</summary>

打开「外观与语言」选择界面语言。使用命令行时，把 `--lang` 放在子命令前，例如 `--lang zh-Hans`。

</details>

## 参与项目

[提交缺陷或功能建议](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose) · [贡献指南](CONTRIBUTING.md) · [行为准则](CODE_OF_CONDUCT.md) · [变更记录](CHANGELOG.md) · [发布流程](docs/RELEASING.md)

运行 `bash Scripts/ci.sh` 可以在本机执行和 [GitHub Actions](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml) 相同的构建和测试。测试使用临时生成的 IPA 和模拟上传服务。

仅处理自己拥有或获准修改的项目。用命令行原地修改前请先备份。静态检查无法保证 App Store 审核结果，发布前请在目标设备上实测。

安全问题请按[安全报告说明](SECURITY.md)私下联系。分享报告前请删除本机路径和签名信息。请勿在 Issue 或 PR 中附上真实 IPA、密钥、证书或未经脱敏的日志。

自有代码采用 [MIT 许可证](LICENSE)。内置组件保留各自许可，详见[第三方声明](THIRD_PARTY_NOTICES.md)。

## Star History

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/stargazers">
    <picture>
      <source media="(max-width: 600px)" srcset="docs/images/star-history-mobile.svg">
      <img src="docs/images/star-history.svg" width="100%" alt="GitHub Star 数量随时间的变化">
    </picture>
  </a>
  <br>
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/stargazers">查看最新 Star 数</a> · <a href="docs/star-history.csv">历史数据（CSV）</a>
</p>

## 感谢贡献者

感谢大家贡献代码、测试预览版、改进翻译和反馈问题。 ❤️ [查看提交记录 →](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/commits/main/)

<p align="center">
  <a href="https://github.com/SuperLuckyFruit"><img src="https://avatars.githubusercontent.com/u/20126272?s=128&amp;v=4" width="64" height="64" alt="SuperLuckyFruit"><br><strong>SuperLuckyFruit</strong></a>
  <br><sub>项目维护者</sub>
</p>
