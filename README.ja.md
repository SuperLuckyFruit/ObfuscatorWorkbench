<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="560" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<h3 align="center">Mac で iOS アプリを難読化し、IPA を比較して App Store Connect にアップロード。</h3>

<p align="center">
  <img src="docs/images/hero.png" width="100%" alt="2 枚のコードウインドウとガラスの立方体。変更を確認し、難読化して、リリースへ。">
</p>

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip"><strong>Mac 版を入手</strong></a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256">SHA-256</a>
</p>

<p align="center">Swift と Objective-C の名前をどこまで変更するか、自分で選べます。変更点を確認してからプロジェクトのコピーを作成し、新旧の IPA を比較できます。</p>

<p align="center">
  <a href="#使い始める"><strong>使い方</strong></a> · <a href="#画面ガイド"><strong>画面</strong></a> · <a href="#23の難読化オプション"><strong>23項目</strong></a> · <a href="#レポート例"><strong>見本</strong></a> · <a href="#よくある質問"><strong>FAQ</strong></a>
  <br>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <strong>日本語</strong> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <a href="#star-history"><img src="docs/images/badge-stars.svg" alt="GitHub Stars" height="22"></a>
  <a href="#使い始める"><img src="docs/images/platform.svg" alt="macOS 14+ · Apple silicon" height="22"></a>
  <a href="LICENSE"><img src="docs/images/badge-license.svg" alt="MIT License" height="22"></a>
  <a href="#画面ガイド"><img src="docs/images/badge-compatibility.svg" alt="Swift · Objective-C · IPA" height="22"></a>
  <a href="#23の難読化オプション"><img src="docs/images/badge-options.svg" alt="23の難読化オプション" height="22"></a>
  <a href="CHANGELOG.md"><img src="docs/images/badge-version.svg" alt="1.0.0-preview.1" height="22"></a>
</p>

## 使い始める

**Apple シリコン搭載の Mac と macOS 14 以降が必要です。** 上の「Mac 版を入手」から ZIP をダウンロードし、展開して `ObfuscatorWorkbench.app` を開きます。

このプレビュー版はアドホック署名を使用しており、Apple の公証を受けていません。macOS で起動がブロックされる場合は、Xcode を使ってソースからビルドできます。

<details>
<summary>ZIP の検証とソースからのビルド</summary>

上の ZIP と **SHA-256** チェックサムファイルを同じフォルダに保存します。そのフォルダでターミナルを開き、`shasum -a 256 -c ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256` を実行します。`OK` と表示されることを確認してください。

ソースからビルドする場合は、Swift 6 を含む Xcode を一度開き、コンポーネントのインストールを済ませます。次にターミナルで以下を実行します。

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

</details>

1. **プロジェクトを開く。** 「プロジェクト」→「プロジェクトまたは IPA を選択」で、フォルダ、`.xcodeproj`、`.xcworkspace` のいずれかを開きます。リポジトリに含まれる [ProbeSource サンプル](Tests/Fixtures/ProbeSource)でも試せます。
2. **変更を確認する。** 「変更をプレビュー」で「並列比較」に切り替えます。左側が元のコード、右側が変更後のプレビューです。元の名前を残すには、その行のチェックを外します。
3. **コピーを作成する。** 「プロジェクトに戻る」で出力先を確認し、「難読化したコピーを作成」をクリックします。既定の設定では元のプロジェクトはそのまま残ります。

**IPA が 2 つある場合**　「検査と比較」→「バージョン比較」で新旧の IPA を選び、「比較を開始」をクリックします。結果は「差分」で確認できます。

## 画面ガイド

| コピーを作成 | 既存の IPA を処理 |
| --- | --- |
| ![元のプロジェクトとコピーの保存先](docs/images/project.ja.png) | ![リソース処理と署名の選択肢](docs/images/ipa.ja.png) |
| プロファイルと保存先を選びます。パッケージも必要な場合は「IPA も書き出す」を有効にします。 | スクリプト、画像、音声や動画を調整し、署名方法を選んで新しい IPA に保存します。 |

| 検査と比較 | IPA をアップロード |
| --- | --- |
| ![2 つのビルドの整合性チェックとプライバシーに関する通知](docs/images/compare.ja.png) | ![アップロード前のパッケージ情報と認証方法](docs/images/upload.ja.png) |
| リソースや署名を検査し、差分を HTML、JSON、CSV で書き出せます。 | Apple に送信する前に、バンドル ID、バージョン、ビルド番号を Mac 上で確認します。 |

