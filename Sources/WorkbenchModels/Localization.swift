import Foundation

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable, Equatable, Hashable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"
    case german = "de"

    public var id: String { rawValue }

    public var localeIdentifier: String { rawValue }

    public var htmlLangAttribute: String { rawValue }

    public var endonym: String {
        switch self {
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .german: return "Deutsch"
        }
    }

    public static func detectSystemDefault(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        guard let first = preferredLanguages.first?.lowercased() else { return .english }
        if let match = parse(first) { return match }
        if first.hasPrefix("zh") { return .simplifiedChinese }
        if first.hasPrefix("ja") { return .japanese }
        if first.hasPrefix("ko") { return .korean }
        if first.hasPrefix("de") { return .german }
        return .english
    }

    public static func parse(_ raw: String) -> AppLanguage? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: "-")
        // An explicit script wins over the region, e.g. zh-Hans-HK.
        if lower.hasPrefix("zh-") {
            switch lower.dropFirst(3).prefix(while: { $0 != "-" }) {
            case "hant", "tw", "hk", "mo": return .traditionalChinese
            case "hans", "cn", "sg", "my": return .simplifiedChinese
            default: return nil
            }
        }
        switch lower {
        case "en", "en-us", "en-gb", "english":
            return .english
        case "zh", "chinese", "简体中文", "簡體中文", "中文":
            return .simplifiedChinese
        case "繁體中文", "繁体中文", "正體中文", "traditional chinese":
            return .traditionalChinese
        case "ja", "ja-jp", "jp", "japanese", "日本語":
            return .japanese
        case "ko", "ko-kr", "kr", "korean", "한국어":
            return .korean
        case "de", "de-de", "de-at", "de-ch", "german", "deutsch":
            return .german
        default:
            return nil
        }
    }
}

public enum L10n {
    public static func tr(_ key: String, _ language: AppLanguage) -> String {
        if let entry = workspaceLabels[key] ?? environmentLabels[key] ?? catalog[key] {
            switch language {
            case .english: return entry.en
            case .simplifiedChinese: return entry.zhHans
            case .traditionalChinese: return entry.zhHant
            case .japanese: return entry.ja
            case .korean: return entry.ko
            case .german: return entry.de
            }
        }
        return key
    }

    public static func trf(_ key: String, _ language: AppLanguage, _ args: CVarArg...) -> String {
        let format = tr(key, language)
        return String(format: format, locale: Locale(identifier: language.localeIdentifier), arguments: args)
    }

    public static var allKeys: [String] {
        (Array(catalog.keys) + workspaceLabels.keys + environmentLabels.keys).sorted()
    }

    struct Entry: Sendable {
        let en: String
        let zhHans: String
        let zhHant: String
        let ja: String
        let ko: String
        let de: String
    }

