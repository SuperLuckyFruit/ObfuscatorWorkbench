import XCTest
@testable import AuditAndReport
import ProfileStore
import WorkbenchModels

final class LocalizationAndReportTests: XCTestCase {
    func testSupportedLanguagesAndParsers() {
        XCTAssertEqual(AppLanguage.allCases.map(\.rawValue), ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de"])
        XCTAssertEqual(AppLanguage.parse("en"), .english)
        XCTAssertEqual(AppLanguage.parse("zh-CN"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.parse("简体中文"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.parse("ja-JP"), .japanese)
        XCTAssertEqual(AppLanguage.parse("ko"), .korean)
        XCTAssertEqual(AppLanguage.parse("Deutsch"), .german)
        XCTAssertNil(AppLanguage.parse("xx-unknown"))

        XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: ["zh-Hans-CN"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: ["ja-JP"]), .japanese)
        XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: ["ko-KR"]), .korean)
        XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: ["de-DE"]), .german)
        XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: ["fr-FR"]), .english)
    }

    func testChineseScriptsRegionsAndSavedLanguage() throws {
        for code in ["zh-Hant", "zh-Hant-TW", "zh-Hant-CN", "ZH_hAnt_hK", "zh-TW", "zh_HK", "zh-MO", "zh-Hant-MO"] {
            XCTAssertEqual(AppLanguage.parse(code), .traditionalChinese, code)
            XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: [code, "en"]), .traditionalChinese, code)
        }
        for code in ["zh", "zh_Hans", "zh-Hans-HK", "zh_Hans_TW", "zh-CN", "zh-SG"] {
            XCTAssertEqual(AppLanguage.parse(code), .simplifiedChinese, code)
            XCTAssertEqual(AppLanguage.detectSystemDefault(preferredLanguages: [code]), .simplifiedChinese, code)
        }
        XCTAssertNil(AppLanguage.parse("zh-unknown"))
        XCTAssertEqual(AppLanguage.parse(" 繁体中文 "), .traditionalChinese)
        XCTAssertEqual(AppLanguage.traditionalChinese.endonym, "繁體中文")
        for language in AppLanguage.allCases {
            XCTAssertEqual(AppLanguage.parse(language.endonym), language)
            let data = try JSONEncoder().encode(language)
            XCTAssertEqual(try JSONDecoder().decode(AppLanguage.self, from: data), language)
        }
    }

    func testTraditionalChineseCatalogAndSubstitutions() throws {
        let lang = AppLanguage.traditionalChinese
        XCTAssertEqual(L10n.tr("section.projectsAndProfiles", lang), "處理專案")
        XCTAssertEqual(L10n.tr("desk.appearance", lang), "外觀與語言")
        XCTAssertEqual(L10n.tr("env.title", lang), "環境管理")
        XCTAssertEqual(L10n.tr("direct.checkAccess", lang), "檢查帳號與 App")
        XCTAssertEqual(L10n.trf("env.missing", lang, "altool"), "缺少 altool")
        XCTAssertEqual(L10n.trf("report.summary.privacyCount", lang, 2, 3), "2 項高風險，3 項警告")
        XCTAssertEqual(VocabRole.noun.localizedTitle(in: lang), "核心名詞")
        XCTAssertTrue(SymbolRiskFlag.codableProperty.localizedHelp(in: lang).contains("欄位"))
        let placeholders = try NSRegularExpression(pattern: #"%(\d+\$)?[-\d.]*[hlz]*[@diusfox%]"#)
        func parameters(_ value: String) -> [String] {
            let text = value as NSString
            return placeholders.matches(in: value, range: NSRange(location: 0, length: text.length))
                .map { text.substring(with: $0.range) }
        }
        for key in L10n.allKeys {
            XCTAssertEqual(parameters(L10n.tr(key, lang)), parameters(L10n.tr(key, .simplifiedChinese)), key)
        }
    }

    func testAllL10nKeysNonEmptyAcrossSupportedLanguages() {
        XCTAssertGreaterThanOrEqual(L10n.allKeys.count, 100)
        for key in L10n.allKeys {
            for lang in AppLanguage.allCases {
                let value = L10n.tr(key, lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty translation for key=\(key) lang=\(lang.rawValue)")
                XCTAssertNotEqual(value, key, "Key fell back to raw key: \(key) in \(lang.rawValue)")
                XCTAssertFalse(value.contains("(AC-7)"), "Internal test ID leaked into UI copy for key=\(key) lang=\(lang.rawValue)")
            }
        }
    }

    func testAllDomainEnumsLocalizedAcrossSupportedLanguages() {
        for lang in AppLanguage.allCases {
            for v in ProjectKind.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in ObfuscationChannel.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in WorkspaceMode.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in ComplianceTier.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in RuntimeProtectionMode.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in ImageMutationMode.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in NamingStrategy.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in SigningMode.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in GateKind.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in GateStatus.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in SignatureStatus.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in PrivacySeverity.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in WhitelistScope.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in SymbolLanguage.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in SymbolKind.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in ResourceKind.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in SymbolRiskFlag.allCases {
                XCTAssertFalse(v.localizedTitle(in: lang).isEmpty)
                XCTAssertFalse(v.localizedHelp(in: lang).isEmpty)
            }
            for v in PrivacyCategory.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
            for v in VocabRole.allCases { XCTAssertFalse(v.localizedTitle(in: lang).isEmpty) }
        }
    }

    func testReportExporterLocalizedHTMLAndSymbolDiffCSV() throws {
        let metrics = DiffMetrics(
            fileDiffScore: 0.85,
            symbolDiffScore: 0.92,
            cfgDiffScore: 0.78,
            imageDiffScore: 1.0,
            overallDiffScore: 88.5,
            totalBaselineFiles: 10,
            changedFilesCount: 8,
            fileEntries: [
                FileDiffEntry(relativePath: "App/Main.swift", baselineSHA256: "aaa", targetSHA256: "bbb", changed: true, status: "modified")
            ],
            symbolEntries: [
                SymbolDiffEntry(symbolName: "HarborState", category: "swift_type", status: "removed", location: "HarborCore"),
                SymbolDiffEntry(symbolName: "ProfileSource", category: "swift_type", status: "added", location: "HarborCore"),
                SymbolDiffEntry(symbolName: "syncLedger", category: "objc_selector", status: "unchanged", location: "OrchardProbe")
            ],
            matchedSymbolsCount: 100,
            changedSymbolsCount: 92
        )
        let integrity = IntegrityGateResult(
            overallPassed: true,
            signatureStatus: .adHocSigned,
            gates: [
                GateCheckResult(gate: .packageAndSignature, status: .passed, summary: "Signed cleanly")
            ]
        )
        let report = AuditReport(
            id: "audit-l10n-test",
            baselinePath: "/tmp/base.ipa",
            targetPath: "/tmp/target.ipa",
            diffMetrics: metrics,
            residualRisks: [],
            integrityResult: integrity,
            privacyResult: PrivacyAuditResult(findings: [])
        )

        for lang in AppLanguage.allCases {
            let html = try ReportExporter.renderHTML(report: report, language: lang)
            XCTAssertTrue(html.contains(#"<html lang="\#(lang.htmlLangAttribute)">"#), "Missing html lang for \(lang.rawValue)")
            let expectedTitle = L10n.tr("report.title", lang).replacingOccurrences(of: "&", with: "&amp;")
            XCTAssertTrue(html.contains(expectedTitle), "Missing localized title for \(lang.rawValue)")
            XCTAssertTrue(html.contains(L10n.tr("report.symbolDiffHeading", lang)), "Missing symbol diff heading for \(lang.rawValue)")
            XCTAssertTrue(html.contains("HarborState"))
            XCTAssertTrue(html.contains("ProfileSource"))
            if lang == .traditionalChinese {
                XCTAssertTrue(html.contains(#"<html lang="zh-Hant">"#))
                XCTAssertTrue(html.contains("隱私權與合規檢查"))
                XCTAssertTrue(html.contains("安裝套件結構與簽章"))
                XCTAssertTrue(html.contains("臨時簽署"))
            }
            XCTAssertFalse(html.contains("{{"), "Unreplaced template placeholder in \(lang.rawValue)")
        }

        let csv = ReportExporter.renderCSV(report: report)
        XCTAssertTrue(csv.contains("symbol_diff,HarborState,removed,swift_type,HarborCore,changed"))
        XCTAssertTrue(csv.contains("file_diff,App/Main.swift,modified,aaa,bbb,changed"))
    }

    func testPrivacyScannerPlaybackOnlyAVAudioSessionNotFlaggedAsMicrophoneCritical() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("PrivacyPlayback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let swiftFile = tmpDir.appendingPathComponent("AudioPlayer.swift")
        try """
        import AVFoundation
        final class AudioPlayer {
            func start() {
                try? AVAudioSession.sharedInstance().setCategory(.ambient)
            }
        }
        """.write(to: swiftFile, atomically: true, encoding: .utf8)

        let infoPlist = tmpDir.appendingPathComponent("Info.plist")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.test.audio</string></dict></plist>
        """.write(to: infoPlist, atomically: true, encoding: .utf8)

        let result = try await AuditEngine().scanPrivacyAndCompliance(target: tmpDir, tier: .appstoreCompliant)
        XCTAssertFalse(result.findings.contains { $0.identifier == "NSMicrophoneUsageDescription" })

        // Now add AVAudioRecorder -> MUST flag missing NSMicrophoneUsageDescription
        let recFile = tmpDir.appendingPathComponent("Recorder.swift")
        try "import AVFoundation\nlet r: AVAudioRecorder? = nil\n".write(to: recFile, atomically: true, encoding: .utf8)
        let resultWithRec = try await AuditEngine().scanPrivacyAndCompliance(target: tmpDir, tier: .appstoreCompliant)
        XCTAssertTrue(resultWithRec.findings.contains { $0.identifier == "NSMicrophoneUsageDescription" && $0.severity == .critical })
    }

    func testNoSequentialStepNumberingInModuleNavigationAndGuides() {
        let keys = [
            "sidebar.workbench",
            "section.projectsAndProfiles",
            "section.symbolAndResourceReview",
            "section.executeAndBuild",
            "section.auditAndIntegrity",
            "section.ipaUpload",
            "pipeline.step1",
            "pipeline.step2",
            "pipeline.step3",
            "pipeline.step4",
            "pipeline.step5",
            "pipeline.goToReview",
            "pipeline.goToExecute",
            "pipeline.goToAudit",
            "pipeline.goToUpload",
            "exec.tab.source",
            "exec.tab.ipa",
            "exec.tab.build",
            "upload.card.package",
            "upload.card.auth",
            "guide.step1",
            "guide.step2",
            "guide.step3",
            "guide.step4",
            "guide.step5"
        ]
        let forbiddenPrefixes = [
            "1. ", "2. ", "3. ", "4. ", "5. ", "6. ",
            "Step 1", "Step 2", "Step 3", "Step 4", "Step 5",
            "第 1 步", "第 2 步", "第 3 步", "第 4 步", "第 5 步",
            "ステップ 1", "ステップ 2", "ステップ 3", "ステップ 4", "ステップ 5",
            "1단계", "2단계", "3단계", "4단계", "5단계",
            "Schritt 1", "Schritt 2", "Schritt 3", "Schritt 4", "Schritt 5",
            "下一步：", "Next: "
        ]
        let forbiddenExact = ["操作步骤", "Workflow Steps", "作業ステップ", "작업 단계", "Arbeitsschritte"]

        for key in keys {
            for lang in AppLanguage.allCases {
                let value = L10n.tr(key, lang)
                XCTAssertFalse(forbiddenExact.contains(value), "Sequential sidebar title found for \(key) in \(lang.rawValue): \(value)")
                for prefix in forbiddenPrefixes {
                    XCTAssertFalse(value.hasPrefix(prefix), "Sequential prefix '\(prefix)' found for \(key) in \(lang.rawValue): \(value)")
                }
            }
        }
    }
}
