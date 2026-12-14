import BinaryIPAPipeline
import Foundation
import ProjectAndAssetSync
import WorkbenchModels

enum IntegrityGateVerifier {
    static func verifyIntegrity(
        target targetInput: ResolvedAuditInput,
        baseline baselineInput: ResolvedAuditInput?
    ) throws -> IntegrityGateResult {
        let gate1 = verifyGate1AssetCatalog(target: targetInput, baseline: baselineInput)
        let gate2 = verifyGate2InterfaceBuilder(target: targetInput, baseline: baselineInput)
        let gate3 = verifyGate3ProjectAndPlist(target: targetInput)
        let (gate4, signatureStatus) = verifyGate4PackageAndSignature(target: targetInput)

        let gates = [gate1, gate2, gate3, gate4]
        let overallPassed = !gates.contains(where: { $0.status == .failed })
        return IntegrityGateResult(
            overallPassed: overallPassed,
            signatureStatus: signatureStatus,
            gates: gates
        )
    }

    // MARK: - Gate 1: Asset Catalog (.xcassets / Assets.car)

    private static func verifyGate1AssetCatalog(
        target: ResolvedAuditInput,
        baseline: ResolvedAuditInput?
    ) -> GateCheckResult {
        let targetCatalogs = findDirectories(under: target.rootURL, withExtension: "xcassets")
        let targetCars = findFiles(under: target.rootURL, named: "Assets.car")

        let baseCatalogs = baseline.map { findDirectories(under: $0.rootURL, withExtension: "xcassets") } ?? []
        let baseCars = baseline.map { findFiles(under: $0.rootURL, named: "Assets.car") } ?? []

        if targetCatalogs.isEmpty && targetCars.isEmpty && baseCatalogs.isEmpty && baseCars.isEmpty {
            return GateCheckResult(
                gate: .assetCatalog,
                status: .notApplicable,
                summary: "No .xcassets or Assets.car present in target or baseline."
            )
        }

        if targetCatalogs.isEmpty && targetCars.isEmpty && (!baseCatalogs.isEmpty || !baseCars.isEmpty) {
            return GateCheckResult(
                gate: .assetCatalog,
                status: .failed,
                summary: "Baseline contains asset catalog(s) that are missing from target.",
                failingArtifacts: (baseCatalogs + baseCars).map(\.lastPathComponent),
                details: ["Expected asset catalog(s) present in baseline were not found in target."]
            )
        }

        var errors: [String] = []
        var failing: [String] = []
        var totalRenditions = 0

        let tempOutRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("Gate1Actool-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempOutRoot) }
        try? FileManager.default.createDirectory(at: tempOutRoot, withIntermediateDirectories: true)

        var targetCatalogRenditionCounts: [String: Int] = [:]

        for (index, xcassetsURL) in targetCatalogs.enumerated() {
            let relName = DiffAndRiskAnalyzer.relativePath(of: xcassetsURL, from: target.rootURL)
            let manifestErrors = AssetCatalogSynchronizer.validateAssetCatalog(at: xcassetsURL)
            if !manifestErrors.isEmpty {
                failing.append(relName)
                errors.append(contentsOf: manifestErrors)
            }

            let orphanErrors = checkUnassignedFilesInAssetCatalog(at: xcassetsURL)
            if !orphanErrors.isEmpty {
                failing.append(relName)
                errors.append(contentsOf: orphanErrors)
            }

            let hasDeclaredAssets = assetCatalogHasMediaSets(at: xcassetsURL)
            let compileDir = tempOutRoot.appendingPathComponent("target-\(index)", isDirectory: true)
            try? FileManager.default.createDirectory(at: compileDir, withIntermediateDirectories: true)

            let compileResult = compileAssetCatalog(at: xcassetsURL, outputDir: compileDir)
            errors.append(contentsOf: compileResult.errors)
            if !compileResult.errors.isEmpty {
                failing.append(relName)
            }

            let carURL = compileDir.appendingPathComponent("Assets.car", isDirectory: false)
            if FileManager.default.fileExists(atPath: carURL.path) {
                switch inspectAssetsCar(at: carURL) {
                case let .success(renditions):
                    targetCatalogRenditionCounts[xcassetsURL.lastPathComponent] = renditions.count
                    totalRenditions += renditions.count
                    if hasDeclaredAssets && renditions.isEmpty {
                        failing.append(relName)
                        errors.append("assetutil --info reported 0 renditions for compiled \(relName)")
                    }
                case let .failure(err):
                    failing.append(relName)
                    errors.append(err.message)
                }
            } else if hasDeclaredAssets {
                failing.append(relName)
                errors.append("actool did not produce Assets.car for non-empty asset catalog \(relName)")
            }
        }

        for carURL in targetCars {
            let relName = DiffAndRiskAnalyzer.relativePath(of: carURL, from: target.rootURL)
            switch inspectAssetsCar(at: carURL) {
            case let .success(renditions):
                totalRenditions += renditions.count
                if renditions.isEmpty {
                    failing.append(relName)
                    errors.append("Assets.car at \(relName) contains 0 renditions")
                }
            case let .failure(err):
                failing.append(relName)
                errors.append(err.message)
            }
        }

        // Compare against baseline if supplied
        if !baseCatalogs.isEmpty || !baseCars.isEmpty {
            var baseTotalRenditions = 0
            for (index, baseCat) in baseCatalogs.enumerated() {
                let compileDir = tempOutRoot.appendingPathComponent("base-\(index)", isDirectory: true)
                try? FileManager.default.createDirectory(at: compileDir, withIntermediateDirectories: true)
                _ = compileAssetCatalog(at: baseCat, outputDir: compileDir)
                let carURL = compileDir.appendingPathComponent("Assets.car", isDirectory: false)
                if FileManager.default.fileExists(atPath: carURL.path),
                   case let .success(renditions) = inspectAssetsCar(at: carURL) {
                    baseTotalRenditions += renditions.count
                }
            }
            for baseCar in baseCars {
                if case let .success(renditions) = inspectAssetsCar(at: baseCar) {
                    baseTotalRenditions += renditions.count
                }
            }
            if totalRenditions < baseTotalRenditions {
                failing.append("Assets.car")
                errors.append("Asset rendition count dropped compared to baseline (\(totalRenditions) < \(baseTotalRenditions))")
            }
        }

        let uniqueFailing = uniqueOrdered(failing)
        let uniqueErrors = uniqueOrdered(errors)
        if uniqueErrors.isEmpty {
            return GateCheckResult(
                gate: .assetCatalog,
                status: .passed,
                summary: "Validated \(targetCatalogs.count) .xcassets and \(targetCars.count) Assets.car (\(totalRenditions) rendition(s))."
            )
        }
        return GateCheckResult(
            gate: .assetCatalog,
            status: .failed,
            summary: "Asset catalog validation failed with \(uniqueErrors.count) issue(s).",
            failingArtifacts: uniqueFailing,
            details: uniqueErrors
        )
    }

    private struct AssetUtilError: Error {
        let message: String
    }

    private static func compileAssetCatalog(at xcassetsURL: URL, outputDir: URL) -> (succeeded: Bool, errors: [String]) {
        let args = [
            "actool",
            "--output-format", "human-readable-text",
            "--notices", "--warnings",
            "--platform", "iphoneos",
            "--target-device", "iphone",
            "--minimum-deployment-target", "15.0",
            "--compile", outputDir.path,
            xcassetsURL.path
        ]
        do {
            let out = try AuditProcessRunner.run("/usr/bin/xcrun", arguments: args)
            let combined = out.stdout + "\n" + out.stderr
            var errs: [String] = []
            for line in combined.split(whereSeparator: \.isNewline) {
                let s = String(line)
                if s.contains("error:") || s.contains("does not exist") || s.contains("unassigned child") {
                    errs.append(s.trimmingCharacters(in: .whitespaces))
                }
            }
            if out.exitCode != 0 && errs.isEmpty {
                errs.append("xcrun actool exited with code \(out.exitCode) for \(xcassetsURL.lastPathComponent)")
            }
            return (out.exitCode == 0 && errs.isEmpty, errs)
        } catch {
            return (false, ["Failed to invoke xcrun actool: \(error.localizedDescription)"])
        }
    }

    private static func inspectAssetsCar(at carURL: URL) -> Result<[[String: Any]], AssetUtilError> {
        do {
            let out = try AuditProcessRunner.run("/usr/bin/assetutil", arguments: ["--info", carURL.path])
            guard out.exitCode == 0 else {
                return .failure(AssetUtilError(message: "assetutil --info failed (exit \(out.exitCode)) on \(carURL.lastPathComponent): \(out.stderr)"))
            }
            guard let data = out.stdout.data(using: .utf8),
                  let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return .failure(AssetUtilError(message: "Invalid JSON from assetutil --info on \(carURL.lastPathComponent)"))
            }
            let renditions = array.filter { $0["Name"] != nil || $0["RenditionName"] != nil }
            return .success(renditions)
        } catch {
            return .failure(AssetUtilError(message: "Failed to run assetutil on \(carURL.lastPathComponent): \(error.localizedDescription)"))
        }
    }

