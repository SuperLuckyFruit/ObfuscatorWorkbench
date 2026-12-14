<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="560" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<h3 align="center">Obfuscate iOS code, compare IPAs, and upload to App Store Connect.</h3>

<p align="center">
  <img src="docs/images/hero.png" width="100%" alt="Preview. Obfuscate. Ship. A glass cube between two macOS code windows.">
</p>

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip"><strong>Download ZIP</strong></a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases"><strong>Releases</strong></a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256">SHA-256</a>
</p>

<p align="center">Choose which Swift and Objective-C names to change. Preview each edit, keep the original project intact, and see exactly what changed between builds.</p>

<p align="center">
  <a href="#get-started"><strong>Start</strong></a> · <a href="#tour"><strong>Tour</strong></a> · <a href="#23-obfuscation-switches"><strong>23 options</strong></a> · <a href="#sample-report"><strong>Demo</strong></a> · <a href="#faq"><strong>FAQ</strong></a>
  <br>
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="docs/images/platform.svg" width="455" alt="macOS 14+ · Apple silicon · Swift 6 · MIT License">
</p>

## Get started

**Apple silicon · macOS 14 or later.** Get [v1.0.0-preview.1](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/tag/v1.0.0-preview.1) from **Releases**. Under **Assets**, download the ZIP ending in `macOS-arm64-adhoc.zip`. Unzip it and open `ObfuscatorWorkbench.app`.

This preview uses an ad hoc signature and has no Apple notarization. If macOS blocks it, you can build from source with Xcode.

<details>
<summary>Verify the ZIP or build from source</summary>

Save the ZIP and its [SHA-256 file](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256) in the same folder. Open Terminal in that folder and run `shasum -a 256 -c ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256`. Look for `OK` before opening the app.

To build locally, open Xcode with Swift 6 once to finish installing its components. Then run the following in Terminal.

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

</details>

1. **Open a project.** In **Project** → **Choose project or IPA**, select a folder, `.xcodeproj` or `.xcworkspace`. The [ProbeSource sample](Tests/Fixtures/ProbeSource) is included in the source checkout.
2. **Review a rename.** Click **Review changes** → **Split Diff**. Compare the original on the left with the proposed edit on the right. Uncheck a name to keep it.
3. **Save a copy.** Click **Continue to project**, check the destination and choose **Create obfuscated copy**. The default profile leaves the original untouched.

**Already have two IPAs?** Open **Check & compare** → **Compare versions**, choose the old and new packages and click **Compare**. Open **Changes** to see the differences.

## Tour

| Project copy | Existing IPA |
| --- | --- |
| ![Source project and destination folder](docs/images/project.en.png) | ![IPA resources and signing choices](docs/images/ipa.en.png) |
| Choose a profile and an output folder. Turn on **Also export IPA** to package the copy. | Adjust scripts, images or media, choose how to sign and save a new IPA. |

| Check & compare | Upload IPA |
| --- | --- |
| ![Integrity checks and privacy findings for two builds](docs/images/compare.en.png) | ![Local package information and upload options](docs/images/upload.en.png) |
| Check resources and signing, compare builds or export HTML, JSON and CSV reports. | Check the bundle ID, version and build number before sending the IPA to Apple. |

The screenshots use sample data. In **Toolbox** you can also find potentially unused images, preview prefix replacements and process images in batches.

## 23 obfuscation switches

Open a **source project** and follow this path. Expand **Advanced settings**, then scroll past the naming controls.

**Project** → **Profile settings** → **Processing** → **Advanced settings** → **Processing options**

**Only three switches?** With a compiled IPA, this panel offers embedded scripts, audio and video, and images. Open the original Xcode project to see all 23.

![All 23 source profile switches in dark mode, grouped into 7 for names, 8 for code and 8 for assets and project files.](docs/images/options.en.png)

The counters show how many switches are on. This example enables **6 of 7** for names, **3 of 8** for code and **5 of 8** for resources. Click **Apply changes** to save your choices.

<details>
<summary>Read all 23 labels in the same order as the app</summary>

**Symbols & AST Renaming · 7**

1. Rename Classes, Structs & Protocols
2. Rename Methods & Functions
3. Rename Properties & Fields
4. Rename Local Variables
5. Protect JSON Keys (Auto-Generate Codable CodingKeys)
6. Update references inside excluded folders
7. Obfuscate Localizable.strings keys

**Structure & Runtime Hardening · 8**

