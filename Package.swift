// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JustSay",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "JustSay", targets: ["JustSayApp"]),
        .executable(name: "justsay-probe", targets: ["JustSayProbe"]),
        .executable(name: "justsay-eval", targets: ["JustSayEval"]),
    ],
    targets: [
        // Pure Swift: command grammar, element matching, safety policy, action log.
        // No AppKit, fully unit-tested. Start here if you're new to the codebase.
        .target(name: "JustSayCore"),

        // macOS Accessibility: reads the screen as numbered elements and performs actions.
        .target(name: "JustSayAX", dependencies: ["JustSayCore"]),

        // Push-to-talk speech-to-text behind the `Transcriber` protocol. On-device only.
        .target(name: "JustSayVoice"),

        // The menu-bar app: command bar, numbered overlay, onboarding, global shortcuts.
        .executableTarget(name: "JustSayApp", dependencies: ["JustSayCore", "JustSayAX", "JustSayVoice", "JustSayPlanner"]),

        // Read-only permissions probe for roadmap experiment E3.
        .executableTarget(name: "JustSayProbe", dependencies: ["JustSayAX", "JustSayPlanner"]),

        // Planner backends: Apple's on-device model, or a llama.cpp server on loopback.
        .target(name: "JustSayPlanner", dependencies: ["JustSayCore"]),

        // Scores the fast path and, optionally, a local planner on Evals/commands.jsonl.
        .executableTarget(name: "JustSayEval", dependencies: ["JustSayCore", "JustSayPlanner"]),

        .testTarget(name: "JustSayCoreTests", dependencies: ["JustSayCore"]),
    ]
)
