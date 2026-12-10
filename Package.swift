// swift-tools-version: 6.1
import Foundation
import PackageDescription

// Command Line Tools (no Xcode) ship Testing.framework outside the default
// search paths. Opt in with COMUSIC_CLT_TESTING=1 to wire it up so `swift test`
// works there; leave it unset with Xcode (and in CI), where these flags are
// unnecessary.
//
// After a full .build wipe on a CLT-only machine, `swift test` needs a
// two-phase dance (SPM's derived runner compiles without these settings, so
// its canImport(Testing) fails and it silently runs 0 tests; but exposing
// the swiftmodule during the test-target compile kills the framework
// autolink and the link fails with undefined Testing symbols):
//   1. Build once (COMUSIC_CLT_TESTING=1 swift build --build-tests) with NO
//      Testing.swiftmodule symlink present, so the test objects compile
//      against the framework (autolink intact).
//   2. ln -sfn "$CLT/Frameworks/Testing.framework/Versions/A/Modules/\
//      Testing.swiftmodule" .build/arm64-apple-macosx/debug/Modules/ ,
//      rm -rf .build/arm64-apple-macosx/debug/ComusicPackageTests.derived ,
//      then COMUSIC_CLT_TESTING=1 swift test — the runner regenerates with
//      Testing visible while the cached test objects keep their autolink
//      records.
let cltDeveloperDir = "/Library/Developer/CommandLineTools/Library/Developer"
let cltHasTesting = ProcessInfo.processInfo.environment["COMUSIC_CLT_TESTING"] == "1"
let cltTestingSwiftSettings: [SwiftSetting] = cltHasTesting
    ? [.unsafeFlags(["-F", cltDeveloperDir + "/Frameworks"])]
    : []
let cltTestingLinkerSettings: [LinkerSetting] = cltHasTesting
    ? [.unsafeFlags([
        "-F", cltDeveloperDir + "/Frameworks",
        "-Xlinker", "-rpath", "-Xlinker", cltDeveloperDir + "/Frameworks",
        "-Xlinker", "-rpath", "-Xlinker", cltDeveloperDir + "/usr/lib",
    ])]
    : []

let package = Package(
    name: "Comusic",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS("15.0"), .iOS("16.0"), .watchOS("10.0")],
    products: [
        .executable(name: "Comusic", targets: ["ComusicLauncher"]),
        .library(name: "ComusicMusicKit", targets: ["ComusicMusicKit"]),
        .library(name: "ComusicCore", targets: ["ComusicCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.5"),
    ],
    targets: [
        .target(
            name: "ComusicMusicKit",
            path: "Sources/ComusicMusicKit",
            resources: [.copy("API/QishuiVerificationAssets")],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
        .target(
            name: "ComusicCore",
            dependencies: [
                "ComusicMusicKit",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
                .target(name: "ComusicObjC", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/Comusic",
            exclude: ["Resources"],
            resources: [.copy("Features/Home/QishuiModeIcons")],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
        // Objective-C exception catching for the playback engine (macOS only):
        // AVFAudio reports some failures as NSExceptions Swift cannot catch.
        .target(
            name: "ComusicObjC",
            path: "Sources/ComusicObjC"
        ),
        .executableTarget(
            name: "ComusicLauncher",
            dependencies: [
                "ComusicCore",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/MacOS",
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ],
            linkerSettings: [
                // Sparkle.framework is embedded in Contents/Frameworks by Scripts/build-app.sh.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        // NOTE: Tests/StreamingPlaybackTests is deliberately NOT a target here.
        // Those files `@testable import DeckHarness`, a module that only exists
        // inside the throwaway package Scripts/test-streaming-playback.sh builds
        // in /tmp from Sources/Comusic/Core/Player/Streaming plus a few cache
        // helpers. Adding them as a .testTarget of this package would not
        // compile. Run them with `make test-streaming` (CI wires it in as a
        // non-blocking step, because one case asserts a real audio clock).
        .testTarget(
            name: "ComusicCoreTests",
            dependencies: [
                "ComusicMusicKit",
                "ComusicCore",
                .target(name: "ComusicObjC", condition: .when(platforms: [.macOS])),
            ],
            path: "Tests/ComusicCoreTests",
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ] + cltTestingSwiftSettings,
            linkerSettings: cltTestingLinkerSettings
        ),
    ]
)
