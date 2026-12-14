import Foundation
import ProfileStore
import WorkbenchModels

public struct UIColorPerturbResult: Codable, Sendable, Equatable, Hashable {
    public var modifiedFiles: [String]
    public var perturbedColorCount: Int

    public init(modifiedFiles: [String] = [], perturbedColorCount: Int = 0) {
        self.modifiedFiles = modifiedFiles
        self.perturbedColorCount = perturbedColorCount
    }
}

public struct UIColorPerturber: Sendable {
    public init() {}

    public func perturbColors(
        in projectRoot: URL,
        seed: String,
        excludedRules: [WhitelistRule] = []
    ) throws -> UIColorPerturbResult {
        let whitelist = WhitelistEngine(rules: excludedRules)
        var prng = SeededPRNG(seed: "\(seed)::ui-color-perturb")
        let files = StructureUtilities.enumerateRegularFiles(in: projectRoot, extensions: ["swift", "m", "mm"])

        // Match UIColor(red: 0.5, green: 0.2, blue: 0.8, alpha: 1.0), Color(red: 0.5, green: 0.2, blue: 0.8),
        // or [UIColor colorWithRed:0.5 green:0.2 blue:0.8 alpha:1.0]
        let swiftPattern = try NSRegularExpression(
            pattern: #"((?:UI|NS)?Color\s*\(\s*red\s*:\s*)([0-9]*\.?[0-9]+)(\s*,\s*green\s*:\s*)([0-9]*\.?[0-9]+)(\s*,\s*blue\s*:\s*)([0-9]*\.?[0-9]+)"#
        )
        let objcPattern = try NSRegularExpression(
            pattern: #"(\[\s*UIColor\s+colorWithRed\s*:\s*)([0-9]*\.?[0-9]+)(\s+green\s*:\s*)([0-9]*\.?[0-9]+)(\s+blue\s*:\s*)([0-9]*\.?[0-9]+)"#
        )

        var modifiedFiles: [String] = []
        var totalPerturbed = 0

        for fileURL in files {
            let relPath = StructureUtilities.relativePath(of: fileURL, from: projectRoot)
            if whitelist.isPathWhitelisted(relPath)
                || StructureUtilities.isSwiftPackageManifest(fileURL)
                || StructureUtilities.isTestOrPreviewRelativePath(relPath) {
                continue
            }
            guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let ext = fileURL.pathExtension.lowercased()
            let regex = (ext == "swift") ? swiftPattern : objcPattern
            let ns = original as NSString
            let matches = regex.matches(in: original, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }

            var updated = original
            var fileCount = 0
            for match in matches.reversed() {
                guard let rVal = Double(ns.substring(with: match.range(at: 2))),
                      let gVal = Double(ns.substring(with: match.range(at: 4))),
                      let bVal = Double(ns.substring(with: match.range(at: 6))) else {
                    continue
                }
                let nr = nudgeChannel(rVal, prng: &prng)
                let ng = nudgeChannel(gVal, prng: &prng)
                let nb = nudgeChannel(bVal, prng: &prng)
                let replacement =
                    ns.substring(with: match.range(at: 1)) + formatChannel(nr) +
                    ns.substring(with: match.range(at: 3)) + formatChannel(ng) +
                    ns.substring(with: match.range(at: 5)) + formatChannel(nb)
                if let swiftRange = Range(match.range, in: updated) {
                    updated.replaceSubrange(swiftRange, with: replacement)
                    fileCount += 1
                }
            }
            if fileCount > 0 && updated != original {
                try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                modifiedFiles.append(relPath)
                totalPerturbed += fileCount
            }
        }

        return UIColorPerturbResult(modifiedFiles: modifiedFiles, perturbedColorCount: totalPerturbed)
    }

    private func nudgeChannel(_ value: Double, prng: inout SeededPRNG) -> Double {
        let clamped = min(1.0, max(0.0, value))
        let delta = (prng.nextInt(upperBound: 2) == 0 ? 1.0 : -1.0) * 0.0039
        let nudged = clamped + delta
        if nudged > 1.0 { return max(0.0, clamped - 0.0039) }
        if nudged < 0.0 { return min(1.0, clamped + 0.0039) }
        return nudged
    }

    private func formatChannel(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}
