import Foundation
import WorkbenchModels

public struct MachOPatcher: Sendable {
    public init() {}

    public static func validateMappings(_ symbolMappings: [String: String]) throws {
        for (original, mapped) in symbolMappings {
            guard !original.isEmpty, !mapped.isEmpty else {
                throw WorkbenchError.equalLengthViolation(original: original, mapped: mapped)
            }
            guard original.utf8.count == mapped.utf8.count else {
                throw WorkbenchError.equalLengthViolation(original: original, mapped: mapped)
            }
            if mapped.utf8.contains(0) || original.utf8.contains(0) {
                throw WorkbenchError.invalidArguments("Mach-O symbol mapping cannot contain NUL bytes: '\(original)' -> '\(mapped)'")
            }
        }
    }

    @discardableResult
    public static func patch(binaryURL: URL, request: MachOPatchRequest) throws -> MachOPatchResult {
        guard FileManager.default.fileExists(atPath: binaryURL.path) else {
            throw WorkbenchError.fileNotFound(binaryURL.path)
        }

        // 1. Validate equal-length rule before touching anything on disk.
        try validateMappings(request.symbolMappings)

        // 2. Inspect binary and reject encrypted FairPlay slices immediately.
        var inspection = try MachOInspector.inspect(at: binaryURL)
        if inspection.isEncrypted {
            throw WorkbenchError.encryptedBinaryUnsupported(binaryURL.path)
        }

        // 3. Build effective mapping map (including synced ObjC getter/setter pairs).
        var effectiveMappings = request.symbolMappings
        if request.syncObjCGetterSetterPairs {
            effectiveMappings = expandGetterSetterPairs(
                baseMappings: effectiveMappings,
                selectorsInBinary: Set(inspection.allObjCSelectors)
            )
            try validateMappings(effectiveMappings)
        }

        // 4. Optional DWARF / local debug symbol stripping before in-place offset patching.
        var didStripDWARF = false
        if request.stripDWARF {
            didStripDWARF = try stripDebugSymbols(at: binaryURL, hadSignature: inspection.hasCodeSignature)
            if didStripDWARF {
                inspection = try MachOInspector.inspect(at: binaryURL)
            }
        }

        // 5. Collect deduplicated patch targets in file-offset order.
        var pendingTargets: [UInt64: (location: MachOStringLocation, mappedValue: String)] = [:]
        for arch in inspection.architectures {
            for loc in arch.stringLocations {
                guard shouldPatch(kind: loc.kind, request: request) else { continue }
                guard let mapped = effectiveMappings[loc.value], mapped != loc.value else { continue }
                guard mapped.utf8.count == loc.byteLength else {
                    throw WorkbenchError.equalLengthViolation(original: loc.value, mapped: mapped)
                }
                pendingTargets[loc.fileOffset] = (loc, mapped)
            }
        }

        let sortedOffsets = pendingTargets.keys.sorted()
        var appliedMappings: [String: String] = [:]
        var patchedOffsets: [UInt64] = []

        if !sortedOffsets.isEmpty {
            let handle = try FileHandle(forUpdating: binaryURL)
            defer {
                try? handle.synchronize()
                try? handle.close()
            }

            for offset in sortedOffsets {
                guard let (loc, mapped) = pendingTargets[offset] else { continue }
                let expectedOriginalBytes = Data(loc.value.utf8)
                let newBytes = Data(mapped.utf8)
                guard expectedOriginalBytes.count == newBytes.count else {
                    throw WorkbenchError.equalLengthViolation(original: loc.value, mapped: mapped)
                }

                try handle.seek(toOffset: offset)
                guard let existing = try handle.read(upToCount: loc.byteLength + 1),
                      existing.count == loc.byteLength + 1,
                      existing.prefix(loc.byteLength) == expectedOriginalBytes,
                      existing.last == 0 else {
                    throw WorkbenchError.machOParseFailure(
                        "Safety check failed before in-place patch at file offset \(offset) for '\(loc.value)'"
                    )
                }

                try handle.seek(toOffset: offset)
                try handle.write(contentsOf: newBytes)
                patchedOffsets.append(offset)
                appliedMappings[loc.value] = mapped
            }
        }

        return MachOPatchResult(
            binaryPath: binaryURL.path,
            appliedMappings: appliedMappings,
            patchedLocationsCount: patchedOffsets.count,
            patchedOffsets: patchedOffsets,
            strippedDWARF: didStripDWARF
        )
    }

    // MARK: - Helpers

    private static func shouldPatch(kind: MachOStringSectionKind, request: MachOPatchRequest) -> Bool {
        switch kind {
        case .objcClassName:
            return request.patchObjCClasses
        case .objcMethodName:
            return request.patchObjCSelectors
        case .cString:
            return request.patchCStrings
        case .swiftNominalName, .swiftModuleName:
            return request.patchSwiftTypeNames
        }
    }

    private static func expandGetterSetterPairs(
        baseMappings: [String: String],
        selectorsInBinary: Set<String>
    ) -> [String: String] {
        var expanded = baseMappings

        for (orig, mapped) in baseMappings {
            guard orig.utf8.count == mapped.utf8.count else { continue }

            // Getter -> Setter: `foo` -> `setFoo:`
            if !orig.contains(":"), !mapped.contains(":"),
               let origCap = uppercaseFirstASCII(orig),
               let mappedCap = uppercaseFirstASCII(mapped) {
                let setterOrig = "set\(origCap):"
                let setterMapped = "set\(mappedCap):"
                if selectorsInBinary.contains(setterOrig),
                   expanded[setterOrig] == nil,
                   setterOrig.utf8.count == setterMapped.utf8.count {
                    expanded[setterOrig] = setterMapped
                }
            }

            // Setter -> Getter: `setFoo:` -> `foo`
            if orig.hasPrefix("set"), orig.hasSuffix(":"), orig.count > 4,
               mapped.hasPrefix("set"), mapped.hasSuffix(":"), mapped.count > 4 {
                let origBody = String(orig.dropFirst(3).dropLast())
                let mappedBody = String(mapped.dropFirst(3).dropLast())
                if !origBody.contains(":"), !mappedBody.contains(":"),
                   let getterOrig = lowercaseFirstASCII(origBody),
                   let getterMapped = lowercaseFirstASCII(mappedBody),
                   selectorsInBinary.contains(getterOrig),
                   expanded[getterOrig] == nil,
                   getterOrig.utf8.count == getterMapped.utf8.count {
                    expanded[getterOrig] = getterMapped
                }
            }
        }

        return expanded
    }

    private static func uppercaseFirstASCII(_ str: String) -> String? {
        guard let first = str.first, first.isASCII, first.isLetter else { return nil }
        return first.uppercased() + str.dropFirst()
    }

    private static func lowercaseFirstASCII(_ str: String) -> String? {
        guard let first = str.first, first.isASCII, first.isLetter else { return nil }
        return first.lowercased() + str.dropFirst()
    }

    private static func stripDebugSymbols(at binaryURL: URL, hadSignature: Bool) throws -> Bool {
        if hadSignature {
            _ = try? runProcess("/usr/bin/codesign", arguments: ["--remove-signature", binaryURL.path])
        }
        let stripRes = try runProcess("/usr/bin/strip", arguments: ["-S", "-x", binaryURL.path])
        if stripRes.exitCode == 0 {
            return true
        }
        let fallbackRes = try runProcess("/usr/bin/strip", arguments: ["-x", binaryURL.path])
        return fallbackRes.exitCode == 0
    }

    private static func runProcess(_ executable: String, arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        DeveloperToolchain.apply(to: proc)
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
