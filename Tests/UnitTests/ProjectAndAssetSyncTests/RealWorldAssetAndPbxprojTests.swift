import XCTest
import CryptoKit
@testable import ProjectAndAssetSync
import WorkbenchModels

final class RealWorldAssetAndPbxprojTests: XCTestCase {
    func testPbxprojValidationAcceptsSwiftPMProductRefAndPlatformFilter() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("PbxprojSPM-\(UUID().uuidString)")
        let xcodeproj = tmpDir.appendingPathComponent("Demo.xcodeproj")
        try FileManager.default.createDirectory(at: xcodeproj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pbxproj = """
        // !$*UTF8*$!
        {
            archiveVersion = 1;
            classes = {};
            objectVersion = 56;
            objects = {
                111111111111111111111111 /* HarborCore in Frameworks */ = {isa = PBXBuildFile; productRef = 222222222222222222222222 /* HarborCore */; platformFilter = ios; };
                222222222222222222222222 /* HarborCore */ = {isa = XCSwiftPackageProductDependency; productName = HarborCore; };
                333333333333333333333333 /* Project object */ = {isa = PBXProject; mainGroup = 444444444444444444444444; };
                444444444444444444444444 = {isa = PBXGroup; children = (); sourceTree = "<group>"; };
            };
            rootObject = 333333333333333333333333;
        }
        """
        let pbxURL = xcodeproj.appendingPathComponent("project.pbxproj")
        try pbxproj.write(to: pbxURL, atomically: true, encoding: .utf8)

        let issues = PbxprojSynchronizer.validateSinglePbxproj(at: pbxURL)
        XCTAssertTrue(issues.isEmpty, "Unexpected pbxproj issues: \(issues)")
    }

    func testImageMutatorMutatesMinimalWebPContainer() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("WebPMut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Minimal valid 1x1 lossless WebP (VP8L) binary
        let minimalWebPBytes: [UInt8] = [
            0x52, 0x49, 0x46, 0x46, // RIFF
            0x1A, 0x00, 0x00, 0x00, // chunk size (26)
            0x57, 0x45, 0x42, 0x50, // WEBP
            0x56, 0x50, 0x38, 0x4C, // VP8L
            0x0D, 0x00, 0x00, 0x00, // VP8L payload size (13)
            0x2F, 0x00, 0x00, 0x00, 0x00, 0x07, 0x10, 0xFE, 0x8F, 0xFE, 0x07, 0x00, 0x00,
            0x00 // pad byte
        ]
        let webpURL = tmpDir.appendingPathComponent("sample.webp")
        let origData = Data(minimalWebPBytes)
        try origData.write(to: webpURL)
        let origHash = SHA256.hash(data: origData).map { String(format: "%02x", $0) }.joined()

        let mutated = try ImageMutator.mutateFile(
            at: webpURL,
            mode: .containerMetadata,
            seed: "webp-test-seed"
        )
        XCTAssertTrue(mutated)
        let mutatedData = try Data(contentsOf: webpURL)
        let afterHash = SHA256.hash(data: mutatedData).map { String(format: "%02x", $0) }.joined()
        XCTAssertNotEqual(afterHash, origHash)
        XCTAssertEqual(String(data: mutatedData.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: mutatedData[8..<12], encoding: .ascii), "WEBP")
    }
}