    private static func checkUnassignedFilesInAssetCatalog(at xcassetsURL: URL) -> [String] {
        let fm = FileManager.default
        let setExts: Set<String> = ["imageset", "dataset"]
        guard let enumerator = fm.enumerator(at: xcassetsURL, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var errors: [String] = []
        while let dirURL = enumerator.nextObject() as? URL {
            let ext = dirURL.pathExtension.lowercased()
            guard setExts.contains(ext) else { continue }
            enumerator.skipDescendants()

            let contentsURL = dirURL.appendingPathComponent("Contents.json", isDirectory: false)
            guard let data = try? Data(contentsOf: contentsURL),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            var declaredFiles = Set<String>()
            for key in ["images", "data"] {
                if let entries = dict[key] as? [[String: Any]] {
                    for entry in entries {
                        if let fn = entry["filename"] as? String, !fn.isEmpty {
                            declaredFiles.insert(fn)
                        }
                    }
                }
            }
            if let children = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for child in children where child.lastPathComponent != "Contents.json" {
                    let vals = try? child.resourceValues(forKeys: [.isRegularFileKey])
                    if vals?.isRegularFile == true && !declaredFiles.contains(child.lastPathComponent) {
                        errors.append("Unassigned file '\(child.lastPathComponent)' in \(dirURL.lastPathComponent) is not declared in Contents.json")
                    }
                }
            }
        }
        return errors
    }

