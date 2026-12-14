<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="480" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<p align="center"><strong>Obfuscate iOS source, compare IPAs and upload a build to App Store Connect from your Mac.</strong></p>

<p align="center">
  <a href="#quick-start"><strong>Start</strong></a> · <a href="#tour"><strong>Tour</strong></a> · <a href="#sample-report"><strong>Demo</strong></a> · <a href="#setup"><strong>Setup</strong></a> · <a href="#faq"><strong>FAQ</strong></a>
  <br>
  <sub><a href="README.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <strong>English</strong></sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-dark.en.png">
    <img src="docs/images/review-light.en.png" width="960" alt="Review changes lists proposed names above a side-by-side Swift preview.">
  </picture>
  <br>
  <sub>The fictional OrchardVault project shows the original code on the left and a preview on the right. No files change during preview.</sub>
</p>

## Quick start

**Build requirements** · Mac with Apple silicon · macOS 14 or later · Swift 6 · Xcode

Open Xcode once to finish installing components. Then run the following in Terminal.

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

The repository currently provides source code. The script builds an arm64 app with an ad hoc signature for local use. It has no Developer ID signature or Apple notarization.

### Preview your first rename

1. Under **Project**, click **Choose project or IPA** and open the included [ProbeSource sample](Tests/Fixtures/ProbeSource). You can also drop in your own project folder, `.xcodeproj` or `.xcworkspace`.
2. Click **Review changes** and select a Swift class or Objective-C method. Choose **Split Diff** in the lower pane to compare the code line by line.
3. Uncheck a row to keep the original name. Click **Continue to project**, confirm the destination and choose **Create obfuscated copy**. The default profile leaves the original project untouched.

**Already have an IPA?** Open **Check & compare** and drop it into **Single check**. To inspect what changed between builds, choose **Compare versions** and supply both the baseline and the new IPA.

## Tour

| Project copy | Work with an existing IPA |
| --- | --- |
| ![Original project, output directory and profile settings](docs/images/project.en.png) | ![IPA resource options and signing choices](docs/images/ipa.en.png) |
| Choose which code and resources to process in **Profile settings**. Enable **Also export IPA** to package the copy as an IPA. | Adjust embedded scripts, images or media, choose a signing method and save a new IPA. |

| Check and compare | Upload an IPA |
| --- | --- |
| ![Integrity results and privacy findings for two IPAs](docs/images/compare.en.png) | ![Local package information and upload options](docs/images/upload.en.png) |
| Check assets, UI connections, project files and signing. Review changes and export HTML, JSON or CSV. | Verify the bundle ID, version and build number locally. Then upload with a team API key or Apple ID. |

Use **Toolbox** to find potentially unused images, preview prefix replacements or process images in batches.

## Sample report

Before the second build, the [sample script](Tests/Fixtures/build-ipa.sh) renames a class and a method, updates their references in JavaScript and JSON, and replaces one image. The report compares six files across the two IPAs.

- **4 changed** — the `OrchardProbe` executable, `pebble.png`, `probe.js` and `references.json`
- **2 unchanged** — `Info.plist` and `PkgInfo`

Run these commands from the repository root. They use the iOS SDK to build two unsigned sample IPAs and generate an offline HTML report in a temporary directory. You don’t need your own IPA, signing certificate or Apple account.

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang en diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

Expand **File-by-File SHA-256 Diff Matrix** at the end of the report to compare the hashes of each file across the two builds.

<details>
<summary>Prefer to scan the source and get a JSON inventory?</summary>

This reads the sample project and writes the database and `scan.json` to a temporary directory. The JSON lists symbols, resources and potential issues.

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang en scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang en --help
```

</details>

## Setup

**Once you have the app, you can upload a signed IPA with a team API key without installing Xcode.** You need Xcode to build the workbench from source, export an iOS app or upload with an Apple ID.

| Task | Requirements |
| --- | --- |
| Read basic IPA metadata | Built-in macOS extraction tools. No Apple account required. |
| Direct API upload | Key ID, issuer ID and `.p8` private key for an App Store Connect team API key |
| Apple ID upload or validation with Apple | Full Xcode with `altool`. Apple ID authentication also requires an app-specific password. |
| Build and export an IPA | Xcode, the iOS SDK and matching signing assets |

Under **API Key · Direct**, use **Check account and app** to verify access online without submitting the IPA.

<details>
<summary>Missing altool or have multiple versions of Xcode?</summary>

Open **Environment manager**. If you have full Xcode, use **Repair setup** or **Choose Xcode…**, then **Check again**. This selection only affects the workbench. If you only have Command Line Tools, follow the installation link for full Xcode and open it to finish setup.

</details>

## FAQ

<details>
<summary>Why are fewer profile settings available for an IPA?</summary>

An IPA contains compiled code. To rename classes, methods, files or folders, open the corresponding source project and go to **Profile settings** → **Advanced settings**. Use **Name exceptions** in the same panel to preserve specific names.

</details>

<details>
<summary>How do I read a crash log from an obfuscated build?</summary>

Keep the name map and matching dSYM for each release. In **Check & compare** → **Restore crash log**, open a `.crash` or `.ips` file and supply the JSON map or dSYM for that build as needed.

</details>

<details>
<summary>What stays on my Mac, and what uses the network?</summary>

- Source scans, basic IPA checks and comparisons work offline. Project records and mappings default to `~/Library/Application Support/ObfuscatorWorkbench/`.
- The bundled JavaScript component runs without Node.js. If you request a repair, the workbench downloads the pinned version from jsDelivr and verifies its SHA-256.
- Account checks, validation with Apple and uploads use the network. Remove private names, local paths and signing details before sharing reports or logs. Keep real IPAs, keys and certificates out of issues and pull requests.

</details>

<details>
<summary>How do I change the language?</summary>

Open **Look and language** to choose Simplified Chinese, Traditional Chinese, English, Japanese, Korean or German. For the CLI, put `--lang` before the subcommand, for example `--lang zh-Hant`.

</details>

## Contributing

[Report a bug or suggest a feature](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose). For security or privacy concerns, follow the [private reporting instructions](SECURITY.md).

Run `bash Scripts/ci.sh` to build and test locally with the same checks as [GitHub Actions](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml). Tests build temporary IPAs and use a mock upload service.

[Contributing](CONTRIBUTING.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Changelog](CHANGELOG.md) · [Release process](docs/RELEASING.md) · [Releases](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases)

Only process projects you own or have permission to modify. Back up your project before using in-place CLI operations. Test on your target devices before distribution. Static checks cannot guarantee App Store approval.

Original work is available under the [MIT license](LICENSE). Bundled components retain their own licenses. See [third-party notices](THIRD_PARTY_NOTICES.md).
