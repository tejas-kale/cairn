// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CairnCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CairnModel", targets: ["CairnModel"]),
        .library(name: "CairnLibrary", targets: ["CairnLibrary"]),
    ],
    targets: [
        .target(name: "CairnModel"),
        .target(name: "CairnLibrary", dependencies: ["CairnModel"]),
        .testTarget(name: "CairnModelTests", dependencies: ["CairnModel"]),
        .testTarget(name: "CairnLibraryTests", dependencies: ["CairnLibrary", "CairnModel"]),
    ]
)
