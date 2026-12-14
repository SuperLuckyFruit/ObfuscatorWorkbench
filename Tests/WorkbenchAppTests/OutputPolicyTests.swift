import BinaryIPAPipeline
import Foundation
import ProfileStore
import XCTest

@testable import WorkbenchApp

final class OutputPolicyTests: XCTestCase {
    private let fm = FileManager.default

    private func scratchDirectory() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testOutputMayNotBeInputAnAncestorOrAChildViaAnAlias() throws {
        let parent = try scratchDirectory()
        let source = parent.appendingPathComponent("Input")
        let alias = parent.appendingPathComponent("Alias")
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: source)
        for output in [source.path, parent.path, alias.path, source.path + "/nested/copy", alias.path + "/nested/copy", "/"] {
            XCTAssertEqual(OutputPolicy.issue(input: source.path, destination: output), "desk.overlap", output)
        }
        XCTAssertNil(OutputPolicy.issue(input: source.path, destination: source.path + "-copy"))
        XCTAssertEqual(OutputPolicy.issue(input: source.path, destination: "relative/path"), "desk.chooseOutput")
    }

    func testMissingAndWrongInputAndOutputTypes() throws {
        let parent = try scratchDirectory()
        let ipa = parent.appendingPathComponent("App.ipa")
        let output = parent.appendingPathComponent("Copy.ipa")
        XCTAssertEqual(OutputPolicy.issue(input: ipa.path, destination: output.path, ipa: true), "desk.ipaMissing")
        try Data().write(to: ipa)
        XCTAssertEqual(OutputPolicy.issue(input: ipa.path, destination: output.path), "desk.invalid")
        XCTAssertEqual(OutputPolicy.issue(input: ipa.path, destination: output.path + ".zip", ipa: true), "desk.chooseOutput")
        XCTAssertEqual(OutputPolicy.issue(input: ipa.path, destination: ipa.path, ipa: true), "desk.overlap")
        XCTAssertNil(OutputPolicy.issue(input: ipa.path, destination: output.path, ipa: true))
    }

    func testConflictsAndDanglingSymlinksGetNewNamesWithoutWrites() throws {
        let root = try scratchDirectory()
        let ipa = root.appendingPathComponent("Demo.ipa")
        let output = root.appendingPathComponent("Demo-obf.ipa")
        let link = root.appendingPathComponent("Demo-obf-2.ipa")
        try Data().write(to: ipa)
        try Data().write(to: output)
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertEqual(OutputPolicy.issue(input: ipa.path, destination: output.path, ipa: true), "desk.conflict")
        XCTAssertEqual(OutputPolicy.issue(input: ipa.path, destination: link.path, ipa: true), "desk.conflict")
        let proposal = OutputPolicy.suggested(for: ipa.path, ipa: true)
        XCTAssertEqual(proposal, root.appendingPathComponent("Demo-obf-3.ipa").path)
        XCTAssertFalse(OutputPolicy.exists(proposal))
    }

    func testCopyWillNotOverwriteAFolderThatAppearsAfterPreflight() throws {
        let root = try scratchDirectory()
        let source = root.appendingPathComponent("Source")
        let destination = root.appendingPathComponent("Copy")
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        try Data("source".utf8).write(to: source.appendingPathComponent("readme"))
        XCTAssertNil(OutputPolicy.issue(input: source.path, destination: destination.path))
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        let marker = destination.appendingPathComponent("marker")
        try Data("existing".utf8).write(to: marker)
        for filter in [true, false] {
            XCTAssertThrowsError(
                try SnapshotManager().cloneWorkspace(
                    source: source, destination: destination, excludeBuildArtifacts: filter, replaceExisting: false
                ))
            XCTAssertEqual(try Data(contentsOf: marker), Data("existing".utf8))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: destination.path), ["marker"])
        }
        let next = URL(fileURLWithPath: OutputPolicy.proposed(destination.path))
        try SnapshotManager().cloneWorkspace(source: source, destination: next, excludeBuildArtifacts: true, replaceExisting: false)
        XCTAssertEqual(try Data(contentsOf: next.appendingPathComponent("readme")), Data("source".utf8))
    }

    func testArchivePublicationPreservesExistingFileAndCleansStaging() throws {
        let root = try scratchDirectory()
        let fixture = root.appendingPathComponent("Fixture")
        let files = fixture.appendingPathComponent("Payload")
        try fm.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("plain text".utf8).write(to: files.appendingPathComponent("readme"))
        let output = root.appendingPathComponent("Existing.ipa")
        try Data("existing".utf8).write(to: output)
        XCTAssertThrowsError(try IPAPackageHelper.repackIPA(fromExtractRoot: fixture, to: output, replaceExisting: false))
        XCTAssertEqual(try Data(contentsOf: output), Data("existing".utf8))
        let next = root.appendingPathComponent("New.ipa")
        try IPAPackageHelper.repackIPA(fromExtractRoot: fixture, to: next, replaceExisting: false)
        XCTAssertFalse(try Data(contentsOf: next).isEmpty)
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".workbench-") })
    }
}
