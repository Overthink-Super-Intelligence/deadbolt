// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Deadbolt",
    platforms: [.macOS(.v14)],
    targets: [
        // Shared types, paths and the request/state file format.
        .target(name: "DeadboltCore"),
        // Task mode's on-device model (Apple Foundation Models, when available).
        .target(name: "DeadboltJudge", dependencies: ["DeadboltCore"]),
        // Root LaunchDaemon: owns the timer, kills apps, edits /etc/hosts.
        .executableTarget(name: "deadboltd", dependencies: ["DeadboltCore"]),
        // Per-user LaunchAgent: watches browser tabs for blocked searches/sites.
        .executableTarget(name: "DeadboltAgent", dependencies: ["DeadboltCore", "DeadboltJudge"]),
        // SwiftUI app for configuring and starting a block.
        .executableTarget(name: "Deadbolt", dependencies: ["DeadboltCore", "DeadboltJudge"]),
        // Command-line client (status / start / add).
        .executableTarget(name: "deadboltctl", dependencies: ["DeadboltCore", "DeadboltJudge"]),
        .testTarget(name: "DeadboltTests", dependencies: ["DeadboltCore", "DeadboltJudge"]),
    ]
)
