<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" width="560" alt="ObfuscatorWorkbench">
  </picture>
</h1>

<h3 align="center">Mac에서 iOS 코드를 난독화하고 IPA를 비교한 뒤 App Store Connect에 업로드하세요.</h3>

<p align="center">
  <img src="docs/images/hero.png" width="100%" alt="두 코드 창 사이에 떠 있는 유리 큐브. 변경 사항을 검토하고 난독화한 뒤 배포합니다.">
</p>

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip"><strong>Mac용 다운로드</strong></a> · <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/releases/download/v1.0.0-preview.1/ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256">SHA-256</a>
</p>

<p align="center">Swift와 Objective-C에서 바꿀 이름과 유지할 이름을 직접 고릅니다. 변경 사항을 미리 보고 사본을 만든 뒤, 빌드 전후의 IPA를 비교할 수 있습니다.</p>

<p align="center">
  <a href="#시작하기"><strong>시작</strong></a> · <a href="#화면-둘러보기"><strong>화면</strong></a> · <a href="#난독화-옵션-23개"><strong>옵션 23개</strong></a> · <a href="#보고서-예시"><strong>예시</strong></a> · <a href="#자주-묻는-질문"><strong>FAQ</strong></a>
  <br>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a> · <strong>한국어</strong>
</p>

<p align="center">
  <a href="#star-history"><img src="docs/images/badge-stars.svg" alt="GitHub Stars" height="22"></a>
  <a href="#시작하기"><img src="docs/images/platform.svg" alt="macOS 14+ · Apple silicon" height="22"></a>
  <a href="LICENSE"><img src="docs/images/badge-license.svg" alt="MIT License" height="22"></a>
  <a href="#화면-둘러보기"><img src="docs/images/badge-compatibility.svg" alt="Swift · Objective-C · IPA" height="22"></a>
  <a href="#난독화-옵션-23개"><img src="docs/images/badge-options.svg" alt="난독화 옵션 23개" height="22"></a>
  <a href="CHANGELOG.md"><img src="docs/images/badge-version.svg" alt="1.0.0-preview.1" height="22"></a>
</p>

## 시작하기

**Apple Silicon Mac과 macOS 14 이상이 필요합니다.** 위의 **Mac용 다운로드**를 눌러 ZIP 파일을 받으세요. 압축을 풀고 `ObfuscatorWorkbench.app`을 엽니다.

이 미리보기 버전에는 임시 서명이 적용되어 있으며 Apple 공증을 받지 않았습니다. macOS가 실행을 차단하면 Xcode에서 소스를 직접 빌드할 수 있습니다.

<details>
<summary>ZIP 파일 검증 또는 소스에서 빌드하기</summary>

위에서 받은 ZIP 파일과 **SHA-256** 체크섬 파일을 같은 폴더에 저장하세요. 해당 폴더에서 터미널을 열어 `shasum -a 256 -c ObfuscatorWorkbench-1.0.0-build1-macOS-arm64-adhoc.zip.sha256`을 실행하고 결과가 `OK`인지 확인합니다.

소스에서 빌드하려면 Swift 6이 포함된 Xcode를 한 번 실행해 구성 요소 설치를 마친 뒤 터미널에서 다음 명령을 실행하세요.

```bash
git clone https://github.com/SuperLuckyFruit/ObfuscatorWorkbench.git
cd ObfuscatorWorkbench
bash Scripts/build_app.sh
open build/ObfuscatorWorkbench.app
```

</details>

1. **프로젝트 열기.** **프로젝트** → **프로젝트 또는 IPA 선택**에서 폴더, `.xcodeproj` 또는 `.xcworkspace`를 엽니다. 저장소에 있는 [ProbeSource 예제](Tests/Fixtures/ProbeSource)로도 시작할 수 있습니다.
2. **이름 변경 확인하기.** **변경 사항 검토**에서 **분할 비교**를 선택합니다. 왼쪽은 원본이고 오른쪽은 변경 후 미리보기입니다. 원래 이름을 유지하려면 해당 행의 선택을 해제하세요.
3. **사본 만들기.** **프로젝트로 돌아가기**를 눌러 출력 폴더를 확인한 뒤 **난독화 사본 생성**을 선택합니다. 기본 설정에서는 원본이 유지됩니다.

