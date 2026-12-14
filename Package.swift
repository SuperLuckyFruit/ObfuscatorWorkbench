// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ObfuscatorWorkbench",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "WorkbenchModels", targets: ["WorkbenchModels"]),
        .library(name: "ProfileStore", targets: ["ProfileStore"]),
        .library(name: "LanguageEngines", targets: ["LanguageEngines"]),
        .library(name: "StructureAndRuntime", targets: ["StructureAndRuntime"]),
        .library(name: "ProjectAndAssetSync", targets: ["ProjectAndAssetSync"]),
        .library(name: "BinaryIPAPipeline", targets: ["BinaryIPAPipeline"]),
        .library(name: "BuildExporter", targets: ["BuildExporter"]),
        .library(name: "AuditAndReport", targets: ["AuditAndReport"]),
        .executable(name: "obf-workbench", targets: ["WorkbenchCLI"]),
        .executable(name: "ObfuscatorWorkbenchApp", targets: ["WorkbenchApp"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "WorkbenchModels",
            dependencies: []
        ),
        .target(
            name: "ProfileStore",
            dependencies: ["WorkbenchModels"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "ProjectAndAssetSync",
            dependencies: ["WorkbenchModels", "ProfileStore"],
            linkerSettings: [
                .linkedFramework("SpriteKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics"),
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "BuildExporter",
            dependencies: ["WorkbenchModels"]
        ),
        .target(
            name: "LanguageEngines",
            dependencies: ["WorkbenchModels", "ProfileStore"],
            linkerSettings: [
                .linkedFramework("JavaScriptCore")
            ]
        ),
        .target(
            name: "BinaryIPAPipeline",
            dependencies: ["WorkbenchModels", "ProfileStore", "ProjectAndAssetSync", "LanguageEngines"],
            linkerSettings: [
                .linkedFramework("JavaScriptCore")
            ]
        ),
        .target(
            name: "StructureAndRuntime",
            dependencies: ["WorkbenchModels", "ProfileStore", "LanguageEngines", "ProjectAndAssetSync"]
        ),
        .target(
            name: "AuditAndReport",
            dependencies: ["WorkbenchModels", "ProfileStore", "BinaryIPAPipeline", "ProjectAndAssetSync"],
            linkerSettings: [
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "WorkbenchCLI",
            dependencies: [
                "WorkbenchModels",
                "ProfileStore",
                "LanguageEngines",
                "StructureAndRuntime",
                "ProjectAndAssetSync",
                "BinaryIPAPipeline",
                "BuildExporter",
                "AuditAndReport"
            ]
        ),
        .executableTarget(
            name: "WorkbenchApp",
            dependencies: [
                "WorkbenchModels",
                "ProfileStore",
                "LanguageEngines",
                "StructureAndRuntime",
                "ProjectAndAssetSync",
                "BinaryIPAPipeline",
                "BuildExporter",
                "AuditAndReport"
            ],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("Charts")
            ]
        ),
        .target(name: "FixtureSupport", path: "Tests/FixtureSupport"),
        .testTarget(
            name: "WorkbenchAppTests",
            dependencies: ["WorkbenchApp", "WorkbenchModels", "ProfileStore", "BuildExporter", "BinaryIPAPipeline"]
        ),
        .testTarget(
            name: "UnitTests",
            dependencies: [
                "FixtureSupport",
                "WorkbenchModels",
                "ProfileStore",
                "LanguageEngines",
                "StructureAndRuntime",
                "ProjectAndAssetSync",
                "BinaryIPAPipeline",
                "BuildExporter",
                "AuditAndReport"
            ]
        ),
        .testTarget(
            name: "OrchardProbeE2ETests",
            dependencies: [
                "FixtureSupport",
                "WorkbenchModels",
                "ProfileStore",
                "LanguageEngines",
                "StructureAndRuntime",
                "ProjectAndAssetSync",
                "BinaryIPAPipeline",
                "BuildExporter",
                "AuditAndReport"
            ]
        )
    ]
)
