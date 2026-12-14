import CryptoKit
import Foundation
import WorkbenchModels

extension ASCClient {
    /// Validate the entire plan before transferring a single byte. Order by
    /// file offset, not by response order, so the digest covers the source.
    func plan(_ operations: [Operation], size: Int64) throws -> [(Operation, URLRequest)] {
        var next: Int64 = 0
        var plan = [(Operation, URLRequest)]()
        for op in operations.sorted(by: { $0.offset < $1.offset }) {
            guard op.offset == next, op.length > 0, op.length <= size - next,
                  let url = URL(string: op.url), url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased(), host.contains("."), host != "api.appstoreconnect.apple.com",
                  url.user == nil, url.password == nil, url.fragment == nil,
                  url.port == nil || url.port == 443, op.method.uppercased() == "PUT" else { throw error("plan") }
            var request = URLRequest(url: url)
            request.httpMethod = "PUT"
            for h in op.requestHeaders ?? [] {
                let name = h.name.lowercased()
                guard !name.isEmpty, !name.contains(":"), !name.contains(where: \.isWhitespace),
                      !h.value.contains("\r"), !h.value.contains("\n"),
                      !["authorization", "proxy-authorization", "cookie", "transfer-encoding"].contains(name)
                else { throw error("plan") }
                if name == "content-length" {
                    guard Int64(h.value) == op.length else { throw error("plan") }
                } else if name == "host" {
                    guard host == h.value.lowercased() else { throw error("plan") }
                } else {
                    request.setValue(h.value, forHTTPHeaderField: h.name)
                }
            }
            next += op.length
            plan.append((op, request))
        }
        guard size > 0, next == size else { throw error("plan") }
        return plan
    }