    static let catalog: [String: Entry] = [
        // MARK: - App & Navigation
        "app.title": Entry(
            en: "ObfuscatorWorkbench",
            zhHans: "iOS 混淆与验包工作台",
            zhHant: "iOS 混淆與驗包工作台",
            ja: "ObfuscatorWorkbench",
            ko: "ObfuscatorWorkbench",
            de: "ObfuscatorWorkbench"
        ),
        "menu.language": Entry(
            en: "Language",
            zhHans: "语言",
            zhHant: "語言",
            ja: "言語",
            ko: "언어",
            de: "Sprache"
        ),
        "menu.addProjectOrIPA": Entry(
            en: "Add Project or IPA...",
            zhHans: "添加工程或 IPA...",
            zhHant: "加入專案或 IPA…",
            ja: "プロジェクトまたは IPA を追加...",
            ko: "프로젝트 또는 IPA 추가...",
            de: "Projekt oder IPA hinzufügen..."
        ),
        "menu.newVariantProfile": Entry(
            en: "New Obfuscation Preset...",
            zhHans: "新建混淆方案...",
            zhHant: "新增混淆方案…",
            ja: "新しい難読化プラン...",
            ko: "새 난독화 프리셋...",
            de: "Neues Verschleierungsprofil..."
        ),
        "sidebar.workbench": Entry(
            en: "Modules",
            zhHans: "功能模块",
            zhHant: "功能模組",
            ja: "機能モジュール",
            ko: "기능 모듈",
            de: "Funktionsmodule"
        ),
        "sidebar.activeWorkspace": Entry(
            en: "Current Project",
            zhHans: "当前打开的项目",
            zhHant: "目前開啟的專案",
            ja: "現在のプロジェクト",
            ko: "현재 프로젝트",
            de: "Aktuelles Projekt"
        ),
        "sidebar.noProjectsLoaded": Entry(
            en: "No project added yet",
            zhHans: "还未添加工程或 IPA",
            zhHant: "尚未加入專案或 IPA",
            ja: "プロジェクト未追加",
            ko: "추가된 프로젝트 없음",
            de: "Noch kein Projekt geladen"
        ),
        "sidebar.project": Entry(
            en: "Project / IPA",
            zhHans: "工程 / IPA",
            zhHant: "專案 / IPA",
            ja: "プロジェクト / IPA",
            ko: "프로젝트 / IPA",
            de: "Projekt / IPA"
        ),
        "sidebar.profile": Entry(
            en: "Active Plan",
            zhHans: "当前方案",
            zhHant: "目前方案",
            ja: "使用中のプラン",
            ko: "활성 설정",
            de: "Aktives Profil"
        ),
        "sidebar.summary": Entry(
            en: "Summary",
            zhHans: "摘要",
            zhHant: "摘要",
            ja: "概要",
            ko: "요약",
            de: "Übersicht"
        ),
        "sidebar.stackFormat": Entry(
            en: "Stack: %@",
            zhHans: "技术栈：%@",
            zhHant: "開發技術 %@",
            ja: "スタック：%@",
            ko: "스택: %@",
            de: "Stack: %@"
        ),
        "sidebar.profileFormat": Entry(
            en: "Profile: %@",
            zhHans: "方案：%@",
            zhHant: "方案 %@",
            ja: "プロファイル：%@",
            ko: "프로필: %@",
            de: "Profil: %@"
        ),
        "sidebar.modeFormat": Entry(
            en: "Mode: %@ · %@",
            zhHans: "模式：%@ · %@",
            zhHant: "模式 %@ · %@",
            ja: "モード：%@ · %@",
            ko: "모드: %@ · %@",
            de: "Modus: %@ · %@"
        ),
        "sidebar.seedFormat": Entry(
            en: "Seed: %@",
            zhHans: "种子：%@",
            zhHant: "種子 %@",
            ja: "シード：%@",
            ko: "시드: %@",
            de: "Seed: %@"
        ),
        "section.projectsAndProfiles": Entry(en: "Project", zhHans: "处理项目", zhHant: "處理專案", ja: "プロジェクト", ko: "프로젝트", de: "Projekt"),
        "section.symbolAndResourceReview": Entry(en: "Review changes", zhHans: "预览改动", zhHant: "預覽變更", ja: "変更をプレビュー", ko: "변경 사항 검토", de: "Änderungen prüfen"),
        "section.executeAndBuild": Entry(en: "Process and build", zhHans: "处理与打包", zhHant: "處理與封裝", ja: "処理とビルド", ko: "처리 및 빌드", de: "Verarbeiten und erstellen"),
        "section.auditAndIntegrity": Entry(en: "Check & compare", zhHans: "检查与对比", zhHant: "檢查與比對", ja: "検査と比較", ko: "검사 및 비교", de: "Prüfen & vergleichen"),
        "section.ipaUpload": Entry(en: "Upload IPA", zhHans: "上传 IPA", zhHant: "上傳 IPA", ja: "IPA をアップロード", ko: "IPA 업로드", de: "IPA hochladen"),
        "section.toolbox": Entry(en: "Toolbox", zhHans: "工具箱", zhHant: "工具箱", ja: "ツール", ko: "도구 모음", de: "Werkzeuge"),
        "toolbar.openProjectOrIPA": Entry(
            en: "Open Project / IPA",
            zhHans: "打开工程 / IPA",
            zhHant: "開啟專案 / IPA",
            ja: "プロジェクト / IPA を開く",
            ko: "프로젝트 / IPA 열기",
            de: "Projekt / IPA öffnen"
        ),
        "toolbar.openProjectOrIPAHelp": Entry(
            en: "Add an Xcode project, cross-platform workspace, or .ipa file",
            zhHans: "添加 Xcode 工程、跨端工作区或 .ipa 成品包",
            zhHant: "加入 Xcode 專案、跨平台工作區或已封裝的 .ipa 檔案",
            ja: "Xcode プロジェクト、クロスプラットフォームワークスペース、または .ipa を追加",
            ko: "Xcode 프로젝트, 크로스 플랫폼 워크스페이스 또는 .ipa 파일 추가",
            de: "Xcode-Projekt, plattformübergreifenden Arbeitsbereich oder .ipa-Datei hinzufügen"
        ),
        "toolbar.scanSymbols": Entry(
            en: "Scan Symbols",
            zhHans: "扫描符号",
            zhHant: "掃描符號",
            ja: "シンボルをスキャン",
            ko: "심볼 스캔",
            de: "Symbole scannen"
        ),
        "toolbar.scanSymbolsHelp": Entry(
            en: "Scan symbols & resources in the active workspace",
            zhHans: "扫描当前工作区的符号与资源清单",
            zhHant: "掃描目前工作區的符號與資源清單",
            ja: "現在のワークスペースのシンボルとリソースをスキャン",
            ko: "활성 워크스페이스의 심볼 및 리소스 스캔",
            de: "Symbole und Ressourcen im aktiven Arbeitsbereich scannen"
        ),
        "toolbar.refresh": Entry(
            en: "Refresh",
            zhHans: "刷新",
            zhHant: "重新整理",
            ja: "更新",
            ko: "새로고침",
            de: "Aktualisieren"
        ),
        "toolbar.refreshHelp": Entry(
            en: "Reload projects, profiles, and snapshots from SQLite",
            zhHans: "重新加载工程、方案和备份",
            zhHant: "重新載入專案、方案與備份",
            ja: "SQLite からプロジェクト、プロファイル、スナップショットを再読込",
            ko: "SQLite에서 프로젝트, 프로필 및 스냅샷 다시 불러오기",
            de: "Projekte, Profile und Snapshots aus SQLite neu laden"
        ),
        "common.working": Entry(
            en: "Working...",
            zhHans: "正在处理...",
            zhHant: "正在處理…",
            ja: "処理中...",
            ko: "작업 중...",
            de: "Wird ausgeführt..."
        ),
        "common.dismiss": Entry(
            en: "Dismiss",
            zhHans: "关闭",
            zhHant: "關閉",
            ja: "閉じる",
            ko: "닫기",
            de: "Schließen"
        ),
        "common.cancel": Entry(
            en: "Cancel",
            zhHans: "取消",
            zhHant: "取消",
            ja: "キャンセル",
            ko: "취소",
            de: "Abbrechen"
        ),
        "common.browse": Entry(
            en: "Browse...",
            zhHans: "浏览...",
            zhHant: "瀏覽…",
            ja: "参照...",
            ko: "찾아보기...",
            de: "Durchsuchen..."
        ),
        "common.saveAs": Entry(
            en: "Save As...",
            zhHans: "另存为...",
            zhHant: "另存新檔…",
            ja: "別名で保存...",
            ko: "다른 이름으로 저장...",
            de: "Speichern unter..."
        ),
        "common.select": Entry(
            en: "Select",
            zhHans: "选择",
            zhHant: "選擇",
            ja: "選択",
            ko: "선택",
            de: "Auswählen"
        ),
        "common.add": Entry(
            en: "Add",
            zhHans: "添加",
            zhHant: "加入",
            ja: "追加",
            ko: "추가",
            de: "Hinzufügen"
        ),
        "common.new": Entry(
            en: "New",
            zhHans: "新建",
            zhHant: "新增",
            ja: "新規",
            ko: "새로 만들기",
            de: "Neu"
        ),
        "common.clone": Entry(en: "Duplicate profile", zhHans: "复制方案", zhHant: "複製方案", ja: "設定を複製", ko: "설정 복제", de: "Profil duplizieren"),
        "common.copy": Entry(
            en: "Copy",
            zhHans: "复制",
            zhHant: "複製",
            ja: "コピー",
            ko: "복사",
            de: "Kopieren"
        ),
        "common.clear": Entry(
            en: "Clear",
            zhHans: "清空",
            zhHant: "清除",
            ja: "クリア",
            ko: "지우기",
            de: "Leeren"
        ),
        "common.yes": Entry(
            en: "Yes",
            zhHans: "是",
            zhHant: "是",
            ja: "はい",
            ko: "예",
            de: "Ja"
        ),
        "common.no": Entry(
            en: "No",
            zhHans: "否",
            zhHant: "否",
            ja: "いいえ",
            ko: "아니요",
            de: "Nein"
        ),

        // MARK: - New Profile Sheet
        "sheet.createVariantProfile": Entry(
            en: "Create Obfuscation Plan",
            zhHans: "新建混淆方案",
            zhHant: "新增混淆方案",
            ja: "新しい難読化プランを作成",
            ko: "새 난독화 플랜 생성",
            de: "Neues Verschleierungsprofil erstellen"
        ),
        "sheet.profileName": Entry(
            en: "Plan Name",
            zhHans: "方案名称",
            zhHant: "方案名稱",
            ja: "プラン名",
            ko: "플랜 이름",
            de: "Profilname"
        ),
        "sheet.channel": Entry(
            en: "Input Type",
            zhHans: "输入类型",
            zhHant: "輸入類型",
            ja: "入力タイプ",
            ko: "입력 유형",
            de: "Eingabetyp"
        ),
        "sheet.workspaceMode": Entry(
            en: "Source Edit Mode",
            zhHans: "源码修改方式",
            zhHant: "原始碼修改方式",
            ja: "ソース変更方式",
            ko: "소스 수정 방식",
            de: "Quellcode-Modus"
        ),
        "sheet.complianceTier": Entry(
            en: "Protection Level",
            zhHans: "保护强度",
            zhHant: "保護強度",
            ja: "保護レベル",
            ko: "보호 수준",
            de: "Schutzstufe"
        ),
        "sheet.runtimeMode": Entry(
            en: "Decryption Mode",
            zhHans: "解密代码方式",
            zhHant: "解密程式碼的方式",
            ja: "復号コード方式",
            ko: "복호화 코드 방식",
            de: "Entschlüsselungsmodus"
        ),
        "sheet.randomSeed": Entry(en: "Random seed", zhHans: "随机种子", zhHant: "隨機種子", ja: "乱数シード", ko: "난수 시드", de: "Startwert"),
        "sheet.randomize": Entry(
            en: "Regenerate",
            zhHans: "换一组",
            zhHant: "換一組",
            ja: "再生成",
            ko: "새로 생성",
            de: "Neu erzeugen"
        ),
        "sheet.createProfile": Entry(
            en: "Create Plan",
            zhHans: "创建方案",
            zhHant: "建立方案",
            ja: "プランを作成",
            ko: "플랜 생성",
            de: "Profil erstellen"
        ),

        // MARK: - Projects & Profiles View
        "projects.title": Entry(
            en: "Projects & IPAs",
            zhHans: "已导入工程 / IPA",
            zhHant: "已匯入的專案 / IPA",
            ja: "プロジェクト / IPA",
            ko: "프로젝트 / IPA",
            de: "Projekte & IPAs"
        ),
        "projects.removeHelp": Entry(
            en: "Remove project from list",
            zhHans: "从列表中移除",
            zhHant: "從列表中移除",
            ja: "一覧から削除",
            ko: "목록에서 제거",
            de: "Aus Liste entfernen"
        ),
        "projects.variantProfiles": Entry(en: "Profiles", zhHans: "方案", zhHant: "方案", ja: "プロファイル", ko: "설정", de: "Profile"),
        "projects.redetectStack": Entry(
            en: "Re-detect Type",
            zhHans: "重新识别类型",
            zhHant: "重新辨識類型",
            ja: "種別を再検出",
            ko: "유형 다시 감지",
            de: "Typ neu erkennen"
        ),
        "projects.exportProfile": Entry(
            en: "Export Plan...",
            zhHans: "导出配置方案...",
            zhHant: "匯出方案…",
            ja: "プランを書き出す...",
            ko: "플랜 내보내기...",
            de: "Profil exportieren..."
        ),
        "projects.importProfile": Entry(
            en: "Import Plan...",
            zhHans: "导入配置方案...",
            zhHant: "匯入方案…",
            ja: "プランを読み込む...",
            ko: "플랜 가져오기...",
            de: "Profil importieren..."
        ),
        "projects.tab.profileConfig": Entry(en: "Processing", zhHans: "处理设置", zhHant: "處理設定", ja: "処理設定", ko: "처리 설정", de: "Verarbeitung"),
        "projects.tab.snapshots": Entry(en: "Backups", zhHans: "备份与还原", zhHant: "備份與還原", ja: "バックアップ", ko: "백업", de: "Sicherungen"),
        "projects.tab.whitelist": Entry(en: "Name exceptions", zhHans: "保留原名的规则", zhHant: "保留原名的規則", ja: "名前の保持ルール", ko: "이름 유지 규칙", de: "Namensregeln"),
        "projects.tab.vocabulary": Entry(en: "Vocabulary", zhHans: "词库", zhHant: "詞庫", ja: "単語集", ko: "단어장", de: "Wortliste"),
        "projects.emptyTitle": Entry(
            en: "No Project Selected",
            zhHans: "未选择工程",
            zhHant: "尚未選擇專案",
            ja: "プロジェクト未選択",
            ko: "선택된 프로젝트 없음",
            de: "Kein Projekt ausgewählt"
        ),
        "projects.emptyDesc": Entry(
            en: "Add an Xcode project, Flutter/Uni-app/Unity/RN workspace, or .ipa file to begin.",
            zhHans: "添加 Xcode 工程、Flutter/Uni-app/Unity/RN 跨端目录或 .ipa 文件即可开始。",
            zhHant: "加入 Xcode 專案、Flutter、Uni-app、Unity、RN 跨平台目錄或 .ipa 檔案即可開始。",
            ja: "Xcode プロジェクト、Flutter/Uni-app/Unity/RN ワークスペース、または .ipa を追加してください。",
            ko: "시작하려면 Xcode 프로젝트, Flutter/Uni-app/Unity/RN 워크스페이스 또는 .ipa 파일을 추가하세요.",
            de: "Fügen Sie ein Xcode-Projekt, einen Flutter/Uni-app/Unity/RN-Arbeitsbereich oder eine .ipa-Datei hinzu."
        ),
        "projects.group.identity": Entry(en: "Profile and mode", zhHans: "方案与处理方式", zhHant: "方案與處理方式", ja: "設定と処理方法", ko: "설정 및 처리 방식", de: "Profil und Modus"),
        "projects.runtimeProtection": Entry(
            en: "Decryption Code Style",
            zhHans: "解密代码方式",
            zhHant: "解密程式碼的方式",
            ja: "復号コード方式",
            ko: "복호화 코드 방식",
            de: "Entschlüsselungsstil"
        ),
        "projects.newSeed": Entry(
            en: "Change Code",
            zhHans: "换一组",
            zhHant: "換一組",
            ja: "変更",
            ko: "새 코드",
            de: "Neuer Code"
        ),
        "projects.seedBadgeFormat": Entry(
            en: "Code %@",
            zhHans: "特征码 %@",
            zhHant: "識別碼 %@",
            ja: "コード %@",
            ko: "코드 %@",
            de: "Code %@"
        ),
        "projects.reuseFixedMapping": Entry(en: "Reuse previous names", zhHans: "沿用上次的改名结果", zhHant: "沿用上次重新命名的結果", ja: "前回の名前を再利用", ko: "이전 이름 재사용", de: "Frühere Namen übernehmen"),
        "projects.group.naming": Entry(
            en: "Naming Style & Dictionary",
            zhHans: "新名称生成规则",
            zhHant: "新名稱產生規則",
            ja: "新しい名前の生成ルール",
            ko: "새 이름 생성 규칙",
            de: "Benennungsstil & Wörterbuch"
        ),
        "projects.namingStrategy": Entry(
            en: "Naming Style",
            zhHans: "命名方式",
            zhHant: "命名方式",
            ja: "命名方式",
            ko: "이름 방식",
            de: "Benennungsstil"
        ),
        "projects.vocabPack": Entry(
            en: "Word Pack",
            zhHans: "词库来源",
            zhHant: "詞庫來源",
            ja: "単語パック",
            ko: "단어 팩",
            de: "Wortpaket"
        ),
        "projects.customPrefix": Entry(
            en: "Custom Prefix",
            zhHans: "统一前缀（选填）",
            zhHant: "統一前綴（選填）",
            ja: "カスタム接頭辞（任意）",
            ko: "사용자 접두사 (선택)",
            de: "Eigenes Präfix (optional)"
        ),
        "projects.group.options": Entry(en: "Processing options", zhHans: "处理内容", zhHant: "處理內容", ja: "処理項目", ko: "처리 옵션", de: "Verarbeitung"),
        "opt.renameClasses": Entry(
            en: "Rename Classes, Structs & Protocols",
            zhHans: "改名：类名 / 结构体 / 协议",
            zhHant: "重新命名類別、結構與協定",
            ja: "クラス・構造体・プロトコルを改名",
            ko: "클래스 / 구조체 / 프로토콜 이름 변경",
            de: "Klassen, Structs & Protokolle umbenennen"
        ),
        "opt.renameMethods": Entry(
            en: "Rename Methods & Functions",
            zhHans: "改名：方法名 / 函数名",
            zhHant: "重新命名方法與函式",
            ja: "メソッド・関数を改名",
            ko: "메서드 / 함수 이름 변경",
            de: "Methoden & Funktionen umbenennen"
        ),
        "opt.renameProperties": Entry(
            en: "Rename Properties & Fields",
            zhHans: "改名：属性与字段",
            zhHant: "重新命名屬性與欄位",
            ja: "プロパティを改名",
            ko: "프로퍼티 및 필드 이름 변경",
            de: "Eigenschaften umbenennen"
        ),
        "opt.renameLocalVariables": Entry(
            en: "Rename Local Variables",
            zhHans: "改名：函数内局部变量",
            zhHant: "重新命名函式內的區域變數",
            ja: "関数内ローカル変数を改名",
            ko: "함수 내 지역 변수 이름 변경",
            de: "Lokale Variablen umbenennen"
        ),
        "opt.renameFilesAndDirectories": Entry(
            en: "Rename Source Files & Image Sets",
            zhHans: "改名：源码文件名与图片目录",
            zhHant: "重新命名原始碼檔案與圖片目錄",
            ja: "ソースファイルと画像セットを改名",
            ko: "소스 파일 및 이미지 세트 이름 변경",
            de: "Quelldateien & Bild-Sets umbenennen"
        ),
        "opt.regenerateProjectUUIDs": Entry(
            en: "Refresh Internal Xcode & XIB IDs",
            zhHans: "刷新 Xcode 工程与界面文件内部 ID",
            zhHant: "更新 Xcode 專案與介面檔案的內部 ID",
            ja: "Xcode・XIB 内部 ID を再生成",
            ko: "Xcode 및 XIB 내부 ID 새로 고침",
            de: "Interne Xcode- & XIB-IDs erneuern"
        ),
        "opt.encryptStrings": Entry(
            en: "Encrypt Plaintext Strings (Auto-decrypt at Runtime)",
            zhHans: "加密代码中的明文字符串（运行时自动还原）",
            zhHant: "加密程式碼中的明文字串（執行時自動還原）",
            ja: "平文文字列を暗号化（実行時に自動復号）",
            ko: "평문 문자열 암호화 (실행 시 자동 복호화)",
            de: "Klartext-Strings verschlüsseln (Laufzeit-Entschlüsselung)"
        ),
        "opt.functionSplitting": Entry(
            en: "Split Large Functions into Sub-Functions",
            zhHans: "拆分长函数（将大函数拆分为子函数）",
            zhHant: "將較長的函式拆分成子函式",
            ja: "長い関数をサブ関数に分割",
            ko: "긴 함수를 하위 함수로 분할",
            de: "Lange Funktionen in Unterfunktionen aufteilen"
        ),
        "opt.controlFlowObfuscation": Entry(
            en: "Scramble Execution Flow (Harder to Reverse)",
            zhHans: "打乱函数执行顺序（增加反编译阅读难度）",
            zhHant: "打亂函式執行順序，增加反編譯後的閱讀難度",
            ja: "実行フローを複雑化（解析を困難化）",
            ko: "함수 실행 흐름 섞기 (역분석 난이도 증가)",
            de: "Ausführungsfluss verschleiern (erschwert Analyse)"
        ),
        "opt.antiDCEInjection": Entry(
            en: "Insert Realistic Helper Code (Kept in Release Builds)",
            zhHans: "插入逼真辅助业务代码（防止被编译器优化删掉）",
            zhHant: "插入輔助程式碼，避免編譯器在最佳化時移除",
            ja: "自然な補助コードを挿入（最適化除去を防止）",
            ko: "자연스러운 보조 코드 삽입 (최적화 제거 방지)",
            de: "Realistischen Hilfscode einfügen (bleibt im Release)"
        ),
        "opt.stripComments": Entry(
            en: "Remove Source Comments",
            zhHans: "清理源码注释",
            zhHant: "移除原始碼註解",
            ja: "ソースコメントを削除",
            ko: "소스 주석 제거",
            de: "Quellcode-Kommentare entfernen"
        ),
        "opt.stripDWARF": Entry(en: "Strip debug information", zhHans: "移除调试信息", zhHant: "移除除錯資訊", ja: "デバッグ情報を削除", ko: "디버그 정보 제거", de: "Debug-Infos entfernen"),
        "opt.obfuscateJS": Entry(en: "Process embedded scripts", zhHans: "处理内嵌脚本", zhHant: "處理內嵌指令碼", ja: "埋め込みスクリプトを処理", ko: "내장 스크립트 처리", de: "Skripte bearbeiten"),
        "opt.compressHTMLCSSJS": Entry(
            en: "Minify HTML / CSS / JS",
            zhHans: "压缩 HTML / CSS / JS",
            zhHant: "壓縮 HTML / CSS / JS",
            ja: "HTML / CSS / JS を圧縮",
            ko: "HTML / CSS / JS 압축",
            de: "HTML / CSS / JS minimieren"
        ),
        "opt.syncCodableCodingKeys": Entry(
            en: "Protect JSON Keys (Auto-Generate Codable CodingKeys)",
            zhHans: "保护 JSON 接口字段不变（自动补齐 Codable 映射）",
            zhHant: "保留 JSON 欄位名稱（自動補齊 Codable 對應）",
            ja: "JSON キーを保護 (Codable CodingKeys 自動生成)",
            ko: "JSON 키 보호 (Codable CodingKeys 자동 생성)",
            de: "JSON-Schlüssel schützen (Codable CodingKeys)"
        ),
        "opt.mutateImages": Entry(en: "Adjust images", zhHans: "调整图片文件", zhHant: "調整圖片檔案", ja: "画像を調整", ko: "이미지 조정", de: "Bilder anpassen"),
        "opt.mutateMediaFiles": Entry(en: "Adjust audio and video", zhHans: "调整音视频文件", zhHant: "調整影音檔案", ja: "音声と動画を調整", ko: "미디어 조정", de: "Medien anpassen"),
        "projects.antiDCECountFormat": Entry(
            en: "Helper Code Classes: %d",
            zhHans: "生成辅助代码类数量：%d 个",
            zhHant: "產生 %d 個輔助類別",
            ja: "生成する補助クラス数：%d",
            ko: "생성할 보조 클래스 수: %d개",
            de: "Hilfscode-Klassen: %d"
        ),
        "projects.imageMode": Entry(
            en: "Image Handling",
            zhHans: "图片修改方式",
            zhHant: "圖片修改方式",
            ja: "画像処理方式",
            ko: "이미지 처리 방식",
            de: "Bildverarbeitung"
        ),
        "projects.watermarkText": Entry(
            en: "Hidden Watermark Text",
            zhHans: "隐写暗水印文字",
            zhHant: "隱形浮水印文字",
            ja: "隠し透かしテキスト",
            ko: "숨김 워터마크 문구",
            de: "Versteckter Wasserzeichen-Text"
        ),
        "projects.pixelStdDevFormat": Entry(
            en: "Pixel Tweak Strength: %.1f",
            zhHans: "像素微调幅度：%.1f",
            zhHant: "像素微調幅度 %.1f",
            ja: "画素微調整の強さ：%.1f",
            ko: "픽셀 미세 조정 강도: %.1f",
            de: "Pixel-Anpassungsstärke: %.1f"
        ),
        "projects.group.llvm": Entry(en: "Compiler plug-ins (LLVM)", zhHans: "编译器插件（LLVM）", zhHant: "編譯器外掛程式（LLVM）", ja: "コンパイラプラグイン (LLVM)", ko: "컴파일러 플러그인 (LLVM)", de: "Compiler-Plug-ins (LLVM)"),
        "projects.llvmHint": Entry(en: "Configure only if you use a custom compiler plug-in.", zhHans: "使用自定义编译器插件时再配置。", zhHant: "使用自訂編譯器外掛程式時才需要設定。", ja: "独自プラグインを使用する場合のみ設定します。", ko: "사용자 지정 플러그인이 있는 경우에만 설정하세요.", de: "Nur bei eigenem Compiler-Plug-in einrichten."),
        "projects.enableLLVM": Entry(en: "Use custom LLVM plug-in", zhHans: "使用自定义 LLVM 插件", zhHant: "使用自訂 LLVM 外掛程式", ja: "独自の LLVM プラグインを使用", ko: "사용자 LLVM 플러그인 사용", de: "LLVM-Plug-in verwenden"),
        "projects.passPlugin": Entry(
            en: "Pass Plugin (.dylib):",
            zhHans: "Pass 插件 (.dylib)：",
            zhHant: "Pass 外掛程式（.dylib）",
            ja: "Pass プラグイン (.dylib)：",
            ko: "Pass 플러그인 (.dylib):",
            de: "Pass-Plugin (.dylib):"
        ),
        "projects.saveProfile": Entry(
            en: "Save Profile Settings",
            zhHans: "保存档案配置",
            zhHant: "儲存方案設定",
            ja: "プロファイル設定を保存",
            ko: "프로필 설정 저장",
            de: "Profileinstellungen speichern"
        ),
        "projects.noProfileSelected": Entry(en: "Choose or create a profile", zhHans: "请选择或新建方案", zhHant: "請選擇或新增方案", ja: "プロファイルを選択または作成", ko: "설정을 선택하거나 생성하세요", de: "Profil auswählen oder erstellen"),
        "snapshots.title": Entry(en: "Project backups", zhHans: "工程备份", zhHant: "專案備份", ja: "プロジェクトのバックアップ", ko: "프로젝트 백업", de: "Projektsicherungen"),
        "snapshots.createNow": Entry(en: "Back up project", zhHans: "备份工程", zhHant: "備份專案", ja: "バックアップを作成", ko: "프로젝트 백업", de: "Projekt sichern"),
        "snapshots.emptyTitle": Entry(en: "No backups yet", zhHans: "还没有备份", zhHant: "尚無備份", ja: "バックアップなし", ko: "백업 없음", de: "Noch keine Sicherungen"),
        "snapshots.emptyDesc": Entry(en: "A backup is created before changing the original. You can also create one here.", zhHans: "修改原工程前会自动备份，你也可以手动备份。", zhHant: "修改原始專案前會自動備份，也可以手動備份。", ja: "元のプロジェクトを変更する前に自動でバックアップします。", ko: "원본 변경 전 자동으로 백업됩니다.", de: "Vor Änderungen am Original wird eine Sicherung erstellt."),
        "snapshots.col.id": Entry(en: "Backup ID", zhHans: "备份编号", zhHant: "備份編號", ja: "バックアップ ID", ko: "백업 ID", de: "Sicherungs-ID"),
        "snapshots.col.created": Entry(en: "Created", zhHans: "创建时间", zhHant: "建立時間", ja: "作成日時", ko: "생성 시각", de: "Erstellt"),
        "snapshots.col.sha256": Entry(en: "Manifest SHA-256", zhHans: "清单 SHA-256", zhHant: "清單 SHA-256", ja: "マニフェスト SHA-256", ko: "매니페스트 SHA-256", de: "Manifest SHA-256"),
        "snapshots.col.action": Entry(en: "Action", zhHans: "操作", zhHant: "操作", ja: "操作", ko: "작업", de: "Aktion"),
        "snapshots.rollback": Entry(en: "Restore backup", zhHans: "还原备份", zhHant: "還原備份", ja: "バックアップを復元", ko: "백업 복원", de: "Wiederherstellen"),
        "whitelist.addGroup": Entry(en: "Add Whitelist / Exclusion Rule", zhHans: "新增白名单 / 排除规则", zhHant: "新增允許清單或排除規則", ja: "ホワイトリスト / 除外ルールを追加", ko: "화이트리스트 / 제외 규칙 추가", de: "Whitelist- / Ausschlussregel hinzufügen"),
        "whitelist.scope": Entry(en: "Scope", zhHans: "作用域", zhHant: "適用範圍", ja: "スコープ", ko: "범위", de: "Bereich"),
        "whitelist.patternPlaceholder": Entry(en: "Pattern (e.g. AppDelegate or Legacy*)", zhHans: "匹配模式（如 AppDelegate 或 Legacy*）", zhHant: "比對模式（例如 AppDelegate 或 Legacy*）", ja: "パターン（例：AppDelegate または Legacy*）", ko: "패턴 (예: AppDelegate 또는 Legacy*)", de: "Muster (z. B. AppDelegate oder Legacy*)"),
        "whitelist.wildcard": Entry(en: "Wildcard (*)", zhHans: "通配符 (*)", zhHant: "萬用字元 (*)", ja: "ワイルドカード (*)", ko: "와일드카드 (*)", de: "Platzhalter (*)"),
        "whitelist.notePlaceholder": Entry(en: "Note (optional)", zhHans: "备注（可选）", zhHant: "備註（選填）", ja: "メモ（任意）", ko: "메모 (선택)", de: "Notiz (optional)"),
        "whitelist.addRule": Entry(en: "Add Rule", zhHans: "添加规则", zhHant: "新增規則", ja: "ルールを追加", ko: "규칙 추가", de: "Regel hinzufügen"),
        "whitelist.emptyTitle": Entry(en: "No Whitelist Rules", zhHans: "暂无白名单规则", zhHant: "尚無允許清單規則", ja: "ホワイトリスト規則なし", ko: "화이트리스트 규칙 없음", de: "Keine Whitelist-Regeln"),
        "whitelist.emptyDesc": Entry(en: "Add rules here or toggle symbols/resources in Symbol & Resource Review.", zhHans: "可在此手动添加规则，或在「符号与资源审查」中直接勾选排除。", zhHant: "可在此手動新增規則，或在「預覽變更」中勾選要排除的項目。", ja: "ここでルールを追加するか、シンボル・リソースレビューで除外を切り替えてください。", ko: "여기에 규칙을 추가하거나 심볼 및 리소스 검토에서 제외를 전환하세요.", de: "Fügen Sie hier Regeln hinzu oder schließen Sie Symbole/Ressourcen in der Prüfung aus."),
        "vocab.extractGroup": Entry(en: "Extract words from a project", zhHans: "从其他工程提取词汇", zhHant: "從其他專案擷取詞彙", ja: "プロジェクトから単語を抽出", ko: "프로젝트에서 단어 추출", de: "Wörter aus einem Projekt"),
        "vocab.targetPackName": Entry(en: "Target Pack Name:", zhHans: "目标词库名：", zhHant: "目標詞庫名稱", ja: "対象パック名：", ko: "대상 팩 이름:", de: "Ziel-Paketname:"),
        "vocab.chooseAndExtract": Entry(en: "Choose project and extract", zhHans: "选择工程并提取", zhHant: "選擇專案並擷取", ja: "プロジェクトから抽出", ko: "프로젝트 선택 및 추출", de: "Projekt wählen und einlesen"),
        "vocab.availableGroup": Entry(en: "Available lists", zhHans: "可用词库", zhHant: "可用詞庫", ja: "単語リスト", ko: "사용 가능한 목록", de: "Wortlisten"),
        "vocab.loadedPacksFormat": Entry(en: "Loaded Packs: %@", zhHans: "已加载词库：%@", zhHant: "已載入詞庫 %@", ja: "読込済みパック：%@", ko: "불러온 팩: %@", de: "Geladene Pakete: %@"),

        // MARK: - Symbol & Resource Review
        "review.scan": Entry(en: "Scan Project / IPA", zhHans: "扫描代码与资源", zhHant: "掃描程式碼與資源", ja: "コード・リソースをスキャン", ko: "코드 및 리소스 스캔", de: "Code & Assets scannen"),
        "review.rescan": Entry(en: "Re-Scan", zhHans: "重新扫描", zhHant: "重新掃描", ja: "再スキャン", ko: "다시 스캔", de: "Neu scannen"),
        "review.tab.symbols": Entry(en: "Names", zhHans: "代码名称", zhHant: "程式碼名稱", ja: "名前", ko: "이름", de: "Namen"),
        "review.tab.resources": Entry(en: "Resources", zhHans: "图片与文件", zhHant: "圖片與檔案", ja: "リソース", ko: "리소스", de: "Ressourcen"),
        "review.tab.savedMappings": Entry(en: "Saved names", zhHans: "新旧名称对照表", zhHant: "新舊名稱對照表", ja: "保存済みの対応表", ko: "저장된 매핑", de: "Namensliste"),
        "review.symbolsCountFormat": Entry(en: "%d symbols", zhHans: "%d 项代码", zhHant: "%d 個程式碼項目", ja: "%d 件のコード", ko: "코드 %d개", de: "%d Symbole"),
        "review.resourcesCountFormat": Entry(en: "%d files", zhHans: "%d 个文件", zhHant: "%d 個檔案", ja: "%d ファイル", ko: "파일 %d개", de: "%d Dateien"),
        "review.warningsCountFormat": Entry(en: "%d to review", zhHans: "%d 项需确认", zhHant: "%d 項待確認", ja: "要確認 %d 件", ko: "검토 필요 %d개", de: "%d zu prüfen"),
        "review.strategy": Entry(en: "Naming Style:", zhHans: "命名方式：", zhHant: "命名方式", ja: "命名方式：", ko: "이름 방식:", de: "Stil:"),
        "review.vocabPack": Entry(en: "Word Pack:", zhHans: "词库：", zhHant: "詞庫", ja: "単語パック：", ko: "단어 팩:", de: "Wortpaket:"),
        "review.customPrefix": Entry(en: "Prefix:", zhHans: "前缀：", zhHant: "前綴", ja: "接頭辞：", ko: "접두사:", de: "Präfix:"),
        "review.applyPreview": Entry(en: "Refresh Preview", zhHans: "刷新改名预览", zhHant: "更新重新命名預覽", ja: "プレビュー更新", ko: "미리보기 새로고침", de: "Vorschau aktualisieren"),
        "review.searchSymbol": Entry(en: "Search name or file...", zhHans: "搜索类名、方法名或文件...", zhHant: "搜尋類別名稱、方法名稱或檔案…", ja: "名前やファイルで検索...", ko: "이름 또는 파일 검색...", de: "Name oder Datei suchen..."),
        "review.allLanguages": Entry(en: "All Languages", zhHans: "全部语言", zhHant: "所有語言", ja: "すべての言語", ko: "모든 언어", de: "Alle Sprachen"),
        "review.allRisks": Entry(en: "All Notes", zhHans: "全部提示", zhHant: "所有提示", ja: "すべての注意", ko: "모든 주의 항목", de: "Alle Hinweise"),
        "review.riskyOnly": Entry(en: "Only flagged", zhHans: "只看需确认项", zhHant: "只顯示待確認項目", ja: "要確認のみ", ko: "확인 필요만", de: "Nur markierte"),
        "review.noScanTitle": Entry(en: "Nothing Scanned Yet", zhHans: "还没有扫描结果", zhHant: "尚無掃描結果", ja: "まだスキャンされていません", ko: "스캔 결과 없음", de: "Noch nichts gescannt"),
        "review.noScanDesc": Entry(en: "Scan to see proposed names and items to keep.", zhHans: "扫描后可以查看预计的新名称和需要保留的项目。", zhHant: "掃描後可查看預計使用的新名稱及需要保留的項目。", ja: "スキャンすると変更予定の名前と保持項目が表示されます。", ko: "스캔하면 변경 예정 이름과 유지 항목이 표시됩니다.", de: "Nach dem Scan werden neue und beibehaltene Namen angezeigt."),
        "review.col.obfuscate": Entry(en: "Rename", zhHans: "改名", zhHant: "重新命名", ja: "改名", ko: "변경", de: "Aktiv"),
        "review.col.lang": Entry(en: "Lang", zhHans: "语言", zhHant: "語言", ja: "言語", ko: "언어", de: "Spr."),
        "review.col.kind": Entry(en: "Kind", zhHans: "类型", zhHant: "類型", ja: "種別", ko: "종류", de: "Typ"),
        "review.col.originalSymbol": Entry(en: "Original", zhHans: "原名", zhHant: "原名", ja: "元の名前", ko: "원래 이름", de: "Original"),
        "review.col.proposedMapped": Entry(en: "Proposed name", zhHans: "预计新名", zhHant: "預計新名稱", ja: "変更予定の名前", ko: "예상 이름", de: "Geplanter Name"),
        "review.col.riskBadges": Entry(en: "Note", zhHans: "处理说明", zhHant: "處理說明", ja: "処理内容", ko: "처리 설명", de: "Hinweis"),
        "review.col.location": Entry(en: "Location", zhHans: "所在文件", zhHant: "所在檔案", ja: "ファイル位置", ko: "위치", de: "Position"),
        "review.excluded": Entry(en: "Unchanged", zhHans: "保持原名", zhHant: "保留原名", ja: "変更なし", ko: "유지", de: "Unverändert"),
        "review.safe": Entry(en: "Rename", zhHans: "预计改名", zhHant: "預計重新命名", ja: "名前を変更", ko: "이름 변경", de: "Umbenennen"),
        "review.filterResources": Entry(en: "Filter resources by path...", zhHans: "按路径过滤资源...", zhHant: "依路徑篩選資源…", ja: "パスでリソースを検索...", ko: "경로로 리소스 필터링...", de: "Ressourcen nach Pfad filtern..."),
        "review.allKinds": Entry(en: "All Kinds", zhHans: "全部类型", zhHant: "所有類型", ja: "すべての種別", ko: "모든 종류", de: "Alle Typen"),
        "review.noMatchingResources": Entry(en: "No Matching Resources", zhHans: "无匹配资源", zhHant: "找不到符合的資源", ja: "一致するリソースなし", ko: "일치하는 리소스 없음", de: "Keine passenden Ressourcen"),
        "review.col.include": Entry(en: "Include", zhHans: "处理", zhHant: "處理", ja: "対象", ko: "포함", de: "Einbez."),
        "review.col.relativePath": Entry(en: "Relative Path", zhHans: "相对路径", zhHant: "相對路徑", ja: "相対パス", ko: "상대 경로", de: "Relativer Pfad"),
        "review.col.size": Entry(en: "Size", zhHans: "大小", zhHant: "大小", ja: "サイズ", ko: "크기", de: "Größe"),
        "review.savedMappingsTitleFormat": Entry(en: "Name map · %d", zhHans: "新旧名称对照表 · %d 条", zhHant: "新舊名稱對照表 · %d 筆", ja: "名前の対応表 · %d 件", ko: "이름 매핑 · %d개", de: "Namenszuordnung · %d"),
        "review.exportMappingsCSV": Entry(en: "Export CSV...", zhHans: "导出映射 CSV...", zhHant: "匯出 CSV 對照表…", ja: "CSV 書き出し...", ko: "CSV 내보내기...", de: "CSV exportieren..."),
        "review.exportMappingsJSON": Entry(en: "Export JSON...", zhHans: "导出映射 JSON...", zhHant: "匯出 JSON 對照表…", ja: "JSON 書き出し...", ko: "JSON 내보내기...", de: "JSON exportieren..."),
        "review.noSavedMappingsTitle": Entry(en: "No Persisted Mappings", zhHans: "暂无已保存映射", zhHant: "尚無已儲存的對照表", ja: "保存済みマッピングなし", ko: "저장된 매핑 없음", de: "Keine gespeicherten Zuordnungen"),
        "review.noSavedMappingsDesc": Entry(en: "Run Source or IPA Obfuscation to persist symbol mappings into SQLite.", zhHans: "执行源码或 IPA 混淆后，映射关系会自动写入本地 SQLite。", zhHant: "完成原始碼或 IPA 混淆後，會自動將名稱對應關係寫入本機的 SQLite 資料庫。", ja: "ソースまたは IPA 難読化を実行するとマッピングが SQLite に保存されます。", ko: "소스 또는 IPA 난독화를 실행하면 심볼 매핑이 SQLite에 저장됩니다.", de: "Führen Sie eine Quellcode- oder IPA-Verschleierung aus, um Zuordnungen in SQLite zu speichern."),
        "review.previewOriginal": Entry(en: "Original", zhHans: "原始源码", zhHant: "原始碼", ja: "元のコード", ko: "원본", de: "Original"),
        "review.previewObfuscated": Entry(en: "Obfuscated Preview", zhHans: "混淆预览", zhHant: "混淆預覽", ja: "難読化プレビュー", ko: "난독화 미리보기", de: "Vorschau"),
        "review.previewPlaceholder": Entry(en: "Select a symbol or resource to inspect source", zhHans: "选择左侧符号或资源以预览源码与高亮定义行", zhHant: "選擇左側的符號或資源，即可預覽原始碼並標示定義所在的行。", ja: "シンボルまたはリソースを選択してソースを表示", ko: "심볼 또는 리소스를 선택하여 소스를 확인하세요", de: "Wählen Sie ein Symbol oder eine Ressource für die Quellcodevorschau"),
        "review.lineFormat": Entry(en: "Line %d", zhHans: "第 %d 行", zhHant: "第 %d 行", ja: "%d 行目", ko: "%d줄", de: "Zeile %d"),

        // MARK: - Execute & Build Export
        "exec.tab.source": Entry(en: "Source project", zhHans: "源码工程", zhHant: "原始碼專案", ja: "ソース", ko: "소스", de: "Quellprojekt"),
        "exec.tab.ipa": Entry(en: "IPA package", zhHans: "IPA 处理", zhHant: "IPA 處理", ja: "IPA 処理", ko: "IPA 처리", de: "IPA-Paket"),
        "exec.tab.build": Entry(en: "Build only", zhHans: "单独打包", zhHant: "單獨封裝", ja: "ビルドのみ", ko: "빌드만", de: "Nur erstellen"),
        "exec.tab.upload": Entry(en: "Upload IPA", zhHans: "上传 IPA", zhHant: "上傳 IPA", ja: "IPA をアップロード", ko: "IPA 업로드", de: "IPA hochladen"),
        "exec.sourceGroup": Entry(en: "Source Obfuscation Pipeline", zhHans: "源码通道混淆管线", zhHant: "原始碼混淆流程", ja: "ソース難読化パイプライン", ko: "소스 난독화 파이프라인", de: "Quellcode-Verschleierungspipeline"),
        "exec.sourceProject": Entry(en: "Source Project:", zhHans: "源码工程：", zhHant: "原始碼專案", ja: "ソースプロジェクト：", ko: "소스 프로젝트:", de: "Quellprojekt:"),
        "exec.activeProfile": Entry(en: "Current profile", zhHans: "当前方案", zhHant: "目前方案", ja: "現在のプロファイル", ko: "현재 설정", de: "Aktuelles Profil"),
        "exec.cloneOutputDir": Entry(en: "Copy location", zhHans: "副本位置", zhHant: "副本位置", ja: "コピー先", ko: "사본 위치", de: "Speicherort"),
        "exec.inPlaceSnapshot": Entry(en: "In-Place Snapshot:", zhHans: "原地快照保护：", zhHant: "原始專案快照保護", ja: "インプレース保護：", ko: "인플레이스 스냅샷:", de: "In-Place-Snapshot:"),
        "exec.inPlaceSnapshotNote": Entry(en: "A SHA-256 verified snapshot backup will be created automatically before modifying source files.", zhHans: "修改源码前将自动创建经 SHA-256 校验的事务级备份快照，支持随时一键回滚。", zhHant: "修改原始碼前，會自動建立備份快照並以 SHA-256 驗證。隨時可按一下還原。", ja: "ソース変更前に SHA-256 検証済みスナップショットが自動作成されます。", ko: "소스 파일을 수정하기 전에 SHA-256 검증 스냅샷 백업이 자동으로 생성됩니다.", de: "Vor dem Ändern der Quelldateien wird automatisch ein SHA-256-verifiziertes Snapshot-Backup erstellt."),
        "exec.runSource": Entry(en: "Run Source Obfuscation", zhHans: "执行源码混淆", zhHant: "執行原始碼混淆", ja: "ソース難読化を実行", ko: "소스 난독화 실행", de: "Quellcode verschleiern"),
        "exec.sourceSummaryFormat": Entry(en: "Renamed %d symbols · Updated %d resources", zhHans: "已重命名 %d 个符号 · 已更新 %d 个资源", zhHant: "已重新命名 %d 個符號 · 已更新 %d 個資源", ja: "%d シンボル改名 · %d リソース更新", ko: "심볼 %d개 이름 변경 · 리소스 %d개 업데이트", de: "%d Symbole umbenannt · %d Ressourcen aktualisiert"),
        "exec.revealOutput": Entry(en: "Reveal Output", zhHans: "在 Finder 中显示", zhHant: "在 Finder 中顯示", ja: "Finder で表示", ko: "Finder에서 보기", de: "Im Finder zeigen"),
        "exec.buildOutput": Entry(en: "Build Output ->", zhHans: "去编译打包 ->", zhHant: "前往編譯與封裝 →", ja: "ビルドへ進む ->", ko: "빌드하러 가기 ->", de: "Ausgabe bauen ->"),
        "exec.selectSourceProfile": Entry(en: "Choose a project and a profile.", zhHans: "请先选择工程和方案。", zhHant: "請先選擇專案與方案。", ja: "プロジェクトとプロファイルを選択してください。", ko: "프로젝트와 설정을 선택하세요.", de: "Projekt und Profil auswählen."),
        "exec.ipaGroup": Entry(en: "IPA settings", zhHans: "IPA 处理设置", zhHant: "IPA 處理設定", ja: "IPA 設定", ko: "IPA 설정", de: "IPA-Einstellungen"),
        "exec.inputIPA": Entry(en: "Original IPA", zhHans: "原 IPA", zhHant: "原始 IPA", ja: "元の IPA", ko: "원본 IPA", de: "Original-IPA"),
        "exec.outputIPA": Entry(en: "Save as", zhHans: "保存为", zhHant: "另存為", ja: "保存先", ko: "저장 위치", de: "Speichern unter"),
        "exec.codesignIdentity": Entry(en: "Signing identity", zhHans: "签名身份", zhHant: "簽署身分", ja: "署名者", ko: "서명 ID", de: "Signaturidentität"),
        "exec.adhoc": Entry(en: "Ad-Hoc '-'", zhHans: "临时签名 '-'", zhHant: "臨時簽署 '-'", ja: "アドホック '-'", ko: "임시 서명 '-'", de: "Ad-Hoc '-'"),
        "exec.mappingJSONOpt": Entry(en: "Name map (optional)", zhHans: "名称对照表（可选）", zhHant: "名稱對照表（選填）", ja: "名前対応表（任意）", ko: "이름 매핑 (선택)", de: "Namensliste (optional)"),
        "exec.options": Entry(en: "Options:", zhHans: "选项：", zhHant: "選項", ja: "オプション：", ko: "옵션:", de: "Optionen:"),
        "exec.runIPA": Entry(en: "Run IPA Obfuscation", zhHans: "执行 IPA 混淆", zhHant: "執行 IPA 混淆", ja: "IPA 難読化を実行", ko: "IPA 난독화 실행", de: "IPA verschleiern"),
        "exec.ipaSummaryFormat": Entry(en: "Mach-O patches: %d · Images: %d · JS: %d", zhHans: "Mach-O 补丁：%d · 图片：%d · JS：%d", zhHant: "Mach-O 修補 %d 處 · 圖片 %d 張 · JS %d 個", ja: "Mach-O パッチ：%d · 画像：%d · JS：%d", ko: "Mach-O 패치: %d · 이미지: %d · JS: %d", de: "Mach-O-Patches: %d · Bilder: %d · JS: %d"),
        "exec.revealIPA": Entry(en: "Reveal IPA", zhHans: "显示 IPA", zhHant: "顯示 IPA", ja: "IPA を表示", ko: "IPA 보기", de: "IPA zeigen"),
        "exec.revealDSYM": Entry(en: "Reveal dSYM", zhHans: "显示 dSYM", zhHant: "顯示 dSYM", ja: "dSYM を表示", ko: "dSYM 보기", de: "dSYM zeigen"),
        "exec.buildGroup": Entry(en: "Build settings", zhHans: "打包设置", zhHant: "封裝設定", ja: "ビルド設定", ko: "빌드 설정", de: "Build-Einstellungen"),
        "exec.projectWorkspace": Entry(en: "Xcode project", zhHans: "Xcode 工程", zhHant: "Xcode 專案", ja: "Xcode プロジェクト", ko: "Xcode 프로젝트", de: "Xcode-Projekt"),
        "exec.discoverSchemes": Entry(en: "Discover Schemes", zhHans: "扫描 Scheme", zhHant: "掃描 Scheme", ja: "スキーム検出", ko: "스킴 검색", de: "Schemes suchen"),
        "exec.scheme": Entry(en: "Scheme", zhHans: "打包目标（Scheme）", zhHant: "封裝目標（Scheme）", ja: "スキーム", ko: "스킴", de: "Schema"),
        "exec.config": Entry(en: "Configuration", zhHans: "构建配置", zhHant: "建置設定", ja: "構成", ko: "구성", de: "Konfiguration"),
        "exec.signingMode": Entry(en: "Signing", zhHans: "签名方式", zhHant: "簽署方式", ja: "署名", ko: "서명", de: "Signatur"),
        "exec.arch": Entry(en: "Architecture", zhHans: "架构", zhHant: "架構", ja: "アーキテクチャ", ko: "아키텍처", de: "Architektur"),
        "exec.exportOutputDir": Entry(en: "Export folder", zhHans: "导出位置", zhHant: "匯出位置", ja: "書き出し先", ko: "내보낼 폴더", de: "Zielordner"),
        "exec.runXcodeBuild": Entry(en: "Run xcodebuild Archive & Export IPA", zhHans: "执行 xcodebuild 归档并导出 IPA", zhHant: "執行 xcodebuild 封存並匯出 IPA", ja: "xcodebuild アーカイブ・IPA 書き出しを実行", ko: "xcodebuild 아카이브 및 IPA 내보내기 실행", de: "xcodebuild Archive & IPA-Export starten"),
        "exec.logTitle": Entry(en: "View log", zhHans: "查看日志", zhHant: "檢視記錄", ja: "ログを表示", ko: "로그 보기", de: "Protokoll"),
        "exec.autoScroll": Entry(en: "Auto-Scroll", zhHans: "自动滚动", zhHant: "自動捲動", ja: "自動スクロール", ko: "자동 스크롤", de: "Auto-Scrollen"),
        "log.all": Entry(en: "All", zhHans: "全部", zhHant: "全部", ja: "すべて", ko: "전체", de: "Alle"),
        "log.warningsAndErrors": Entry(en: "Warnings & Errors", zhHans: "警告与错误", zhHant: "警告與錯誤", ja: "警告とエラー", ko: "경고 및 오류", de: "Warnungen & Fehler"),
        "log.errorsOnly": Entry(en: "Errors Only", zhHans: "仅错误", zhHant: "僅顯示錯誤", ja: "エラーのみ", ko: "오류만", de: "Nur Fehler"),

        // MARK: - Audit, Diff & Integrity
        "audit.baseline": Entry(en: "Baseline", zhHans: "现有版本", zhHant: "現有版本", ja: "元のバージョン", ko: "기존 버전", de: "Ausgangsversion"),
        "audit.target": Entry(en: "New version", zhHans: "待检查版本", zhHant: "待檢查版本", ja: "新バージョン", ko: "새 버전", de: "Neue Version"),
        "audit.excludeSDK": Entry(en: "Ignore 3rd-Party SDKs", zhHans: "忽略第三方 SDK（对比更准）", zhHant: "略過第三方 SDK，讓比對更準確", ja: "サードパーティ SDK を除外", ko: "서드파티 SDK 제외", de: "Drittanbieter-SDKs ausblenden"),
        "audit.runFullAudit": Entry(en: "Compare", zhHans: "开始对比", zhHant: "開始比對", ja: "比較を開始", ko: "비교 시작", de: "Vergleichen"),
        "audit.verifyIntegrity": Entry(en: "Integrity only", zhHans: "只检查完整性", zhHant: "只檢查完整性", ja: "整合性のみ", ko: "무결성만 검사", de: "Nur Integrität"),
        "audit.exportReport": Entry(en: "Export Report", zhHans: "导出报告", zhHant: "匯出報告", ja: "レポート書き出し", ko: "보고서 내보내기", de: "Bericht exportieren"),
        "audit.exportHTML": Entry(en: "Export HTML Report...", zhHans: "导出离线 HTML 报告...", zhHant: "匯出離線 HTML 報告…", ja: "HTML レポートを書き出す...", ko: "HTML 보고서 내보내기...", de: "HTML-Bericht exportieren..."),
        "audit.exportJSON": Entry(en: "Export JSON Report...", zhHans: "导出 JSON 报告...", zhHant: "匯出 JSON 報告…", ja: "JSON レポートを書き出す...", ko: "JSON 보고서 내보내기...", de: "JSON-Bericht exportieren..."),
        "audit.exportCSV": Entry(en: "Export CSV Diff Table...", zhHans: "导出 CSV 对比明细表...", zhHant: "匯出 CSV 比對明細…", ja: "CSV 差分表を書き出す...", ko: "CSV 비교표 내보내기...", de: "CSV-Diff-Tabelle exportieren..."),
        "audit.exportAll": Entry(en: "Export all formats", zhHans: "导出全部格式", zhHant: "匯出所有格式", ja: "全形式で出力", ko: "모든 형식 내보내기", de: "Alle Formate exportieren"),
        "audit.tab.diff": Entry(en: "Changes", zhHans: "版本差异", zhHant: "版本差異", ja: "差分", ko: "차이", de: "Unterschiede"),
        "audit.tab.gates": Entry(en: "Integrity", zhHans: "完整性", zhHant: "完整性", ja: "整合性", ko: "무결성", de: "Integrität"),
        "audit.tab.privacy": Entry(en: "Privacy", zhHans: "隐私提示", zhHant: "隱私權提示", ja: "プライバシー", ko: "개인정보", de: "Datenschutz"),
        "audit.tab.residual": Entry(en: "Unchanged names", zhHans: "未改名项", zhHant: "未重新命名的項目", ja: "未変更の名前", ko: "미변경 이름", de: "Beibehaltene Namen"),
        "audit.tab.symbolicator": Entry(en: "Crash Log Restore", zhHans: "崩溃日志还原", zhHant: "還原當機記錄", ja: "クラッシュログ復元", ko: "크래시 로그 복원", de: "Crash-Log-Wiederherstellung"),
        "audit.overallDiffScore": Entry(en: "Difference score", zhHans: "差异分", zhHant: "差異分數", ja: "差分スコア", ko: "차이 점수", de: "Differenzwert"),
        "audit.breakdown4d": Entry(en: "Breakdown", zhHans: "各项差异", zhHant: "各項差異", ja: "差分の内訳", ko: "차이 분석", de: "Einzelwerte"),
        "audit.dim.file": Entry(en: "Files & Folders (25%)", zhHans: "文件与目录变化 (25%)", zhHant: "檔案與目錄變更 (25%)", ja: "ファイル構成の変化 (25%)", ko: "파일 및 폴더 변화 (25%)", de: "Dateien & Ordner (25 %)"),
        "audit.dim.sym": Entry(en: "Class & Method Names (35%)", zhHans: "类名与方法名变化 (35%)", zhHant: "類別與方法名稱變更 (35%)", ja: "クラス・メソッド名の変化 (35%)", ko: "클래스·메서드명 변화 (35%)", de: "Klassen & Methoden (35 %)"),
        "audit.dim.cfg": Entry(en: "Code Structure (25%)", zhHans: "代码结构变化 (25%)", zhHant: "程式碼結構變更 (25%)", ja: "コード構造の変化 (25%)", ko: "코드 구조 변화 (25%)", de: "Code-Struktur (25 %)"),
        "audit.dim.img": Entry(en: "Image Fingerprints (15%)", zhHans: "图片指纹变化 (15%)", zhHant: "圖片指紋變更 (15%)", ja: "画像指紋の変化 (15%)", ko: "이미지 지문 변화 (15%)", de: "Bild-Fingerabdrücke (15 %)"),
        "audit.scoreLevel.high": Entry(en: "High Difference (≥ 60)", zhHans: "差异显著（≥ 60 分）", zhHant: "差異顯著（≥ 60 分）", ja: "十分な差異 (60 点以上)", ko: "차이 높음 (60점 이상)", de: "Hoher Unterschied (≥ 60)"),
        "audit.scoreLevel.medium": Entry(en: "Moderate Difference (30–59)", zhHans: "中等差异（30–59 分，可按需加强混淆）", zhHant: "差異中等（30–59 分，可視需要加強混淆）", ja: "中程度の差異 (30–59 点)", ko: "보통 차이 (30–59점)", de: "Mittlerer Unterschied (30–59)"),
        "audit.scoreLevel.low": Entry(en: "Low Difference (< 30)", zhHans: "差异较小（< 30 分，建议开启更多混淆项）", zhHant: "差異較小（< 30 分，建議啟用更多混淆選項）", ja: "差異が小さい (30 点未満)", ko: "차이 낮음 (30점 미만)", de: "Geringer Unterschied (< 30)"),
        "audit.diffStatus.modified": Entry(en: "Modified", zhHans: "已修改", zhHant: "已修改", ja: "変更あり", ko: "수정됨", de: "Geändert"),
        "audit.diffStatus.added": Entry(en: "Added", zhHans: "新增", zhHant: "新增", ja: "追加", ko: "추가됨", de: "Hinzugefügt"),
        "audit.diffStatus.removed": Entry(en: "Removed", zhHans: "已移除", zhHant: "已移除", ja: "削除", ko: "제거됨", de: "Entfernt"),
        "audit.diffStatus.unchanged": Entry(en: "Unchanged", zhHans: "未变化", zhHant: "未變更", ja: "変更なし", ko: "변화 없음", de: "Unverändert"),
        "audit.diffStatus.changed": Entry(en: "Changed", zhHans: "已变化", zhHant: "已變更", ja: "変化あり", ko: "변경됨", de: "Verändert"),
        "audit.uploadTargetIPA": Entry(en: "Upload This IPA →", zhHans: "上传此 IPA →", zhHant: "上傳此 IPA →", ja: "この IPA を送信 →", ko: "이 IPA 업로드 →", de: "Diese IPA hochladen →"),
        "audit.matrix.files": Entry(en: "File SHA-256 Matrix", zhHans: "文件 SHA-256 对比", zhHant: "比對檔案 SHA-256", ja: "ファイル SHA-256 差分", ko: "파일 SHA-256 비교", de: "Datei-SHA-256-Matrix"),
        "audit.matrix.symbols": Entry(en: "Symbol Diff Matrix", zhHans: "符号级差异明细", zhHant: "符號差異明細", ja: "シンボル差分一覧", ko: "심볼 차이 목록", de: "Symbol-Diff-Matrix"),
        "audit.noReportTitle": Entry(en: "No Audit Report Yet", zhHans: "尚未生成审计报告", zhHant: "尚未產生稽核報告", ja: "監査レポートなし", ko: "감사 보고서 없음", de: "Noch kein Audit-Bericht"),
        "audit.noReportDesc": Entry(en: "Select a Baseline and Target above and click 'Run Full Audit'.", zhHans: "在上方选择基准包与目标包后，点击「执行全量验包审计」。", zhHant: "在上方選擇現有版本與待檢查版本，然後按一下「開始比對」。", ja: "上で基準と対象を選択し、「完全監査を実行」をクリックしてください。", ko: "위에서 기준과 대상을 선택한 후 '전체 감사 실행'을 클릭하세요.", de: "Wählen Sie oben Basis und Ziel und klicken Sie auf „Vollständiges Audit starten“."),
        "audit.integrityPassed": Entry(en: "Applicable checks passed", zhHans: "适用的完整性检查已通过", zhHant: "已通過所有適用的完整性檢查", ja: "該当する検査に合格", ko: "해당 항목 검사 통과", de: "Relevante Prüfungen bestanden"),
        "audit.integrityFailed": Entry(en: "See failed checks", zhHans: "有检查未通过，请查看失败项", zhHant: "部分檢查未通過，請查看失敗項目。", ja: "失敗した項目を確認してください", ko: "실패한 검사를 확인하세요", de: "Fehlgeschlagene Prüfungen ansehen"),
        "audit.signatureFormat": Entry(en: "Signature: %@", zhHans: "签名状态：%@", zhHant: "簽章狀態 %@", ja: "署名状態：%@", ko: "서명 상태: %@", de: "Signatur: %@"),
        "audit.noIntegrityTitle": Entry(en: "No Integrity Check Results", zhHans: "暂无完整性校验结果", zhHant: "尚無完整性檢查結果", ja: "整合性チェック結果なし", ko: "무결성 검증 결과 없음", de: "Keine Integritätsprüfung"),
        "audit.noIntegrityDesc": Entry(en: "Select an input and run a check.", zhHans: "选择文件或工程，点击「开始检查」。", zhHant: "選擇檔案或專案，然後按一下「開始檢查」。", ja: "ファイルを選んで検査してください。", ko: "파일을 선택하고 검사하세요.", de: "Datei wählen und Prüfung starten."),
        "audit.failingArtifacts": Entry(en: "Failing Artifacts:", zhHans: "异常产物：", zhHant: "異常輸出項目", ja: "問題のある成果物：", ko: "실패한 아티팩트:", de: "Fehlerhafte Artefakte:"),
        "audit.privacyZero": Entry(en: "Zero Privacy or Private-API Findings", zhHans: "未检出隐私合规或私有 API 风险", zhHant: "未發現隱私權合規或私有 API 風險", ja: "プライバシー・非公開 API の検出なし", ko: "개인정보 또는 비공개 API 문제 없음", de: "Keine Datenschutz- oder Private-API-Funde"),
        "audit.privacyRunHint": Entry(en: "Scan a Target Package or Run Full Audit for Privacy & Private APIs", zhHans: "点击「仅扫描隐私与合规」单包检测，或执行全量验包对比查看隐私与私有 API 风险", zhHant: "可單獨檢查一個安裝套件的隱私權與合規性，或比對兩個版本，查看隱私權及私有 API 風險。", ja: "単体スキャンまたは完全監査を実行してプライバシーと非公開 API を診断します", ko: "단일 패키지 스캔 또는 전체 감사를 실행하여 개인정보 및 비공개 API를 점검하세요", de: "Zielpaket direkt prüfen oder vollständiges Audit für Datenschutz & Private APIs starten"),
        "audit.residualAddAll": Entry(en: "Add All to Next Round", zhHans: "全部加入下一轮处理", zhHant: "全部加入下次處理", ja: "すべて次ラウンドに追加", ko: "모두 다음 라운드에 추가", de: "Alle für nächste Runde vormerken"),
        "audit.residualAddOne": Entry(en: "Add to Next Round", zhHans: "加入下一轮", zhHant: "加入下次處理", ja: "次ラウンドへ", ko: "다음 라운드 추가", de: "Nächste Runde"),
        "audit.residualQueued": Entry(en: "Queued", zhHans: "已加入", zhHant: "已加入", ja: "追加済み", ko: "대기열됨", de: "Vorgemerkt"),
        "audit.residualWhitelist": Entry(en: "Whitelist", zhHans: "加白名单", zhHant: "加入允許清單", ja: "除外登録", ko: "화이트리스트", de: "Whitelist"),
        "audit.residualZero": Entry(en: "No Residual Risks Detected", zhHans: "未检出残留风险", zhHant: "未發現殘留風險", ja: "残存リスクは検出されませんでした", ko: "잔여 위험이 감지되지 않았습니다", de: "Keine verbleibenden Risiken erkannt"),
        "audit.sym.dropHint": Entry(en: "Drop a .crash or .ips file here, or click Browse", zhHans: "拖拽 .crash / .ips 崩溃日志到此处，或点击浏览选择", zhHant: "將 .crash 或 .ips 當機記錄拖到這裡，或按一下「瀏覽」選取檔案。", ja: ".crash / .ips ファイルをここにドロップ、または参照をクリック", ko: ".crash 또는 .ips 파일을 여기에 놓거나 찾아보기를 클릭하세요", de: ".crash- oder .ips-Datei hier ablegen oder Durchsuchen klicken"),
        "audit.sym.browseCrash": Entry(en: "Browse Crash/IPS...", zhHans: "选择崩溃日志...", zhHant: "選擇當機記錄…", ja: "ログを選択...", ko: "크래시 로그 선택...", de: "Crash/IPS wählen..."),
        "audit.sym.symbolicate": Entry(en: "Restore trace", zhHans: "还原日志", zhHant: "還原記錄", ja: "ログを復元", ko: "로그 복원", de: "Protokoll auflösen"),
        "audit.sym.restoredTrace": Entry(en: "Restored Stack Trace", zhHans: "还原后堆栈", zhHant: "還原後的堆疊", ja: "復元されたスタックトレース", ko: "복원된 스택 트레이스", de: "Wiederhergestellter Stack-Trace"),
        "audit.sym.readyTitle": Entry(en: "Choose a crash log", zhHans: "选择崩溃日志", zhHant: "選擇當機記錄", ja: "クラッシュログを選択", ko: "충돌 로그 선택", de: "Absturzprotokoll auswählen"),
        "audit.sym.readyDesc": Entry(en: "Drop a .crash or .ips file. Use a name map, dSYM or local profile.", zhHans: "拖入 .crash 或 .ips 文件，可用名称对照表、dSYM 或本地方案还原。", zhHant: "拖入 .crash 或 .ips 檔案，可使用名稱對照表、dSYM 或本機方案還原。", ja: ".crash または .ips と対応表、dSYM、プロファイルを指定してください。", ko: ".crash 또는 .ips 파일과 매핑, dSYM 또는 로컬 설정을 선택하세요.", de: ".crash oder .ips mit Namensliste, dSYM oder Profil öffnen."),

        // MARK: - HTML Report Labels
        "report.title": Entry(en: "ObfuscatorWorkbench Static Diff & Integrity Audit Report", zhHans: "iOS 混淆与静态验包审计报告", zhHant: "iOS 混淆與安裝套件靜態稽核報告", ja: "ObfuscatorWorkbench 静的差分・整合性監査レポート", ko: "ObfuscatorWorkbench 정적 비교 및 무결성 감사 보고서", de: "ObfuscatorWorkbench Statischer Diff- & Integritätsbericht"),
        "report.allGatesPassed": Entry(en: "All applicable checks passed", zhHans: "所有适用检查均已通过", zhHant: "已通過所有適用的檢查", ja: "対象の検査に合格しました", ko: "해당 검사 모두 통과", de: "Alle anwendbaren Prüfungen bestanden"),
        "report.integrityFailed": Entry(en: "Integrity check failed", zhHans: "完整性检查未通过", zhHant: "完整性檢查未通過", ja: "整合性検査不合格", ko: "무결성 검사 실패", de: "Integritätsprüfung fehlgeschlagen"),
        "report.scaleSub": Entry(en: "Scale 0.0 – 100.0 (Higher = More Distinct)", zhHans: "0.0 – 100.0 分（越高表示包体差异越大）", zhHant: "0.0–100.0 分（分數越高，安裝套件的差異越大）", ja: "0.0 – 100.0（高いほど差異が大きい）", ko: "0.0 – 100.0 (높을수록 차별화 우수)", de: "Skala 0,0 – 100,0 (höher = unterschiedlicher)"),
        "report.cfgSub": Entry(en: "Mach-O __text & function fingerprint", zhHans: "Mach-O __text 代码段与函数指纹", zhHant: "Mach-O __text 程式碼區段與函式指紋", ja: "Mach-O __text および関数指紋", ko: "Mach-O __text 및 함수 지문", de: "Mach-O __text & Funktions-Fingerabdruck"),
        "report.imgSub": Entry(en: "64-bit dHash & container hash", zhHans: "64 位感知哈希 dHash 与容器摘要", zhHant: "64 位元感知雜湊 dHash 與容器摘要", ja: "64 ビット dHash・コンテナハッシュ", ko: "64비트 dHash 및 컨테이너 해시", de: "64-Bit-dHash & Container-Hash"),
        "report.col.gate": Entry(en: "Check", zhHans: "检查项", zhHant: "檢查項目", ja: "検査項目", ko: "검사 항목", de: "Prüfung"),
        "report.col.status": Entry(en: "Status", zhHans: "状态", zhHant: "狀態", ja: "状態", ko: "상태", de: "Status"),
        "report.col.summary": Entry(en: "Summary", zhHans: "摘要", zhHant: "摘要", ja: "概要", ko: "요약", de: "Zusammenfassung"),
        "report.col.details": Entry(en: "Details / Failing Artifacts", zhHans: "详情 / 异常产物", zhHant: "詳細資訊 / 異常輸出項目", ja: "詳細 / 問題ファイル", ko: "세부 정보 / 실패 항목", de: "Details / Fehlerhafte Artefakte"),
        "report.col.severity": Entry(en: "Severity", zhHans: "严重级别", zhHant: "嚴重程度", ja: "重要度", ko: "심각도", de: "Schweregrad"),
        "report.col.category": Entry(en: "Category", zhHans: "类别", zhHant: "類別", ja: "カテゴリ", ko: "카테고리", de: "Kategorie"),
        "report.col.identifier": Entry(en: "Identifier", zhHans: "标识符", zhHant: "識別碼", ja: "識別子", ko: "식별자", de: "Bezeichner"),
        "report.col.file": Entry(en: "File", zhHans: "文件", zhHant: "檔案", ja: "ファイル", ko: "파일", de: "Datei"),
        "report.col.message": Entry(en: "Message", zhHans: "说明", zhHant: "說明", ja: "メッセージ", ko: "메시지", de: "Meldung"),
        "report.col.reason": Entry(en: "Reason", zhHans: "原因", zhHant: "原因", ja: "理由", ko: "사유", de: "Grund"),
        "report.symbolDiffHeading": Entry(en: "Symbol-Level Diff Matrix", zhHans: "符号级差异明细矩阵", zhHant: "符號差異明細表", ja: "シンボルレベル差分マトリクス", ko: "심볼 단위 차이 매트릭스", de: "Symbol-Diff-Matrix"),
        "report.fileDiffHeading": Entry(en: "File-by-File SHA-256 Diff Matrix", zhHans: "逐文件 SHA-256 差异矩阵", zhHant: "各檔案的 SHA-256 差異表", ja: "ファイル別 SHA-256 差分マトリクス", ko: "파일별 SHA-256 차이 매트릭스", de: "Dateiweise SHA-256-Diff-Matrix"),
        "report.meta.reportId": Entry(en: "Report ID", zhHans: "报告编号", zhHant: "報告編號", ja: "レポート ID", ko: "보고서 ID", de: "Berichts-ID"),
        "report.meta.generated": Entry(en: "Generated", zhHans: "生成时间", zhHant: "產生時間", ja: "生成日時", ko: "생성 시각", de: "Erstellt"),
        "report.meta.baseline": Entry(en: "Baseline", zhHans: "基线包/工程", zhHant: "基準套件 / 專案", ja: "ベースライン", ko: "기준 대상", de: "Basis"),
        "report.meta.target": Entry(en: "Target", zhHans: "目标包/工程", zhHant: "目標套件 / 專案", ja: "対象", ko: "비교 대상", de: "Ziel"),
        "report.kpi.overall": Entry(en: "Overall DiffScore", zhHans: "综合差异评分 DiffScore", zhHant: "綜合差異評分 DiffScore", ja: "総合 DiffScore", ko: "종합 DiffScore", de: "Gesamt-DiffScore"),
        "report.kpi.fileTree": Entry(en: "File Tree Diff (25%)", zhHans: "文件树差异 (25%)", zhHant: "檔案樹差異 (25%)", ja: "ファイル構成差分 (25%)", ko: "파일 트리 차이 (25%)", de: "Dateibaum-Diff (25 %)"),
        "report.kpi.symbol": Entry(en: "Symbol Diff (35%)", zhHans: "符号级差异 (35%)", zhHant: "符號差異 (35%)", ja: "シンボル差分 (35%)", ko: "심볼 차이 (35%)", de: "Symbol-Diff (35 %)"),
        "report.kpi.cfg": Entry(en: "CFG & Code Diff (25%)", zhHans: "控制流与代码差异 (25%)", zhHant: "控制流程與程式碼差異 (25%)", ja: "CFG・コード差分 (25%)", ko: "CFG 및 코드 차이 (25%)", de: "CFG- & Code-Diff (25 %)"),
        "report.kpi.image": Entry(en: "Image Diff (15%)", zhHans: "图片资源差异 (15%)", zhHant: "圖片資源差異 (15%)", ja: "画像リソース差分 (15%)", ko: "이미지 리소스 차이 (15%)", de: "Bild-Diff (15 %)"),
        "report.section.breakdown": Entry(en: "4-Dimension Orthogonal Diff Breakdown", zhHans: "四维正交静态差异拆解", zhHant: "四項靜態差異分析", ja: "4次元直交差分内訳", ko: "4차원 직교 차이 분석", de: "4-Dimensionale Diff-Aufschlüsselung"),
        "report.section.gates": Entry(en: "Integrity checks", zhHans: "完整性检查", zhHant: "完整性檢查", ja: "整合性検査", ko: "무결성 검사", de: "Integritätsprüfungen"),
        "report.section.signature": Entry(en: "Signature", zhHans: "签名状态", zhHant: "簽章狀態", ja: "署名状態", ko: "서명 상태", de: "Signatur"),
        "report.section.privacy": Entry(en: "Privacy and compliance checks", zhHans: "隐私与合规检查", zhHant: "隱私權與合規檢查", ja: "プライバシー検査", ko: "개인 정보 및 규정 확인", de: "Datenschutz und Konformität"),
        "report.section.residual": Entry(en: "Residual Un-obfuscated Risks", zhHans: "未混淆残留风险清单", zhHant: "未混淆項目的殘留風險清單", ja: "未難読化の残存リスク", ko: "미난독화 잔여 위험", de: "Verbleibende unverschleierte Risiken"),
        "report.col.kind": Entry(en: "Kind", zhHans: "类型", zhHant: "類型", ja: "種別", ko: "유형", de: "Typ"),
        "report.col.location": Entry(en: "Location", zhHans: "位置", zhHant: "位置", ja: "場所", ko: "위치", de: "Ort"),
        "report.col.relativePath": Entry(en: "Relative Path", zhHans: "相对路径", zhHant: "相對路徑", ja: "相対パス", ko: "상대 경로", de: "Relativer Pfad"),
        "report.col.baselineHash": Entry(en: "Baseline SHA-256", zhHans: "基线 SHA-256", zhHant: "基準 SHA-256", ja: "ベースライン SHA-256", ko: "기준 SHA-256", de: "Basis-SHA-256"),
        "report.col.targetHash": Entry(en: "Target SHA-256", zhHans: "目标 SHA-256", zhHant: "目標 SHA-256", ja: "対象 SHA-256", ko: "대상 SHA-256", de: "Ziel-SHA-256"),
        "report.col.baselineSymbol": Entry(en: "Baseline Symbol", zhHans: "基线符号", zhHant: "基準符號", ja: "ベースラインシンボル", ko: "기준 심볼", de: "Basis-Symbol"),
        "report.col.targetSymbol": Entry(en: "Target Symbol", zhHans: "目标符号", zhHant: "目標符號", ja: "対象シンボル", ko: "대상 심볼", de: "Ziel-Symbol"),
        "report.empty.gates": Entry(en: "No integrity checks recorded.", zhHans: "没有完整性检查记录。", zhHant: "沒有完整性檢查記錄。", ja: "検査記録はありません。", ko: "검사 기록이 없습니다.", de: "Keine Prüfungen gespeichert."),
        "report.empty.privacy": Entry(en: "No privacy or compliance findings.", zhHans: "未检出隐私或合规风险项。", zhHant: "未發現隱私權或合規風險。", ja: "プライバシー・コンプライアンスの問題は検出されませんでした。", ko: "개인정보 또는 준수 위반 항목이 없습니다.", de: "Keine Datenschutz- oder Compliance-Befunde."),
        "report.empty.residual": Entry(en: "No residual risks detected.", zhHans: "未检出残留风险项。", zhHant: "未發現殘留風險。", ja: "残存リスクは検出されませんでした。", ko: "감지된 잔여 위험이 없습니다.", de: "Keine verbleibenden Risiken erkannt."),
        "report.empty.files": Entry(en: "No files compared.", zhHans: "无可比对文件。", zhHant: "沒有可比對的檔案。", ja: "比較対象のファイルはありません。", ko: "비교된 파일이 없습니다.", de: "Keine Dateien verglichen."),
        "report.empty.symbols": Entry(en: "No business symbols compared.", zhHans: "无可比对业务符号。", zhHant: "沒有可比對的應用程式符號。", ja: "比較対象のビジネスシンボルはありません。", ko: "비교된 비즈니스 심볼이 없습니다.", de: "Keine Geschäftssymbole verglichen."),
        "report.summary.filesChanged": Entry(en: "%d / %d baseline files changed", zhHans: "%d / %d 个基线文件已变化", zhHant: "已變更的基準檔案共 %d / %d 個", ja: "%d / %d ベースラインファイルが変更", ko: "%d / %d 기준 파일 변경됨", de: "%d / %d Basisdateien geändert"),
        "report.summary.symbolsChanged": Entry(en: "%d / %d business symbols changed", zhHans: "%d / %d 个业务符号已变化", zhHant: "已變更的應用程式符號共 %d / %d 個", ja: "%d / %d ビジネスシンボルが変更", ko: "%d / %d 비즈니스 심볼 변경됨", de: "%d / %d Geschäftssymbole geändert"),
        "report.summary.privacyCount": Entry(en: "%d critical, %d warning(s)", zhHans: "%d 项高危，%d 项警告", zhHant: "%d 項高風險，%d 項警告", ja: "重大 %d 件、警告 %d 件", ko: "심각 %d건, 경고 %d건", de: "%d kritisch, %d Warnung(en)"),
        "report.summary.symbolsTruncated": Entry(en: "Showing first %d of %d symbol entries (see CSV/JSON for full list).", zhHans: "仅展示前 %d / %d 条符号记录（完整列表请查看 CSV/JSON）。", zhHant: "僅顯示前 %d 筆符號記錄，共 %d 筆。完整清單請查看 CSV 或 JSON。", ja: "先頭 %d / %d 件のシンボルを表示（全件は CSV/JSON を参照）。", ko: "상위 %d / %d개 심볼 표시 (전체 목록은 CSV/JSON 참조).", de: "Zeige erste %d von %d Symboleinträgen (vollständige Liste in CSV/JSON)."),
        "report.footer": Entry(en: "Generated offline by ObfuscatorWorkbench — 100% local Apple Silicon native verification.", zhHans: "由 ObfuscatorWorkbench 全离线生成 — 100% 本地 Apple Silicon 原生验包审计。", zhHant: "由 ObfuscatorWorkbench 在 Apple Silicon 上完全離線產生。", ja: "ObfuscatorWorkbench により完全オフライン生成 — Apple Silicon ネイティブ検証。", ko: "ObfuscatorWorkbench에서 오프라인으로 생성됨 — Apple Silicon 네이티브 검증.", de: "Offline erstellt von ObfuscatorWorkbench — 100 % lokale Apple-Silicon-Prüfung."),

        // MARK: - CLI Help Summary
        "cli.header": Entry(
            en: "obf-workbench — iOS Obfuscation & Package Verification CLI",
            zhHans: "obf-workbench — iOS 混淆与静态验包命令行工具",
            zhHant: "obf-workbench — iOS 混淆與安裝套件靜態檢查命令列工具",
            ja: "obf-workbench — iOS 難読化・パッケージ検証 CLI",
            ko: "obf-workbench — iOS 난독화 및 패키지 검증 CLI",
            de: "obf-workbench — CLI für iOS-Verschleierung & Paketprüfung"
        ),
        "cli.langHint": Entry(
            en: "UI/Report language: en | zh-Hans | zh-Hant | ja | ko | de",
            zhHans: "界面与报告语言：en | zh-Hans | zh-Hant | ja | ko | de",
            zhHant: "介面與報告語言（en | zh-Hans | zh-Hant | ja | ko | de）",
            ja: "表示・レポート言語：en | zh-Hans | zh-Hant | ja | ko | de",
            ko: "출력/보고서 언어: en | zh-Hans | zh-Hant | ja | ko | de",
            de: "Sprache für CLI & Berichte: en | zh-Hans | zh-Hant | ja | ko | de"
        ),

        // MARK: - Navigation Menus & Pipeline Stepper
        "menu.navigate": Entry(en: "Navigate", zhHans: "导航", zhHant: "導覽", ja: "移動", ko: "이동", de: "Navigation"),
        "menu.actions": Entry(en: "Actions", zhHans: "操作", zhHant: "操作", ja: "操作", ko: "작업", de: "Aktionen"),
        "menu.scanActive": Entry(en: "Scan Active Project", zhHans: "扫描当前工程", zhHant: "掃描目前專案", ja: "現在のプロジェクトをスキャン", ko: "활성 프로젝트 스캔", de: "Aktives Projekt scannen"),
        "menu.runFullAudit": Entry(en: "Compare versions", zhHans: "对比两个版本", zhHant: "比對兩個版本", ja: "バージョン比較", ko: "버전 비교", de: "Versionen vergleichen"),
        "pipeline.step1": Entry(en: "Project", zhHans: "处理项目", zhHant: "處理專案", ja: "プロジェクト", ko: "프로젝트", de: "Projekt"),
        "pipeline.step2": Entry(en: "Review changes", zhHans: "预览改动", zhHant: "預覽變更", ja: "変更をプレビュー", ko: "변경 사항 검토", de: "Änderungen prüfen"),
        "pipeline.step3": Entry(en: "Process and build", zhHans: "处理与打包", zhHant: "處理與封裝", ja: "処理とビルド", ko: "처리 및 빌드", de: "Verarbeiten und erstellen"),
        "pipeline.step4": Entry(en: "Check and compare", zhHans: "检查与对比", zhHant: "檢查與比對", ja: "検査と比較", ko: "검사 및 비교", de: "Prüfen und vergleichen"),
        "pipeline.step5": Entry(en: "Upload IPA", zhHans: "上传 IPA", zhHant: "上傳 IPA", ja: "IPA をアップロード", ko: "IPA 업로드", de: "IPA hochladen"),
        "pipeline.toolboxShortcut": Entry(en: "Toolbox", zhHans: "实用工具箱", zhHant: "實用工具箱", ja: "ツールボックス", ko: "도구함", de: "Werkzeuge"),
        "pipeline.oneClickSourceTitle": Entry(en: "1-Click Full Flow: Obfuscate → Build IPA → Verify", zhHans: "一键完成：源码混淆 → 编译打包 → 验包对比", zhHant: "混淆原始碼 → 編譯封裝 → 檢查與比對", ja: "ワンクリック一括実行（難読化→ビルド→検証）", ko: "원클릭 전체 실행 (난독화 → 빌드 → 검증)", de: "1-Klick-Ablauf: Verschleiern → Build → Prüfen"),
        "pipeline.oneClickSourceDesc": Entry(en: "Runs scan, source obfuscation, Xcode archive/export (if Scheme is set), and before-vs-after verification in one click.", zhHans: "一次点击自动完成：扫描代码 → 执行混淆 → Xcode 打包导出 IPA（已选 Scheme 时）→ 对比混淆前后差异并检查完整性。", zhHant: "自動掃描程式碼、執行混淆，再比對變更並檢查完整性。若已選擇 Scheme，會先透過 Xcode 封裝並匯出 IPA。", ja: "スキャン・ソース難読化・IPA 書出し・前後比較検証を自動で一括実行します。", ko: "스캔, 소스 난독화, IPA 빌드 및 전후 비교 검증을 한 번에 자동 실행합니다.", de: "Scannt, verschleiert, baut/exportiert IPA (falls Scheme gewählt) und prüft Vorher vs. Nachher."),
        "pipeline.oneClickSourceBtn": Entry(en: "Run Full Flow", zhHans: "一键执行全流程", zhHant: "執行完整流程", ja: "全工程を一括実行", ko: "전체 흐름 실행", de: "Alles ausführen"),
        "pipeline.oneClickIPATitle": Entry(en: "1-Click IPA Flow: Patch & Resign → Verify", zhHans: "一键完成：IPA 直接混淆重签 → 验包对比", zhHant: "混淆 IPA 並重新簽署 → 檢查與比對", ja: "ワンクリック IPA 実行（改変・再署名→検証）", ko: "원클릭 IPA 실행 (패치·재서명 → 검증)", de: "1-Klick-IPA-Ablauf: Patchen, Signieren & Prüfen"),
        "pipeline.oneClickIPADesc": Entry(en: "Renames binary symbols in-place, changes image hashes, obfuscates JS, re-signs locally, and compares before vs after.", zhHans: "无需源码：直接改写 IPA 内部类名/方法名、修改图片指纹、混淆内嵌 JS、本地重签名，并自动对比混淆前后差异。", zhHant: "可直接修改 IPA 內的類別與方法名稱、調整圖片指紋、混淆內嵌 JS，在本機重新簽署並自動比對差異，無需原始碼。", ja: "ソース不要でバイナリ改名・画像ハッシュ変更・JS 難読化・再署名を行い、前後を比較検証します。", ko: "소스 없이 바이너리 이름 변경, 이미지 지문 변경, JS 난독화 및 재서명 후 전후를 비교합니다.", de: "Patcht Binärsymbole, ändert Bild-Hashes, verschleiert JS, signiert neu und vergleicht Vorher vs. Nachher."),
        "pipeline.oneClickIPABtn": Entry(en: "Patch & Verify IPA", zhHans: "一键改包并验包", zhHant: "處理並檢查 IPA", ja: "IPA 改変＋検証", ko: "IPA 패치 및 검증", de: "IPA patchen & prüfen"),
        "pipeline.goToReview": Entry(en: "Open in Preview →", zhHans: "去改名预览 →", zhHant: "預覽重新命名 →", ja: "改名プレビューを開く →", ko: "미리보기에서 열기 →", de: "In Vorschau öffnen →"),
        "pipeline.goToExecute": Entry(en: "Open in Obfuscate & Build →", zhHans: "去混淆与打包 →", zhHant: "前往處理與封裝 →", ja: "難読化・ビルドを開く →", ko: "난독화 및 빌드로 이동 →", de: "Zu Verschleiern & Build →"),
        "pipeline.goToAudit": Entry(en: "Open in Verify & Restore →", zhHans: "去验包与还原 →", zhHant: "前往檢查與還原 →", ja: "検証・ログ復元を開く →", ko: "검증 및 복원으로 이동 →", de: "Zu Prüfen & Wiederherstellen →"),
        "pipeline.goToUpload": Entry(en: "Open in IPA Upload →", zhHans: "去上传 IPA →", zhHant: "前往上傳 IPA →", ja: "IPA 送信を開く →", ko: "IPA 업로드로 이동 →", de: "Zu IPA Upload →"),
        "exec.uploadOutputNext": Entry(en: "Upload IPA →", zhHans: "去上传 IPA →", zhHant: "前往上傳 IPA →", ja: "IPA を送信 →", ko: "IPA 업로드 →", de: "IPA hochladen →"),

        // MARK: - Plain-Language Page Guides (Standalone Modules)
        "guide.step1": Entry(
            en: "Manage projects, multi-variant obfuscation profiles, whitelists, natural vocabulary packs, and SHA-256 rollback snapshots. Every other module also runs independently.",
            zhHans: "独立管理工程目录、多套混淆策略方案、白名单、自然词库与 SHA-256 备份快照；其他功能模块也可直接选择目录或 IPA 单独运行，无需顺序执行。",
            zhHant: "在此管理專案目錄、混淆方案、允許清單、詞庫與 SHA-256 備份快照。也可以在其他頁面直接選擇目錄或 IPA，各功能可獨立使用。",
            ja: "プロジェクト、難読化プラン、ホワイトリスト、語彙パック、スナップショットを管理できます。他のモジュールも単独で直接利用できます。",
            ko: "프로젝트, 다중 난독화 플랜, 화이트리스트, 어휘 팩, SHA-256 백업 스냅샷을 관리합니다. 다른 모듈도 순서 없이 독립 실행할 수 있습니다.",
            de: "Verwalten Sie Projekte, Profile, Whitelists, Wortschatz-Pakete und Snapshots. Alle anderen Module lassen sich auch unabhängig direkt starten."
        ),
        "guide.step2": Entry(
            en: "Standalone symbol & asset scanner: choose or drop any project folder or .ipa directly here to preview renamed classes, methods, and assets, toggle exclusions, and export mappings.",
            zhHans: "独立符号与资源扫描器：可在此直接选择或拖入任意源码目录或 .ipa 预览改名清单、勾选排除高危项，并导出映射表。",
            zhHant: "選擇或拖入原始碼目錄或 .ipa 檔案，即可預覽名稱變更、勾選要排除的高風險項目，並匯出名稱對照表。",
            ja: "独立したシンボル・アセットスキャナー：任意のプロジェクトや .ipa を直接選択またはドロップして改名予定の確認・除外・出力を行えます。",
            ko: "독립 심볼 및 리소스 스캐너: 프로젝트 폴더나 .ipa를 직접 선택·드롭해 변경될 이름을 미리 보고 제외 항목을 설정할 수 있습니다.",
            de: "Eigenständiger Symbol- & Asset-Scanner: Projektordner oder .ipa direkt hier wählen oder ablegen, Umbenennungen prüfen und Zuordnungen exportieren."
        ),
        "guide.step3": Entry(
            en: "Three independent modes: Source Obfuscation for source folders, Direct IPA Obfuscation to patch & re-sign an existing .ipa without source code, or Xcode Build & Export IPA.",
            zhHans: "三大独立通道按需直达：有源码选「源码工程混淆」；只有成品包选「成品 IPA 直接混淆」；需要编译归档导出选「Xcode 编译导出 IPA」。",
            zhHant: "有原始碼時選擇「原始碼專案」，只有安裝套件時選擇「IPA 處理」。若只要用 Xcode 編譯、封存並匯出 IPA，請選擇「單獨封裝」。",
            ja: "3 つの独立モードを自由に利用できます：ソースがある場合は「ソース難読化」、IPA のみは「IPA 直接難読化」、ビルドは「Xcode ビルド・IPA 出力」。",
            ko: "세 가지 독립 모드를 바로 실행할 수 있습니다: 소스 폴더는 '소스 난독화', 완성 IPA는 'IPA 직접 난독화', 빌드는 'Xcode 빌드 및 IPA 출력'.",
            de: "Drei unabhängige Modi: Quellcode-Verschleierung für Projekte, Direkte IPA-Verschleierung ohne Quellcode oder Xcode Build & IPA-Export."
        ),
        "guide.step4": Entry(
            en: "Standalone package inspector & crash symbolicator: compare before/after packages for DiffScore, check a single package's integrity or privacy compliance, or restore .crash/.ips logs via Mapping JSON or .dSYM.",
            zhHans: "独立验包与崩溃还原工作区：支持双包差异评分对比、单包完整性/隐私合规自检，以及直接导入映射表 JSON 或 .dSYM 还原 .crash / .ips 崩溃日志。",
            zhHant: "可比對兩個版本的差異，或檢查單一套件的完整性與隱私權合規性。匯入 JSON 名稱對照表或 .dSYM 即可還原 .crash 或 .ips 當機記錄。",
            ja: "独立したパッケージ検証・クラッシュ復元：前後比較スコア算出、単体パッケージの健全性・プライバシー診断、JSON / .dSYM によるクラッシュ復元に対応します。",
            ko: "독립 패키지 검증 및 크래시 복원: 전후 비교 점수 산출, 단일 패키지 무결성·개인정보 검사, 매핑 JSON 또는 .dSYM 기반 크래시 로그 복원을 지원합니다.",
            de: "Eigenständiger Paketprüfer & Crash-Symbolicator: Vorher/Nachher-Vergleich, Einzelpaket-Integrität & Datenschutz oder Crash-Log-Wiederherstellung per JSON/.dSYM."
        ),
        "guide.step5": Entry(
            en: "Standalone App Store uploader: select or drop any signed .ipa to inspect signing & entitlements locally, validate with Apple, and upload directly to App Store Connect / TestFlight.",
            zhHans: "IPA 上传工具：直接选择或拖入已签名的 .ipa 即可本地解析版本与证书信息，调用本机 Apple 官方通道校验或上传至 App Store Connect / TestFlight。",
            zhHant: "選擇或拖入已簽署的 .ipa 檔案，在本機查看版本與憑證資訊。可用 API 金鑰直接上傳，或透過 altool 驗證及上傳至 App Store Connect / TestFlight。",
            ja: "独立した App Store 送信ツール：署名済み .ipa を直接選択・ドロップし、ローカル確認から Apple 検証・App Store Connect / TestFlight 送信まで完結します。",
            ko: "독립 App Store 업로더: 서명된 .ipa를 직접 선택·드롭해 로컬 서명을 점검하고 Apple 검증 및 App Store Connect / TestFlight 업로드를 수행합니다.",
            de: "Eigenständiger App-Store-Uploader: Signierte .ipa direkt wählen oder ablegen, lokal prüfen, bei Apple validieren und zu App Store Connect / TestFlight hochladen."
        ),

        // MARK: - Quick Strategy Presets
        "preset.sectionTitle": Entry(en: "Profile", zhHans: "处理方案", zhHant: "處理方案", ja: "処理設定", ko: "처리 설정", de: "Profil"),
        "preset.appStore43": Entry(en: "Standard", zhHans: "标准处理", zhHant: "標準處理", ja: "標準", ko: "표준", de: "Standard"),
        "preset.appStore43Desc": Entry(en: "Process code, filenames, folders and resources.", zhHans: "更改代码、文件名和目录名，并处理项目资源。", zhHant: "變更程式碼、檔名與目錄名稱，並處理專案資源。", ja: "コード、ファイル名、フォルダ名とリソースを処理します。", ko: "코드, 파일명, 폴더명 및 리소스를 처리합니다.", de: "Code, Datei- und Ordnernamen sowie Ressourcen verarbeiten."),
        "preset.safeMinimal": Entry(en: "Light", zhHans: "轻量处理", zhHant: "輕量處理", ja: "軽量", ko: "가벼운 처리", de: "Leicht"),
        "preset.safeMinimalDesc": Entry(en: "Rename common identifiers and keep filenames, folder names and strings.", zhHans: "仅改动常见代码名称，保留文件名、目录名和原有字符串。", zhHant: "只變更常見的程式碼名稱，保留檔名、目錄名稱與原有字串。", ja: "一般的な識別子を変更し、ファイル名と文字列は維持します。", ko: "일반 식별자를 변경하고 파일명과 문자열은 유지합니다.", de: "Gängige Bezeichner ändern und Datei- und Ordnernamen sowie Zeichenketten erhalten."),
        "preset.enterpriseMax": Entry(en: "Advanced", zhHans: "进阶处理", zhHant: "進階處理", ja: "詳細", ko: "고급", de: "Erweitert"),
        "preset.enterpriseMaxDesc": Entry(en: "Also process code structure and local variables. Preview and test the build.", zhHans: "额外调整代码结构和局部变量。建议先预览，再编译测试。", zhHant: "額外調整程式碼結構與區域變數。建議先預覽，再編譯測試。", ja: "コード構造とローカル変数も変更。事前に確認しビルドをテストしてください。", ko: "코드 구조와 지역 변수도 변경합니다. 미리 보고 빌드를 테스트하세요.", de: "Auch Codestruktur und lokale Variablen ändern. Vorschau und Build prüfen."),
        "preset.ipaFast": Entry(en: "IPA package", zhHans: "IPA 处理", zhHant: "IPA 處理", ja: "IPA 処理", ko: "IPA 처리", de: "IPA-Verarbeitung"),
        "preset.ipaFastDesc": Entry(en: "Save a new IPA. Choose signing in package settings.", zhHans: "处理已有安装包，另存为新 IPA。签名方式在打包设置中选择。", zhHant: "處理現有安裝套件，另存為新的 IPA。請在封裝設定中選擇簽署方式。", ja: "新しい IPA として保存。署名はパッケージ設定で選択します。", ko: "새 IPA로 저장합니다. 패키지 설정에서 서명을 선택하세요.", de: "Als neue IPA speichern. Signatur in den Paketoptionen wählen."),

        // MARK: - Option Groups & Onboarding Drop Zone
        "opt.group.symbols": Entry(en: "Symbols & AST Renaming", zhHans: "符号与语法树重命名", zhHant: "重新命名符號與語法樹節點", ja: "シンボル・AST リネーム", ko: "심볼 및 AST 이름 변경", de: "Symbole & AST-Umbenennung"),
        "opt.group.structure": Entry(en: "Structure & Runtime Hardening", zhHans: "代码结构与运行时加固", zhHant: "強化程式碼結構與執行階段保護", ja: "構造変換・ランタイム保護", ko: "구조 변환 및 런타임 강화", de: "Struktur & Laufzeitschutz"),
        "opt.group.resources": Entry(en: "Assets, Project & Cross-Platform", zhHans: "工程资源与跨端同步", zhHant: "專案資源與跨平台同步", ja: "アセット・プロジェクト同期", ko: "리소스 및 크로스플랫폼 동기화", de: "Assets, Projekt & Cross-Platform"),
        "opt.selectAll": Entry(en: "Enable All", zhHans: "全部开启", zhHant: "全部啟用", ja: "すべて有効", ko: "모두 켜기", de: "Alle aktivieren"),
        "opt.selectRecommended": Entry(en: "Recommended", zhHans: "恢复推荐", zhHant: "還原建議設定", ja: "推奨設定", ko: "권장 설정", de: "Empfohlen"),
        "projects.autoSaved": Entry(en: "Auto-saved", zhHans: "已自动保存", zhHant: "已自動儲存", ja: "自動保存済み", ko: "자동 저장됨", de: "Automatisch gespeichert"),
        "projects.revealInFinder": Entry(en: "Reveal in Finder", zhHans: "在 Finder 中显示", zhHant: "在 Finder 中顯示", ja: "Finder で表示", ko: "Finder에서 보기", de: "Im Finder zeigen"),
        "drop.title": Entry(en: "Drop an Xcode Project, Workspace Folder, or .ipa Here", zhHans: "将 Xcode 工程、跨端源码目录或成品 .ipa 拖拽到此处", zhHant: "將 Xcode 專案、跨平台原始碼目錄或 .ipa 檔案拖到這裡", ja: "Xcode プロジェクト・フォルダ・.ipa をここにドロップ", ko: "Xcode 프로젝트, 작업 폴더 또는 .ipa 파일을 여기에 놓으세요", de: "Xcode-Projekt, Ordner oder .ipa hier ablegen"),
        "drop.subtitle": Entry(en: "100% local offline processing on Apple Silicon · Original files stay untouched in Clone mode", zhHans: "100% 本地离线运行 · 克隆副本模式绝不改动原工程文件", zhHant: "在本機離線處理 · 副本模式會保留原始專案檔案", ja: "Apple Silicon で完全オフライン動作・クローンモードは元ファイルを変更しません", ko: "Apple Silicon 100% 로컬 오프라인 처리 · 복제 모드는 원본을 수정하지 않습니다", de: "100 % lokal offline auf Apple Silicon · Originaldateien bleiben im Klon-Modus unberührt"),
        "drop.supportedStacks": Entry(en: "Swift / ObjC · SwiftPM · Flutter · Uni-app · Unity / Cocos · React Native · Compiled IPA", zhHans: "Swift / ObjC · SwiftPM · Flutter · Uni-app · Unity / Cocos · React Native · 成品 IPA", zhHant: "Swift / ObjC · SwiftPM · Flutter · Uni-app · Unity / Cocos · React Native · 已封裝的 IPA", ja: "Swift / ObjC · SwiftPM · Flutter · Uni-app · Unity / Cocos · React Native · ビルド済み IPA", ko: "Swift / ObjC · SwiftPM · Flutter · Uni-app · Unity / Cocos · React Native · 완성 IPA", de: "Swift / ObjC · SwiftPM · Flutter · Uni-app · Unity / Cocos · React Native · Kompilierte IPA"),
        "drop.dropHere": Entry(en: "Release to load", zhHans: "松开以导入", zhHant: "放開即可匯入", ja: "ドロップして読み込み", ko: "놓아서 불러오기", de: "Zum Laden loslassen"),

        // MARK: - Symbol Review Enhancements
        "review.batchIncludeVisible": Entry(en: "Include filtered items", zhHans: "选中筛选结果", zhHant: "選取篩選結果", ja: "該当項目を選択", ko: "필터 결과 선택", de: "Gefilterte auswählen"),
        "review.batchExcludeRisky": Entry(en: "Keep flagged names in results", zhHans: "保留筛选中需确认项的原名", zhHant: "保留篩選結果中待確認項目的原名", ja: "該当する要確認項目の名前を保持", ko: "확인 필요 항목의 이름 유지", de: "Markierte Namen in Treffern behalten"),
        "review.resetFilters": Entry(en: "Reset", zhHans: "重置筛选", zhHant: "重設篩選條件", ja: "リセット", ko: "초기화", de: "Zurücksetzen"),
        "review.selectedCountFormat": Entry(en: "%d / %d active", zhHans: "待混淆 %d / %d", zhHant: "待混淆 %d / %d", ja: "対象 %d / %d", ko: "대상 %d / %d", de: "%d / %d aktiv"),
        "review.previewSplit": Entry(en: "Split Diff", zhHans: "双栏对比", zhHant: "並排比對", ja: "並列比較", ko: "분할 비교", de: "Geteilt"),
        "review.copyCode": Entry(en: "Copy Code", zhHans: "复制代码", zhHant: "複製程式碼", ja: "コードをコピー", ko: "코드 복사", de: "Code kopieren"),
        "review.col.sha256": Entry(en: "SHA-256", zhHans: "SHA-256", zhHant: "SHA-256", ja: "SHA-256", ko: "SHA-256", de: "SHA-256"),
        "review.col.original": Entry(en: "Original", zhHans: "原始名称", zhHant: "原始名稱", ja: "元の名前", ko: "원본 이름", de: "Original"),
        "review.col.obfuscated": Entry(en: "Obfuscated", zhHans: "混淆名称", zhHant: "混淆後的名稱", ja: "難読化名", ko: "난독화 이름", de: "Verschleiert"),
        "review.col.excluded": Entry(en: "Excluded", zhHans: "已排除", zhHant: "已排除", ja: "除外", ko: "제외됨", de: "Ausgeschlossen"),

        // MARK: - Execute & Console Enhancements
        "exec.buildOutputNext": Entry(en: "Build Output →", zhHans: "去编译打包 →", zhHant: "前往編譯與封裝 →", ja: "ビルドへ →", ko: "빌드로 이동 →", de: "Zum Build →"),
        "exec.auditOutputNext": Entry(en: "Audit Output →", zhHans: "去验包审计 →", zhHant: "前往套件稽核 →", ja: "監査へ →", ko: "감사로 이동 →", de: "Zum Audit →"),
        "exec.exportOptionsPlist": Entry(en: "ExportOptions.plist", zhHans: "ExportOptions.plist", zhHant: "ExportOptions.plist", ja: "ExportOptions.plist", ko: "ExportOptions.plist", de: "ExportOptions.plist"),
        "exec.extraXCConfig": Entry(en: "Extra .xcconfig", zhHans: "额外配置 (.xcconfig)", zhHant: "其他設定 (.xcconfig)", ja: "追加 .xcconfig", ko: "추가 .xcconfig", de: "Weitere .xcconfig"),
        "exec.logSearchPlaceholder": Entry(en: "Filter console logs...", zhHans: "搜索日志关键字...", zhHant: "搜尋記錄中的關鍵字…", ja: "ログを検索...", ko: "로그 검색...", de: "Protokoll filtern..."),
        "exec.copyLog": Entry(en: "Copy Logs", zhHans: "复制日志", zhHant: "複製記錄", ja: "ログをコピー", ko: "로그 복사", de: "Kopieren"),
        "exec.errorsCountFormat": Entry(en: "%d errors", zhHans: "%d 项错误", zhHant: "%d 項錯誤", ja: "エラー %d 件", ko: "오류 %d건", de: "%d Fehler"),
        "exec.warningsCountFormat": Entry(en: "%d warnings", zhHans: "%d 项警告", zhHant: "%d 項警告", ja: "警告 %d 件", ko: "경고 %d건", de: "%d Warnungen"),
        "exec.linesCountFormat": Entry(en: "%d lines", zhHans: "%d 行", zhHant: "%d 行", ja: "%d 行", ko: "%d줄", de: "%d Zeilen"),
        "exec.statusFormat": Entry(en: "Status: %@", zhHans: "状态：%@", zhHant: "狀態 %@", ja: "状態：%@", ko: "상태: %@", de: "Status: %@"),

        // MARK: - Audit & Symbolicator Enhancements
        "audit.autoFillLastRun": Entry(en: "Auto-Fill Last Run", zhHans: "自动填入上次产物", zhHant: "自動填入上次的輸出檔案", ja: "前回結果を自動入力", ko: "이전 실행 결과 자동 채우기", de: "Letzten Lauf einfügen"),
        "audit.swapPaths": Entry(en: "Swap", zhHans: "互换", zhHant: "互換", ja: "入替", ko: "바꾸기", de: "Tauschen"),
        "audit.openHTMLInBrowser": Entry(en: "Open HTML Report", zhHans: "浏览器打开报告", zhHant: "在瀏覽器中開啟報告", ja: "HTML をブラウザで開く", ko: "브라우저에서 HTML 열기", de: "HTML im Browser öffnen"),
        "audit.searchTablePlaceholder": Entry(en: "Filter rows...", zhHans: "按名称、路径或原因筛选...", zhHant: "依名稱、路徑或原因篩選…", ja: "行をフィルタ...", ko: "항목 검색...", de: "Einträge filtern..."),
        "audit.kpi.diffScore": Entry(en: "DiffScore", zhHans: "综合差异分", zhHant: "綜合差異分數", ja: "総合 DiffScore", ko: "종합 DiffScore", de: "DiffScore"),
        "audit.kpi.gates": Entry(en: "Integrity checks", zhHans: "完整性检查", zhHant: "完整性檢查", ja: "整合性検査", ko: "무결성 검사", de: "Integritätsprüfungen"),
        "audit.kpi.signature": Entry(en: "Code Signature", zhHans: "代码签名", zhHant: "程式碼簽章", ja: "コード署名", ko: "코드 서명", de: "Signatur"),
        "audit.kpi.privacy": Entry(en: "Privacy & API", zhHans: "隐私与合规", zhHant: "隱私權與合規", ja: "プライバシー", ko: "개인정보 및 API", de: "Datenschutz"),
        "audit.filesSymbolsSummaryFormat": Entry(en: "Files: %d/%d · Symbols: %d/%d", zhHans: "文件变化：%d/%d · 符号变化：%d/%d", zhHant: "檔案變更 %d/%d · 符號變更 %d/%d", ja: "ファイル：%d/%d・シンボル：%d/%d", ko: "파일: %d/%d · 심볼: %d/%d", de: "Dateien: %d/%d · Symbole: %d/%d"),
        "audit.criticalCountFormat": Entry(en: "%d Critical", zhHans: "%d 项高危", zhHant: "%d 項高風險", ja: "重大 %d 件", ko: "심각 %d건", de: "%d Kritisch"),
        "audit.warningsCountFormat": Entry(en: "%d Warnings", zhHans: "%d 项警告", zhHant: "%d 項警告", ja: "警告 %d 件", ko: "경고 %d건", de: "%d Warnungen"),
        "audit.thirdPartySDKsFormat": Entry(en: "3rd-Party SDKs: %@", zhHans: "已识别第三方 SDK：%@", zhHant: "已辨識的第三方 SDK %@", ja: "サードパーティ SDK：%@", ko: "서드파티 SDK: %@", de: "Drittanbieter-SDKs: %@"),
        "audit.residualHeaderFormat": Entry(en: "Un-obfuscated Residual Risks (%d)", zhHans: "未混淆残留风险清单（%d 项）", zhHant: "未混淆項目的殘留風險清單（%d 項）", ja: "未難読化の残存リスク（%d 件）", ko: "미난독화 잔여 위험 (%d건)", de: "Verbleibende Risiken (%d)"),
        "audit.residualRunHint": Entry(en: "Run Full Audit to Detect Residual Risks", zhHans: "请先执行全量验包审计以检测未混淆残留项", zhHant: "請先執行完整的套件稽核，找出尚未混淆的項目。", ja: "完全監査を実行して残存リスクを検出してください", ko: "전체 감사를 실행하여 잔여 위험을 탐지하세요", de: "Starten Sie das vollständige Audit zur Erkennung verbleibender Risiken"),
        "audit.col.actions": Entry(en: "Actions", zhHans: "操作", zhHant: "操作", ja: "操作", ko: "작업", de: "Aktionen"),
        "audit.sym.dsymOpt": Entry(en: "dSYM (Opt):", zhHans: "dSYM（可选）：", zhHant: "dSYM（選填）", ja: "dSYM（任意）：", ko: "dSYM (선택):", de: "dSYM (Opt.):"),
        "audit.sym.profile": Entry(en: "Profile", zhHans: "使用方案", zhHant: "使用方案", ja: "プロファイル", ko: "설정", de: "Profil"),
        "audit.sym.restoredFramesFormat": Entry(en: "Restored Frames (%d)", zhHans: "已还原堆栈帧（%d）", zhHant: "已還原的堆疊框架（%d）", ja: "復元フレーム（%d）", ko: "복원된 프레임 (%d)", de: "Wiederhergestellte Frames (%d)"),
        "audit.sym.col.binary": Entry(en: "Binary", zhHans: "二进制模块", zhHant: "二進位模組", ja: "バイナリ", ko: "바이너리", de: "Binärdatei"),
        "audit.sym.col.obfuscated": Entry(en: "Obfuscated", zhHans: "混淆符号", zhHant: "混淆後的符號", ja: "難読化シンボル", ko: "난독화 심볼", de: "Verschleiert"),
        "audit.sym.col.restored": Entry(en: "Restored Symbol", zhHans: "还原后符号", zhHant: "還原後的符號", ja: "復元シンボル", ko: "복원된 심볼", de: "Wiederhergestellt"),
        "audit.sym.col.location": Entry(en: "Original Location", zhHans: "原始源码位置", zhHant: "原始碼位置", ja: "元のソース位置", ko: "원본 소스 위치", de: "Original-Position"),
        "audit.sym.saveTxt": Entry(en: "Save .txt...", zhHans: "保存 .txt...", zhHant: "儲存為 .txt…", ja: ".txt 保存...", ko: ".txt 저장...", de: ".txt speichern..."),

        // MARK: - Appearance, Shell & Empty State Actions
        "menu.appearance": Entry(en: "Appearance", zhHans: "外观模式", zhHant: "外觀模式", ja: "外観モード", ko: "화면 모드", de: "Erscheinungsbild"),
        "appearance.system": Entry(en: "System", zhHans: "跟随系统", zhHant: "跟隨系統", ja: "システム", ko: "시스템", de: "System"),
        "appearance.light": Entry(en: "Light", zhHans: "浅色模式", zhHant: "淺色模式", ja: "ライト", ko: "라이트", de: "Hell"),
        "appearance.dark": Entry(en: "Dark", zhHans: "深色模式", zhHant: "深色模式", ja: "ダーク", ko: "다크", de: "Dunkel"),
        "sidebar.offlineBadge": Entry(en: "Offline · Apple Silicon", zhHans: "Apple Silicon", zhHant: "Apple Silicon", ja: "オフライン · Apple Silicon", ko: "오프라인 · Apple Silicon", de: "Offline · Apple Silicon"),
        "hero.badge": Entry(en: "Local Native Security Studio", zhHans: "本地原生安全工作台", zhHant: "本機原生安全工作台", ja: "ローカルネイティブセキュリティ", ko: "로컬 네이티브 보안 스튜디오", de: "Lokales natives Sicherheitsstudio"),
        "snapshots.emptyAction": Entry(en: "Create Snapshot Now", zhHans: "立即创建快照", zhHant: "立即建立快照", ja: "今すぐスナップショットを作成", ko: "지금 스냅샷 생성", de: "Snapshot jetzt erstellen"),
        "whitelist.emptyAction": Entry(en: "Add Exclusion Rule", zhHans: "添加白名单规则", zhHant: "新增允許清單規則", ja: "除外ルールを追加", ko: "제외 규칙 추가", de: "Ausschlussregel hinzufügen"),
        "review.emptyAction": Entry(en: "Scan Project / IPA", zhHans: "立即扫描工程 / IPA", zhHant: "立即掃描專案 / IPA", ja: "プロジェクト / IPA をスキャン", ko: "프로젝트 / IPA 스캔", de: "Projekt / IPA scannen"),
        "audit.emptyAction": Entry(en: "Run Full Audit", zhHans: "执行全量验包审计", zhHant: "執行完整套件稽核", ja: "完全監査を実行", ko: "전체 감사 실행", de: "Vollständiges Audit starten"),

        // MARK: - Pipeline Stages (Source, IPA, Xcode Build, App Store Upload)
        "stage.source.scan": Entry(en: "Backup & Scan Code", zhHans: "备份与扫描代码", zhHant: "備份並掃描程式碼", ja: "バックアップ・走査", ko: "백업 및 코드 스캔", de: "Backup & Code-Scan"),
        "stage.source.plan": Entry(en: "Build Rename Plan", zhHans: "生成改名方案", zhHant: "產生重新命名方案", ja: "改名プラン作成", ko: "이름 변경 계획", de: "Umbenennungsplan"),
        "stage.source.transform": Entry(en: "Rewrite Code & Models", zhHans: "改写源码与数据模型", zhHant: "改寫原始碼與資料模型", ja: "コード・モデル書換え", ko: "코드 및 모델 재작성", de: "Code & Modelle umschreiben"),
        "stage.source.structure": Entry(en: "Harden & Sync Assets", zhHans: "加固结构与同步资源", zhHant: "強化結構並同步資源", ja: "保護強化・アセット同期", ko: "구조 강화 및 리소스 동기화", de: "Härten & Assets abgleichen"),
        "stage.source.verify": Entry(en: "Save Map & Self-Check", zhHans: "保存对照表并自检", zhHant: "儲存對照表並執行自我檢查", ja: "対照表保存・検証", ko: "대조표 저장 및 검증", de: "Zuordnung speichern & prüfen"),

        "stage.ipa.unpack": Entry(en: "Unpack IPA & Read Binary", zhHans: "解包 IPA 并读取二进制", zhHant: "解壓縮 IPA 並讀取二進位檔案", ja: "IPA 展開・バイナリ読込", ko: "IPA 압축 해제 및 분석", de: "IPA entpacken & analysieren"),
        "stage.ipa.mapping": Entry(en: "Plan Equal-Length Names", zhHans: "生成等长改名表", zhHant: "產生等長名稱對照表", ja: "等長改名リスト作成", ko: "동일 길이 이름 생성", de: "Gleichlange Namen planen"),
        "stage.ipa.macho": Entry(en: "Patch Binary Symbols", zhHans: "改写二进制符号", zhHant: "改寫二進位符號", ja: "バイナリシンボル書換え", ko: "바이너리 심볼 패치", de: "Binärsymbole patchen"),
        "stage.ipa.resources": Entry(en: "Update Images, JS & Plist", zhHans: "处理图片 / JS / 配置", zhHant: "處理圖片、JS 與設定", ja: "画像・JS・設定を更新", ko: "이미지·JS·설정 처리", de: "Bilder, JS & Plist anpassen"),
        "stage.ipa.codesign": Entry(en: "Resign & Repack IPA", zhHans: "重新签名并打包 IPA", zhHant: "重新簽署並封裝 IPA", ja: "再署名・IPA 再パック", ko: "재서명 및 IPA 패키징", de: "Signieren & IPA packen"),

        "stage.build.prepare": Entry(en: "Check Scheme & Signing", zhHans: "检查 Scheme 与签名", zhHant: "檢查 Scheme 與簽章", ja: "スキーム・署名確認", ko: "스킴 및 서명 확인", de: "Scheme & Signatur prüfen"),
        "stage.build.archive": Entry(en: "Xcode Compile & Archive", zhHans: "Xcode 编译归档", zhHant: "使用 Xcode 編譯並封存", ja: "Xcode ビルド・アーカイブ", ko: "Xcode 컴파일 및 아카이브", de: "Xcode Kompilieren & Archiv"),
        "stage.build.export": Entry(en: "Export IPA & dSYM", zhHans: "导出 IPA 与 dSYM", zhHant: "匯出 IPA 與 dSYM", ja: "IPA・dSYM 書き出し", ko: "IPA 및 dSYM 내보내기", de: "IPA & dSYM exportieren"),
        "stage.build.verify": Entry(en: "Verify Output & Signing", zhHans: "检查安装包与签名", zhHant: "檢查安裝套件與簽章", ja: "成果物と署名を検証", ko: "결과물 및 서명 검증", de: "Ausgabe & Signatur prüfen"),

        "stage.upload.inspect": Entry(en: "Inspect IPA & Signing", zhHans: "解析 IPA 与签名预检", zhHant: "解析 IPA 並預先檢查簽章", ja: "IPA 解析・署名確認", ko: "IPA 정보 및 서명 점검", de: "IPA & Signatur prüfen"),
        "stage.upload.auth": Entry(en: "Prepare Apple Credentials", zhHans: "准备开发者认证凭据", zhHant: "準備開發者認證資料", ja: "Apple 認証情報を準備", ko: "Apple 인증 정보 준비", de: "Apple-Anmeldedaten prüfen"),
        "stage.upload.transfer": Entry(en: "Validate / Upload to Apple", zhHans: "传输与云端校验", zhHant: "傳輸與雲端驗證", ja: "Apple サーバーへ送信", ko: "Apple 서버 전송 및 검증", de: "Übertragung zu Apple"),
        "stage.upload.confirm": Entry(en: "Confirm Apple Receipt", zhHans: "确认云端回执结果", zhHant: "確認雲端回覆", ja: "Apple 受付結果を確認", ko: "Apple 처리 결과 확인", de: "Apple-Bestätigung prüfen"),

        // MARK: - HUD & Status Bar Plain Labels
        "exec.hud.files": Entry(en: "FILES", zhHans: "文件", zhHant: "檔案", ja: "ファイル", ko: "파일", de: "DATEIEN"),
        "exec.hud.symbols": Entry(en: "RENAMED", zhHans: "改名项", zhHant: "重新命名項目", ja: "改名数", ko: "변경 항목", de: "SYMBOLE"),
        "exec.hud.outputs": Entry(en: "OUTPUTS", zhHans: "产物", zhHant: "輸出檔案", ja: "成果物", ko: "결과물", de: "AUSGABE"),
        "statusBar.target": Entry(en: "Current", zhHans: "当前对象", zhHant: "目前項目", ja: "対象", ko: "현재 대상", de: "Aktuell"),
        "statusBar.seed": Entry(en: "Code", zhHans: "特征码", zhHant: "識別碼", ja: "コード", ko: "코드", de: "Code"),
        "statusBar.scannedFormat": Entry(en: "Scanned %d code · %d files", zhHans: "已扫描 %d 项代码 · %d 个文件", zhHant: "已掃描 %d 個程式碼項目 · %d 個檔案", ja: "走査済 %d コード · %d ファイル", ko: "스캔됨: 코드 %d · 파일 %d", de: "Gescannt: %d Code · %d Dateien"),
        "statusBar.diffFormat": Entry(en: "Diff %.1f/100", zhHans: "差异分 %.1f/100", zhHant: "差異分數 %.1f/100", ja: "差異 %.1f/100", ko: "차이 %.1f/100", de: "Diff %.1f/100"),

        // MARK: - App Store Connect IPA Upload
        "upload.card.package": Entry(en: "Package", zhHans: "安装包", zhHant: "安裝套件", ja: "パッケージ", ko: "패키지", de: "Paket"),
        "upload.card.auth": Entry(en: "Authentication", zhHans: "认证信息", zhHant: "認證資訊", ja: "認証", ko: "인증", de: "Anmeldung"),
        "upload.ipaPathLabel": Entry(en: "IPA File:", zhHans: "IPA 文件：", zhHant: "IPA 檔案", ja: "IPA ファイル：", ko: "IPA 파일:", de: "IPA-Datei:"),
        "upload.chooseIPA": Entry(en: "Choose IPA...", zhHans: "选择 IPA...", zhHant: "選擇 IPA…", ja: "IPA を選択...", ko: "IPA 선택...", de: "IPA wählen..."),
        "upload.autoFillLastIPA": Entry(en: "Use Latest Built/Patched IPA", zhHans: "填入刚生成的 IPA", zhHant: "填入剛產生的 IPA", ja: "直前の IPA を自動入力", ko: "방금 생성한 IPA 채우기", de: "Letzte IPA übernehmen"),
        "upload.inspectNow": Entry(en: "Read package", zhHans: "读取包信息", zhHant: "讀取套件資訊", ja: "情報を取得", ko: "패키지 읽기", de: "Paket lesen"),
        "upload.dropHint": Entry(en: "Drop a signed .ipa here or click Choose IPA...", zhHans: "拖拽已签名的 .ipa 到此处，或点击「选择 IPA...」", zhHant: "將已簽署的 .ipa 檔案拖到這裡，或按一下「選擇 IPA…」", ja: "署名済み .ipa をドロップ、または選択してください", ko: "서명된 .ipa를 여기에 놓거나 'IPA 선택...'을 클릭하세요", de: "Signierte .ipa hier ablegen oder auswählen..."),
        "upload.info.appName": Entry(en: "App Name", zhHans: "应用名称", zhHant: "App 名稱", ja: "アプリ名", ko: "앱 이름", de: "App-Name"),
        "upload.info.bundleId": Entry(en: "Bundle ID", zhHans: "Bundle ID", zhHant: "Bundle ID", ja: "Bundle ID", ko: "Bundle ID", de: "Bundle-ID"),
        "upload.info.version": Entry(en: "Version / Build", zhHans: "版本号 / Build", zhHant: "版本號碼 / Build", ja: "バージョン / Build", ko: "버전 / 빌드", de: "Version / Build"),
        "upload.info.size": Entry(en: "Package Size", zhHans: "包体大小", zhHant: "套件大小", ja: "ファイルサイズ", ko: "패키지 크기", de: "Paketgröße"),
        "upload.info.arch": Entry(en: "Architectures", zhHans: "支持架构", zhHant: "支援的架構", ja: "アーキテクチャ", ko: "아키텍처", de: "Architekturen"),
        "upload.info.minOS": Entry(en: "Minimum iOS", zhHans: "最低系统版本", zhHant: "最低系統版本", ja: "最小 iOS", ko: "최소 iOS", de: "Min. iOS"),
        "upload.info.signing": Entry(en: "Signing Certificate", zhHans: "签名证书", zhHant: "簽署憑證", ja: "署名証明書", ko: "서명 인증서", de: "Signaturzertifikat"),
        "upload.info.team": Entry(en: "Team", zhHans: "开发团队", zhHant: "開發團隊", ja: "開発チーム", ko: "개발 팀", de: "Team"),
        "upload.info.profile": Entry(en: "Provisioning Profile", zhHans: "描述文件", zhHant: "佈建描述檔", ja: "プロファイル", ko: "프로비저닝 프로필", de: "Bereitstellungsprofil"),
        "upload.info.appStorePlist": Entry(en: "AppStoreInfo.plist", zhHans: "AppStoreInfo.plist", zhHant: "AppStoreInfo.plist", ja: "AppStoreInfo.plist", ko: "AppStoreInfo.plist", de: "AppStoreInfo.plist"),
        "upload.info.present": Entry(en: "Present", zhHans: "已包含", zhHant: "已包含", ja: "あり", ko: "포함됨", de: "Vorhanden"),
        "upload.info.absent": Entry(en: "Not Present", zhHans: "未包含", zhHant: "未包含", ja: "なし", ko: "없음", de: "Nicht vorhanden"),
        "upload.info.appStoreProfile": Entry(en: "App Store distribution", zhHans: "App Store 分发", zhHant: "App Store 發佈", ja: "App Store 配信", ko: "App Store 배포", de: "App Store-Verteilung"),
        "upload.info.nonAppStoreProfile": Entry(en: "Other distribution", zhHans: "其他分发方式", zhHant: "其他發佈方式", ja: "その他の配信方法", ko: "기타 배포", de: "Andere Verteilung"),
        "upload.readyBadge": Entry(en: "Local checks passed", zhHans: "本地检查通过", zhHant: "本機檢查通過", ja: "ローカル検査に合格", ko: "로컬 검사 통과", de: "Lokal geprüft"),
        "upload.cautionBadge": Entry(en: "Check Warnings Before Upload", zhHans: "上传前请留意以下提示", zhHant: "上傳前請留意下列提示", ja: "送信前の確認事項あり", ko: "업로드 전 주의 사항 확인", de: "Hinweise vor Upload prüfen"),
        "upload.authMode": Entry(en: "Sign-In Method:", zhHans: "认证方式：", zhHant: "認證方式", ja: "認証方式：", ko: "인증 방식:", de: "Anmeldemethode:"),
        "upload.auth.appleID": Entry(en: "Apple ID", zhHans: "Apple ID", zhHant: "Apple ID", ja: "Apple ID", ko: "Apple ID", de: "Apple ID"),
        "upload.auth.apiKey": Entry(en: "App Store Connect API", zhHans: "App Store Connect API", zhHant: "App Store Connect API", ja: "App Store Connect API", ko: "App Store Connect API", de: "App Store Connect API"),
        "upload.appleIDLabel": Entry(en: "Apple ID:", zhHans: "Apple ID 邮箱：", zhHant: "Apple ID 電子郵件地址", ja: "Apple ID：", ko: "Apple ID:", de: "Apple-ID:"),
        "upload.appPasswordLabel": Entry(en: "App Password:", zhHans: "App 专用密码：", zhHant: "App 專用密碼", ja: "App 用パスワード：", ko: "앱 전용 암호:", de: "App-Passwort:"),
        "upload.appPasswordHint": Entry(en: "Use an app-specific password, not your account password.", zhHans: "请使用 App 专用密码，勿填 Apple 账号的登录密码。", zhHant: "請使用 App 專用密碼，請勿輸入 Apple 帳號的登入密碼。", ja: "アプリ専用パスワードを使用してください。", ko: "앱 전용 암호를 사용하세요.", de: "Bitte ein anwendungsspezifisches Passwort verwenden."),
        "upload.useKeychainToggle": Entry(en: "Use macOS Keychain item (@keychain) instead of typing password", zhHans: "使用本机钥匙串中已保存的密码（免重复输入）", zhHant: "使用本機鑰匙圈中儲存的密碼（免重複輸入）", ja: "macOS キーチェーン保存済みパスワードを使用", ko: "macOS 키체인에 저장된 암호 사용", de: "macOS-Schlüsselbund (@keychain) verwenden"),
        "upload.keychainItemLabel": Entry(en: "Keychain Item:", zhHans: "钥匙串名称：", zhHant: "鑰匙圈項目名稱", ja: "キーチェーン項目名：", ko: "키체인 항목명:", de: "Schlüsselbund-Name:"),
        "upload.saveToKeychain": Entry(en: "Save to Keychain", zhHans: "存入本机钥匙串", zhHant: "儲存至本機鑰匙圈", ja: "キーチェーンに保存", ko: "키체인에 저장", de: "Im Schlüsselbund sichern"),
        "upload.apiKeyIDLabel": Entry(en: "Key ID:", zhHans: "Key ID：", zhHant: "Key ID", ja: "Key ID：", ko: "Key ID:", de: "Key-ID:"),
        "upload.apiIssuerIDLabel": Entry(en: "Issuer ID:", zhHans: "Issuer ID：", zhHant: "Issuer ID", ja: "Issuer ID：", ko: "Issuer ID:", de: "Issuer-ID:"),
        "upload.p8FileLabel": Entry(en: ".p8 Private Key:", zhHans: ".p8 私钥文件：", zhHant: ".p8 私密金鑰檔案", ja: ".p8 秘密鍵ファイル：", ko: ".p8 개인 키 파일:", de: ".p8-Schlüsseldatei:"),
        "upload.advancedTitle": Entry(en: "Advanced Transfer Options (Provider ID / UDP / Throttle)", zhHans: "可选高级设置（多团队 Provider ID / 传输通道 / 限速）", zhHant: "進階設定（多團隊 Provider ID、傳輸方式、速率限制）", ja: "高度な転送オプション（Provider ID・高速転送・帯域制限）", ko: "고급 전송 옵션 (Provider ID / 고속 전송 / 속도 제한)", de: "Erweiterte Übertragungsoptionen (Provider-ID / Protokoll)"),
        "upload.providerIDLabel": Entry(en: "Provider ID (Optional):", zhHans: "团队 Provider ID（选填）：", zhHant: "團隊 Provider ID（選填）", ja: "Provider ID（任意）：", ko: "Provider ID (선택):", de: "Provider-ID (Optional):"),
        "upload.listProviders": Entry(en: "Query Teams", zhHans: "查询团队列表", zhHant: "查詢團隊清單", ja: "チーム一覧を取得", ko: "팀 목록 조회", de: "Teams abfragen"),
        "upload.transportLabel": Entry(en: "Transport:", zhHans: "传输通道：", zhHant: "傳輸方式", ja: "転送プロトコル：", ko: "전송 방식:", de: "Protokoll:"),
        "upload.transport.https": Entry(en: "Apple Default (HTTPS)", zhHans: "Apple 默认通道（HTTPS）", zhHant: "Apple 預設方式（HTTPS）", ja: "Apple 標準 (HTTPS)", ko: "Apple 기본 (HTTPS)", de: "Apple Standard (HTTPS)"),
        "upload.transport.aspera": Entry(en: "Aspera (UDP High-Speed)", zhHans: "Aspera 高速通道（需 Transporter）", zhHant: "Aspera 高速傳輸（需要 Transporter）", ja: "Aspera 高速転送", ko: "Aspera 고속 전송", de: "Aspera (UDP)"),
        "upload.transport.signiant": Entry(en: "Signiant (UDP High-Speed)", zhHans: "Signiant 高速通道（需 Transporter）", zhHant: "Signiant 高速傳輸（需要 Transporter）", ja: "Signiant 高速転送", ko: "Signiant 고속 전송", de: "Signiant (UDP)"),
        "upload.throttleLabel": Entry(en: "Speed Limit (Kbps):", zhHans: "上传限速 (Kbps)：", zhHant: "上傳速率上限 (Kbps)", ja: "速度制限 (Kbps)：", ko: "속도 제한 (Kbps):", de: "Limit (Kbps):"),
        "upload.waitForProcessing": Entry(en: "Wait for App Store Connect cloud processing (--wait)", zhHans: "上传后等待 App Store Connect 云端处理完成", zhHant: "上傳後等待 App Store Connect 完成處理", ja: "アップロード後のクラウド処理完了まで待機", ko: "업로드 후 App Store Connect 처리 완료 대기", de: "Auf App-Store-Verarbeitung warten (--wait)"),
        "upload.openProfilesDir": Entry(en: "Open Local Provisioning Profiles Folder", zhHans: "打开本机描述文件目录", zhHant: "開啟本機佈建描述檔目錄", ja: "ローカルプロファイルフォルダを開く", ko: "로컬 프로비저닝 폴더 열기", de: "Lokalen Profil-Ordner öffnen"),
        "upload.btn.upload": Entry(en: "Upload to App Store Connect", zhHans: "上传至 App Store Connect", zhHant: "上傳至 App Store Connect", ja: "App Store Connect にアップロード", ko: "App Store Connect에 업로드", de: "In App Store Connect hochladen"),
        "upload.btn.validate": Entry(en: "Validate with Apple", zhHans: "向 Apple 验证", zhHant: "交由 Apple 驗證", ja: "Apple で検証", ko: "Apple에서 검증", de: "Bei Apple validieren"),
        "upload.result.success": Entry(en: "Uploaded / Validated Successfully", zhHans: "上传 / 校验已完成", zhHant: "上傳或驗證已完成", ja: "送信・検証が完了しました", ko: "업로드 / 검증 완료", de: "Erfolgreich abgeschlossen"),
        "upload.result.failed": Entry(en: "Upload / Validation Failed", zhHans: "上传 / 校验未通过", zhHant: "上傳或驗證失敗", ja: "送信・検証に失敗しました", ko: "업로드 / 검증 실패", de: "Fehlgeschlagen"),
        "upload.result.deliveryUUID": Entry(en: "Delivery ID: %@", zhHans: "回执编号：%@", zhHant: "回執編號 %@", ja: "受付 ID：%@", ko: "전송 ID: %@", de: "Übertragungs-ID: %@"),
        "upload.result.speed": Entry(en: "Speed: %@", zhHans: "传输速率：%@", zhHant: "傳輸速率 %@", ja: "転送速度：%@", ko: "전송 속도: %@", de: "Geschwindigkeit: %@"),

        // MARK: - Execution Visualization & Telemetry
        "exec.timelineTitle": Entry(en: "Processing steps", zhHans: "查看处理步骤", zhHant: "檢視處理步驟", ja: "処理手順", ko: "처리 단계", de: "Einzelschritte"),
        "exec.overallProgress": Entry(en: "Overall Progress", zhHans: "总体进度", zhHant: "整體進度", ja: "全体進捗", ko: "전체 진행률", de: "Gesamtfortschritt"),
        "exec.elapsedFormat": Entry(en: "Elapsed: %@", zhHans: "已用时：%@", zhHant: "已用時間 %@", ja: "経過時間：%@", ko: "경과 시간: %@", de: "Dauer: %@"),
        "exec.status.idle": Entry(en: "Idle", zhHans: "就绪", zhHant: "就緒", ja: "待機中", ko: "대기 중", de: "Bereit"),
        "exec.status.running": Entry(en: "Running", zhHans: "执行中", zhHant: "執行中", ja: "実行中", ko: "실행 중", de: "Läuft"),
        "exec.status.completed": Entry(en: "Completed", zhHans: "已完成", zhHant: "已完成", ja: "完了", ko: "완료됨", de: "Abgeschlossen"),
        "exec.status.failed": Entry(en: "Failed", zhHans: "执行失败", zhHant: "執行失敗", ja: "失敗", ko: "실패함", de: "Fehlgeschlagen"),
        "exec.stageStatus.pending": Entry(en: "Pending", zhHans: "等待中", zhHant: "等待中", ja: "待機", ko: "대기", de: "Ausstehend"),
        "exec.stageStatus.running": Entry(en: "Running", zhHans: "进行中", zhHant: "進行中", ja: "実行中", ko: "진행 중", de: "Aktiv"),
        "exec.stageStatus.completed": Entry(en: "Completed", zhHans: "已完成", zhHant: "已完成", ja: "完了", ko: "완료", de: "Fertig"),
        "exec.stageStatus.skipped": Entry(en: "Skipped", zhHans: "已跳过", zhHant: "已略過", ja: "スキップ", ko: "건너뜀", de: "Übersprungen"),
        "exec.stageStatus.failed": Entry(en: "Failed", zhHans: "失败", zhHant: "失敗", ja: "失敗", ko: "실패", de: "Fehler"),
        "exec.metric.files": Entry(en: "Files / Steps", zhHans: "文件 / 步骤", zhHant: "檔案 / 步驟", ja: "ファイル / 工程", ko: "파일 / 단계", de: "Dateien / Schritte"),
        "exec.metric.symbols": Entry(en: "Symbols / Patches", zhHans: "符号 / 补丁", zhHant: "符號 / 修補項目", ja: "シンボル / パッチ", ko: "심볼 / 패치", de: "Symbole / Patches"),
        "exec.metric.resources": Entry(en: "Resources / Assets", zhHans: "资源 / 资产", zhHant: "資源 / 素材", ja: "リソース / アセット", ko: "리소스 / 에셋", de: "Ressourcen / Assets"),
        "exec.metric.artifacts": Entry(en: "Artifacts", zhHans: "输出产物", zhHant: "輸出檔案", ja: "成果物", ko: "아티팩트", de: "Artefakte"),
        "exec.metric.diagnostics": Entry(en: "Warnings & Errors", zhHans: "警告与错误", zhHant: "警告與錯誤", ja: "警告・エラー", ko: "경고 및 오류", de: "Warnungen & Fehler"),
        "log.infoOnly": Entry(en: "Info", zhHans: "仅信息", zhHant: "僅顯示資訊", ja: "情報", ko: "정보", de: "Info"),
        "exec.log.allStages": Entry(en: "All Stages", zhHans: "全部阶段", zhHant: "所有階段", ja: "全ステージ", ko: "모든 단계", de: "Alle Phasen"),
        "exec.log.timestamps": Entry(en: "Timestamps", zhHans: "时间戳", zhHant: "時間戳記", ja: "タイムスタンプ", ko: "타임스탬프", de: "Zeitstempel"),
        "exec.log.export": Entry(en: "Export Log...", zhHans: "导出日志...", zhHant: "匯出記錄…", ja: "ログを書き出す...", ko: "로그 내보내기...", de: "Protokoll exportieren..."),
        "exec.log.matchesFormat": Entry(en: "%d matches", zhHans: "%d 条匹配", zhHant: "符合 %d 筆", ja: "%d 件一致", ko: "%d개 일치", de: "%d Treffer"),
        "exec.log.emptyHint": Entry(en: "No matching log entries.", zhHans: "当前没有匹配的日志。", zhHant: "目前沒有符合的記錄。", ja: "該当するログはありません。", ko: "일치하는 로그가 없습니다.", de: "Keine passenden Protokolleinträge."),
        "exec.log.stageFilterFormat": Entry(en: "Stage: %@", zhHans: "阶段：%@", zhHant: "階段 %@", ja: "ステージ：%@", ko: "단계: %@", de: "Phase: %@"),
        "exec.log.collapse": Entry(en: "Collapse Console", zhHans: "收起日志面板", zhHant: "收合記錄面板", ja: "ログパネルを折りたたむ", ko: "로그 패널 접기", de: "Konsole einklappen"),
        "exec.log.expand": Entry(en: "Expand Console", zhHans: "展开日志面板", zhHant: "展開記錄面板", ja: "ログパネルを展開", ko: "로그 패널 펼치기", de: "Konsole ausklappen"),

        // MARK: - Scan & Audit Status Banners
        "status.scanCompleteFormat": Entry(
            en: "Scanned %d symbols and %d resources (%@).",
            zhHans: "已扫描 %d 个符号与 %d 个资源（%@）。",
            zhHant: "已掃描 %d 個符號與 %d 個資源（%@）。",
            ja: "%d 個のシンボルと %d 個のリソースをスキャンしました (%@)。",
            ko: "심볼 %d개 및 리소스 %d개 스캔 완료 (%@).",
            de: "%d Symbole und %d Ressourcen gescannt (%@)."
        ),
        "status.auditCompleteFormat": Entry(
            en: "Audit complete: DiffScore %.2f/100, Integrity %@, %d residual risks.",
            zhHans: "验包审计完成：DiffScore %.2f/100，完整性 %@，残留风险 %d 项。",
            zhHant: "套件稽核完成，DiffScore 為 %.2f/100，完整性檢查%@，殘留風險共 %d 項。",
            ja: "監査完了：DiffScore %.2f/100、整合性 %@、残存リスク %d 件。",
            ko: "감사 완료: DiffScore %.2f/100, 무결성 %@, 잔여 위험 %d건.",
            de: "Audit abgeschlossen: DiffScore %.2f/100, Integrität %@, %d verbleibende Risiken."
        ),
        "status.integrityPassed": Entry(en: "PASSED", zhHans: "通过", zhHant: "通過", ja: "合格", ko: "통과", de: "BESTANDEN"),
        "status.integrityFailed": Entry(en: "FAILED", zhHans: "失败", zhHant: "失敗", ja: "不合格", ko: "실패", de: "FEHLGESCHLAGEN"),

        // MARK: - Gap-Closure Source Options & Project Renovation
        "common.optionalLeaveBlank": Entry(
            en: "Optional (leave blank to keep unchanged)",
            zhHans: "可选（留空表示保持不变）",
            zhHant: "選填（留空即可維持原樣）",
            ja: "任意（空欄で変更なし）",
            ko: "선택 사항(비워 두면 유지)",
            de: "Optional (leer lassen für unverändert)"
        ),
        "opt.syncWhitelistedRefs": Entry(
            en: "Update references inside excluded folders",
            zhHans: "自动修正忽略目录中对已改名类的引用",
            zhHant: "自動修正已略過目錄中對更名類別的參照",
            ja: "除外フォルダ内の変更済みシンボル参照を更新",
            ko: "제외 폴더 내 이름 변경된 심볼 참조 동기화",
            de: "Referenzen in ausgeschlossenen Ordnern aktualisieren"
        ),
        "opt.obfuscateLocalizationKeys": Entry(
            en: "Obfuscate Localizable.strings keys",
            zhHans: "混淆国际化 .strings 键名并同步调用点",
            zhHant: "混淆在地化 .strings 的鍵名並同步更新呼叫位置",
            ja: "Localizable.strings キーを難読化して呼び出しを同期",
            ko: "Localizable.strings 키 난독화 및 호출 동기화",
            de: "Localizable.strings-Schlüssel verschleiern"
        ),
        "opt.shuffleMethodOrder": Entry(
            en: "Shuffle method definition order",
            zhHans: "打乱类内方法定义顺序",
            zhHant: "打亂類別內方法的定義順序",
            ja: "クラス内メソッド定義順をシャッフル",
            ko: "클래스 내 메서드 정의 순서 섞기",
            de: "Methodenreihenfolge in Klassen mischen"
        ),
        "opt.perturbUIColors": Entry(
            en: "Subtle UI color value perturbation",
            zhHans: "微调源码 UIColor/Color 颜色数值",
            zhHant: "微調原始碼中的 UIColor/Color 色彩數值",
            ja: "UIColor/Color リテラル値を微調整",
            ko: "UIColor/Color 리터럴 값 미세 조정",
            de: "UIColor-/Color-Farbwerte subtil variieren"
        ),
        "opt.encryptOfflineWebResources": Entry(
            en: "AES-256-GCM encrypt offline H5/JSON assets",
            zhHans: "对离线 H5/JSON 网页资源做 AES-256-GCM 加密",
            zhHant: "使用 AES-256-GCM 加密離線 H5/JSON 網頁資源",
            ja: "オフライン H5/JSON リソースを AES-256-GCM 暗号化",
            ko: "오프라인 H5/JSON 리소스 AES-256-GCM 암호화",
            de: "Offline-H5/JSON-Ressourcen mit AES-256-GCM verschlüsseln"
        ),
        "projects.group.renovation": Entry(en: "Project and app details", zhHans: "项目与应用信息", zhHant: "專案與 App 資訊", ja: "プロジェクトとアプリ情報", ko: "프로젝트 및 앱 정보", de: "Projekt und App"),
        "projects.renovationHint": Entry(en: "Change the project name, bundle ID, app name or version", zhHans: "更改工程名、Bundle ID、应用名或版本号", zhHant: "變更專案名稱、Bundle ID、App 名稱或版本號碼", ja: "プロジェクト名、バンドル ID、アプリ名、バージョンを変更", ko: "프로젝트 이름, 번들 ID, 앱 이름 또는 버전 변경", de: "Namen, Bundle-ID oder Version ändern"),
        "projects.newProjectName": Entry(
            en: "New Project / Target Name",
            zhHans: "新工程 / Target 名称",
            zhHant: "新專案 / Target 名稱",
            ja: "新しいプロジェクト/ターゲット名",
            ko: "새 프로젝트 / 타겟 이름",
            de: "Neuer Projekt-/Target-Name"
        ),
        "projects.newBundleID": Entry(
            en: "New Bundle ID",
            zhHans: "新 Bundle ID（包名）",
            zhHant: "新的 Bundle ID（套件識別碼）",
            ja: "新しい Bundle ID",
            ko: "새 Bundle ID",
            de: "Neue Bundle-ID"
        ),
        "projects.newDisplayName": Entry(
            en: "New App Display Name",
            zhHans: "新应用显示名称",
            zhHant: "新的 App 顯示名稱",
            ja: "新しいアプリ表示名",
            ko: "새 앱 표시 이름",
            de: "Neuer App-Anzeigename"
        ),
        "projects.newVersionBuild": Entry(
            en: "Version / Build",
            zhHans: "版本号 / Build 号",
            zhHant: "版本號碼 / 建置編號",
            ja: "バージョン / ビルド番号",
            ko: "버전 / 빌드 번호",
            de: "Version / Build"
        ),

        // MARK: - IPA Metadata, Provisioning Profile / .p12 Signing & Device Install
        "ipa.group.metadataAndWeb": Entry(en: "App and web content", zhHans: "应用信息与网页资源", zhHant: "App 資訊與網頁資源", ja: "アプリ情報と Web リソース", ko: "앱 및 웹 콘텐츠", de: "App und Webinhalte"),
        "ipa.metadataAndWebHint": Entry(en: "Edit the app name, version or web files", zhHans: "更改应用名称、版本或网页文件", zhHant: "變更 App 名稱、版本或網頁檔案", ja: "アプリ名、バージョン、Web ファイルを変更", ko: "앱 이름, 버전, 웹 파일 변경", de: "Name, Version oder Webdateien ändern"),
        "ipa.shortVersion": Entry(en: "Version", zhHans: "版本号", zhHant: "版本號碼", ja: "バージョン", ko: "버전", de: "Version"),
        "ipa.buildVersion": Entry(en: "Build number", zhHans: "构建号", zhHant: "建置編號", ja: "ビルド番号", ko: "빌드 번호", de: "Build-Nummer"),
        "ipa.renamePandoraResources": Entry(
            en: "Rename Pandora/www web assets & sync paths",
            zhHans: "重命名 Pandora/www 网页资源并同步路径",
            zhHant: "重新命名 Pandora/www 網頁資源並同步更新路徑",
            ja: "Pandora/www リソース名を変更してパスを同期",
            ko: "Pandora/www 웹 리소스 이름 변경 및 경로 동기화",
            de: "Pandora/www-Webressourcen umbenennen & Pfade synchronisieren"
        ),
        "ipa.group.signingAndInstall": Entry(en: "Certificates and devices", zhHans: "证书与设备", zhHant: "憑證與裝置", ja: "証明書とデバイス", ko: "인증서 및 기기", de: "Zertifikate und Geräte"),
        "ipa.signingAndInstallHint": Entry(en: "Choose a certificate and provisioning profile or install on a connected device", zhHans: "选择证书和描述文件，或将 IPA 安装到已连接的设备", zhHant: "選擇憑證和佈建描述檔，或將 IPA 安裝到已連接的裝置", ja: "証明書とプロファイルの選択またはデバイスへのインストール", ko: "인증서 및 프로파일 선택 또는 연결 기기에 설치", de: "Zertifikat und Profil auswählen oder auf Gerät installieren"),
        "ipa.refreshSigningEnv": Entry(en: "Read certificates and devices", zhHans: "读取证书与设备", zhHant: "讀取憑證與裝置", ja: "証明書とデバイスを読み込む", ko: "인증서와 기기 불러오기", de: "Zertifikate & Geräte laden"),
        "ipa.keychainIdentity": Entry(
            en: "Keychain Signing Identity",
            zhHans: "钥匙串签名证书",
            zhHant: "鑰匙圈中的簽署憑證",
            ja: "キーチェーン署名証明書",
            ko: "키체인 서명 인증서",
            de: "Keychain-Signaturzertifikat"
        ),
        "ipa.adhocIdentityOption": Entry(en: "Local signature", zhHans: "临时签名", zhHant: "臨時簽署", ja: "一時署名", ko: "임시 서명", de: "Lokale Signatur"),
        "ipa.unsignedIdentityOption": Entry(en: "Unsigned", zhHans: "不签名", zhHant: "不簽署", ja: "署名しない", ko: "서명 안 함", de: "Ohne Signatur"),
        "ipa.mobileprovision": Entry(en: "Provisioning profile", zhHans: "描述文件", zhHant: "佈建描述檔", ja: "プロビジョニングプロファイル", ko: "프로비저닝 프로파일", de: "Provisioning-Profil"),
        "ipa.localProfiles": Entry(
            en: "Local Profiles",
            zhHans: "本机描述文件",
            zhHant: "本機佈建描述檔",
            ja: "ローカル一覧",
            ko: "로컬 프로파일",
            de: "Lokale Profile"
        ),
        "ipa.p12Cert": Entry(en: "Certificate (.p12)", zhHans: "证书文件 (.p12)", zhHant: "憑證檔案 (.p12)", ja: "証明書 (.p12)", ko: "인증서 (.p12)", de: "Zertifikat (.p12)"),
        "ipa.p12Password": Entry(
            en: "P12 Password",
            zhHans: "证书密码",
            zhHant: "憑證密碼",
            ja: "証明書パスワード",
            ko: "인증서 비밀번호",
            de: "Zertifikat-Passwort"
        ),
        "ipa.entitlementsPlist": Entry(en: "Entitlements (optional)", zhHans: "权限文件（可选）", zhHant: "權限檔案（選填）", ja: "権限ファイル（任意）", ko: "권한 파일 (선택)", de: "Berechtigungen (optional)"),
        "ipa.connectedDevice": Entry(en: "Connected device", zhHans: "已连接的设备", zhHant: "已連接的裝置", ja: "接続済みデバイス", ko: "연결된 기기", de: "Verbundenes Gerät"),
        "ipa.noDeviceConnected": Entry(en: "No device connected", zhHans: "未连接设备", zhHant: "尚未連接裝置", ja: "未接続", ko: "기기 연결 안 됨", de: "Kein Gerät verbunden"),
        "ipa.installToDevice": Entry(
            en: "Install to Device",
            zhHans: "安装到真机",
            zhHant: "安裝到實機",
            ja: "実機にインストール",
            ko: "기기에 설치",
            de: "Auf Gerät installieren"
        ),
        "ipa.installingDevice": Entry(
            en: "Installing IPA onto connected iOS device...",
            zhHans: "正在通过 devicectl 将 IPA 安装到真机...",
            zhHant: "正在透過 devicectl 將 IPA 安裝到實機…",
            ja: "接続中の iOS デバイスへ IPA をインストール中...",
            ko: "연결된 iOS 기기에 IPA 설치 중...",
            de: "IPA wird auf verbundenes iOS-Gerät installiert..."
        ),
        "ipa.installSuccess": Entry(
            en: "IPA installed on iOS device successfully.",
            zhHans: "IPA 已成功安装到连接的 iOS 真机。",
            zhHant: "已將 IPA 安裝到連接的 iOS 裝置。",
            ja: "IPA を iOS デバイスに正常にインストールしました。",
            ko: "연결된 iOS 기기에 IPA가 성공적으로 설치되었습니다.",
            de: "IPA erfolgreich auf dem iOS-Gerät installiert."
        ),

        // MARK: - Section 6: Developer Toolbox
        "toolbox.subtitle": Entry(
            en: "Standalone utilities for prefix replacement, unused asset cleanup, manual string encryption, DFA sensitive word audit & image/file crypto",
            zhHans: "集成批量前缀替换、未引用资源与重复文件清理、手动字符串加密与独立垃圾代码生成、DFA 敏感词扫描脱敏、图片批处理与文件加解密",
            zhHant: "批次取代前綴、清理未使用的資源與重複檔案、加密字串、產生程式碼、掃描並遮蔽敏感詞，以及批次處理圖片和加解密檔案",
            ja: "接頭辞一括置換、未使用リソース整理、手動文字列暗号化、DFA 機密語スキャン、画像一括処理・ファイル暗号化ツール",
            ko: "접두사 일괄 변경, 미사용 리소스 정리, 수동 문자열 암호화, DFA 민감어 스캔, 이미지 일괄 처리 및 파일 암호화 도구",
            de: "Eigenständige Werkzeuge für Präfix-Ersetzung, ungenutzte Assets, manuelle String-Verschlüsselung, DFA-Prüfung & Bild-/Dateikrypto"
        ),
        "guide.toolbox": Entry(
            en: "Use these standalone utilities before or after obfuscation to clean redundant files, replace class prefixes, check sensitive keywords, or encrypt individual strings and offline assets.",
            zhHans: "这些辅助工具可随时独立使用：适合在混淆前清理未引用图片和重复类、批量替换旧前缀、排查敏感词，或按需生成单条加密字符串和独立代码文件。",
            zhHant: "各項工具都能獨立使用。混淆前可清理未使用的圖片與重複類別、批次取代舊前綴或找出敏感詞，也能單獨產生加密字串和程式碼檔案。",
            ja: "難読化の前後いつでも単独で利用できます。不要リソース整理、接頭辞の一括置換、機密語チェック、文字列・ファイルの個別暗号化に便利です。",
            ko: "난독화 전후 언제든 독립적으로 사용할 수 있습니다. 불필요한 리소스 정리, 접두사 일괄 교체, 민감어 점검, 개별 문자열·파일 암호화에 활용하세요.",
            de: "Nutzen Sie diese eigenständigen Werkzeuge jederzeit vor oder nach der Verschleierung zur Bereinigung, Präfix-Ersetzung, Schlüsselwortprüfung oder Einzelverschlüsselung."
        ),
        "toolbox.tab.prefix": Entry(en: "Replace prefixes", zhHans: "替换前缀", zhHant: "取代前綴", ja: "接頭辞を置換", ko: "접두사 바꾸기", de: "Präfixe ersetzen"),
        "toolbox.tab.unused": Entry(en: "Find unused files", zhHans: "查找多余资源", zhHant: "尋找多餘資源", ja: "不要なリソース", ko: "미사용 리소스", de: "Unbenutzte Dateien"),
        "toolbox.tab.stringJunk": Entry(en: "Strings and code", zhHans: "字符串与代码", zhHant: "字串與程式碼", ja: "文字列とコード", ko: "문자열 및 코드", de: "Text und Code"),
        "toolbox.tab.dfa": Entry(en: "Find keywords", zhHans: "查找敏感词", zhHant: "尋找敏感詞", ja: "キーワード検索", ko: "키워드 검색", de: "Suchbegriffe prüfen"),
        "toolbox.tab.imageCrypto": Entry(en: "Images and files", zhHans: "图片与文件", zhHant: "圖片與檔案", ja: "画像とファイル", ko: "이미지 및 파일", de: "Bilder und Dateien"),
        "toolbox.projectDir": Entry(
            en: "Project Directory",
            zhHans: "工程目录",
            zhHant: "專案目錄",
            ja: "プロジェクトフォルダ",
            ko: "프로젝트 폴더",
            de: "Projektverzeichnis"
        ),
        "toolbox.oldPrefix": Entry(
            en: "Old → New Prefix",
            zhHans: "旧前缀 → 新前缀",
            zhHant: "舊前綴 → 新前綴",
            ja: "旧接頭辞 → 新接頭辞",
            ko: "기존 → 새 접두사",
            de: "Altes → Neues Präfix"
        ),
        "toolbox.renamePrefixFiles": Entry(
            en: "Also rename matching files",
            zhHans: "同步重命名匹配的文件",
            zhHant: "同步重新命名符合的檔案",
            ja: "一致するファイル名も変更",
            ko: "일치하는 파일 이름도 변경",
            de: "Passende Dateien mit umbenennen"
        ),
        "toolbox.previewChanges": Entry(
            en: "Preview (Dry Run)",
            zhHans: "预览改动（不写入）",
            zhHant: "預覽變更（不寫入）",
            ja: "プレビュー（試算）",
            ko: "미리보기(시뮬레이션)",
            de: "Vorschau (Probelauf)"
        ),
        "toolbox.applyReplace": Entry(
            en: "Apply Replacement",
            zhHans: "执行批量替换",
            zhHant: "批次取代",
            ja: "置換を実行",
            ko: "일괄 변경 적용",
            de: "Ersetzung anwenden"
        ),
        "toolbox.resultSummary": Entry(
            en: "Result Summary",
            zhHans: "扫描与执行结果",
            zhHant: "掃描與執行結果",
            ja: "実行結果サマリー",
            ko: "결과 요약",
            de: "Ergebnisübersicht"
        ),
        "toolbox.dryRunBadge": Entry(
            en: "Preview Only",
            zhHans: "仅预览",
            zhHant: "僅預覽",
            ja: "プレビューのみ",
            ko: "미리보기 전용",
            de: "Nur Vorschau"
        ),
        "toolbox.appliedBadge": Entry(
            en: "Applied",
            zhHans: "已写入",
            zhHant: "已寫入",
            ja: "適用済み",
            ko: "적용 완료",
            de: "Angewendet"
        ),
        "toolbox.scanNow": Entry(
            en: "Scan Now",
            zhHans: "立即扫描",
            zhHant: "立即掃描",
            ja: "今すぐスキャン",
            ko: "지금 스캔",
            de: "Jetzt scannen"
        ),
        "toolbox.unusedResults": Entry(
            en: "Cleanup & Duplicate Analysis",
            zhHans: "冗余资源与重复文件清单",
            zhHant: "多餘資源與重複檔案清單",
            ja: "不要リソース・重複ファイル一覧",
            ko: "미사용 리소스 및 중복 파일 목록",
            de: "Bereinigungs- & Duplikatliste"
        ),
        "toolbox.deleteSelected": Entry(
            en: "Delete Selected",
            zhHans: "删除勾选项",
            zhHant: "刪除勾選的項目",
            ja: "選択項目を削除",
            ko: "선택 항목 삭제",
            de: "Ausgewählte löschen"
        ),
        "toolbox.cleanNoUnused": Entry(
            en: "No unreferenced image assets or duplicate files were found.",
            zhHans: "未发现未引用的图片资源或重复文件，工程非常整洁。",
            zhHant: "未發現未使用的圖片資源或重複檔案。",
            ja: "未参照の画像リソースや重複ファイルは見つかりませんでした。",
            ko: "참조되지 않은 이미지 리소스나 중복 파일이 발견되지 않았습니다.",
            de: "Keine ungenutzten Bildressourcen oder Duplikate gefunden."
        ),
        "toolbox.unusedSection": Entry(
            en: "Unreferenced Images / Asset Sets",
            zhHans: "未引用的图片 / Imageset 资源",
            zhHant: "未使用的圖片 / Imageset 資源",
            ja: "未参照の画像 / Imageset",
            ko: "미사용 이미지 / Imageset",
            de: "Ungenutzte Bilder / Imagesets"
        ),
        "toolbox.duplicateSection": Entry(
            en: "Duplicate Files & Class Names",
            zhHans: "重复内容或重名类文件",
            zhHant: "內容重複或類別名稱相同的檔案",
            ja: "重複ファイル・同名クラス",
            ko: "중복 파일 및 동일 클래스명",
            de: "Doppelte Dateien & Klassennamen"
        ),
        "toolbox.stringCipherTitle": Entry(
            en: "Manual Single-String Encryption (7 Languages)",
            zhHans: "单条字符串手动加密（支持 7 种语言）",
            zhHant: "手動加密單一字串（支援 7 種程式語言）",
            ja: "手動文字列暗号化（7 言語対応）",
            ko: "수동 단일 문자열 암호화 (7개 언어 지원)",
            de: "Manuelle String-Verschlüsselung (7 Sprachen)"
        ),
        "toolbox.plaintext": Entry(
            en: "Plaintext String",
            zhHans: "明文字符串",
            zhHant: "明文字串",
            ja: "平文文字列",
            ko: "원본 문자열",
            de: "Klartext-String"
        ),
        "toolbox.generateCipher": Entry(
            en: "Encrypt & Verify",
            zhHans: "生成密文并校验还原",
            zhHant: "產生密文並驗證還原結果",
            ja: "暗号化して復号検証",
            ko: "암호화 및 복호화 검증",
            de: "Verschlüsseln & prüfen"
        ),
        "toolbox.fillDecryptor": Entry(
            en: "Send to Decryptor",
            zhHans: "填入下方解密",
            zhHant: "填入下方解密",
            ja: "復号欄へ入力",
            ko: "복호화 칸에 채우기",
            de: "In Entschlüsseler übernehmen"
        ),
        "toolbox.stringDecryptTitle": Entry(
            en: "Manual String / Byte-Array Decryption (All 7 Languages)",
            zhHans: "加密代码片段 / 字节数组手动解密（支持 7 种语言）",
            zhHant: "手動解密程式碼片段或位元組陣列（支援 7 種程式語言）",
            ja: "暗号化スニペット・バイト配列の手動復号（7 言語対応）",
            ko: "암호화 스니펫 / 바이트 배열 수동 복호화 (7개 언어)",
            de: "Manuelle String- / Byte-Array-Entschlüsselung (7 Sprachen)"
        ),
        "toolbox.decryptSnippetLabel": Entry(
            en: "Encrypted Snippet / Bytes",
            zhHans: "密文片段 / 字节数组",
            zhHant: "密文片段 / 位元組陣列",
            ja: "暗号化コード / バイト列",
            ko: "암호화 스니펫 / 바이트",
            de: "Verschlüsselter Snippet / Bytes"
        ),
        "toolbox.decryptSnippetPlaceholder": Entry(
            en: "Paste any generated Swift/ObjC/C++/Dart/JS/C#/Lua snippet or comma-separated bytes (0x.. or decimal)...",
            zhHans: "粘贴任意 7 语言加密代码片段，或逗号分隔的十六进制/十进制字节数组（如 0x1A, 0x2B）...",
            zhHant: "貼上任一支援語言的加密程式碼片段，或以逗號分隔的十六進位或十進位位元組陣列（例如 0x1A, 0x2B）…",
            ja: "生成された 7 言語スニペットまたはカンマ区切りのバイト列（0x.. / 10 進数）を貼り付け...",
            ko: "생성된 7개 언어 스니펫 또는 쉼표로 구분된 바이트 배열(0x.. 또는 10진수)을 붙여넣으세요...",
            de: "Generierten 7-Sprachen-Snippet oder kommagetrennte Bytes (0x.. oder dezimal) einfügen..."
        ),
        "toolbox.xorKeyLabel": Entry(
            en: "XOR Key (Hex / Dec)",
            zhHans: "XOR 密钥（十六进制 / 十进制）",
            zhHant: "XOR 金鑰（十六進位 / 十進位）",
            ja: "XOR キー（16 進 / 10 進）",
            ko: "XOR 키 (16진수 / 10진수)",
            de: "XOR-Schlüssel (Hex / Dez)"
        ),
        "toolbox.xorKeyPlaceholder": Entry(
            en: "e.g. 0x7A or 122 (0–255)",
            zhHans: "例如 0x7A 或 122（范围 0–255）",
            zhHant: "例如 0x7A 或 122（範圍 0–255）",
            ja: "例: 0x7A または 122（0–255）",
            ko: "예: 0x7A 또는 122 (0–255)",
            de: "z. B. 0x7A oder 122 (0–255)"
        ),
        "toolbox.decryptStringBtn": Entry(
            en: "Decrypt String",
            zhHans: "解密还原明文",
            zhHant: "解密並還原明文",
            ja: "文字列を復号",
            ko: "문자열 복호화",
            de: "String entschlüsseln"
        ),
        "toolbox.decryptedResultLabel": Entry(
            en: "Decrypted Plaintext",
            zhHans: "还原明文",
            zhHant: "還原的明文",
            ja: "復号結果",
            ko: "복호화된 평문",
            de: "Entschlüsselter Klartext"
        ),
        "toolbox.invalidXorKey": Entry(
            en: "Invalid XOR key. Enter a hex value (0x00–0xFF) or decimal integer (0–255).",
            zhHans: "XOR 密钥无效，请输入 0x00–0xFF 十六进制或 0–255 十进制整数。",
            zhHant: "XOR 金鑰無效，請輸入 0x00–0xFF 的十六進位值或 0–255 的十進位整數。",
            ja: "XOR キーが無効です。16 進数（0x00–0xFF）または 10 進数（0–255）を入力してください。",
            ko: "유효하지 않은 XOR 키입니다. 16진수(0x00–0xFF) 또는 10진수(0–255)를 입력하세요.",
            de: "Ungültiger XOR-Schlüssel. Bitte Hex-Wert (0x00–0xFF) oder Ganzzahl (0–255) eingeben."
        ),
        "toolbox.junkGeneratorTitle": Entry(
            en: "Standalone Obfuscation Source File Generator",
            zhHans: "独立混淆代码文件生成器",
            zhHant: "獨立混淆程式碼檔案產生器",
            ja: "独立ダミーコードファイル生成",
            ko: "독립 난독화 소스 파일 생성기",
            de: "Eigenständiger Dummy-Quellcode-Generator"
        ),
        "toolbox.outputDir": Entry(
            en: "Output Directory",
            zhHans: "输出目录",
            zhHant: "輸出目錄",
            ja: "出力フォルダ",
            ko: "출력 폴더",
            de: "Ausgabeverzeichnis"
        ),
        "toolbox.junkParams": Entry(
            en: "Language, Count & Prefix",
            zhHans: "语言、数量与类前缀",
            zhHant: "程式語言、數量與類別前綴",
            ja: "言語・ファイル数・接頭辞",
            ko: "언어·파일 수·접두사",
            de: "Sprache, Anzahl & Präfix"
        ),
        "toolbox.fileCount": Entry(
            en: "Files",
            zhHans: "文件数",
            zhHant: "檔案數",
            ja: "ファイル数",
            ko: "파일 수",
            de: "Dateien"
        ),
        "toolbox.generateFiles": Entry(
            en: "Generate Files",
            zhHans: "生成文件",
            zhHant: "產生檔案",
            ja: "ファイルを生成",
            ko: "파일 생성",
            de: "Dateien erzeugen"
        ),
        "toolbox.keywords": Entry(
            en: "Keywords (comma-separated)",
            zhHans: "敏感词列表（逗号分隔）",
            zhHant: "敏感詞清單（以逗號分隔）",
            ja: "キーワード（カンマ区切り）",
            ko: "민감 키워드(쉼표 구분)",
            de: "Schlüsselwörter (kommagetrennt)"
        ),
        "toolbox.replaceWith": Entry(
            en: "Sanitize Replacement",
            zhHans: "脱敏替换为",
            zhHant: "替換文字",
            ja: "置換後の文字列",
            ko: "치환할 문자열",
            de: "Ersetzen durch"
        ),
        "toolbox.replacePlaceholder": Entry(
            en: "Optional replacement text for batch sanitize",
            zhHans: "可选：填写后可一键批量替换命中词",
            zhHant: "選填，填寫後可批次取代符合的詞彙",
            ja: "任意：一括置換する文字列を入力",
            ko: "선택: 일괄 치환할 텍스트 입력",
            de: "Optionaler Ersatztext für Stapelbereinigung"
        ),
        "toolbox.sanitizeReplace": Entry(
            en: "Scan & Replace",
            zhHans: "扫描并批量脱敏",
            zhHant: "掃描並批次遮蔽敏感詞",
            ja: "スキャンして置換",
            ko: "스캔 및 일괄 치환",
            de: "Scannen & ersetzen"
        ),
        "toolbox.imageBatchTitle": Entry(
            en: "Batch Image Resize, Color Tint & Format Conversion",
            zhHans: "图片批量缩放、改色与格式转换",
            zhHant: "批次縮放圖片、調整色彩與轉換格式",
            ja: "画像一括リサイズ・色調調整・形式変換",
            ko: "이미지 일괄 크기 조절·색상 보정·포맷 변환",
            de: "Stapel-Bildskalierung, Farbtönung & Formatkonvertierung"
        ),
        "toolbox.inputPath": Entry(
            en: "Input Image Folder",
            zhHans: "输入图片目录",
            zhHant: "來源圖片目錄",
            ja: "入力画像フォルダ",
            ko: "입력 이미지 폴더",
            de: "Eingabe-Bildordner"
        ),
        "toolbox.imageParams": Entry(
            en: "Scale, Tint & Format",
            zhHans: "缩放比例、着色与格式",
            zhHant: "縮放比例、著色與格式",
            ja: "倍率・色調・出力形式",
            ko: "배율·색조·출력 포맷",
            de: "Skalierung, Tönung & Format"
        ),
        "toolbox.processImages": Entry(
            en: "Process Images",
            zhHans: "开始批处理",
            zhHant: "開始批次處理",
            ja: "一括処理を実行",
            ko: "일괄 처리 실행",
            de: "Bilder verarbeiten"
        ),
        "toolbox.fileCryptoTitle": Entry(
            en: "Offline Asset AES-256-GCM File Encrypt / Decrypt",
            zhHans: "独立离线资源文件 AES-256-GCM 加解密",
            zhHant: "離線資源檔案 AES-256-GCM 加解密",
            ja: "オフラインリソース AES-256-GCM ファイル暗号化・復号",
            ko: "오프라인 리소스 AES-256-GCM 파일 암·복호화",
            de: "Offline-Datei AES-256-GCM Ver-/Entschlüsselung"
        ),
        "toolbox.inputFile": Entry(
            en: "Input File",
            zhHans: "输入文件",
            zhHant: "輸入檔案",
            ja: "入力ファイル",
            ko: "입력 파일",
            de: "Eingabedatei"
        ),
        "toolbox.outputFile": Entry(
            en: "Output File",
            zhHans: "输出文件",
            zhHant: "輸出檔案",
            ja: "出力ファイル",
            ko: "출력 파일",
            de: "Ausgabedatei"
        ),
        "toolbox.passphrase": Entry(
            en: "Passphrase / Seed",
            zhHans: "加密口令 / Seed",
            zhHant: "加密密碼 / 種子",
            ja: "パスフレーズ / Seed",
            ko: "암호 / Seed",
            de: "Passphrase / Seed"
        ),
        "toolbox.passphrasePlaceholder": Entry(
            en: "Enter passphrase for AES-256-GCM key derivation",
            zhHans: "输入口令（自动派生 256 位 AES-GCM 密钥）",
            zhHant: "輸入密碼（自動衍生 256 位元 AES-GCM 金鑰）",
            ja: "AES-256-GCM 鍵導出用のパスフレーズを入力",
            ko: "AES-256-GCM 키 파생용 암호 입력",
            de: "Passphrase zur AES-256-GCM-Schlüsselableitung eingeben"
        ),
        "toolbox.encryptBtn": Entry(
            en: "Encrypt File",
            zhHans: "加密文件",
            zhHant: "加密檔案",
            ja: "ファイルを暗号化",
            ko: "파일 암호화",
            de: "Datei verschlüsseln"
        ),
        "toolbox.decryptBtn": Entry(
            en: "Decrypt File",
            zhHans: "解密文件",
            zhHant: "解密檔案",
            ja: "ファイルを復号",
            ko: "파일 복호화",
            de: "Datei entschlüsseln"
        ),
        "toolbox.encryptSuccess": Entry(
            en: "Encrypted successfully (OWGCM1 AES-256-GCM).",
            zhHans: "文件加密成功（OWGCM1 AES-256-GCM）。",
            zhHant: "檔案加密成功（OWGCM1 AES-256-GCM）。",
            ja: "ファイルの暗号化に成功しました（OWGCM1 AES-256-GCM）。",
            ko: "파일 암호화 성공 (OWGCM1 AES-256-GCM).",
            de: "Datei erfolgreich verschlüsselt (OWGCM1 AES-256-GCM)."
        ),
        "toolbox.decryptSuccess": Entry(
            en: "Decrypted and verified GCM authentication tag.",
            zhHans: "文件解密成功，AES-GCM 认证标签校验通过。",
            zhHant: "檔案解密成功，已通過 AES-GCM 驗證標籤檢查。",
            ja: "復号に成功し、GCM 認証タグを検証しました。",
            ko: "복호화 성공 및 GCM 인증 태그 검증 완료.",
            de: "Erfolgreich entschlüsselt und GCM-Tag verifiziert."
        ),

        // MARK: - Standalone Independent Module Actions
        "drop.quickModulesHint": Entry(
            en: "Or open any module directly — each module works independently:",
            zhHans: "各功能模块均可独立使用，无需按顺序执行：",
            zhHant: "各項功能皆可獨立使用，可依需求選擇。",
            ja: "各モジュールは順番不要で単独利用できます：",
            ko: "모든 모듈은 순서와 관계없이 독립적으로 사용할 수 있습니다:",
            de: "Alle Module sind unabhängig voneinander direkt nutzbar:"
        ),
        "review.chooseTarget": Entry(
            en: "Choose Project / IPA...",
            zhHans: "选择工程 / IPA...",
            zhHant: "選擇專案 / IPA…",
            ja: "プロジェクト / IPA を選択...",
            ko: "프로젝트 / IPA 선택...",
            de: "Projekt / IPA wählen..."
        ),
        "review.chooseAndScan": Entry(
            en: "Choose Project / IPA & Scan...",
            zhHans: "选择工程或 IPA 并扫描...",
            zhHant: "選擇專案或 IPA 並掃描…",
            ja: "選択してスキャン...",
            ko: "프로젝트 / IPA 선택 후 스캔...",
            de: "Projekt / IPA wählen & scannen..."
        ),
        "exec.chooseSourceDir": Entry(
            en: "Choose Source Project...",
            zhHans: "选择源码工程...",
            zhHant: "選擇原始碼專案…",
            ja: "ソースプロジェクトを選択...",
            ko: "소스 프로젝트 선택...",
            de: "Quellprojekt wählen..."
        ),
        "audit.scanPrivacyOnly": Entry(en: "Privacy only", zhHans: "只检查隐私", zhHant: "只檢查隱私權", ja: "プライバシーのみ", ko: "개인정보만 검사", de: "Nur Datenschutz"),
        "audit.sym.mappingJSONOpt": Entry(en: "Name map (optional)", zhHans: "名称对照表（可选）", zhHant: "名稱對照表（選填）", ja: "名前対応表（任意）", ko: "이름 매핑 (선택)", de: "Namensliste (optional)"),
        "audit.sym.noProfile": Entry(en: "Only JSON or dSYM", zhHans: "仅使用 JSON 或 dSYM", zhHant: "僅使用 JSON 或 dSYM", ja: "JSON または dSYM のみ", ko: "JSON 또는 dSYM만 사용", de: "Nur JSON oder dSYM")
    ]
}

