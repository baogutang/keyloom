// swift-tools-version: 6.2
import PackageDescription

let testingMacros = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"

let package = Package(
    name: "Keyloom",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "KeyloomCore"),
        .target(name: "KeyloomDevice", dependencies: ["KeyloomCore"]),
        .executableTarget(
            name: "Keyloom",
            dependencies: ["KeyloomCore", "KeyloomDevice"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "KeyloomCoreTests",
            dependencies: ["KeyloomCore"],
            swiftSettings: [.unsafeFlags(["-plugin-path", testingMacros])]
        ),
    ]
)