    /// Keep one part on disk for replay on transient PUT failures. Never
    /// materialize an entire IPA or even one large part in memory.
    func transfer(_ operations: [Operation], file: URL, size: Int64,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> String {
        let parts = try plan(operations, size: size)
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        var digest = Insecure.MD5()
        for (op, request) in parts {
            try Task.checkCancellation()
            let body = file.deletingLastPathComponent().appendingPathComponent("part-" + UUID().uuidString)
            let whole = op.length == size
            defer { if !whole { try? FileManager.default.removeItem(at: body) } }
            var destination: FileHandle?
            if !whole {
                guard FileManager.default.createFile(atPath: body.path, contents: nil, attributes: [.posixPermissions: 0o600])
                else { throw error("disk") }
                destination = try FileHandle(forWritingTo: body)
            }
            do {
                var remaining = op.length
                while remaining > 0 {
                    try Task.checkCancellation()
                    let count = Int(min(remaining, 1024 * 1024))
                    guard let bytes = try source.read(upToCount: count), !bytes.isEmpty else { throw error("disk") }
                    digest.update(data: bytes)
                    try destination?.write(contentsOf: bytes)
                    remaining -= Int64(bytes.count)
                }
                try destination?.close()
            } catch {
                try? destination?.close()
                throw error
            }
            _ = try await send(request, file: whole ? file : body) { count in
                progress(op.offset + min(max(0, count), op.length))
            }
            progress(op.offset + op.length)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func readStatus(_ id: String) async throws -> IPABuildStatus {
        let result = try await status(uploadID: id)
        guard let state = IPABuildStatus.State(rawValue: result.state ?? "") else { throw error("response") }
        return IPABuildStatus(state: state, warnings: result.warnings?.map(\.text) ?? [],
                              errors: result.errors?.map(\.text) ?? [])
    }
}

private final class UploadProgress: @unchecked Sendable {
    private var percent = -1
    private let lock = NSLock()

    func changed(_ fraction: Double) -> Bool {
        lock.withLock {
            let value = Int(fraction * 100)
            guard value > percent else { return false }
            percent = value
            return true
        }
    }
}

extension AppStoreUploadService {
    public func buildStatus(uploadID: String, keyID: String, issuerID: String, p8File: String,
                            language: AppLanguage = .english) async throws -> IPABuildStatus {
        let key = try ASCSigningKey(keyID: keyID, issuerID: issuerID, file: p8File, language: language)
        return try await ASCClient(key: key, transport: connection, language: language).readStatus(uploadID)
    }

    func deliverDirectly(_ request: IPAUploadRequest, info: IPAPackageInspection, snapshot: URL,
                         language: AppLanguage, startedAt: TimeInterval,
                         progress: (@Sendable (ExecutionProgressEvent) -> Void)?,
                         log: (@Sendable (BuildLogLine) -> Void)?) async throws -> IPAUploadResult {
        @Sendable func tr(_ key: String) -> String { L10n.tr("direct." + key, language) }
        @Sendable func emit(_ stage: String, _ state: ExecutionStageStatus, _ fraction: Double,
                            _ text: String, record: Bool = true) {
            progress?(.init(pipeline: .appStoreUpload, stageId: stage, status: state,
                            stageProgress: fraction, detailText: text))
            if record {
                log?(.init(text: text, level: state == .failed ? .error : .info, stageId: stage, pipeline: .appStoreUpload))
            }
        }

        var stage = "upload.auth"
        var result = IPAUploadResult(succeeded: false, action: request.action, ipaPath: info.ipaPath,
                                     inspection: info, warnings: info.readinessWarnings)
        emit(stage, .running, 0.1, tr("checking"))
        do {
            guard request.authMode == .apiKey, request.action != .validateOnly, request.transport == .httpsDefault,
                  request.providerPublicID.isEmpty, request.throttleKbps == nil else {
                throw ASCError(message: tr("method"))
            }
            guard !info.shortVersion.isEmpty, !info.buildVersion.isEmpty, !info.bundleIdentifier.isEmpty else {
                throw ASCError(message: tr("metadata"))
            }
            let key = try ASCSigningKey(keyID: request.apiKeyID, issuerID: request.apiIssuerID,
                                        file: request.p8FilePath, language: language)
            let api = ASCClient(key: key, transport: connection, language: language)
            let appID = try await api.appID(for: info.bundleIdentifier)
            emit(stage, .completed, 1, info.bundleIdentifier + " · App ID " + appID)
            if request.action == .checkAccess {
                emit("upload.transfer", .skipped, 1, tr("noUpload"))
                emit("upload.confirm", .completed, 1, tr("accessOK"))
                result.succeeded = true
                result.elapsedSeconds = Date().timeIntervalSince1970 - startedAt
                return result
            }

            stage = "upload.transfer"
            emit(stage, .running, 0.01, tr("reserve"))
            let uploadID = try await api.createUpload(appID: appID, info: info)
            result.deliveryUUID = uploadID
            emit(stage, .running, 0.02, L10n.trf("upload.result.deliveryUUID", language, uploadID))
            let file = try await api.reserve(uploadID: uploadID, info: info)
            let steps = file.attributes?.uploadOperations ?? []
            let start = Date()
            let limiter = UploadProgress()
            let digest = try await api.transfer(steps, file: snapshot, size: info.fileSizeBytes) { sent in
                let fraction = Double(sent) / Double(info.fileSizeBytes)
                if limiter.changed(fraction) {
                    let sentString = ByteCountFormatter.string(fromByteCount: sent, countStyle: .file)
                    emit("upload.transfer", .running, 0.03 + 0.95 * fraction,
                         "\(Int(fraction * 100))% · \(sentString)", record: false)
                }
            }
            let speed = Int64(Double(info.fileSizeBytes) / max(0.01, Date().timeIntervalSince(start)))
            let rate = ByteCountFormatter.string(fromByteCount: speed, countStyle: .file) + "/s"
            result.averageSpeedDescription = rate
            emit(stage, .completed, 1, rate)
            stage = "upload.confirm"
            emit(stage, .running, 0.1, tr("committing"))
            result.buildStatus = .init(state: .unconfirmed)
            let receipt = try await api.commit(fileID: file.id, checksum: digest)
            if receipt?.state == "FAILED" {
                result.buildStatus = .init(state: .failed)
                throw ASCError(message: receipt?.errors?.first?.text ?? tr("failed"))
            }
            result.warnings += receipt?.warnings?.map(\.text) ?? []
            result.buildStatus = .init(state: .received)

            // A successful commit is a receipt, not a successful Apple review.
            // A later status lookup failure must never suggest resubmission.
            let deadline = ContinuousClock.now + .seconds(900)
            for index in 0..<(request.waitForProcessing ? 91 : 1) {
                if index > 0 {
                    if ContinuousClock.now >= deadline { break }
                    try await connection.pause(10)
                }
                let status: IPABuildStatus
                do { status = try await api.readStatus(uploadID) }
                catch {
                    try Task.checkCancellation()
                    result.warnings.append(tr("statusUnavailable"))
                    log?(.init(text: tr("statusUnavailable"), level: .warning, stageId: stage, pipeline: .appStoreUpload))
                    break
                }
                result.buildStatus = status
                if status.state == .complete || status.state == .failed { break }
                if index == 0 && request.waitForProcessing { emit(stage, .running, 0.6, tr("waiting")) }
            }
            guard let status = result.buildStatus else { throw api.error("response") }
            result.warnings += status.warnings
            result.errors = status.errors
            result.succeeded = status.state != .failed
            if !result.succeeded && result.errors.isEmpty { result.errors = [tr("failed")] }
            let message = result.errors.last ?? tr("state." + status.state.rawValue)
            emit(stage, result.succeeded ? .completed : .failed, 1, message)
        } catch {
            if error is CancellationError { throw error }
            let reason = (error as? ASCError)?.message ?? tr("disk")
            result.errors = [reason]
            emit(stage, .failed, 0, reason)
        }
        result.elapsedSeconds = Date().timeIntervalSince1970 - startedAt
        return result
    }
}