// MARK: - Localized Display Helpers for Domain Enums (preserving rawValue for SQLite / JSON)

public extension ProjectKind {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.iosNative, .english): return "iOS Native (Swift/ObjC)"
        case (.iosNative, .simplifiedChinese): return "iOS 原生（Swift/ObjC）"
        case (.iosNative, .traditionalChinese): return "iOS 原生（Swift/ObjC）"
        case (.iosNative, .japanese): return "iOS ネイティブ (Swift/ObjC)"
        case (.iosNative, .korean): return "iOS 네이티브 (Swift/ObjC)"
        case (.iosNative, .german): return "iOS Nativ (Swift/ObjC)"
        case (.flutter, _): return "Flutter (Dart)"
        case (.uniapp, _): return "Uni-app / H5"
        case (.unity, _): return "Unity (C#)"
        case (.cocos, _): return "Cocos (Lua/JS)"
        case (.reactNative, _): return "React Native"
        case (.ipaOnly, .english): return "Compiled IPA"
        case (.ipaOnly, .simplifiedChinese): return "成品 IPA"
        case (.ipaOnly, .traditionalChinese): return "已封裝的 IPA"
        case (.ipaOnly, .japanese): return "ビルド済み IPA"
        case (.ipaOnly, .korean): return "완성 IPA"
        case (.ipaOnly, .german): return "Kompilierte IPA"
        }
    }
}

