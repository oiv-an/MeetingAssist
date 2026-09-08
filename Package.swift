// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetingAssist",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "Vendor/FluidAudio")],
    targets: [
        .target(name: "MeetingCore"),
        .executableTarget(name: "MeetingAssist", dependencies: [
            "MeetingCore", .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .testTarget(name: "MeetingCoreTests", dependencies: ["MeetingCore"]),
        .testTarget(name: "MeetingAssistTests", dependencies: ["MeetingAssist", "MeetingCore"])
    ],
    swiftLanguageModes: [.v5]
)
