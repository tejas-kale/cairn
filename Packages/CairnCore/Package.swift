// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CairnCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "CairnModel", targets: ["CairnModel"]),
        .library(name: "CairnLibrary", targets: ["CairnLibrary"]),
        .library(name: "CairnQueue", targets: ["CairnQueue"]),
        .library(name: "CairnNotifications", targets: ["CairnNotifications"]),
        .library(name: "CairnMetadata", targets: ["CairnMetadata"]),
        .library(name: "CairnPieces", targets: ["CairnPieces"]),
        .library(name: "CairnLookback", targets: ["CairnLookback"]),
        .library(name: "CairnImport", targets: ["CairnImport"]),
        .library(name: "CairnSessions", targets: ["CairnSessions"]),
    ],
    targets: [
        .target(name: "CairnModel"),
        .target(name: "CairnLibrary", dependencies: ["CairnModel"]),
        .target(name: "CairnQueue", dependencies: ["CairnModel"]),
        .target(name: "CairnNotifications", dependencies: ["CairnModel", "CairnQueue"]),
        .target(name: "CairnMetadata", dependencies: ["CairnModel"]),
        .target(name: "CairnPieces", dependencies: ["CairnModel", "CairnLibrary"]),
        .target(name: "CairnLookback", dependencies: ["CairnModel"]),
        .target(name: "CairnImport", dependencies: ["CairnModel", "CairnLibrary", "CairnMetadata", "CairnQueue"]),
        .target(name: "CairnSessions", dependencies: ["CairnModel", "CairnQueue"]),
        .testTarget(name: "CairnModelTests", dependencies: ["CairnModel"]),
        .testTarget(name: "CairnLibraryTests", dependencies: ["CairnLibrary", "CairnModel"]),
        .testTarget(name: "CairnQueueTests", dependencies: ["CairnQueue", "CairnModel"]),
        .testTarget(name: "CairnNotificationsTests", dependencies: ["CairnNotifications", "CairnModel", "CairnQueue"]),
        .testTarget(name: "CairnMetadataTests", dependencies: ["CairnMetadata", "CairnModel"]),
        .testTarget(name: "CairnPiecesTests", dependencies: ["CairnPieces", "CairnModel", "CairnLibrary"]),
        .testTarget(name: "CairnLookbackTests", dependencies: ["CairnLookback", "CairnModel"]),
        .testTarget(
            name: "CairnImportTests",
            dependencies: ["CairnImport", "CairnModel", "CairnLibrary", "CairnMetadata", "CairnQueue"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "CairnSessionsTests", dependencies: ["CairnSessions", "CairnModel", "CairnQueue"]),
    ]
)
