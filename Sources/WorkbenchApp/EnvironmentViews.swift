import SwiftUI
import LanguageEngines
import WorkbenchModels

/// Always visible on the upload page, even before an IPA has been selected.
struct UploadEnvironmentBar: View {
    let viewModel: WorkbenchViewModel
    var inDetails = false
    private var monitor: EnvironmentMonitor { viewModel.environment }
    private var direct: Bool { !inDetails && viewModel.usesDirectUpload }
    private var ready: Bool { direct ? viewModel.currentUploadReady : monitor.canUpload }
    private var statusKey: String {
        guard direct, !monitor.checking, let report = monitor.report else { return monitor.statusKey }
        return report.canInspect ? "direct.ready" : "env.noUnpack"
    }
    private var color: Color {
        if monitor.checking || monitor.report == nil { return WorkbenchTheme.muted }
        return ready ? WorkbenchTheme.statusSuccess : WorkbenchTheme.statusWarning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if monitor.checking || monitor.report == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(color).accessibilityHidden(true)
                }
                Text(viewModel.tr(statusKey))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
                if !direct, monitor.canUpload, let version = monitor.report?.xcodeVersion {
                    Text("Xcode " + version)
                        .foregroundStyle(WorkbenchTheme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !inDetails {
                    Button(viewModel.tr("env.details")) { monitor.showDetails = true }
                        .buttonStyle(DeskButtonStyle(.link, compact: true))
                        .accessibilityIdentifier("environment.details")
                }
                Button {
                    Task { await monitor.refresh() }
                } label: {
                    Label(viewModel.tr("env.recheck"), systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("environment.recheck")
                .buttonStyle(DeskButtonStyle(compact: true))
                .fixedSize()
                .disabled(monitor.checking)
            }
            if let report = monitor.report, !monitor.checking {
                if !ready || (inDetails && report.needsXcode) || monitor.setupApp != nil {
                    EnvironmentRemedy(viewModel: viewModel, report: report)
                }
                if !inDetails, ready, !report.missing(.inspection).isEmpty {
                    Text(viewModel.tr(EnvironmentFeature.inspection.labelKey) + " · " + viewModel.trf("env.missing",
                        report.missing(.inspection).map(\.rawValue).joined(separator: ", ")))
                        .foregroundStyle(WorkbenchTheme.statusWarning)
                }
                if let notice = monitor.noticeKey, notice != "env.setupHint" {
                    Text(viewModel.tr(notice))
                        .foregroundStyle(notice == "env.repaired" ? WorkbenchTheme.statusSuccess : WorkbenchTheme.statusWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.vertical, 10).padding(.horizontal, 14)
        .background(color.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(0.18)))
        .disabled(viewModel.processingLocked || viewModel.checkingUpload || monitor.installing != nil)
    }
}

private struct EnvironmentRemedy: View {
    let viewModel: WorkbenchViewModel
    let report: EnvironmentReport
    private var monitor: EnvironmentMonitor { viewModel.environment }

    var body: some View {
        HStack(spacing: 12) {
            if !report.available.contains(.xcrun) || !report.canInspect {
                reason(viewModel.tr("env.systemHint"))
                MacHelpButton(viewModel: viewModel)
            } else if let app = monitor.setupApp ?? (report.setupRequired ? report.xcodeApp : nil) {
                reason(viewModel.tr("env.setupHint"))
                Button(viewModel.tr("env.openXcode")) { monitor.open(app) }
            } else if let candidate = report.repairDirectory, monitor.noticeKey != "env.invalidXcode" {
                let app = URL(fileURLWithPath: candidate).deletingLastPathComponent().deletingLastPathComponent()
                reason(viewModel.trf("env.candidate", app.path))
                Button(viewModel.tr("env.repair")) { Task { await monitor.repair(using: candidate) } }
                    .accessibilityIdentifier("environment.repair")
            } else if let app = report.xcodeApp, report.canUseAltool, !report.available.contains(.iosSDK) {
                reason(viewModel.tr("env.components"))
                Button(viewModel.tr("env.openXcode")) { monitor.open(app) }
            } else {
                reason(viewModel.tr(report.xcodeApp == nil ? "env.installHint" : "env.updateHint"))
                Button(viewModel.tr("env.install")) { monitor.installXcode() }
                    .accessibilityIdentifier("environment.install")
            }
        }
        .buttonStyle(DeskButtonStyle(.primary, compact: true))
    }

    private func reason(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(WorkbenchTheme.ink)
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

private struct MacHelpButton: View {
    let viewModel: WorkbenchViewModel
    var body: some View {
        Button(viewModel.tr("env.macHelp")) {
            viewModel.environment.open(URL(string: "https://support.apple.com/102662")!)
        }.fixedSize()
    }
}

struct EnvironmentDetails: View {
    let viewModel: WorkbenchViewModel
    private var monitor: EnvironmentMonitor { viewModel.environment }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DeskHeader(title: viewModel.tr("env.title"), subtitle: viewModel.tr("env.localOnly"))
                Spacer()
                Button(viewModel.tr("desk.done")) { monitor.showDetails = false }
                    .buttonStyle(DeskButtonStyle(.primary)).keyboardShortcut(.defaultAction)
            }
            .padding(.bottom, 16)
            UploadEnvironmentBar(viewModel: viewModel, inDetails: true)
            selectionRow
            if let message = monitor.installMessage {
                Text(viewModel.tr(message))
                    .foregroundStyle(message.hasSuffix("Failed") ? WorkbenchTheme.statusDanger : WorkbenchTheme.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let report = monitor.report {
                        if report.offersCommandLineTools {
                            HStack(spacing: 10) {
                                Text(viewModel.tr("direct.cltHint")).fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                installButton(.commandLineTools, title: "direct.installCLT")
                            }.padding(.vertical, 10)
                            Divider()
                        }
                        if !EnvironmentTool.system.isSubset(of: report.available) && report.canInspect
                            && report.available.contains(.xcrun) {
                            HStack {
                                Text(viewModel.tr("env.systemHint")).fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                MacHelpButton(viewModel: viewModel)
                            }.padding(.vertical, 12)
                            Divider()
                        }
                        let builtIn: [EnvironmentFeature] = [.direct, .javascript]
                        ForEach(builtIn + report.featureOrder.filter { !builtIn.contains($0) }) { feature in
                            featureRow(feature, report: report)
                            if feature == .javascript && report.scriptComponent == nil {
                                HStack {
                                    Text(viewModel.tr("direct.restoreHint")).fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    installButton(.scripts, title: "direct.installScript")
                                }.padding(.bottom, 12)
                            }
                            Divider()
                        }
                    }
                }.padding(.trailing, 10)
            }
        }
        .padding(22)
        .frame(width: 758, height: 582)
        .font(.system(size: 13))
        .foregroundStyle(WorkbenchTheme.ink)
        .background(WorkbenchTheme.cardSurface)
        .buttonStyle(DeskButtonStyle(compact: true))
        .onExitCommand { monitor.showDetails = false }
    }

    private var selectionRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(viewModel.tr("env.xcode") + " · " + viewModel.tr(monitor.directory == nil ? "env.default" : "env.appOnly"))
                    .fontWeight(.medium)
                let path = monitor.report?.developerDirectory ?? viewModel.tr("env.noDirectory")
                Text(path).foregroundStyle(WorkbenchTheme.muted).font(.system(size: 12))
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(path)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if monitor.directory != nil || monitor.setupApp != nil {
                Button(viewModel.tr("env.reset")) { Task { await monitor.reset() } }
            }
            Button(viewModel.tr("env.choose")) {
                Task { await monitor.selectXcode(title: viewModel.tr("env.choose")) }
            }
        }
        .padding(.vertical, 14)
        .disabled(monitor.checking || monitor.installing != nil || viewModel.processingLocked || viewModel.checkingUpload)
    }