public extension ObfuscationChannel {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.source, .english): return "Source Code Project"
        case (.source, .simplifiedChinese): return "源码工程"
        case (.source, .traditionalChinese): return "原始碼專案"
        case (.source, .japanese): return "ソースコード工程"
        case (.source, .korean): return "소스 코드 프로젝트"
        case (.source, .german): return "Quellcode-Projekt"
        case (.ipa, .english): return "Compiled IPA Package"
        case (.ipa, .simplifiedChinese): return "成品 IPA 安装包"
        case (.ipa, .traditionalChinese): return "IPA 安裝套件"
        case (.ipa, .japanese): return "ビルド済み IPA"
        case (.ipa, .korean): return "완성 IPA 패키지"
        case (.ipa, .german): return "Kompilierte IPA"
        }
    }
}

public extension WorkspaceMode {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.clone, .english): return "Copy to New Folder (Safe, Keeps Original)"
        case (.clone, .simplifiedChinese): return "仅修改副本"
        case (.clone, .traditionalChinese): return "僅修改副本"
        case (.clone, .japanese): return "新規フォルダへ複製（安全・元を維持）"
        case (.clone, .korean): return "새 폴더로 복제 (안전, 원본 유지)"
        case (.clone, .german): return "In neuen Ordner kopieren (Sicher)"
        case (.inplaceWithSnapshot, .english): return "Edit Original (Auto Backup & Rollback)"
        case (.inplaceWithSnapshot, .simplifiedChinese): return "备份后修改原工程"
        case (.inplaceWithSnapshot, .traditionalChinese): return "備份後修改原始專案"
        case (.inplaceWithSnapshot, .japanese): return "元を直接変更（自動バックアップ付）"
        case (.inplaceWithSnapshot, .korean): return "원본 직접 수정 (자동 백업·복원)"
        case (.inplaceWithSnapshot, .german): return "Original bearbeiten (mit Auto-Backup)"
        }
    }
}

