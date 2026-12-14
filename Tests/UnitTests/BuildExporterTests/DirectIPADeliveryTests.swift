import CryptoKit
import Foundation
import XCTest
@testable import BuildExporter
@testable import WorkbenchModels

private actor DeliveryStub {
    enum Scenario { case normal, retry, wrongApp, badPlan, lostReceipt, noStatus, failed, denied, rejectedFile }
    let scenario: Scenario
    let ipa: Data
    let publicKey: P256.Signing.PublicKey
    var requests = [String]()
    var temporaryPaths = [URL]()
    var received = Data()
    var errors = [String]()
    private var polls = 0
    private var retried = false

    init(_ scenario: Scenario, ipa: Data, key: P256.Signing.PublicKey) {
        self.scenario = scenario
        self.ipa = ipa
        self.publicKey = key
    }

    private func verify(_ check: Bool, _ what: String) {
        if !check { errors.append(what) }
    }

    func send(_ request: URLRequest, file: URL?, progress: @Sendable (Int64) -> Void) throws -> ASCTransport.Response {
        func json(_ data: Any, _ code: Int = 200) throws -> ASCTransport.Response {
            try .init(status: code, data: JSONSerialization.data(withJSONObject: ["data": data]))
        }
        let url = try XCTUnwrap(request.url)
        let route = (request.httpMethod ?? "") + " " + url.path
        requests.append(route)
        let auth = request.value(forHTTPHeaderField: "Authorization")
        if let file {
            verify(auth == nil && url.host == "storage.example.test", "Bearer token leaked to file server")
            verify(request.value(forHTTPHeaderField: "X-Test") == "part" && url.query == "signature=private", "Signed PUT changed")
            temporaryPaths.append(file)
            let part = try Data(contentsOf: file)
            if scenario == .retry && !retried {
                retried = true
                return .init(status: 503)
            }
            progress(Int64(part.count / 2))
            received.append(part)
            progress(Int64(part.count))
            return .init(status: 204)
        }
        verify(url.host == "api.appstoreconnect.apple.com" && url.scheme == "https", "Wrong API host")
        let bearer = try XCTUnwrap(auth)
        let pieces = bearer.dropFirst(7).split(separator: ".").map(String.init)
        guard pieces.count == 3 else { throw URLError(.userAuthenticationRequired) }
        func decode(_ s: String) throws -> Data {
            let value = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return try XCTUnwrap(Data(base64Encoded: value + String(repeating: "=", count: (4 - s.count % 4) % 4)))
        }
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decode(pieces[2]))
        verify(bearer.hasPrefix("Bearer ") && publicKey.isValidSignature(signature, for: Data((pieces[0]+"."+pieces[1]).utf8)),
               "Invalid JWT signature")
        let header = try JSONSerialization.jsonObject(with: decode(pieces[0])) as? [String: String]
        let claims = try JSONSerialization.jsonObject(with: decode(pieces[1])) as? [String: Any]
        verify(header?["alg"] == "ES256" && header?["kid"] == "TESTKEY", "Invalid JWT header")
        verify(claims?["iss"] as? String == "team" && claims?["aud"] as? String == "appstoreconnect-v1", "Wrong JWT claims")
        let ttl = (claims?["exp"] as? Int ?? 0) - (claims?["iat"] as? Int ?? 0)
        verify(ttl > 0 && ttl <= 1200, "Invalid token lifetime")

        let body = try request.httpBody.map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
        let data = body?["data"] as? [String: Any]
        let attributes = data?["attributes"] as? [String: Any]
        let relationships = data?["relationships"] as? [String: [String: [String: String]]]
        switch route {
        case "GET /v1/apps":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            verify(query?.contains(URLQueryItem(name: "filter[bundleId]", value: "org.example.demo")) == true, "Wrong app lookup")
            if scenario == .denied { return .init(status: 401, data: Data(bearer.utf8)) }
            let bundle = scenario == .wrongApp ? "org.example.other" : "org.example.demo"
            return try json([["id": "123", "attributes": ["bundleId": bundle]]])
        case "POST /v1/buildUploads":
            verify(data?["type"] as? String == "buildUploads" && relationships?["app"]?["data"]?["id"] == "123", "App linkage")
            verify(attributes?["cfBundleVersion"] as? String == "2" && attributes?["cfBundleShortVersionString"] as? String == "1.0"
                   && attributes?["platform"] as? String == "IOS", "Build metadata")
            return try json(["id": "build-id"], 201)
        case "POST /v1/buildUploadFiles":
            verify(relationships?["buildUpload"]?["data"]?["id"] == "build-id", "Build relationship")
            verify(attributes?["fileSize"] as? Int == ipa.count, "Wrong file size")
            verify(attributes?["fileName"] as? String == "Demo App.ipa"
                   && attributes?["assetType"] as? String == "ASSET" && attributes?["uti"] as? String == "com.apple.ipa", "File metadata")
            func part(_ num: Int, _ offset: Int, _ length: Int) -> [String: Any] {
                ["method":"PUT", "url":"https://storage.example.test/\(num)?signature=private", "offset":offset, "length":length,
                 "requestHeaders":[["name":"X-Test", "value":"part"]]]
            }
            let split = ipa.count / 2
            let parts = [part(2, split, ipa.count - split), part(1, 0, scenario == .badPlan ? split - 1 : split)]
            return try json(["id": "file-id", "attributes": ["uploadOperations": parts]], 201)
        case "PATCH /v1/buildUploadFiles/file-id":
            let checksum = (attributes?["sourceFileChecksums"] as? [String: [String: String]])?["file"]
            let actual = Insecure.MD5.hash(data: ipa).map { String(format: "%02x", $0) }.joined()
            verify(attributes?["uploaded"] as? Bool == true && checksum == ["hash": actual, "algorithm":"MD5"], "Incorrect digest")
            if scenario == .lostReceipt { throw URLError(.networkConnectionLost) }
            let state = scenario == .rejectedFile ? "FAILED" : "UPLOAD_COMPLETE"
            return try json(["id": "file-id", "attributes": ["assetDeliveryState": ["state": state]]])
        case "GET /v1/buildUploads/build-id":
            polls += 1
            if scenario == .noStatus { return .init(status: 503) }
            var state: [String: Any] = ["state":polls == 1 ? "PROCESSING" : "COMPLETE"]
            if scenario == .failed {
                state = ["state":"FAILED", "errors":[["code":"ITMS-000", "description":"Invalid version https://a.test?signature=private"]]]
            }
            return try json(["id": "build-id", "attributes": ["state": state]])
        default:
            errors.append("Unexpected network request")
            return .init(status: 400)
        }
    }
}

