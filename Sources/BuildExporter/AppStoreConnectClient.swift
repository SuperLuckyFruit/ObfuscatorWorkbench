import CryptoKit
import Foundation
import WorkbenchModels

/// Only the JSON API receives a JWT. File bytes go to the separate HTTPS
/// operations returned by Apple, with their own signed headers.
struct ASCTransport: Sendable {
    struct Response: Sendable {
        let status: Int
        var data = Data()
        var retryAfter: Int?
    }

    typealias Send = @Sendable (URLRequest, URL?, @escaping @Sendable (Int64) -> Void) async throws -> Response
    var send: Send
    var pause: @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    private final class Delegate: NSObject, URLSessionTaskDelegate {
        let progress: @Sendable (Int64) -> Void
        init(_ progress: @escaping @Sendable (Int64) -> Void) { self.progress = progress }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            progress(totalBytesSent)
        }
    }

    static let live = ASCTransport { request, file, progress in
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = file == nil ? 120 : 3600
        let session = URLSession(configuration: config, delegate: Delegate(progress), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let result: (Data, URLResponse)
        if let file {
            result = try await session.upload(for: request, fromFile: file)
        } else {
            result = try await session.data(for: request)
        }
        guard let http = result.1 as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return Response(status: http.statusCode, data: result.0,
                        retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
    }
}

struct ASCError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

struct ASCSigningKey: Sendable {
    private let keyID: String
    private let issuerID: String
    private let signer: P256.Signing.PrivateKey

    init(keyID: String, issuerID: String, file: String, language: AppLanguage) throws {
        self.keyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.issuerID = issuerID.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(fileURLWithPath: (file.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath)
        guard !self.keyID.isEmpty, !self.issuerID.isEmpty, url.pathExtension.lowercased() == "p8",
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, (info.fileSize ?? Int.max) <= 65_536,
              let pem = try? String(contentsOf: url, encoding: .utf8),
              let key = try? P256.Signing.PrivateKey(pemRepresentation: pem.trimmingCharacters(in: .whitespacesAndNewlines))
        else { throw ASCError(message: L10n.tr("direct.badKey", language)) }
        self.signer = key
    }

    func token(now: Date = Date()) throws -> String {
        func encode(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let issued = Int(now.timeIntervalSince1970) - 10
        let header = ["alg": "ES256", "kid": keyID, "typ": "JWT"]
        let claims: [String: Any] = ["iss": issuerID, "iat": issued, "exp": issued + 600, "aud": "appstoreconnect-v1"]
        let body = try encode(JSONSerialization.data(withJSONObject: header)) + "." +
            encode(JSONSerialization.data(withJSONObject: claims))
        let signature = try signer.signature(for: Data(body.utf8))
        return body + "." + encode(signature.rawRepresentation)
    }
}

struct ASCClient: Sendable {
    let key: ASCSigningKey
    let transport: ASCTransport
    let language: AppLanguage

    struct Envelope<Content: Decodable>: Decodable {
        let data: Content
    }
    struct Resource<Attributes: Decodable>: Decodable {
        let id: String
        let attributes: Attributes?
    }
    struct App: Decodable {
        let bundleId: String
    }
    struct Issue: Decodable {
        let code: String?
        let description: String?
        let detail: String?
        let title: String?

        var text: String {
            let reason = description ?? detail ?? title ?? ""
            // Signed URLs and tokens must never appear in the console or saved results.
            let value = [code, reason].compactMap { $0 }.joined(separator: " ")
            return String(value.replacingOccurrences(
                of: #"(?i)https?://[^\s]+|Bearer\s+\S+|eyJ[\w-]+\.[\w-]+\.[\w-]+"#,
                with: "…", options: .regularExpression).prefix(900))
        }
    }
    struct Errors: Decodable { let errors: [Issue] }
    struct State: Decodable {
        let state: String?
        let errors: [Issue]?
        let warnings: [Issue]?
    }
    struct Build: Decodable { let state: State? }
    struct File: Decodable {
        let uploadOperations: [Operation]?
        let assetDeliveryState: State?
    }
    struct Operation: Decodable, Sendable {
        struct Header: Decodable, Sendable { let name: String; let value: String }
        let method: String
        let url: String
        let offset: Int64
        let length: Int64
        let requestHeaders: [Header]?
    }

    func tr(_ name: String) -> String { L10n.tr("direct." + name, language) }
    func error(_ name: String) -> ASCError { ASCError(message: tr(name)) }

    func checkedID(_ id: String) throws -> String {
        guard !id.isEmpty, id.count <= 256, id.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }) else { throw error("response") }
        return id
    }

    private func json<T: Decodable>(_ path: String, query: [URLQueryItem] = [], method: String = "GET",
                                    body: [String: Any]? = nil, as: T.Type) async throws -> T {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.appstoreconnect.apple.com"
        parts.path = "/v1/" + path
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw error("response") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + (try key.token()), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["data": body])
        }
        let response = try await send(request)
        guard let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: response.data) else { throw error("response") }
        return envelope.data
    }

    /// Only GET and a PUT of the same part can be repeated automatically.
    /// A lost POST/PATCH response is never grounds for submitting an IPA twice.
    func send(_ request: URLRequest, file: URL? = nil,
              progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> ASCTransport.Response {
        let attempts = ["GET", "PUT"].contains(request.httpMethod ?? "") ? 3 : 1
        for attempt in 1...attempts {
            try Task.checkCancellation()
            let response: ASCTransport.Response
            do {
                response = try await transport.send(request, file, progress)
            } catch {
                try Task.checkCancellation()
                if attempt < attempts, let urlError = error as? URLError,
                   [.timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet].contains(urlError.code) {
                    try await transport.pause(attempt * 2)
                    continue
                }
                throw self.error("network")
            }
            if (200..<300).contains(response.status) { return response }
            if attempt < attempts, [408, 429, 500, 502, 503, 504].contains(response.status),
               (response.retryAfter ?? 0) <= 60 {
                try await transport.pause(max(1, response.retryAfter ?? attempt * 2))
                continue
            }
            let hint: String
            if file != nil { hint = tr("partError") }
            else if response.status == 401 { hint = tr("authError") }
            else if response.status == 403 { hint = tr("permission") }
            else if response.status == 429 { hint = tr("busy") }
            else {
                let message = (try? JSONDecoder().decode(Errors.self, from: response.data))?.errors.first?.text
                if let message, !message.isEmpty { hint = message }
                else { hint = tr("response") }
            }
            throw ASCError(message: "HTTP \(response.status) · " + hint)
        }
        throw error("network")
    }

    func appID(for bundle: String) async throws -> String {
        guard !bundle.isEmpty else { throw error("metadata") }
        let results = try await json("apps", query: [
            URLQueryItem(name: "filter[bundleId]", value: bundle),
            URLQueryItem(name: "fields[apps]", value: "bundleId"),
            URLQueryItem(name: "limit", value: "2")
        ], as: [Resource<App>].self)
        let matches = results.filter { $0.attributes?.bundleId == bundle }
        guard matches.count == 1, let id = matches.first?.id else { throw error("noApp") }
        return try checkedID(id)
    }

    func createUpload(appID: String, info: IPAPackageInspection) async throws -> String {
        let upload = try await json("buildUploads", method: "POST", body: [
            "type": "buildUploads",
            "attributes": ["platform": "IOS", "cfBundleShortVersionString": info.shortVersion, "cfBundleVersion": info.buildVersion],
            "relationships": ["app": ["data": ["type": "apps", "id": appID]]]
        ], as: Resource<Build>.self)
        if let state = upload.attributes?.state, state.state == "FAILED" {
            throw ASCError(message: state.errors?.first?.text ?? tr("failed"))
        }
        return try checkedID(upload.id)
    }

    func reserve(uploadID: String, info: IPAPackageInspection) async throws -> Resource<File> {
        let file = try await json("buildUploadFiles", method: "POST", body: [
            "type": "buildUploadFiles",
            "attributes": ["fileName": URL(fileURLWithPath: info.ipaPath).lastPathComponent,
                           "fileSize": info.fileSizeBytes, "uti": "com.apple.ipa", "assetType": "ASSET"] as [String: Any],
            "relationships": ["buildUpload": ["data": ["type": "buildUploads", "id": uploadID]]]
        ], as: Resource<File>.self)
        _ = try checkedID(file.id)
        return file
    }

    func commit(fileID: String, checksum: String) async throws -> State? {
        let file = try await json("buildUploadFiles/" + checkedID(fileID), method: "PATCH", body: [
            "type": "buildUploadFiles", "id": fileID,
            "attributes": ["uploaded": true, "sourceFileChecksums": [
                "file": ["algorithm": "MD5", "hash": checksum]
            ]] as [String: Any]
        ], as: Resource<File>.self)
        guard file.id == fileID else { throw error("response") }
        return file.attributes?.assetDeliveryState
    }

    func status(uploadID: String) async throws -> State {
        let upload = try await json("buildUploads/" + checkedID(uploadID), as: Resource<Build>.self)
        guard upload.id == uploadID, let state = upload.attributes?.state, state.state != nil else { throw error("response") }
        return state
    }
}