public extension ComplianceTier {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.appstoreCompliant, .english): return "App Store restrictions"
        case (.appstoreCompliant, .simplifiedChinese): return "App Store 模式（禁用私有接口）"
        case (.appstoreCompliant, .traditionalChinese): return "App Store 模式（停用私有 API）"
        case (.appstoreCompliant, .japanese): return "App Store モード"
        case (.appstoreCompliant, .korean): return "App Store 모드"
        case (.appstoreCompliant, .german): return "App-Store-Modus"
        case (.enterpriseHardened, .english): return "Enterprise Max (Anti-Debug / Anti-Hook)"
        case (.enterpriseHardened, .simplifiedChinese): return "企业模式"
        case (.enterpriseHardened, .traditionalChinese): return "企業模式"
        case (.enterpriseHardened, .japanese): return "エンタープライズ強化（反デバッグ付）"
        case (.enterpriseHardened, .korean): return "엔터프라이즈 극한 보호 (안티디버깅)"
        case (.enterpriseHardened, .german): return "Enterprise Maximal (Anti-Debug)"
        }
    }
}

public extension RuntimeProtectionMode {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.polymorphicInline, .english): return "Inline in Source (Unique per Build, Recommended)"
        case (.polymorphicInline, .simplifiedChinese): return "内嵌在源码中"
        case (.polymorphicInline, .traditionalChinese): return "內嵌於原始碼中"
        case (.polymorphicInline, .japanese): return "ソースへ直接生成（毎回固有・推奨）"
        case (.polymorphicInline, .korean): return "소스 내장 (매번 고유 생성, 권장)"
        case (.polymorphicInline, .german): return "Direkt im Quellcode (Empfohlen)"
        case (.standaloneSDK, .english): return "Standalone Framework (.xcframework)"
        case (.standaloneSDK, .simplifiedChinese): return "生成独立框架 (.xcframework)"
        case (.standaloneSDK, .traditionalChinese): return "產生獨立框架 (.xcframework)"
        case (.standaloneSDK, .japanese): return "独立フレームワーク (.xcframework)"
        case (.standaloneSDK, .korean): return "독립 프레임워크 (.xcframework)"
        case (.standaloneSDK, .german): return "Eigenständiges Framework (.xcframework)"
        }
    }
}