**IPA가 2개 있나요?** **검사 및 비교** → **버전 비교**에서 이전 IPA와 새 IPA를 선택하고 **비교 시작**을 누릅니다. **차이**에서 결과를 확인할 수 있습니다.

## 화면 둘러보기

| 프로젝트 사본 | 기존 IPA 처리 |
| --- | --- |
| ![원본 프로젝트와 사본의 저장 위치](docs/images/project.ko.png) | ![IPA 리소스 옵션 및 서명 방식](docs/images/ipa.ko.png) |
| 설정과 저장 위치를 선택합니다. 사본을 패키징하려면 **IPA도 내보내기**를 켭니다. | 스크립트, 이미지, 미디어를 조정하고 서명 방식을 선택해 새 IPA로 저장합니다. |

| 검사 및 비교 | IPA 업로드 |
| --- | --- |
| ![두 빌드의 무결성 검사와 개인정보 관련 알림](docs/images/compare.ko.png) | ![업로드 전 패키지 정보와 인증 방식 확인](docs/images/upload.ko.png) |
| 리소스와 서명을 검사하고 빌드를 비교합니다. 결과를 HTML, JSON 또는 CSV로 내보낼 수 있습니다. | Apple에 전송하기 전에 Mac에서 번들 ID, 버전, 빌드 번호를 확인합니다. |

화면은 예제 데이터를 사용합니다. **도구 모음**에서는 사용하지 않는 것으로 보이는 이미지를 찾고, 접두사 변경 결과를 미리 보거나 이미지를 일괄 처리할 수 있습니다.

## 난독화 옵션 23개

먼저 **소스 프로젝트**를 엽니다. 아래 경로에서 **고급 설정**을 펼친 다음 이름 지정 설정 아래로 스크롤하세요.

**프로젝트** → **설정 편집** → **처리 설정** → **고급 설정** → **처리 옵션**

**옵션이 3개만 보이나요?** 빌드된 IPA를 열면 이 패널에는 내장 스크립트, 미디어, 이미지만 표시됩니다. 원본 Xcode 프로젝트를 열면 23개를 모두 볼 수 있습니다.

![다크 모드의 처리 옵션 23개. 이름 관련 7개, 코드 관련 8개, 프로젝트와 리소스 관련 8개.](docs/images/options.ko.png)

각 그룹 오른쪽 위에 선택한 옵션 수가 표시됩니다. 예시에서는 이름 **6/7**, 코드 **3/8**, 리소스 **5/8**로 총 14개를 선택했습니다. **변경 사항 적용**을 눌러 저장하세요.

<details>
<summary>앱에 표시되는 순서대로 옵션 이름 23개 보기</summary>

**심볼 및 AST 이름 변경 · 7**

1. 클래스 / 구조체 / 프로토콜 이름 변경
2. 메서드 / 함수 이름 변경
3. 프로퍼티 및 필드 이름 변경
4. 함수 내 지역 변수 이름 변경
5. JSON 키 보호 (Codable CodingKeys 자동 생성)
6. 제외 폴더 내 이름 변경된 심볼 참조 동기화
7. Localizable.strings 키 난독화 및 호출 동기화

**구조 변환 및 런타임 강화 · 8**

8. 평문 문자열 암호화 (실행 시 자동 복호화)
9. 긴 함수를 하위 함수로 분할
10. 클래스 내 메서드 정의 순서 섞기
11. 함수 실행 흐름 섞기 (역분석 난이도 증가)
12. 자연스러운 보조 코드 삽입 (최적화 제거 방지)
13. UIColor/Color 리터럴 값 미세 조정
14. 소스 주석 제거
15. 디버그 정보 제거

**리소스 및 크로스플랫폼 동기화 · 8**

16. 소스 파일 및 이미지 세트 이름 변경
17. Xcode 및 XIB 내부 ID 새로 고침
18. 이미지 조정
19. 미디어 조정
20. 내장 스크립트 처리
21. HTML / CSS / JS 압축
22. 내장 javascript-obfuscator 우선 사용
23. 오프라인 H5/JSON 리소스 AES-256-GCM 암호화

</details>

## 보고서 예시

