// swift-tools-version: 5.10
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let package = Package(
    name: "MacTime",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacTime", targets: ["MacTimeApp"]),
        .executable(name: "MacTimeDaemon", targets: ["MacTimeDaemon"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3"),
        .target(name: "TimeCore"),
        .target(name: "ServiceKit", dependencies: ["TimeCore", "CSQLite"]),
        .executableTarget(name: "MacTimeApp", dependencies: ["TimeCore", "ServiceKit"],
            linkerSettings: [.linkedFramework("Carbon")]),
        .executableTarget(name: "MacTimeDaemon", dependencies: ["TimeCore", "ServiceKit"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", root + "/Configuration/DaemonInfo.plist"])]),
        .testTarget(name: "TimeCoreTests", dependencies: ["TimeCore", "ServiceKit"])
    ],
    swiftLanguageVersions: [.v5]
)