public extension ImageMutationMode {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.containerMetadata, .english): return "Lossless Header Tweak (Same Visual Quality)"
        case (.containerMetadata, .simplifiedChinese): return "修改图片元数据"
        case (.containerMetadata, .traditionalChinese): return "修改圖片中繼資料"
        case (.containerMetadata, .japanese): return "無劣化ヘッダ変更（画質維持・推奨）"
        case (.containerMetadata, .korean): return "무손실 헤더 변경 (화질 유지, 권장)"
        case (.containerMetadata, .german): return "Verlustfreie Header-Änderung (Empfohlen)"
        case (.lsbWatermark, .english): return "Embed Hidden Watermark (LSB)"
        case (.lsbWatermark, .simplifiedChinese): return "嵌入水印"
        case (.lsbWatermark, .traditionalChinese): return "嵌入浮水印"
        case (.lsbWatermark, .japanese): return "隠し透かしを埋め込み (LSB)"
        case (.lsbWatermark, .korean): return "숨김 워터마크 삽입 (LSB)"
        case (.lsbWatermark, .german): return "Verstecktes Wasserzeichen (LSB)"
        case (.pixelPerturbation, .english): return "Subtle Pixel Tweak (Changes Visual Hash)"
        case (.pixelPerturbation, .simplifiedChinese): return "微调像素"
        case (.pixelPerturbation, .traditionalChinese): return "微調像素"
        case (.pixelPerturbation, .japanese): return "画素を微調整（視覚ハッシュ変更）"
        case (.pixelPerturbation, .korean): return "미세 픽셀 조정 (시각 해시 변경)"
        case (.pixelPerturbation, .german): return "Feine Pixel-Anpassung (Visueller Hash)"
        }
    }
}

