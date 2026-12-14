import AppKit
import SwiftUI
import WorkbenchModels

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let appearance = WorkbenchAppearance()

    func applicationWillFinishLaunching(_ notification: Notification) {
        appearance.apply()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if UISnapshotHarness.runIfRequested() {
            return
        }
        NSApp.setActivationPolicy(.regular)
        if let iconURL = try? ResourceLocator.appIconURL(),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct ObfuscatorWorkbenchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = WorkbenchViewModel()

    var body: some Scene {
        let appearance = appDelegate.appearance
        let activeAppearance = appearance.mode

        WindowGroup(viewModel.tr("app.title")) {
            MainContentView(viewModel: viewModel, appearanceMode: appearance.selection)
                .environment(\.locale, Locale(identifier: viewModel.appLanguage.localeIdentifier))
                .onOpenURL { url in Task { await viewModel.openInput(url) } }
                .frame(minWidth: 1080, minHeight: 680)
        }
        .defaultSize(width: 1440, height: 920)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(viewModel.tr("menu.addProjectOrIPA")) {
                    Task { @MainActor in
                        await viewModel.promptAndAddProject()
                    }
                }
                .keyboardShortcut("o", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("menu.newVariantProfile")) {
                    viewModel.prepareNewProfile()
                }
                .keyboardShortcut("n", modifiers: [.command])
                .disabled(viewModel.selectedProject == nil || viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)
            }

            CommandMenu(viewModel.tr("menu.navigate")) {
                Button(viewModel.tr("pipeline.step1")) {
                    viewModel.selectedSection = .projectsAndProfiles
                }
                .keyboardShortcut("1", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("pipeline.step2")) {
                    viewModel.selectedSection = .symbolAndResourceReview
                }
                .keyboardShortcut("2", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("pipeline.step3")) {
                    viewModel.showStandalone(viewModel.projectIsIPA ? .ipaObfuscation : .sourceObfuscation)
                }
                .keyboardShortcut("3", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("pipeline.step4")) {
                    viewModel.selectedSection = .auditAndIntegrity
                }
                .keyboardShortcut("4", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("pipeline.step5")) {
                    viewModel.selectedSection = .ipaUpload
                }
                .keyboardShortcut("5", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("section.toolbox")) {
                    viewModel.selectedSection = .toolbox
                }
                .keyboardShortcut("6", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)
            }

            CommandMenu(viewModel.tr("menu.actions")) {
                Button(viewModel.tr("menu.scanActive")) {
                    Task { @MainActor in
                        viewModel.selectedSection = .symbolAndResourceReview
                        await viewModel.scanOrPromptProject()
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)

                Button(viewModel.tr("menu.runFullAudit")) {
                    Task { @MainActor in
                        viewModel.selectedSection = .auditAndIntegrity
                        viewModel.checkMode = .compare
                        await viewModel.runFullAudit()
                    }
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(viewModel.processingLocked || viewModel.showProfileEditor || viewModel.showNewProfileSheet)
            }

            CommandMenu(viewModel.tr("menu.appearance")) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Button {
                        appearance.select(mode)
                    } label: {
                        if activeAppearance == mode {
                            Label(mode.localizedTitle(in: viewModel.appLanguage), systemImage: "checkmark")
                        } else {
                            Text(mode.localizedTitle(in: viewModel.appLanguage))
                        }
                    }
                }
            }

            CommandMenu(viewModel.tr("menu.language")) {
                ForEach(AppLanguage.allCases) { lang in
                    Button {
                        viewModel.appLanguage = lang
                    } label: {
                        if viewModel.appLanguage == lang {
                            Label(lang.endonym, systemImage: "checkmark")
                        } else {
                            Text(lang.endonym)
                        }
                    }
                }
            }
        }
    }
}