画面にはサンプルデータを使用しています。「ツール」では、未使用の可能性がある画像の検索、接頭辞を置換した結果のプレビュー、画像の一括処理もできます。

## 23の難読化オプション

**ソースプロジェクト**を開き、次の順に進みます。「詳細設定」を展開し、命名設定の下までスクロールしてください。

**プロジェクト** → **プロファイル設定** → **処理設定** → **詳細設定** → **処理項目**

**3 項目しか表示されない場合**　ビルド済みの IPA では、この画面で選べるのは埋め込みスクリプト、音声と動画、画像の 3 項目です。23 項目すべてを表示するには、元の Xcode プロジェクトを開きます。

![ダークモードで表示した 23 の処理項目。名前が 7 項目、コードが 8 項目、プロジェクトとリソースが 8 項目。](docs/images/options.ja.png)

各グループの右上には選択数が表示されます。図では名前が **6/7**、コードが **3/8**、リソースが **5/8** で、合計 14 項目が有効です。「変更を適用」で保存します。

<details>
<summary>23 項目の名称を画面と同じ順序で見る</summary>

**シンボル・AST リネーム · 7**

1. クラス・構造体・プロトコルを改名
2. メソッド・関数を改名
3. プロパティを改名
4. 関数内ローカル変数を改名
5. JSON キーを保護 (Codable CodingKeys 自動生成)
6. 除外フォルダ内の変更済みシンボル参照を更新
7. Localizable.strings キーを難読化して呼び出しを同期

**構造変換・ランタイム保護 · 8**

8. 平文文字列を暗号化（実行時に自動復号）
9. 長い関数をサブ関数に分割
10. クラス内メソッド定義順をシャッフル
11. 実行フローを複雑化（解析を困難化）
12. 自然な補助コードを挿入（最適化除去を防止）
13. UIColor/Color リテラル値を微調整
14. ソースコメントを削除
15. デバッグ情報を削除

**アセット・プロジェクト同期 · 8**

16. ソースファイルと画像セットを改名
17. Xcode・XIB 内部 ID を再生成
18. 画像を調整
19. 音声と動画を調整
20. 埋め込みスクリプトを処理
21. HTML / CSS / JS を圧縮
22. 同梱の javascript-obfuscator を優先
23. オフライン H5/JSON リソースを AES-256-GCM 暗号化

</details>

## レポート例

「検査と比較」で同じアプリの新旧 2 つの IPA を選ぶと、ファイルの中身を 1 つずつ比較できます。`pebble.png` というファイル名を変えずに画像を差し替えても、変更を検出できます。

[サンプルプロジェクト](Tests/Fixtures/ProbeSource)のレポートには **4 / 6** と表示されます。旧版に含まれる 6 つのファイルのうち、**4 つが変わり、2 つは元のまま**です。ファイルの追加や削除はありません。

| 種類 | 新版での変更点 |
| --- | --- |
| 画像 | <img src="Tests/Fixtures/ProbeSource/pebble.png" alt="旧版のグラデーション" width="20" height="20" align="middle"> 16×16 → <img src="Resources/VisualAssets/Brand/app_logo.png" alt="新版のワークベンチのアイコン" width="20" height="20" align="middle"> 512×512 ピクセル |
| 実行ファイル | クラス名とメソッド名を 1 つずつ変更しました。 |
| スクリプト | 参照するメソッド名を更新しました。 |
| 設定ファイル | クラス名とメソッド名の両方を更新しました。 |

画像を差し替えたのに `pebble.png` に変更がなければ、新しい IPA の同じ場所に古い画像が残っています。ビルド時にどの画像をコピーしたか確認してください。

<details>
<summary>この IPA 比較レポートを自分の Mac で作成する</summary>

Xcode と iOS SDK をインストールし、リポジトリのルートで次のコマンドを実行します。[ビルドスクリプト](Tests/Fixtures/build-ipa.sh)が Mac 上で署名なしの IPA を 2 つ作成します。Apple アカウントは不要です。レポートは一時フォルダに保存され、ブラウザで開きます。

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang ja diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

レポート末尾の「ファイル別 SHA-256 差分マトリクス」を開き、「状態」欄を確認します。

- `modified` は内容が変わったファイルです。表の上から順に `pebble.png`、`OrchardProbe`、`probe.js`、`references.json` が該当します。
- `unchanged` は内容が同じファイルです。今回は `Info.plist` と `PkgInfo` が該当します。

</details>