final class DirectIPADeliveryTests: XCTestCase {
    private func fixture(_ scenario: DeliveryStub.Scenario = .normal,
                         action: IPAUploadAction = .uploadToAppStore) throws -> (IPAUploadRequest, AppStoreUploadService, DeliveryStub) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundle = root.appendingPathComponent("Payload/Demo.app")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier":"org.example.demo", "CFBundleShortVersionString":"1.0",
            "CFBundleVersion":"2", "CFBundleExecutable":"Demo"
        ], format: .binary, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Info.plist"))
        let ipa = root.appendingPathComponent("Demo App.ipa")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", root.appendingPathComponent("Payload").path, ipa.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        let key = P256.Signing.PrivateKey()
        let file = root.appendingPathComponent("AuthKey_TESTKEY.p8")
        try key.pemRepresentation.write(to: file, atomically: true, encoding: .utf8)
        let stub = try DeliveryStub(scenario, ipa: Data(contentsOf: ipa), key: key.publicKey)
        let transport = ASCTransport(send: { try await stub.send($0, file: $1, progress: $2) }, pause: { _ in })
        let request = IPAUploadRequest(ipaPath: ipa.path, action: action, authMode: .apiKey, apiKeyID: "TESTKEY",
                                       apiIssuerID: "team", p8FilePath: file.path, waitForProcessing: true)
        return (request, AppStoreUploadService(connection: transport), stub)
    }

    func testMultipartSignedRequestsCommitAndWait() async throws {
        for scenario in [DeliveryStub.Scenario.normal, .retry] {
            let (request, service, stub) = try fixture(scenario)
            let result = try await service.executeUploadOrValidation(request: request, backend: .direct)
            XCTAssertTrue(result.succeeded, "\(result.errors)")
            XCTAssertEqual(result.deliveryUUID, "build-id")
            XCTAssertEqual(result.buildStatus?.state, .complete)
            XCTAssertEqual(result.inspection?.ipaPath, request.ipaPath)
            let received = await stub.received
            XCTAssertEqual(received, try Data(contentsOf: URL(fileURLWithPath: request.ipaPath)))
            let expected = ["GET /v1/apps", "POST /v1/buildUploads", "POST /v1/buildUploadFiles"]
                + (scenario == .retry ? ["PUT /1"] : [])
                + ["PUT /1", "PUT /2", "PATCH /v1/buildUploadFiles/file-id",
                   "GET /v1/buildUploads/build-id", "GET /v1/buildUploads/build-id"]
            let requests = await stub.requests
            XCTAssertEqual(requests, expected)
            let errors = await stub.errors
            XCTAssertEqual(errors, [])
            let files = await stub.temporaryPaths
            for file in files { XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path)) }
        }
    }

    func testReadOnlyKeyCheckAndWrongTeamNeverCreateUpload() async throws {
        for scenario in [DeliveryStub.Scenario.normal, .wrongApp, .denied] {
            let (request, service, stub) = try fixture(scenario, action: scenario == .normal ? .checkAccess : .uploadToAppStore)
            let result = try await service.executeUploadOrValidation(request: request, backend: .direct)
            XCTAssertEqual(result.succeeded, scenario == .normal)
            XCTAssertFalse(result.errors.joined().contains("Bearer"))
            let requests = await stub.requests
            XCTAssertEqual(requests, ["GET /v1/apps"])
            XCTAssertNil(result.deliveryUUID)
        }
    }

    func testNoAutomaticRetryOfCommitAndNoFalseSuccess() async throws {
        for scenario in [DeliveryStub.Scenario.lostReceipt, .failed, .noStatus, .rejectedFile, .badPlan] {
            let (request, service, stub) = try fixture(scenario)
            let result = try await service.executeUploadOrValidation(request: request, backend: .direct)
            let calls = await stub.requests
            XCTAssertEqual(result.succeeded, scenario == .noStatus)
            XCTAssertEqual(calls.filter { $0.hasPrefix("PATCH") }.count, scenario == .badPlan ? 0 : 1)
            XCTAssertFalse(result.errors.joined().contains("signature=private"))
            XCTAssertFalse(result.errors.joined().contains(request.p8FilePath))
            XCTAssertEqual(result.deliveryUUID, "build-id")
            switch scenario {
            case .lostReceipt: XCTAssertEqual(result.buildStatus?.state, .unconfirmed)
            case .noStatus: XCTAssertEqual(result.buildStatus?.state, .received)
            case .badPlan: XCTAssertFalse(calls.contains { $0.hasPrefix("PUT") })
            default: XCTAssertEqual(result.buildStatus?.state, .failed)
            }
        }
    }

    func testManualStatusRefreshDoesNotResubmit() async throws {
        var (request, service, stub) = try fixture()
        request.waitForProcessing = false
        let result = try await service.executeUploadOrValidation(request: request, backend: .direct)
        XCTAssertEqual(result.buildStatus?.state, .processing)
        let next = try await service.buildStatus(uploadID: try XCTUnwrap(result.deliveryUUID), keyID: request.apiKeyID,
                                                 issuerID: request.apiIssuerID, p8File: request.p8FilePath)
        XCTAssertEqual(next.state, .complete)
        let requests = await stub.requests
        XCTAssertEqual(requests.filter { $0 == "POST /v1/buildUploads" }.count, 1)
        XCTAssertEqual(requests.filter { $0 == "GET /v1/buildUploads/build-id" }.count, 2)
    }

    func testSubstitutedPackageNeverContactsApple() async throws {
        let (request, service, stub) = try fixture()
        var confirmed = try await service.inspectIPA(at: URL(fileURLWithPath: request.ipaPath), checkArchitectures: false)
        confirmed.buildVersion = "different"
        do {
            _ = try await service.executeUploadOrValidation(request: request, backend: .direct, confirmedPackage: confirmed)
            XCTFail("A different build must not be sent")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.tr("desk.packageChanged", .english))
        }
        let requests = await stub.requests
        XCTAssertEqual(requests, [])
    }

    func testInvalidPrivateKeyAndWrongModeNeverContactApple() async throws {
        var (request, service, stub) = try fixture()
        try "invalid key".write(toFile: request.p8FilePath, atomically: true, encoding: .utf8)
        for action in [IPAUploadAction.uploadToAppStore, .validateOnly] {
            request.action = action
            let result = try await service.executeUploadOrValidation(request: request, backend: .direct)
            XCTAssertFalse(result.succeeded)
            XCTAssertFalse(result.errors.joined().contains(request.p8FilePath))
        }
        let requests = await stub.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testTransferPlanRejectsInvalidOriginsHeadersAndOverflows() throws {
        let (request, _, _) = try fixture()
        let key = try ASCSigningKey(keyID: "k", issuerID: "i", file: request.p8FilePath, language: .english)
        let client = ASCClient(key: key, transport: .live, language: .english)
        let valid = "https://storage.example.test/1"
        for url in ["http://storage.example.test/1", "https://user@storage.example.test/1", "https://api.appstoreconnect.apple.com/1"] {
            XCTAssertThrowsError(try client.plan([.init(method:"PUT", url:url, offset:0, length:2, requestHeaders:nil)], size:2))
        }
        for name in ["Authorization", "Cookie", "Transfer-Encoding", "Host", "Content-Length"] {
            XCTAssertThrowsError(try client.plan([.init(method:"PUT", url:valid, offset:0, length:2,
                                                   requestHeaders:[.init(name:name,value:"invalid")])], size:2))
        }
        XCTAssertThrowsError(try client.plan([.init(method:"PUT", url:valid, offset:0, length:1, requestHeaders:nil),
                                              .init(method:"PUT", url:valid, offset:1, length:Int64.max, requestHeaders:nil)], size:2))
    }
}
