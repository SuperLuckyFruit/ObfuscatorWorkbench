<p align="center">
  <img src="Resources/AppIcon/ObfuscatorWorkbench.iconset/icon_128x128@2x.png" width="96" height="96" alt="ObfuscatorWorkbench icon">
</p>
<h1 align="center">ObfuscatorWorkbench</h1>

<p align="center">Work on a copy of an iOS project, inspect IPAs, compare builds and upload a selected version to App Store Connect from macOS.</p>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <strong>English</strong>
</p>

<p align="center">
  macOS 14+ · Apple silicon · Swift 6 · <a href="LICENSE">MIT</a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml">Build and test</a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases">Releases</a>
</p>

![Source project, output copy and profile settings in the desktop app](docs/images/project.en.png)

## Build and run

Use a Mac with Apple silicon and Xcode with a Swift 6 toolchain. Open Xcode once to finish installing its components.

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

The script builds an arm64 app with an ad hoc signature for local testing. It has no Developer ID signature or Apple notarization. GitHub's automatic **Source code** downloads contain the source tree only.

1. In **Project**, open a project directory, `.xcodeproj`, `.xcworkspace` or IPA. Try the [sample project](Tests/Fixtures/ProbeSource) first.
2. Check the output location and choose **Review changes** before creating the copy.
3. In **Check & compare**, inspect the result or compare it with the original. Test the app on your target devices before distributing it.
4. Use **Upload IPA** when you are ready to deliver a build. You can inspect its bundle ID, version and signing information locally first.

## Capabilities

| Input or task | What you can do | Requirements |
| --- | --- | --- |
| Source project | Scan Swift and Objective-C, configure exclusions and preview changes to symbols, scripts and resources | Xcode and the iOS SDK for builds and exports |
| Existing IPA | Inspect the package, adjust embedded scripts, images and media, and save a new IPA | Appropriate signing assets for distribution |
| Check & compare | Review integrity checks, privacy findings and differences, export offline HTML, JSON and CSV reports, and restore crash symbols using a mapping | Basic inspection runs locally. Some diagnostics use developer tools. |
| Upload IPA | Deliver directly with an App Store Connect team API key or use Apple ID and an app-specific password | Direct delivery requires a network connection and a team key. Apple ID delivery and Apple validation require Xcode with `altool`. |
| Environment manager | Detect tools, select Xcode, open installers, repair components and run checks again | Install dependencies as needed for each feature |

**Why does an IPA show fewer settings?** An IPA contains compiled code. Open its source project to see options that rely on source files or the project structure.

Choose Simplified Chinese, Traditional Chinese, English, Japanese, Korean or German under **Look and language**.

## Try the CLI

This example scans the included sample and writes the database and results to a temporary directory. It requires no Apple credentials.

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang en scan Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang en --help
```

## Data and network access

- By default, project records and mappings live in `~/Library/Application Support/ObfuscatorWorkbench/`. Reports, mappings and logs may include private names, file paths and signing information.
- Scans, basic package inspection and comparisons run locally. The bundled JavaScript component runs without Node.js. An explicit repair downloads the pinned component from jsDelivr and checks its SHA-256.
- App Store Connect access checks, Apple validation and uploads use the network. Keep real IPAs, private keys, certificates and unfiltered logs out of issues and pull requests.
- Only process projects you own or have permission to modify. Back up projects before using in-place CLI operations. Static checks cannot guarantee App Store approval.

## Contributing

Run `bash Scripts/ci.sh` to build and test. The tests build temporary IPAs from the sample project and mock the upload service.

[Contributing](CONTRIBUTING.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [Release process](docs/RELEASING.md)

Original work is available under the [MIT license](LICENSE). Bundled dependencies retain their own terms. See [third-party notices](THIRD_PARTY_NOTICES.md).