**검사 및 비교**에서 같은 앱의 이전 IPA와 새 IPA를 선택하면 파일 내용을 하나씩 비교합니다. 두 버전 모두 파일 이름이 `pebble.png`여도 이미지를 교체했는지 알 수 있습니다.

[예제 프로젝트](Tests/Fixtures/ProbeSource)의 보고서에는 **4 / 6**이 표시됩니다. 이전 버전의 **파일 6개 중 4개가 바뀌고 2개는 그대로**라는 뜻입니다. 새로 추가하거나 삭제한 파일은 없습니다.

| 파일 | 새 버전에서 바꾼 내용 |
| --- | --- |
| 이미지 | <img src="Tests/Fixtures/ProbeSource/pebble.png" alt="기존 그라데이션 이미지" width="20" height="20" align="middle"> 16×16 → <img src="Resources/VisualAssets/Brand/app_logo.png" alt="새 워크벤치 아이콘" width="20" height="20" align="middle"> 512×512픽셀 |
| 실행 파일 | 클래스 하나와 메서드 하나의 이름을 바꿨습니다. |
| 스크립트 | 스크립트에 적힌 메서드 이름도 바꿨습니다. |
| 설정 파일 | 클래스 이름과 메서드 이름을 모두 갱신했습니다. |

이미지를 교체했는데도 보고서에서 `pebble.png`가 그대로라면 새 IPA의 같은 경로에 이전 이미지가 남아 있습니다. 빌드할 때 어떤 파일을 복사했는지 확인하세요.

<details>
<summary>내 Mac에서 이 IPA 비교 보고서 만들기</summary>

Xcode와 iOS SDK를 설치한 뒤 저장소 최상위 폴더에서 다음 명령을 실행하세요. [빌드 스크립트](Tests/Fixtures/build-ipa.sh)가 Mac에서 서명하지 않은 IPA 두 개를 만듭니다. Apple 계정은 필요하지 않습니다. 보고서는 임시 폴더에 저장되고 브라우저에서 열립니다.

```bash
demo="$(mktemp -d)"
bash Tests/Fixtures/build-ipa.sh "$demo"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang ko diff-audit \
  --baseline "$demo/OrchardProbe.ipa" \
  --target "$demo/OrchardVariant.ipa" \
  --html "$demo/report.html"
open "$demo/report.html"
```

보고서 맨 아래에서 **파일별 SHA-256 차이 매트릭스**를 펼치고 **상태** 열을 확인하세요.

- `modified`는 내용이 바뀐 파일입니다. 표에 나온 순서대로 `pebble.png`, `OrchardProbe`, `probe.js`, `references.json`입니다.
- `unchanged`는 내용이 같은 파일입니다. 이 예제에서는 `Info.plist`와 `PkgInfo`입니다.

</details>

<details>
<summary>소스 코드만으로 심벌과 리소스 목록 만들기(JSON)</summary>

```bash
demo="$(mktemp -d)"
swift run obf-workbench --db "$demo/workbench.sqlite3" --lang ko scan \
  Tests/Fixtures/ProbeSource --output "$demo/scan.json"
swift run obf-workbench --lang ko --help
```

예제 소스 코드를 스캔합니다. 임시 폴더에서 `scan.json`을 열면 클래스 이름, 메서드 이름, 리소스 파일과 경고를 확인할 수 있습니다.

</details>

## 실행 환경

| 작업 | 준비할 항목 |
| --- | --- |
| IPA 검사 및 버전 비교 | 앱이 설치된 Mac. 기본 검사는 오프라인으로 가능합니다. |
| 서명된 IPA를 **API 키 직접 전송**으로 업로드 | App Store Connect 팀 키의 키 ID, 발급자 ID, `.p8` 개인 키. Xcode는 필요하지 않습니다. |
| Apple ID로 업로드하거나 Apple을 통해 검증 | `altool`이 포함된 전체 Xcode. Apple ID로 인증하려면 앱 암호도 필요합니다. |
| IPA 빌드 및 내보내기 | Xcode, iOS SDK, 해당 앱의 서명 인증서와 프로비저닝 프로파일. |

**계정과 앱 확인**을 누르면 IPA를 전송하기 전에 온라인으로 접근 권한을 확인할 수 있습니다.