    private func featureRow(_ feature: EnvironmentFeature, report: EnvironmentReport) -> some View {
        let missing = report.missing(feature)
        let optional = feature == .javascript
        let ok = missing.isEmpty
        let pending = report.setupRequired && !ok && missing.allSatisfy {
            !EnvironmentTool.system.contains($0) && !EnvironmentTool.scripts.contains($0)
        }
        let names: String
        if feature == .javascript, let component = report.scriptComponent {
            names = "javascript-obfuscator " + ScriptComponent.version + " · " +
                viewModel.tr(component == .bundled ? "direct.bundled" : "direct.local")
        } else if feature == .javascript && !ok {
            names = "javascript-obfuscator " + ScriptComponent.version
        } else if feature == .direct, ok {
            names = "App Store Connect API · " + viewModel.tr("direct.bundled")
        } else {
            names = (ok ? report.tools(for: feature) : missing).map(\.rawValue).joined(separator: ", ")
        }
        let color = ok ? WorkbenchTheme.statusSuccess : optional ? WorkbenchTheme.muted : WorkbenchTheme.statusWarning
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(viewModel.tr(feature.labelKey)).fontWeight(.medium)
                .frame(width: 200, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Text(ok || pending ? names : viewModel.trf("env.missing", names))
                .foregroundStyle(ok ? WorkbenchTheme.muted : color)
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 2)
            Label(viewModel.tr(ok ? "env.available" : optional ? "env.optional" : pending ? "env.pending" : "env.detailsMissing"),
                  systemImage: ok ? "checkmark.circle" : optional ? "minus.circle" : "exclamationmark.triangle")
                .foregroundStyle(color).fixedSize().font(.system(size: 12, weight: .medium))
        }
        .padding(.vertical, 11)
    }

    private func installButton(_ item: EnvironmentMonitor.Component, title: String) -> some View {
        Button(viewModel.tr(monitor.installing == item ? "direct.installing" : title)) {
            Task { await monitor.installComponent(item) }
        }
        .fixedSize()
        .disabled(monitor.installing != nil || monitor.checking || viewModel.processingLocked || viewModel.checkingUpload)
    }
}

/// Surface only the tools relevant to the current page and options.
struct EnvironmentNotice: View {
    let viewModel: WorkbenchViewModel

    var body: some View {
        if let feature = viewModel.environmentNotice,
           let report = viewModel.environment.report {
            HStack(spacing: 9) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(WorkbenchTheme.statusWarning)
                Text(feature == .javascript ? viewModel.tr("direct.restoreNeeded") :
                     viewModel.tr(feature.labelKey) + " · " + viewModel.trf("env.missing",
                         report.missing(feature).map(\.rawValue).joined(separator: ", ")))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(viewModel.tr("env.details")) { viewModel.environment.showDetails = true }
                    .buttonStyle(DeskButtonStyle(.link, compact: true))
            }
            .disabled(viewModel.processingLocked)
            .font(.system(size: 13))
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(WorkbenchTheme.statusWarning.opacity(0.07))
        }
    }
}
