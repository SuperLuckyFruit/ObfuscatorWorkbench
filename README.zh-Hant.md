<p align="center">
  <img src="Resources/AppIcon/ObfuscatorWorkbench.iconset/icon_128x128@2x.png" width="96" height="96" alt="ObfuscatorWorkbench 圖示">
</p>
<h1 align="center">ObfuscatorWorkbench</h1>

<p align="center">在 Mac 上處理 iOS 專案副本、檢查 IPA、比較封裝結果，再將選定的版本上傳至 App Store Connect。</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>繁體中文</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  macOS 14+ · Apple 晶片 · Swift 6 · <a href="LICENSE">MIT</a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml">建置與測試</a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases">版本發佈</a>
</p>

![在處理專案頁面選擇原專案、輸出副本和處理方案](docs/images/project.zh-Hant.png)

## 初次使用

請在搭載 Apple 晶片的 Mac 上安裝包含 Swift 6 工具鏈的 Xcode。第一次使用時，先開啟 Xcode 並完成元件安裝。

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

指令碼會產生供本機測試的 arm64 應用程式，採用臨時簽署。目前尚未使用 Developer ID 簽署，也未經 Apple 公證。GitHub 自動產生的 Source code 壓縮檔只包含原始碼。

1. 前往「處理專案」，選取專案資料夾、`.xcodeproj`、`.xcworkspace` 或現有的 IPA。也可以先試用隨附的 [ProbeSource](Tests/Fixtures/ProbeSource)。
2. 確認副本的輸出位置，按「預覽變更」，再產生副本。
3. 前往「檢查與比對」，檢查結果或與原版本比對。發佈前請在目標裝置上實測。
4. 準備提交版本時再前往「上傳 IPA」。可先在本機確認套件識別碼、版本與簽署資訊。

## 功能與環境

| 使用情境 | 功能 | 所需環境 |
| --- | --- | --- |
| 原始碼專案 | 掃描 Swift 和 Objective-C，預覽符號、指令碼與資源的變更，設定保留原名的規則 | 建置與匯出 iOS 應用程式需要 Xcode 和 iOS SDK |
| 現有 IPA | 檢查套件結構，調整內嵌指令碼、圖片和影音檔案，另存新的 IPA | 重新發佈時需要相符的簽署資料 |
| 檢查與比對 | 檢視完整性、隱私權提示與版本差異，匯出離線 HTML、JSON 或 CSV 報告，透過對應表還原當機記錄 | 基本檢查可在本機執行，部分診斷需要開發者工具 |
| 上傳 IPA | 使用團隊 API Key 直接上傳，或使用 Apple ID 和 App 專用密碼 | 直接上傳需要網路及團隊金鑰，Apple ID 或 Apple 驗證需要包含 `altool` 的 Xcode |
| 環境管理 | 檢查相依工具、選擇 Xcode、開啟安裝頁面、修復元件並重新檢查 | 依使用的功能安裝必要元件 |

**為什麼 IPA 的設定較少？** 已編譯的 IPA 不含完整原始碼。切換至對應的原始碼專案，即可查看需要原始檔案或專案結構的選項。

「外觀與語言」提供簡體中文、繁體中文、English、日本語、한국어 和 Deutsch。

## 命令列快速體驗

以下指令只掃描隨附的範例專案，將資料庫與掃描結果寫入暫存資料夾。無須 Apple 帳號。

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hant scan Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang zh-Hant --help
```

## 資料與網路連線

- 專案記錄與對應表預設儲存在 `~/Library/Application Support/ObfuscatorWorkbench/`。請妥善保管可能包含內部名稱、檔案路徑與簽署資訊的報告和記錄。
- 掃描、基本檢查和比對可在本機完成。JavaScript 元件已內建，無須安裝 Node.js。主動修復時，工作台會從 jsDelivr 下載指定版本並驗證 SHA-256。
- 查詢 App Store Connect 權限、Apple 驗證與上傳會連線至網路。請勿將真實 IPA、私密金鑰、憑證或完整記錄附在 Issue 或 PR 中。
- 僅處理您擁有或獲授權的專案。靜態檢查無法保證通過 App Store 審核。直接修改原專案前請先備份。

## 參與專案

執行 `bash Scripts/ci.sh` 即可建置及測試。測試用 IPA 由範例專案即時產生，上傳流程使用模擬服務。

[貢獻指南](CONTRIBUTING.md) · [行為準則](CODE_OF_CONDUCT.md) · [安全通報](SECURITY.md) · [變更記錄](CHANGELOG.md) · [發佈流程](docs/RELEASING.md)

專案自有程式碼採用 [MIT 授權條款](LICENSE)。內建元件保留各自的授權條款，詳見 [第三方聲明](THIRD_PARTY_NOTICES.md)。
