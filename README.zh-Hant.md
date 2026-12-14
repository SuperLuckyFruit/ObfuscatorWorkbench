<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="480" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<p align="center"><strong>在 Mac 上混淆 iOS 原始碼、比對 IPA，再將選定的版本上傳至 App Store Connect。</strong></p>

<p align="center">
  <a href="#快速開始"><strong>快速開始</strong></a> · <a href="#介面導覽"><strong>導覽</strong></a> · <a href="#範例報告"><strong>範例</strong></a> · <a href="#上傳與環境"><strong>環境</strong></a> · <a href="#常見問題"><strong>常見問題</strong></a>
  <br>
  <sub><a href="README.md">简体中文</a> · <strong>繁體中文</strong> · <a href="README.en.md">English</a></sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-dark.zh-Hant.png">
    <img src="docs/images/review-light.zh-Hant.png" width="960" alt="「預覽變更」上方列出原名和預計使用的新名稱，下方並排顯示兩份 Swift 程式碼。">
  </picture>
  <br>
  <sub>左側是原始碼，右側是混淆預覽。圖中使用虛構專案 OrchardVault，預覽不會修改原始檔。</sub>
</p>

## 快速開始

**建置環境**　搭載 Apple 晶片的 Mac · macOS 14 或以上版本 · Swift 6 · Xcode

第一次開啟 Xcode 時，請依照提示安裝所需元件。接著在終端機執行以下指令。

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

本儲存庫目前提供原始碼。指令碼產生的 arm64 應用程式採用本機臨時簽署，尚未使用 Developer ID 簽署，也未經 Apple 公證。

### 先預覽一次重新命名

1. 在「處理專案」按「選擇專案或 IPA」，開啟隨附的 [ProbeSource 範例專案](Tests/Fixtures/ProbeSource)。也可以拖入自己的專案資料夾、`.xcodeproj` 或 `.xcworkspace`。
2. 按「預覽變更」，選取一個 Swift 類別或 Objective-C 方法。在下方切換至「並排比對」，逐行檢視變更。
3. 要保留某個名稱，請取消勾選該列。按「返回專案繼續」，確認輸出位置，再按「產生混淆副本」。預設只修改副本。

**只有 IPA？** 在「檢查與比對」選擇「單項檢查」，拖入檔案即可。想比較兩次封裝的結果，請選「比對兩個版本」，分別放入原版和新版。

## 介面導覽

| 產生專案副本 | 處理現有 IPA |
| --- | --- |
| ![處理專案頁面的原始專案、輸出位置與處理方案](docs/images/project.zh-Hant.png) | ![IPA 處理設定中的資源選項與簽署方式](docs/images/ipa.zh-Hant.png) |
| 在「方案設定」選擇要處理的程式碼與資源。如需產生 IPA，請開啟「同時匯出 IPA」。 | 調整內嵌指令碼、圖片或影音檔案，選擇簽署方式，另存新的 IPA。 |

| 檢查與比對 | 上傳 IPA |
| --- | --- |
| ![兩個 IPA 的完整性檢查結果與隱私權提示](docs/images/compare.zh-Hant.png) | ![上傳前檢視套件識別碼、版本與本機檢查結果](docs/images/upload.zh-Hant.png) |
| 檢查圖片資源、介面連接、專案設定與簽署狀態，檢視版本差異，匯出 HTML、JSON 或 CSV。 | 先在本機核對 Bundle ID、版本和建置編號，再選擇 API Key 直傳或 Apple ID 上傳。 |

在「工具箱」中，還可以單獨尋找可能未使用的圖片資源、預覽前綴取代結果，或批次處理圖片。

## 範例報告

[範例指令碼](Tests/Fixtures/build-ipa.sh)在第二次封裝前重新命名了一個類別和一個方法，同步更新 JavaScript、JSON 中的參照，並替換一張圖片。比對兩份 IPA 後，報告列出 6 個檔案的結果。

- **4 個有變更**　主程式 `OrchardProbe`、`pebble.png`、`probe.js`、`references.json`
- **2 個維持不變**　`Info.plist`、`PkgInfo`

在儲存庫根目錄執行以下指令，用 iOS SDK 建置兩份未簽署的 IPA，在暫存資料夾中產生離線 HTML 報告。無須準備自己的 IPA、憑證或 Apple 帳號。

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hant diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

展開報告末尾的「各檔案的 SHA-256 差異表」，即可核對每個檔案在兩個版本中的雜湊值。