<details>
<summary>ソースコードだけでシンボルとリソースの一覧を作成する（JSON）</summary>

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang ja scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang ja --help
```

サンプルのソースコードをスキャンします。一時フォルダの `scan.json` を開くと、クラス名、メソッド名、リソースファイル、警告を確認できます。

</details>

## 動作環境

| 作業 | 必要なもの |
| --- | --- |
| IPA の検査と比較 | アプリをインストールした Mac。基本的な検査はオフラインで行えます。 |
| 署名済み IPA を「API キーで直接送信」 | App Store Connect チームキーのキー ID、発行者 ID、`.p8` 秘密鍵。Xcode は不要です。 |
| Apple ID でのアップロードまたは Apple による検証 | `altool` を含むフルバージョンの Xcode。Apple ID を使う場合はアプリ用パスワードも必要です。 |
| IPA のビルドと書き出し | Xcode、iOS SDK、対応する署名用証明書とプロファイル。 |

「アカウントとアプリを確認」で、IPA を送信する前にオンラインでアクセス権を確認できます。

## よくある質問

<details>
<summary>特定の名前を変更せずに残すには？</summary>

「変更をプレビュー」で該当行のチェックを外すか、「プロファイル設定」→「名前の保持ルール」でルールを追加します。リリースごとに名前の対応表を保管してください。

</details>

<details>
<summary>難読化したアプリのクラッシュログを読むには？</summary>

「検査と比較」→「クラッシュログ復元」で `.crash` または `.ips` ファイルを開き、該当ビルドの JSON 対応表や dSYM を指定します。

</details>

<details>
<summary>altool が見つからない、または Xcode が複数ある場合は？</summary>

「環境管理」を開きます。必要に応じてフルバージョンの Xcode をインストールし、「環境を修復」または「Xcode を選択…」の後に「再チェック」をクリックします。選択はこのアプリだけに適用されます。

</details>

<details>
<summary>どのデータが Mac に残りますか？</summary>

ソースのスキャン、IPA の基本検査、比較はオフラインで実行できます。プロジェクトの記録と対応表の既定の保存先は `~/Library/Application Support/ObfuscatorWorkbench/` です。内蔵の JavaScript コンポーネントを手動で修復すると、jsDelivr から固定バージョンを取得して SHA-256 を検証します。アカウントの確認、Apple による検証、アップロードもネットワークを使用します。

</details>

<details>
<summary>言語を切り替えるには？</summary>

「外観と言語」を開きます。CLI ではサブコマンドの前に `--lang ja` のように指定します。

</details>

## 開発への参加

[不具合報告と機能提案](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose) · [貢献ガイド](CONTRIBUTING.md) · [行動規範](CODE_OF_CONDUCT.md) · [変更履歴](CHANGELOG.md) · [リリース手順](docs/RELEASING.md)

`bash Scripts/ci.sh` で [GitHub Actions](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml) と同じビルドとテストを実行できます。テストでは一時的に生成した IPA と模擬アップロードサービスを使います。

所有するプロジェクト、または変更の許可を得たプロジェクトだけを扱ってください。CLI で元のファイルを書き換える前にバックアップを取り、配布前に実機でテストしてください。静的検査は App Store の審査通過を保証するものではありません。

セキュリティ上の問題は[非公開で報告](SECURITY.md)してください。レポートからローカルパスや署名情報を削除し、実際の IPA、秘密鍵、証明書、未加工のログを Issue や PR に添付しないでください。

本プロジェクトのコードは [MIT ライセンス](LICENSE)で提供します。同梱コンポーネントについては[第三者のライセンス表記](THIRD_PARTY_NOTICES.md)をご覧ください。

## Star History

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/stargazers">
    <picture>
      <source media="(max-width: 600px)" srcset="docs/images/star-history-mobile.svg">
      <img src="docs/images/star-history.svg" width="100%" alt="GitHub のスター数の推移">
    </picture>
  </a>
  <br>
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/stargazers">現在のスター数</a> · <a href="docs/star-history.csv">履歴（CSV）</a>
</p>

## コントリビューター

コードの改善や翻訳、動作確認、不具合の報告にご協力いただき、ありがとうございます。 ❤️ [コミット履歴 →](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/commits/main/)

<p align="center">
  <a href="https://github.com/SuperLuckyFruit"><img src="https://avatars.githubusercontent.com/u/20126272?s=128&amp;v=4" width="64" height="64" alt="SuperLuckyFruit"><br><strong>SuperLuckyFruit</strong></a>
  <br><sub>メンテナー</sub>
</p>