## 자주 묻는 질문

<details>
<summary>일부 이름을 그대로 유지하려면 어떻게 하나요?</summary>

**변경 사항 검토**에서 해당 행의 선택을 해제하거나 **설정 편집** → **이름 유지 규칙**에서 규칙을 추가하세요. 버전별로 이름 매핑 파일을 보관해 두세요.

</details>

<details>
<summary>난독화된 앱의 충돌 로그는 어떻게 읽나요?</summary>

**검사 및 비교** → **충돌 로그 복원**에서 `.crash` 또는 `.ips` 파일을 열고 해당 빌드의 JSON 매핑 파일이나 dSYM을 지정합니다.

</details>

<details>
<summary>altool을 찾을 수 없거나 여러 Xcode가 설치돼 있다면 어떻게 하나요?</summary>

**환경 관리**를 엽니다. 필요한 경우 전체 Xcode를 설치합니다. **환경 복구** 또는 <strong>Xcode 선택…</strong>을 누른 다음 **다시 검사**를 선택하세요. 이 설정은 워크벤치에만 적용됩니다.

</details>

<details>
<summary>어떤 데이터가 Mac에 남나요?</summary>

소스 스캔, 기본 IPA 검사 및 비교는 오프라인으로 가능합니다. 프로젝트 기록과 이름 매핑은 기본적으로 `~/Library/Application Support/ObfuscatorWorkbench/`에 저장됩니다. 내장 JavaScript 구성 요소를 직접 복구하면 jsDelivr에서 지정된 버전을 내려받아 SHA-256을 확인합니다. 계정 확인, Apple 검증 및 업로드에도 네트워크가 필요합니다.

</details>

<details>
<summary>언어는 어디에서 바꾸나요?</summary>

**모양 및 언어**에서 변경합니다. CLI에서는 하위 명령 앞에 `--lang ko`와 같이 지정합니다.

</details>

## 기여하기

[버그 신고 및 기능 제안](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/issues/new/choose) · [기여 가이드](CONTRIBUTING.md) · [행동 강령](CODE_OF_CONDUCT.md) · [변경 기록](CHANGELOG.md) · [출시 절차](docs/RELEASING.md)

`bash Scripts/ci.sh`를 실행하면 [GitHub Actions](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/actions/workflows/ci.yml)와 같은 빌드 및 테스트를 진행할 수 있습니다. 테스트는 임시 IPA와 모의 업로드 서비스를 사용합니다.

직접 소유하거나 수정 권한이 있는 프로젝트만 처리하세요. CLI로 원본을 수정하기 전에 백업하고, 배포 전에는 실제 기기에서 테스트하세요. 정적 검사만으로 App Store 심사 통과를 보장할 수 없습니다.

보안 문제는 [비공개로 신고](SECURITY.md)하세요. 보고서에서 개인 경로와 서명 정보를 제거하고 실제 IPA, 키, 인증서나 원본 로그를 이슈 또는 PR에 첨부하지 마세요.

프로젝트 자체 코드는 [MIT 라이선스](LICENSE)를 따릅니다. 내장 구성 요소는 [제삼자 라이선스 고지](THIRD_PARTY_NOTICES.md)를 참고하세요.

## Star History

<p align="center">
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/stargazers">
    <picture>
      <source media="(max-width: 600px)" srcset="docs/images/star-history-mobile.svg">
      <img src="docs/images/star-history.svg" width="100%" alt="GitHub 스타 수 추이">
    </picture>
  </a>
  <br>
  <a href="https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/stargazers">현재 스타 수</a> · <a href="docs/star-history.csv">기록(CSV)</a>
</p>

## 기여해 주신 분들

코드 작성과 테스트, 번역, 버그 제보로 함께해 주신 모든 분께 감사드립니다. ❤️ [커밋 기록 보기 →](https://github.com/SuperLuckyFruit/ObfuscatorWorkbench/commits/main/)

<p align="center">
  <a href="https://github.com/SuperLuckyFruit"><img src="https://avatars.githubusercontent.com/u/20126272?s=128&amp;v=4" width="64" height="64" alt="SuperLuckyFruit"><br><strong>SuperLuckyFruit</strong></a>
  <br><sub>프로젝트 관리자</sub>
</p>