<details>
<summary>只想掃描原始碼，匯出 JSON 清單？</summary>

以下指令只會讀取範例專案。資料庫與 `scan.json` 都會存入暫存資料夾。清單包含程式碼符號、資源與風險提示。

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang zh-Hant scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang zh-Hant --help
```

</details>

## 上傳與環境

**使用團隊 API Key 直接上傳已簽署的 IPA，無須安裝 Xcode。** 從原始碼建置工作台、封裝 iOS 專案或使用 Apple ID 上傳時需要 Xcode。

| 要做什麼 | 需要準備什麼 |
| --- | --- |
| 讀取 IPA、檢視基本套件資訊 | 使用 macOS 內建的解壓縮工具，無須登入 Apple 帳號 |
| API Key 直傳 | App Store Connect 團隊金鑰的 Key ID、Issuer ID 及 `.p8` 私密金鑰 |
| 使用 Apple ID 上傳或向 Apple 驗證 | 包含 `altool` 的完整版 Xcode。使用 Apple ID 時還需要 App 專用密碼 |
| 從專案建置並匯出 IPA | Xcode、iOS SDK 及相符的簽署資料 |

選擇「API Key 直傳」後，可以先按「檢查帳號與 App」。這一步只會連線查詢權限，不會提交 IPA。

<details>
<summary>找不到 altool，或 Mac 裝了多個版本的 Xcode？</summary>

開啟「環境管理」。已安裝完整版 Xcode 時，按「修復環境」或「選擇 Xcode…」，再按「重新檢查」。選取的 Xcode 只會套用到工作台。如果只有 Command Line Tools，請從安裝連結取得完整版 Xcode，並在第一次開啟時完成元件安裝。

</details>

## 常見問題

<details>
<summary>為什麼開啟 IPA 後，方案設定裡只有少數選項？</summary>

IPA 裡的程式碼已經編譯。要調整類別名稱、方法名稱、檔名或目錄名稱，請切換至對應的原始碼專案，再開啟「方案設定」→「進階設定」。若要排除特定名稱，請開啟同一面板中的「保留原名的規則」。

</details>

<details>
<summary>怎麼讀取混淆後的當機記錄？</summary>

請為每個發佈版本保留名稱對照表及相符的 dSYM。在「檢查與比對」→「還原當機記錄」中選取 `.crash` 或 `.ips`，視需要提供該版本的 JSON 對照表或 dSYM。

</details>

<details>
<summary>哪些資料留在本機？什麼時候會連線？</summary>

- 原始碼掃描、基本驗包和版本比對都能離線完成。專案記錄與對應表預設儲存在 `~/Library/Application Support/ObfuscatorWorkbench/`。
- 應用程式內建 JavaScript 處理元件，無須安裝 Node.js。主動修復元件時，工作台會從 jsDelivr 下載指定版本，並驗證 SHA-256。
- 查詢帳號權限、向 Apple 驗證及上傳都會連線。分享報告或記錄前，請移除內部名稱、個人路徑和簽署資訊。請勿在 Issue 或 PR 中附上真實 IPA、金鑰或憑證。

</details>

<details>
<summary>怎麼切換語言？</summary>

開啟「外觀與語言」，可選擇简体中文、繁體中文、English、日本語、한국어 或 Deutsch。使用命令列時，在子指令之前加入 `--lang`，例如 `--lang zh-Hant`。

</details>

## 參與專案

遇到問題或有改進想法？[提交錯誤報告或功能建議](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose)。涉及安全或隱私權的問題，請依照[安全通報說明](SECURITY.md)私下聯絡。

執行 `bash Scripts/ci.sh` 即可在本機進行與 [GitHub Actions](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml) 相同的建置與測試。測試使用暫時產生的 IPA 及模擬上傳服務。

[貢獻指南](CONTRIBUTING.md) · [行為準則](CODE_OF_CONDUCT.md) · [變更記錄](CHANGELOG.md) · [發佈流程](docs/RELEASING.md) · [版本發佈](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases)

僅處理自己擁有或獲授權的專案。使用命令列直接修改原專案前請先備份。靜態檢查無法保證通過 App Store 審核，發佈前請在目標裝置上實測。

專案自有程式碼採用 [MIT 授權條款](LICENSE)。內建元件保留各自的授權條款，詳見[第三方聲明](THIRD_PARTY_NOTICES.md)。
