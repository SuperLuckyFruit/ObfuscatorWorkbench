import BuildExporter
import Foundation
import WorkbenchModels

extension WorkbenchViewModel {
    var uploadCheckKey: String { usesDirectUpload ? "direct.checkAccess" : "upload.btn.validate" }

    func uploadResultKey(_ result: IPAUploadResult) -> String {
        if let status = result.buildStatus { return "direct.state." + status.state.rawValue }
        if !result.succeeded { return "upload.result.failed" }
        switch result.action {
        case .checkAccess: return "direct.accessOK"
        case .validateOnly: return "desk.validated"
        case .uploadToAppStore: return "desk.uploaded"
        }
    }

    func clearUploadReceipt() {
        lastIPAUploadResult = nil
        executionStates[.appStoreUpload] = .initial(for: .appStoreUpload)
        uploadLogCollapsed = true
        beginLogScope(upload: true)
        if selectedSection == .ipaUpload { clearAlerts() }
    }

    func chooseUploadKey(_ url: URL) {
        guard !processingLocked else { return }
        guard url.pathExtension.lowercased() == "p8" else { errorMessage = tr("direct.badKey"); return }
        uploadP8FilePath = url.path
        let name = url.deletingPathExtension().lastPathComponent
        if name.hasPrefix("AuthKey_"), name.count > 8 {
            uploadAPIKeyID = String(name.dropFirst(8))
        }
    }

    func uploadRequest(path: String, action: IPAUploadAction) -> IPAUploadRequest {
        let auth: IPAUploadAuthMode = usesDirectUpload ? .apiKey : uploadAuthMode
        // A direct upload releases the UI as soon as Apple accepts the file.
        // Status polling belongs to the view and stops when the user leaves.
        var request = IPAUploadRequest(ipaPath: path, action: action, authMode: auth,
                                       waitForProcessing: !usesDirectUpload && uploadWaitForProcessing)
        if auth == .apiKey {
            request.apiKeyID = uploadAPIKeyID
            request.apiIssuerID = uploadAPIIssuerID
            request.p8FilePath = (uploadP8FilePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        } else {
            request.appleID = uploadAppleID
            request.useKeychainItem = uploadUseKeychainItem
            request.keychainItemName = uploadKeychainItemName
            if !uploadUseKeychainItem { request.appSpecificPassword = uploadAppSpecificPassword }
        }
        if !usesDirectUpload {
            request.providerPublicID = uploadProviderPublicID
            request.transport = uploadTransport
            request.throttleKbps = Int(uploadThrottleKbpsText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return request
    }

    func monitorReceipt() async {
        guard let id = pollingReceipt else { return }
        let deadline = ContinuousClock.now + .seconds(900)
        defer { if pollingReceipt == id { pollingReceipt = nil } }
        while ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard !Task.isCancelled, selectedSection == .ipaUpload, id == pollingReceipt,
                  uploadWaitForProcessing, hasUploadCredentials else { return }
            if !checkingReceipt { await refreshBuildStatus(automatic: true) }
        }
    }

    func refreshBuildStatus(automatic: Bool = false) async {
        guard !processingLocked, !checkingUpload, !checkingReceipt, usesDirectUpload, hasUploadCredentials,
              var result = lastIPAUploadResult, let id = result.deliveryUUID else { return }
        if !automatic { clearAlerts() }
        checkingReceipt = true
        defer { checkingReceipt = false }
        do {
            let status = try await appStoreUploadService.buildStatus(
                uploadID: id, keyID: uploadAPIKeyID, issuerID: uploadAPIIssuerID, p8File: uploadP8FilePath, language: appLanguage)
            guard !Task.isCancelled, lastIPAUploadResult?.deliveryUUID == id else { return }
            if status.state == .complete || status.state == .failed { pollingReceipt = nil }
            if automatic && result.buildStatus == status { return }
            result.buildStatus = status
            result.errors = status.errors
            result.succeeded = status.state != .failed && (result.succeeded || status.state != .awaitingUpload)
            lastIPAUploadResult = result
            let text = tr(uploadResultKey(result))
            if status.state == .complete || status.state == .failed {
                executionStates[.appStoreUpload]?.apply(.init(pipeline: .appStoreUpload, stageId: "upload.confirm",
                    status: status.state == .complete ? .completed : .failed, stageProgress: 1, detailText: text))
            }
            if status.state == .failed { errorMessage = redacted(status.errors.first ?? text) }
            else { statusMessage = text }
            appendBuildLog(.init(text: text, level: status.state == .failed ? .error : .info,
                                 stageId: "upload.confirm", pipeline: .appStoreUpload))
            for warning in status.warnings {
                appendBuildLog(.init(text: warning, level: .warning, stageId: "upload.confirm", pipeline: .appStoreUpload))
            }
        } catch {
            guard !Task.isCancelled, lastIPAUploadResult?.deliveryUUID == id else { return }
            pollingReceipt = nil
            errorMessage = redacted(error.localizedDescription)
        }
    }
}