public extension NamingStrategy {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.naturalVocabulary, .english): return "Natural Vocabulary"
        case (.naturalVocabulary, .simplifiedChinese): return "自然业务词库"
        case (.naturalVocabulary, .traditionalChinese): return "自然用語詞庫"
        case (.naturalVocabulary, .japanese): return "自然語彙"
        case (.naturalVocabulary, .korean): return "자연 어휘"
        case (.naturalVocabulary, .german): return "Natürlicher Wortschatz"
        case (.equalLengthRandom, .english): return "Equal-Length Random"
        case (.equalLengthRandom, .simplifiedChinese): return "等长随机标识符"
        case (.equalLengthRandom, .traditionalChinese): return "等長隨機識別碼"
        case (.equalLengthRandom, .japanese): return "等長ランダム"
        case (.equalLengthRandom, .korean): return "동일 길이 무작위"
        case (.equalLengthRandom, .german): return "Gleichlang zufällig"
        case (.prefixSuffix, .english): return "Custom Prefix / Suffix"
        case (.prefixSuffix, .simplifiedChinese): return "自定义前缀/后缀"
        case (.prefixSuffix, .traditionalChinese): return "自訂前綴與後綴"
        case (.prefixSuffix, .japanese): return "カスタム接頭辞/接尾辞"
        case (.prefixSuffix, .korean): return "사용자 지정 접두/접미사"
        case (.prefixSuffix, .german): return "Präfix / Suffix"
        case (.customPack, .english): return "Custom Vocab Pack"
        case (.customPack, .simplifiedChinese): return "自定义词库包"
        case (.customPack, .traditionalChinese): return "自訂詞庫套件"
        case (.customPack, .japanese): return "カスタム語彙パック"
        case (.customPack, .korean): return "사용자 지정 어휘 팩"
        case (.customPack, .german): return "Eigenes Wortschatz-Paket"
        }
    }
}