    private static func assetCatalogHasMediaSets(at xcassetsURL: URL) -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: xcassetsURL, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return false
        }
        while let url = enumerator.nextObject() as? URL {
            let ext = url.pathExtension.lowercased()
            if ext == "imageset" || ext == "dataset" {
                let contentsURL = url.appendingPathComponent("Contents.json", isDirectory: false)
                if let data = try? Data(contentsOf: contentsURL),
                   let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    for key in ["images", "data"] {
                        if let items = dict[key] as? [[String: Any]],
                           items.contains(where: { ($0["filename"] as? String)?.isEmpty == false }) {
                            return true
                        }
                    }
                }
            }
        }
        return false
    }

    // MARK: - Gate 2: Interface Builder (.xib / .storyboard / .nib / .storyboardc)

    private static func verifyGate2InterfaceBuilder(
        target: ResolvedAuditInput,
        baseline: ResolvedAuditInput?
    ) -> GateCheckResult {
        let targetSourceIB = findFiles(under: target.rootURL, withExtensions: ["xib", "storyboard"])
        let targetCompiledNIBs = findFiles(under: target.rootURL, withExtensions: ["nib"])

        let baseSourceIB = baseline.map { findFiles(under: $0.rootURL, withExtensions: ["xib", "storyboard"]) } ?? []
        let baseCompiledNIBs = baseline.map { findFiles(under: $0.rootURL, withExtensions: ["nib"]) } ?? []

        if targetSourceIB.isEmpty && targetCompiledNIBs.isEmpty && baseSourceIB.isEmpty && baseCompiledNIBs.isEmpty {
            return GateCheckResult(
                gate: .interfaceBuilder,
                status: .notApplicable,
                summary: "No .xib, .storyboard, .nib, or .storyboardc files present in target or baseline."
            )
        }

        var errors: [String] = []
        var failing: [String] = []

        let tempOutRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("Gate2Ibtool-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempOutRoot) }
        try? FileManager.default.createDirectory(at: tempOutRoot, withIntermediateDirectories: true)

        var totalSourceConnections = 0
        for (idx, ibURL) in targetSourceIB.enumerated() {
            let rel = DiffAndRiskAnalyzer.relativePath(of: ibURL, from: target.rootURL)

            // 1. DOM referential integrity check (standalone dangling destination/outlet/segue check)
            let xmlErrors = InterfaceBuilderSynchronizer.validateInterfaceBuilderXML(at: ibURL)
            if !xmlErrors.isEmpty {
                failing.append(rel)
                errors.append(contentsOf: xmlErrors)
            }

            // 2. ibtool --compile
            let outExt = ibURL.pathExtension.lowercased() == "xib" ? "nib" : "storyboardc"
            let compiledOut = tempOutRoot.appendingPathComponent("\(idx)-\(ibURL.deletingPathExtension().lastPathComponent).\(outExt)")
            let compileErrors = runIbtoolCompile(fileURL: ibURL, outputURL: compiledOut)
            if !compileErrors.isEmpty {
                failing.append(rel)
                errors.append(contentsOf: compileErrors)
            }

            // 3. ibtool --connections vs XML <connections> count (catches silent outlet drop even if ibtool exits 0)
            let xmlConnCount = countXMLConnections(in: ibURL)
            switch runIbtoolConnections(fileURL: ibURL) {
            case let .success(connCount):
                totalSourceConnections += connCount
                if connCount < xmlConnCount {
                    failing.append(rel)
                    errors.append("ibtool --connections dropped connections in \(rel): resolved \(connCount) vs \(xmlConnCount) declared in XML")
                }
            case let .failure(err):
                failing.append(rel)
                errors.append(err.message)
            }
        }

        // Baseline connection parity check for source IB files
        if !baseSourceIB.isEmpty {
            var baseConnCount = 0
            for baseIB in baseSourceIB {
                if case let .success(cnt) = runIbtoolConnections(fileURL: baseIB) {
                    baseConnCount += cnt
                }
            }
            if totalSourceConnections < baseConnCount {
                failing.append(contentsOf: targetSourceIB.map { DiffAndRiskAnalyzer.relativePath(of: $0, from: target.rootURL) })
                errors.append("Interface Builder connection count dropped compared to baseline (\(totalSourceConnections) < \(baseConnCount))")
            }
        }

        // Compiled .nib / .storyboardc inspection
        var targetNibOutlets = 0
        for nibURL in targetCompiledNIBs {
            let rel = DiffAndRiskAnalyzer.relativePath(of: nibURL, from: target.rootURL)
            do {
                let inspected = try CompiledNIBSynchronizer.inspect(at: nibURL)
                targetNibOutlets += inspected.outletNames.count
            } catch {
                failing.append(rel)
                errors.append("Corrupt or unreadable compiled NIB at \(rel): \(error.localizedDescription)")
            }
        }
        if !baseCompiledNIBs.isEmpty && !targetCompiledNIBs.isEmpty {
            var baseNibOutlets = 0
            for baseNib in baseCompiledNIBs {
                if let inspected = try? CompiledNIBSynchronizer.inspect(at: baseNib) {
                    baseNibOutlets += inspected.outletNames.count
                }
            }
            if targetNibOutlets < baseNibOutlets {
                failing.append(contentsOf: targetCompiledNIBs.map { DiffAndRiskAnalyzer.relativePath(of: $0, from: target.rootURL) })
                errors.append("Compiled NIB outlet count dropped compared to baseline (\(targetNibOutlets) < \(baseNibOutlets))")
            }
        }

        let uniqueFailing = uniqueOrdered(failing)
        let uniqueErrors = uniqueOrdered(errors)
        if uniqueErrors.isEmpty {
            return GateCheckResult(
                gate: .interfaceBuilder,
                status: .passed,
                summary: "Validated \(targetSourceIB.count) source IB file(s) and \(targetCompiledNIBs.count) compiled NIB(s)."
            )
        }
        return GateCheckResult(
            gate: .interfaceBuilder,
            status: .failed,
            summary: "Interface Builder validation failed with \(uniqueErrors.count) issue(s).",
            failingArtifacts: uniqueFailing,
            details: uniqueErrors
        )
    }

    private static func runIbtoolCompile(fileURL: URL, outputURL: URL) -> [String] {
        let args = [
            "--errors", "--warnings", "--notices",
            "--minimum-deployment-target", "15.0",
            "--target-device", "iphone",
            "--compile", outputURL.path,
            fileURL.path
        ]
        do {
            let out = try AuditProcessRunner.run("/usr/bin/ibtool", arguments: args)
            var errors: [String] = []
            if let data = out.stdout.data(using: .utf8),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
               let docErrors = plist["com.apple.ibtool.document.errors"] as? [String: Any],
               !docErrors.isEmpty {
                errors.append("ibtool reported errors for \(fileURL.lastPathComponent): \(docErrors.keys.sorted().joined(separator: ", "))")
            }
            if out.exitCode != 0 {
                errors.append("ibtool --compile failed (exit \(out.exitCode)) for \(fileURL.lastPathComponent): \(out.stderr)")
            }
            return errors
        } catch {
            return ["Failed to invoke ibtool: \(error.localizedDescription)"]
        }
    }

    private static func runIbtoolConnections(fileURL: URL) -> Result<Int, AssetUtilError> {
        do {
            let out = try AuditProcessRunner.run("/usr/bin/ibtool", arguments: ["--connections", fileURL.path])
            guard out.exitCode == 0 else {
                return .failure(AssetUtilError(message: "ibtool --connections failed (exit \(out.exitCode)) on \(fileURL.lastPathComponent): \(out.stderr)"))
            }
            guard let data = out.stdout.data(using: .utf8),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let conns = plist["com.apple.ibtool.document.connections"] as? [String: Any] else {
                return .failure(AssetUtilError(message: "Unable to parse ibtool --connections output for \(fileURL.lastPathComponent)"))
            }
            return .success(conns.count)
        } catch {
            return .failure(AssetUtilError(message: "Failed to run ibtool --connections on \(fileURL.lastPathComponent): \(error.localizedDescription)"))
        }
    }

    private static func countXMLConnections(in fileURL: URL) -> Int {
        guard let doc = try? XMLDocument(contentsOf: fileURL, options: []),
              let root = doc.rootElement() else {
            return 0
        }
        var count = 0
        let connectionTags: Set<String> = ["outlet", "outletCollection", "action", "segue"]
        func walk(_ el: XMLElement) {
            if let name = el.name, connectionTags.contains(name) {
                count += 1
            }
            for child in el.children ?? [] {
                if let childEl = child as? XMLElement {
                    walk(childEl)
                }
            }
        }
        walk(root)
        return count
    }

    // MARK: - Gate 3: project.pbxproj & .plist

    private static func verifyGate3ProjectAndPlist(target: ResolvedAuditInput) -> GateCheckResult {
        var errors = PbxprojSynchronizer.validatePbxprojAndPlist(in: target.rootURL)
        var failing: [String] = []

        if target.kind == .ipa || target.kind == .appBundle {
            let infoPlistURL = target.rootURL.appendingPathComponent("Info.plist", isDirectory: false)
            if !FileManager.default.fileExists(atPath: infoPlistURL.path) {
                failing.append("Info.plist")
                errors.append("Missing Info.plist in bundle \(target.rootURL.lastPathComponent)")
            }
        }

        // Check GENERATE_INFOPLIST_FILE awareness if source project exists
        if target.kind == .sourceDirectory,
           let buildInfo = try? PbxprojSynchronizer.extractBuildInfo(from: target.rootURL) {
            if !buildInfo.generateInfoPlistFile && !buildInfo.infoPlistFiles.isEmpty {
                for relPlist in buildInfo.infoPlistFiles where !relPlist.contains("$(") {
                    let plistURL = target.rootURL.appendingPathComponent(relPlist, isDirectory: false)
                    if !FileManager.default.fileExists(atPath: plistURL.path) {
                        failing.append(relPlist)
                        errors.append("Referenced INFOPLIST_FILE '\(relPlist)' missing and GENERATE_INFOPLIST_FILE != YES")
                    }
                }
            }
        }

        for err in errors {
            if let pathRange = err.range(of: target.rootURL.path) {
                let tail = String(err[pathRange.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/ )"))
                if !tail.isEmpty {
                    failing.append(tail)
                }
            }
        }

        let uniqueErrors = uniqueOrdered(errors)
        let uniqueFailing = uniqueOrdered(failing)
        if uniqueErrors.isEmpty {
            return GateCheckResult(
                gate: .projectAndPlist,
                status: .passed,
                summary: "All project.pbxproj and .plist files passed syntax, UUID, and reference checks."
            )
        }
        return GateCheckResult(
            gate: .projectAndPlist,
            status: .failed,
            summary: "Project/Plist validation failed with \(uniqueErrors.count) issue(s).",
            failingArtifacts: uniqueFailing,
            details: uniqueErrors
        )
    }

    // MARK: - Gate 4: Package & Signature

    private static func verifyGate4PackageAndSignature(target: ResolvedAuditInput) -> (GateCheckResult, SignatureStatus) {
        if target.kind == .sourceDirectory {
            // Validate any embedded signed frameworks inside source tree
            let embeddedFrameworks = findDirectories(under: target.rootURL, withExtension: "framework")
            var errors: [String] = []
            var failing: [String] = []
            for fw in embeddedFrameworks {
                let codeSig = fw.appendingPathComponent("_CodeSignature", isDirectory: true)
                if FileManager.default.fileExists(atPath: codeSig.path) {
                    let verified = (try? IPAPackageHelper.verifyCodesign(appBundleURL: fw)) ?? false
                    if !verified {
                        let rel = DiffAndRiskAnalyzer.relativePath(of: fw, from: target.rootURL)
                        failing.append(rel)
                        errors.append("Embedded framework signature invalid at \(rel)")
                    }
                }
            }
            if errors.isEmpty {
                return (
                    GateCheckResult(
                        gate: .packageAndSignature,
                        status: .passed,
                        summary: "Source project verified (unsigned prior to build/archive)."
                    ),
                    .unsigned
                )
            }
            return (
                GateCheckResult(
                    gate: .packageAndSignature,
                    status: .failed,
                    summary: "Embedded framework code signature verification failed.",
                    failingArtifacts: failing,
                    details: errors
                ),
                .invalid
            )
        }

        // .ipa or .app bundle
        var errors: [String] = []
        var failing: [String] = []

        guard let appBundleURL = target.appBundleURL else {
            return (
                GateCheckResult(
                    gate: .packageAndSignature,
                    status: .failed,
                    summary: "Missing .app bundle container.",
                    failingArtifacts: [target.originalURL.lastPathComponent],
                    details: ["Unable to locate .app bundle."]
                ),
                .invalid
            )
        }

        // 1. Info.plist required keys
        let infoPlistURL = appBundleURL.appendingPathComponent("Info.plist", isDirectory: false)
        if let plistData = try? Data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] {
            for requiredKey in ["CFBundleExecutable", "CFBundleIdentifier", "CFBundlePackageType"] {
                let val = (plist[requiredKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if val.isEmpty {
                    failing.append("Info.plist")
                    errors.append("Info.plist missing required non-empty key '\(requiredKey)'")
                }
            }
        } else {
            failing.append("Info.plist")
            errors.append("Missing or unreadable Info.plist in \(appBundleURL.lastPathComponent)")
        }

        // 2. Mach-O header/load-command validation
        if target.machOExecutables.isEmpty {
            failing.append(appBundleURL.lastPathComponent)
            errors.append("No Mach-O executable found inside \(appBundleURL.lastPathComponent)")
        }
        var anyMachOHasCodeSig = false
        for exeURL in target.machOExecutables {
            let rel = DiffAndRiskAnalyzer.relativePath(of: exeURL, from: appBundleURL)
            do {
                let info = try MachOInspector.inspect(at: exeURL)
                if info.architectures.isEmpty {
                    failing.append(rel)
                    errors.append("Mach-O binary \(rel) contains zero architectures")
                }
                if info.hasCodeSignature {
                    anyMachOHasCodeSig = true
                }
            } catch {
                failing.append(rel)
                errors.append("Mach-O parse failure on \(rel): \(error.localizedDescription)")
            }
        }

        // 3. Signature detection & verification
        let codeSigDir = appBundleURL.appendingPathComponent("_CodeSignature", isDirectory: true)
        let hasCodeSigFolder = FileManager.default.fileExists(atPath: codeSigDir.path)

        let signatureStatus: SignatureStatus
        if !hasCodeSigFolder && !anyMachOHasCodeSig {
            signatureStatus = .unsigned
        } else {
            let verifyOut = try? AuditProcessRunner.run("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", appBundleURL.path])
            if verifyOut?.exitCode == 0 {
                let detailOut = try? AuditProcessRunner.run("/usr/bin/codesign", arguments: ["-dvvv", appBundleURL.path])
                let detailText = (detailOut?.stdout ?? "") + "\n" + (detailOut?.stderr ?? "")
                if detailText.contains("Signature=adhoc") {
                    signatureStatus = .adHocSigned
                } else {
                    signatureStatus = .certSigned
                }
            } else {
                signatureStatus = .invalid
                failing.append(appBundleURL.lastPathComponent)
                errors.append("codesign --verify --deep --strict failed: \(verifyOut?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown error")")
            }
        }

        let uniqueFailing = uniqueOrdered(failing)
        let uniqueErrors = uniqueOrdered(errors)
        if uniqueErrors.isEmpty {
            return (
                GateCheckResult(
                    gate: .packageAndSignature,
                    status: .passed,
                    summary: "Package structure, Mach-O headers, and Info.plist valid (signature: \(signatureStatus.rawValue))."
                ),
                signatureStatus
            )
        }
        return (
            GateCheckResult(
                gate: .packageAndSignature,
                status: .failed,
                summary: "Package or signature verification failed with \(uniqueErrors.count) issue(s).",
                failingArtifacts: uniqueFailing,
                details: uniqueErrors
            ),
            signatureStatus
        )
    }

    // MARK: - Enumeration Helpers

    private static func findDirectories(under rootURL: URL, withExtension ext: String) -> [URL] {
        let fm = FileManager.default
        let targetExt = ext.lowercased()
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }
        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata" {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals?.isDirectory == true && url.pathExtension.lowercased() == targetExt {
                results.append(url)
                enumerator.skipDescendants()
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func findFiles(under rootURL: URL, named fileName: String) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }
        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata" {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals?.isRegularFile == true && name == fileName {
                results.append(url)
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func findFiles(under rootURL: URL, withExtensions exts: Set<String>) -> [URL] {
        let fm = FileManager.default
        let lowered = Set(exts.map { $0.lowercased() })
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }
        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == ".git" || name == ".build" || name == "DerivedData" || name == "xcuserdata" {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals?.isRegularFile == true && lowered.contains(url.pathExtension.lowercased()) {
                results.append(url)
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func uniqueOrdered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for v in values where seen.insert(v).inserted {
            out.append(v)
        }
        return out
    }
}