8. Encrypt Plaintext Strings (Auto-decrypt at Runtime)
9. Split Large Functions into Sub-Functions
10. Shuffle method definition order
11. Scramble Execution Flow (Harder to Reverse)
12. Insert Realistic Helper Code (Kept in Release Builds)
13. Subtle UI color value perturbation
14. Remove Source Comments
15. Strip debug information

**Assets, Project & Cross-Platform · 8**

16. Rename Source Files & Image Sets
17. Refresh Internal Xcode & XIB IDs
18. Adjust images
19. Adjust audio and video
20. Process embedded scripts
21. Minify HTML / CSS / JS
22. Prefer bundled javascript-obfuscator
23. AES-256-GCM encrypt offline H5/JSON assets

</details>

## Sample report

**Two renames and one new image. Why did four files change?**

In the [sample project](Tests/Fixtures/ProbeSource), a script and a settings file refer to the code by name. After renaming a class and a method, the [build script](Tests/Fixtures/build-ipa.sh) updates those references and swaps the image. **Four files changed, two stayed identical, and none were added or removed.**

| Inside the IPA | What the report tells you |
| --- | --- |
| App | The rebuilt app now uses both new names. |
| Script and settings | Both files refer to the new names. |
| Image | Same filename, different picture. |
| Package info | Both files are identical across builds. |

**What to check next** — Run the app on a device. Check that the new image appears and that the script still calls the right method. A file comparison alone cannot verify either behavior.

<details>
<summary>See all six filenames and reproduce the comparison without an Apple account</summary>

From the repository root, use Xcode and the iOS SDK to create two unsigned samples. The report opens in your browser and stays in a temporary folder.

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang en diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

- **Changed** — `OrchardProbe`, `probe.js`, `references.json` and `pebble.png`.
- **Unchanged** — `Info.plist` and `PkgInfo`.

Expand **File-by-File SHA-256 Diff Matrix** at the end of the report. Matching hashes mean the file contents stayed the same.

</details>

<details>
<summary>Scan the source sample and export a JSON inventory</summary>

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang en scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang en --help
```

The temporary directory contains the database and `scan.json` with symbols, resources and potential issues.

</details>

## Setup

| Task | What you need |
| --- | --- |
| Inspect an IPA or compare two builds | A Mac with the workbench. Basic checks work offline. |
| Upload a signed IPA using **API Key · Direct** | An App Store Connect team key, its key ID, issuer ID and `.p8` file. No Xcode required. |
| Upload with an Apple ID or validate with Apple | Full Xcode with `altool`. Apple ID authentication also requires an app-specific password. |
| Build and export an IPA | Xcode, the iOS SDK and matching signing assets. |

Use **Check account and app** to check API access online before submitting a build.

## FAQ

<details>
<summary>How do I keep particular names?</summary>

Uncheck the name in **Review changes** or add a rule under **Profile settings** → **Name exceptions**. Save the name map for each release.

</details>

<details>
<summary>How do I read an obfuscated crash log?</summary>

Choose **Check & compare** → **Restore crash log**. Open the `.crash` or `.ips` file and provide the JSON name map or dSYM that matches that build.

</details>

<details>
<summary>What if altool is missing or I have several Xcode installations?</summary>

Open **Environment manager**. Install full Xcode if necessary, then choose **Repair setup** or **Choose Xcode…** and **Check again**. The choice applies only to the workbench.

</details>

<details>
<summary>What stays on my Mac?</summary>

Source scans, basic IPA checks and comparisons work offline. Project records and name maps default to `~/Library/Application Support/ObfuscatorWorkbench/`. The JavaScript component is bundled. A manual repair downloads a pinned copy from jsDelivr and verifies its SHA-256. Account checks, validation with Apple and uploads use the network.

</details>

<details>
<summary>How do I change the language?</summary>

Open **Look and language**. For the CLI, place `--lang` before the subcommand, for example `--lang ja`.

</details>

## Contributing

[Report a bug or request a feature](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose) · [Contribution guide](CONTRIBUTING.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Changelog](CHANGELOG.md) · [Release process](docs/RELEASING.md)

Run `bash Scripts/ci.sh` to reproduce the [macOS build and tests](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml) with temporary IPAs and a mock upload service.

Only work on projects you own or have permission to modify. Back up sources before using in-place CLI operations. Test on a device before distribution. Static checks cannot guarantee App Store approval.

Report security concerns [privately](SECURITY.md). Remove local paths and signing details from reports. Keep real IPAs, keys, certificates and unredacted logs out of issues and pull requests.

Original code is available under the [MIT license](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for bundled components.
