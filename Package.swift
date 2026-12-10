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
        // The real firmware code (Firmware/keyloom.c) on a model of the radio, for the tests below.
        .target(
            name: "KeyloomFirmwareSim",
            path: "Tests/FirmwareSim",
            cSettings: [.headerSearchPath("stub"), .unsafeFlags(["-w"])]
        ),
        .testTarget(
            name: "KeyloomDeviceTests",
            dependencies: ["KeyloomDevice", "KeyloomCore", "KeyloomFirmwareSim"],
            swiftSettings: [.unsafeFlags(["-plugin-path", testingMacros])]
        ),
    ]
)
