import CryptoKit
import Foundation
import ProfileStore
import XCTest
@testable import BuildExporter
@testable import WorkbenchApp

@MainActor
final class DirectUploadWorkflowTests: XCTestCase {
    private actor Server {
        var requests = [String]()
        var polls = 0
        var bytes: Data?

        func answer(_ request: URLRequest, file: URL?) throws -> ASCTransport.Response {
            let method = (request.httpMethod ?? "") + " " + (request.url?.path ?? "")
            requests.append(method)
            func message(_ object: Any) throws -> ASCTransport.Response {
                try .init(status: 200, data: JSONSerialization.data(withJSONObject: ["data": object]))
            }
            switch method {
            case "GET /v1/apps": return try message([["id":"1", "attributes":["bundleId":"test.example"]]])
            case "POST /v1/buildUploads": return try message(["id":"receipt"])
            case "POST /v1/buildUploadFiles":
                let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                let data = body?["data"] as? [String: Any]
                let meta = data?["attributes"] as? [String: Any]
                let size = try XCTUnwrap(meta?["fileSize"] as? Int)
                let op: [String: Any] = ["method":"PUT", "url":"https://files.example.test/ipa", "length":size, "offset":0]
                return try message(["id":"package", "attributes":["uploadOperations":[op]]])
            case "PUT /ipa":
                bytes = try Data(contentsOf: XCTUnwrap(file))
                return .init(status: 204)
            case "PATCH /v1/buildUploadFiles/package":
                return try message(["id":"package", "attributes":["assetDeliveryState":["state":"UPLOAD_COMPLETE"]]])
            case "GET /v1/buildUploads/receipt":
                polls += 1
                return try message(["id":"receipt", "attributes":["state":["state":polls > 1 ? "COMPLETE" : "PROCESSING"]]])
            default: throw URLError(.badURL)
            }
        }
    }

    func testDirectWorkflowOnMacWithoutDeveloperTools() async throws {
        let name = "DirectUploadWorkflowTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let monitor = EnvironmentMonitor(defaults: defaults, scan: { _ in .init(available: [.ditto, .codesign]) })
        let server = Server()
        let fake = ASCTransport(send: { r, f, _ in try await server.answer(r, file: f) })
        let vm = WorkbenchViewModel(database: try ProfileDatabase.inMemory(), environment: monitor,
                                    uploadService: AppStoreUploadService(connection: fake), preferences: defaults)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Payload/Test.app")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier":"test.example", "CFBundleShortVersionString":"1.0", "CFBundleVersion":"1"
        ], format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Info.plist"))
        let ipa = root.appendingPathComponent("Test.ipa")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", root.appendingPathComponent("Payload").path, ipa.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let key = root.appendingPathComponent("AuthKey_TEST1.p8")
        try P256.Signing.PrivateKey().pemRepresentation.write(to: key, atomically: true, encoding: .utf8)
        vm.selectedSection = .ipaUpload
        vm.uploadIPAPath = ipa.path
        await vm.inspectUploadIPA()
        XCTAssertFalse(monitor.canUseAltool)
        XCTAssertTrue(vm.currentUploadReady)
        vm.uploadAPIIssuerID = "issuer"
        vm.chooseUploadKey(key)
        XCTAssertEqual(vm.uploadAPIKeyID, "TEST1")
        XCTAssertTrue(vm.hasUploadCredentials)
        await vm.runAppStoreValidation()
        XCTAssertEqual(vm.lastIPAUploadResult?.action, .checkAccess)
        let readOnly = await server.requests
        XCTAssertEqual(readOnly, ["GET /v1/apps"])
        vm.uploadWaitForProcessing = true
        await vm.runAppStoreUpload()
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.pollingReceipt, "receipt")
        XCTAssertFalse(vm.processingLocked)
        XCTAssertEqual(vm.lastIPAUploadResult?.buildStatus?.state, .processing)
        let bytes = await server.bytes
        XCTAssertEqual(bytes, try Data(contentsOf: ipa))
        await vm.refreshBuildStatus()
        XCTAssertEqual(vm.lastIPAUploadResult?.buildStatus?.state, .complete)
        XCTAssertNil(vm.pollingReceipt)
        XCTAssertFalse(vm.checkingReceipt)
        XCTAssertFalse(vm.consoleLogText.contains("PRIVATE KEY"))
        XCTAssertFalse(vm.consoleLogText.contains("Bearer "))
        let calls = await server.requests
        XCTAssertEqual(calls.filter { $0.hasPrefix("PUT") }.count, 1)
        vm.uploadBackend = .altool
        XCTAssertFalse(vm.currentUploadReady)
        XCTAssertNil(vm.lastIPAUploadResult)
    }
}