public extension SigningMode {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.automatic, .english): return "Automatic (Fallback Unsigned)"
        case (.automatic, .simplifiedChinese): return "自动签名，失败时导出未签名包"
        case (.automatic, .traditionalChinese): return "自動簽署，失敗時匯出未簽署的套件"
        case (.automatic, .japanese): return "自動署名 (フォールバック付)"
        case (.automatic, .korean): return "자동 서명 (대체 지원)"
        case (.automatic, .german): return "Automatisch (Fallback)"
        case (.adHoc, .english): return "Ad-Hoc Sign ('-')"
        case (.adHoc, .simplifiedChinese): return "临时签名"
        case (.adHoc, .traditionalChinese): return "臨時簽署"
        case (.adHoc, .japanese): return "アドホック署名 ('-')"
        case (.adHoc, .korean): return "임시 서명 (Ad-Hoc '-')"
        case (.adHoc, .german): return "Ad-Hoc-Signatur ('-')"
        case (.unsigned, .english): return "Unsigned Package"
        case (.unsigned, .simplifiedChinese): return "不签名"
        case (.unsigned, .traditionalChinese): return "不簽署"
        case (.unsigned, .japanese): return "未署名パッケージ"
        case (.unsigned, .korean): return "미서명 패키지"
        case (.unsigned, .german): return "Unsigniertes Paket"
        }
    }
}

public extension GateKind {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.assetCatalog, .english): return "Check 1: Image Assets Integrity (Assets.car)"
        case (.assetCatalog, .simplifiedChinese): return "图片资源"
        case (.assetCatalog, .traditionalChinese): return "圖片資源"
        case (.assetCatalog, .japanese): return "検査 1：画像アセット整合性 (Assets.car)"
        case (.assetCatalog, .korean): return "검사 1: 이미지 에셋 무결성 (Assets.car)"
        case (.assetCatalog, .german): return "Prüfung 1: Bild-Assets (Assets.car)"
        case (.interfaceBuilder, .english): return "Check 2: UI Connections (XIB / Storyboard)"
        case (.interfaceBuilder, .simplifiedChinese): return "界面与代码连接"
        case (.interfaceBuilder, .traditionalChinese): return "介面與程式碼連結"
        case (.interfaceBuilder, .japanese): return "検査 2：画面接続整合性 (XIB / Storyboard)"
        case (.interfaceBuilder, .korean): return "검사 2: 화면 연결 무결성 (XIB / Storyboard)"
        case (.interfaceBuilder, .german): return "Prüfung 2: UI-Verbindungen (XIB / Storyboard)"
        case (.projectAndPlist, .english): return "Check 3: Project & Config Format (pbxproj / Info.plist)"
        case (.projectAndPlist, .simplifiedChinese): return "工程与配置文件"
        case (.projectAndPlist, .traditionalChinese): return "專案與設定檔"
        case (.projectAndPlist, .japanese): return "検査 3：プロジェクト・Plist 形式"
        case (.projectAndPlist, .korean): return "검사 3: 프로젝트 및 Plist 형식"
        case (.projectAndPlist, .german): return "Prüfung 3: Projekt- & Plist-Format"
        case (.packageAndSignature, .english): return "Check 4: Package Structure & Code Signing"
        case (.packageAndSignature, .simplifiedChinese): return "安装包结构与签名"
        case (.packageAndSignature, .traditionalChinese): return "安裝套件結構與簽章"
        case (.packageAndSignature, .japanese): return "検査 4：パッケージ構造と署名"
        case (.packageAndSignature, .korean): return "검사 4: 패키지 구조 및 서명"
        case (.packageAndSignature, .german): return "Prüfung 4: Paketstruktur & Signatur"
        }
    }
}

public extension GateStatus {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.passed, .english): return "Passed"
        case (.passed, .simplifiedChinese): return "通过"
        case (.passed, .traditionalChinese): return "通過"
        case (.passed, .japanese): return "合格"
        case (.passed, .korean): return "통과"
        case (.passed, .german): return "Bestanden"
        case (.failed, .english): return "Failed"
        case (.failed, .simplifiedChinese): return "失败"
        case (.failed, .traditionalChinese): return "失敗"
        case (.failed, .japanese): return "不合格"
        case (.failed, .korean): return "실패"
        case (.failed, .german): return "Fehlgeschlagen"
        case (.notApplicable, .english): return "N/A"
        case (.notApplicable, .simplifiedChinese): return "不适用"
        case (.notApplicable, .traditionalChinese): return "不適用"
        case (.notApplicable, .japanese): return "該当なし"
        case (.notApplicable, .korean): return "해당 없음"
        case (.notApplicable, .german): return "N/V"
        }
    }
}

public extension SignatureStatus {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.unsigned, .english): return "Unsigned"
        case (.unsigned, .simplifiedChinese): return "未签名"
        case (.unsigned, .traditionalChinese): return "未簽署"
        case (.unsigned, .japanese): return "未署名"
        case (.unsigned, .korean): return "미서명"
        case (.unsigned, .german): return "Unsigniert"
        case (.adHocSigned, .english): return "Ad-Hoc Signed"
        case (.adHocSigned, .simplifiedChinese): return "临时签名"
        case (.adHocSigned, .traditionalChinese): return "臨時簽署"
        case (.adHocSigned, .japanese): return "アドホック署名済み"
        case (.adHocSigned, .korean): return "임시 서명됨"
        case (.adHocSigned, .german): return "Ad-Hoc signiert"
        case (.certSigned, .english): return "Certificate Signed"
        case (.certSigned, .simplifiedChinese): return "证书签名"
        case (.certSigned, .traditionalChinese): return "憑證簽署"
        case (.certSigned, .japanese): return "証明書署名済み"
        case (.certSigned, .korean): return "인증서 서명됨"
        case (.certSigned, .german): return "Zertifikatssigniert"
        case (.invalid, .english): return "Invalid Signature"
        case (.invalid, .simplifiedChinese): return "签名无效"
        case (.invalid, .traditionalChinese): return "簽章無效"
        case (.invalid, .japanese): return "無効な署名"
        case (.invalid, .korean): return "유효하지 않은 서명"
        case (.invalid, .german): return "Ungültige Signatur"
        }
    }
}

public extension PrivacySeverity {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.critical, .english): return "Critical"
        case (.critical, .simplifiedChinese): return "高危"
        case (.critical, .traditionalChinese): return "高風險"
        case (.critical, .japanese): return "重大"
        case (.critical, .korean): return "심각"
        case (.critical, .german): return "Kritisch"
        case (.warning, .english): return "Warning"
        case (.warning, .simplifiedChinese): return "警告"
        case (.warning, .traditionalChinese): return "警告"
        case (.warning, .japanese): return "警告"
        case (.warning, .korean): return "경고"
        case (.warning, .german): return "Warnung"
        case (.info, .english): return "Info"
        case (.info, .simplifiedChinese): return "提示"
        case (.info, .traditionalChinese): return "提示"
        case (.info, .japanese): return "情報"
        case (.info, .korean): return "정보"
        case (.info, .german): return "Info"
        }
    }
}

public extension WhitelistScope {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.class, .english): return "Class"
        case (.class, .simplifiedChinese): return "类 / 结构体"
        case (.class, .traditionalChinese): return "類別 / 結構"
        case (.class, .japanese): return "クラス"
        case (.class, .korean): return "클래스"
        case (.class, .german): return "Klasse"
        case (.method, .english): return "Method"
        case (.method, .simplifiedChinese): return "方法 / 函数"
        case (.method, .traditionalChinese): return "方法 / 函式"
        case (.method, .japanese): return "メソッド"
        case (.method, .korean): return "메서드"
        case (.method, .german): return "Methode"
        case (.property, .english): return "Property"
        case (.property, .simplifiedChinese): return "属性"
        case (.property, .traditionalChinese): return "屬性"
        case (.property, .japanese): return "プロパティ"
        case (.property, .korean): return "프로퍼티"
        case (.property, .german): return "Eigenschaft"
        case (.file, .english): return "File"
        case (.file, .simplifiedChinese): return "文件"
        case (.file, .traditionalChinese): return "檔案"
        case (.file, .japanese): return "ファイル"
        case (.file, .korean): return "파일"
        case (.file, .german): return "Datei"
        case (.dir, .english): return "Directory"
        case (.dir, .simplifiedChinese): return "目录"
        case (.dir, .traditionalChinese): return "目錄"
        case (.dir, .japanese): return "ディレクトリ"
        case (.dir, .korean): return "디렉터리"
        case (.dir, .german): return "Verzeichnis"
        case (.string, .english): return "String"
        case (.string, .simplifiedChinese): return "字符串"
        case (.string, .traditionalChinese): return "字串"
        case (.string, .japanese): return "文字列"
        case (.string, .korean): return "문자열"
        case (.string, .german): return "Zeichenkette"
        case (.resource, .english): return "Resource"
        case (.resource, .simplifiedChinese): return "资源"
        case (.resource, .traditionalChinese): return "資源"
        case (.resource, .japanese): return "リソース"
        case (.resource, .korean): return "리소스"
        case (.resource, .german): return "Ressource"
        }
    }
}

public extension SymbolLanguage {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch self {
        case .objc: return "Objective-C"
        case .swift: return "Swift"
        case .cCpp: return "C / C++"
        case .dart: return "Dart"
        case .jsTs: return "JS / TS"
        case .csharp: return "C#"
        case .lua: return "Lua"
        }
    }
}

public extension SymbolKind {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.class, .english): return "Class"
        case (.class, .simplifiedChinese): return "类/结构体"
        case (.class, .traditionalChinese): return "類別 / 結構"
        case (.class, .japanese): return "クラス"
        case (.class, .korean): return "클래스"
        case (.class, .german): return "Klasse"
        case (.method, .english): return "Method"
        case (.method, .simplifiedChinese): return "方法"
        case (.method, .traditionalChinese): return "方法"
        case (.method, .japanese): return "メソッド"
        case (.method, .korean): return "메서드"
        case (.method, .german): return "Methode"
        case (.property, .english): return "Property"
        case (.property, .simplifiedChinese): return "属性"
        case (.property, .traditionalChinese): return "屬性"
        case (.property, .japanese): return "プロパティ"
        case (.property, .korean): return "프로퍼티"
        case (.property, .german): return "Eigenschaft"
        case (.protocol, .english): return "Protocol"
        case (.protocol, .simplifiedChinese): return "协议"
        case (.protocol, .traditionalChinese): return "協定"
        case (.protocol, .japanese): return "プロトコル"
        case (.protocol, .korean): return "프로토콜"
        case (.protocol, .german): return "Protokoll"
        case (.enum, .english): return "Enum"
        case (.enum, .simplifiedChinese): return "枚举"
        case (.enum, .traditionalChinese): return "列舉"
        case (.enum, .japanese): return "列挙型"
        case (.enum, .korean): return "열거형"
        case (.enum, .german): return "Enum"
        case (.localVar, .english): return "Local Var"
        case (.localVar, .simplifiedChinese): return "局部变量"
        case (.localVar, .traditionalChinese): return "區域變數"
        case (.localVar, .japanese): return "ローカル変数"
        case (.localVar, .korean): return "지역 변수"
        case (.localVar, .german): return "Lokale Var."
        case (.macro, .english): return "Macro"
        case (.macro, .simplifiedChinese): return "宏"
        case (.macro, .traditionalChinese): return "巨集"
        case (.macro, .japanese): return "マクロ"
        case (.macro, .korean): return "매크로"
        case (.macro, .german): return "Makro"
        }
    }
}

public extension ResourceKind {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.sourceFile, .english): return "Source"
        case (.sourceFile, .simplifiedChinese): return "源码"
        case (.sourceFile, .traditionalChinese): return "原始碼"
        case (.sourceFile, .japanese): return "ソース"
        case (.sourceFile, .korean): return "소스"
        case (.sourceFile, .german): return "Quellcode"
        case (.image, .english): return "Image"
        case (.image, .simplifiedChinese): return "图片"
        case (.image, .traditionalChinese): return "圖片"
        case (.image, .japanese): return "画像"
        case (.image, .korean): return "이미지"
        case (.image, .german): return "Bild"
        case (.xcasset, _): return "XCAssets"
        case (.xib, _): return "XIB"
        case (.storyboard, _): return "Storyboard"
        case (.sks, _): return "SpriteKit"
        case (.js, _): return "JavaScript"
        case (.dir, .english): return "Directory"
        case (.dir, .simplifiedChinese): return "目录"
        case (.dir, .traditionalChinese): return "目錄"
        case (.dir, .japanese): return "ディレクトリ"
        case (.dir, .korean): return "디렉터리"
        case (.dir, .german): return "Ordner"
        case (.plist, _): return "Plist"
        case (.strings, _): return "Strings"
        }
    }
}

public extension SymbolRiskFlag {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.objcBridged, .simplifiedChinese): return "OC/Swift混编"
        case (.objcBridged, .traditionalChinese): return "Objective-C / Swift 混合編譯"
        case (.objcBridged, .japanese): return "OC/Swift連携"
        case (.objcBridged, .korean): return "OC/Swift연동"
        case (.objcBridged, _): return "@objc Bridge"

        case (.kvcOrReflection, .simplifiedChinese): return "动态反射(慎改)"
        case (.kvcOrReflection, .traditionalChinese): return "動態反射（請謹慎更名）"
        case (.kvcOrReflection, .japanese): return "動的参照(注意)"
        case (.kvcOrReflection, .korean): return "동적참조(주의)"
        case (.kvcOrReflection, .german): return "KVC/Reflexion"
        case (.kvcOrReflection, .english): return "KVC/Reflect"

        case (.codableProperty, .simplifiedChinese): return "JSON模型"
        case (.codableProperty, .traditionalChinese): return "JSON 模型"
        case (.codableProperty, .japanese): return "JSONモデル"
        case (.codableProperty, .korean): return "JSON모델"
        case (.codableProperty, _): return "Codable"

        case (.plusLoadMethod, .simplifiedChinese): return "启动加载(+load)"
        case (.plusLoadMethod, .traditionalChinese): return "啟動時載入 (+load)"
        case (.plusLoadMethod, .japanese): return "起動時(+load)"
        case (.plusLoadMethod, .korean): return "시작시(+load)"
        case (.plusLoadMethod, _): return "+load"

        case (.ibOutletOrAction, .simplifiedChinese): return "界面连线"
        case (.ibOutletOrAction, .traditionalChinese): return "介面連線"
        case (.ibOutletOrAction, .japanese): return "UI接続"
        case (.ibOutletOrAction, .korean): return "UI연결"
        case (.ibOutletOrAction, _): return "IBOutlet"

        case (.systemAPI, .simplifiedChinese): return "系统接口"
        case (.systemAPI, .traditionalChinese): return "系統 API"
        case (.systemAPI, .japanese): return "システムAPI"
        case (.systemAPI, .korean): return "시스템API"
        case (.systemAPI, _): return "System API"

        case (.crossPlatformBridge, .simplifiedChinese): return "跨端通信"
        case (.crossPlatformBridge, .traditionalChinese): return "跨平台通訊"
        case (.crossPlatformBridge, .japanese): return "クロス通信"
        case (.crossPlatformBridge, .korean): return "브리지통신"
        case (.crossPlatformBridge, _): return "Bridge"

        case (.staticSDKPublicSymbol, .simplifiedChinese): return "第三方库"
        case (.staticSDKPublicSymbol, .traditionalChinese): return "第三方程式庫"
        case (.staticSDKPublicSymbol, .japanese): return "外部SDK"
        case (.staticSDKPublicSymbol, .korean): return "외부SDK"
        case (.staticSDKPublicSymbol, _): return "Static SDK"
        }
    }

    func localizedHelp(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.objcBridged, .simplifiedChinese):
            return "Objective-C 与 Swift 互通的名称，工具会自动双端同步改名。"
        case (.objcBridged, .traditionalChinese):
            return "Objective-C 與 Swift 共用的名稱。工作台會同步變更兩端的名稱。"
        case (.objcBridged, _):
            return "Bridged between Objective-C and Swift; renamed in sync across both sides."
        case (.kvcOrReflection, .simplifiedChinese):
            return "通过字符串动态反射或 KVC 访问，改名可能导致运行时崩溃，建议取消勾选跳过。"
        case (.kvcOrReflection, .traditionalChinese):
            return "透過字串反射或 KVC 存取，重新命名可能導致執行時當機。建議取消勾選以略過。"
        case (.kvcOrReflection, _):
            return "Accessed via KVC or string reflection; uncheck to skip if unsure."
        case (.codableProperty, .simplifiedChinese):
            return "Codable 数据模型字段，改名时会自动补齐 CodingKeys 以保持原 JSON 字段名不变。"
        case (.codableProperty, .traditionalChinese):
            return "重新命名 Codable 資料模型的欄位時，會自動補齊 CodingKeys，保留原有的 JSON 欄位名稱。"
        case (.codableProperty, _):
            return "Codable property; CodingKeys are synthesized automatically to preserve JSON keys."
        case (.plusLoadMethod, .simplifiedChinese):
            return "App 启动极早期执行的 +load 方法，建议保持原名不修改。"
        case (.plusLoadMethod, .traditionalChinese):
            return "+load 方法會在 App 啟動初期執行，建議保留原名。"
        case (.plusLoadMethod, _):
            return "Runs at binary load time (+load); recommended to keep unchanged."
        case (.ibOutletOrAction, .simplifiedChinese):
            return "与 Storyboard / XIB 关联的界面连线，改名时会同步更新界面文件。"
        case (.ibOutletOrAction, .traditionalChinese):
            return "與 Storyboard 或 XIB 相關聯的介面連線。重新命名時會同步更新介面檔案。"
        case (.ibOutletOrAction, _):
            return "Connected to XIB / Storyboard; interface files will be updated in sync."
        case (.systemAPI, .simplifiedChinese):
            return "与 Apple 系统框架同名，需保留原名避免编译或运行异常。"
        case (.systemAPI, .traditionalChinese):
            return "此名稱與 Apple 系統框架的名稱相同。請保留原名，以免編譯或執行時發生錯誤。"
        case (.systemAPI, _):
            return "Matches an Apple system API name; keep unchanged."
        case (.crossPlatformBridge, .simplifiedChinese):
            return "供 JS / Flutter / Unity / RN 调用的跨端通信接口，改名需确保双端一致或跳过。"
        case (.crossPlatformBridge, .traditionalChinese):
            return "供 JS、Flutter、Unity 或 RN 呼叫的跨平台通訊介面。重新命名時請確保兩端一致，或略過此項。"
        case (.crossPlatformBridge, _):
            return "Cross-platform bridge symbol (JS / Flutter / Unity / RN); review before renaming."
        case (.staticSDKPublicSymbol, .simplifiedChinese):
            return "来自外部第三方静态库的公开符号，建议保持原名。"
        case (.staticSDKPublicSymbol, .traditionalChinese):
            return "來自第三方靜態程式庫的公開符號，建議保留原名。"
        case (.staticSDKPublicSymbol, _):
            return "Public symbol from a 3rd-party static SDK; recommended to skip."
        }
    }
}

public extension PrivacyCategory {
    func localizedTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.residualPrefix, .english): return "Residual Prefix"
        case (.residualPrefix, .simplifiedChinese): return "旧前缀残留"
        case (.residualPrefix, .traditionalChinese): return "殘留的舊前綴"
        case (.residualPrefix, .japanese): return "旧接頭辞残存"
        case (.residualPrefix, .korean): return "구 접두사 잔류"
        case (.residualPrefix, .german): return "Altpräfix-Rest"
        case (.sensitiveKeyword, .english): return "Sensitive Keyword"
        case (.sensitiveKeyword, .simplifiedChinese): return "敏感关键词"
        case (.sensitiveKeyword, .traditionalChinese): return "敏感關鍵字"
        case (.sensitiveKeyword, .japanese): return "機密キーワード"
        case (.sensitiveKeyword, .korean): return "민감 키워드"
        case (.sensitiveKeyword, .german): return "Sensibles Schlüsselwort"
        case (.hardcodedSecret, .english): return "Hardcoded Secret"
        case (.hardcodedSecret, .simplifiedChinese): return "硬编码密钥"
        case (.hardcodedSecret, .traditionalChinese): return "寫死在程式碼中的金鑰"
        case (.hardcodedSecret, .japanese): return "ハードコード機密"
        case (.hardcodedSecret, .korean): return "하드코딩된 비밀키"
        case (.hardcodedSecret, .german): return "Hartcodiertes Geheimnis"
        case (.privateAPI, .english): return "Private API"
        case (.privateAPI, .simplifiedChinese): return "私有 API"
        case (.privateAPI, .traditionalChinese): return "私有 API"
        case (.privateAPI, .japanese): return "非公開 API"
        case (.privateAPI, .korean): return "비공개 API"
        case (.privateAPI, .german): return "Private API"
        case (.missingUsageDescription, .english): return "Usage Description"
        case (.missingUsageDescription, .simplifiedChinese): return "权限文案缺失"
        case (.missingUsageDescription, .traditionalChinese): return "缺少權限使用說明"
        case (.missingUsageDescription, .japanese): return "権限説明不足"
        case (.missingUsageDescription, .korean): return "권한 설명 누락"
        case (.missingUsageDescription, .german): return "Nutzungsbeschreibung"
        case (.missingPrivacyManifest, .english): return "Privacy Manifest"
        case (.missingPrivacyManifest, .simplifiedChinese): return "隐私清单声明"
        case (.missingPrivacyManifest, .traditionalChinese): return "隱私權清單宣告"
        case (.missingPrivacyManifest, .japanese): return "プライバシーマニフェスト"
        case (.missingPrivacyManifest, .korean): return "개인정보 매니페스트"
        case (.missingPrivacyManifest, .german): return "Datenschutz-Manifest"
        case (.thirdPartySDK, .english): return "3rd-Party SDK"
        case (.thirdPartySDK, .simplifiedChinese): return "第三方 SDK"
        case (.thirdPartySDK, .traditionalChinese): return "第三方 SDK"
        case (.thirdPartySDK, .japanese): return "サードパーティ SDK"
        case (.thirdPartySDK, .korean): return "서드파티 SDK"
        case (.thirdPartySDK, .german): return "Drittanbieter-SDK"
        }
    }
}
