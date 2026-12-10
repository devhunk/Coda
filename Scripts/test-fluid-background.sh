#!/bin/bash
# Host-only checks of production artwork shader, appearance and beat envelopes.
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS_ROOT="$(mktemp -d /tmp/comusic-background-tests.XXXXXX)"
trap 'rm -rf "$HARNESS_ROOT"' EXIT
mkdir -p "$HARNESS_ROOT/Sources/ComusicCore" "$HARNESS_ROOT/Tests/ComusicCoreTests"
cat > "$HARNESS_ROOT/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.1
import PackageDescription
let package = Package(name: "ComusicBackgroundChecks", platforms: [.macOS(.v15)], targets: [
    .target(name: "ComusicCore", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "ComusicCoreTests", dependencies: ["ComusicCore"], swiftSettings: [.swiftLanguageMode(.v5)])
])
PACKAGE
for source in \
    Sources/Comusic/Core/PlatformCompatibility.swift \
    Sources/Comusic/Core/MainWindowVisibility.swift \
    Sources/Comusic/Core/Player/AudioSpectrum.swift \
    Sources/Comusic/DesignSystem/ArtworkPalette.swift \
    Sources/Comusic/Features/Player/NowPlayingFluidBackground.swift; do
    cp "$PROJECT_ROOT/$source" "$HARNESS_ROOT/Sources/ComusicCore/"
done
cp "$PROJECT_ROOT/Tests/ComusicCoreTests/FluidBackgroundTests.swift" "$HARNESS_ROOT/Tests/ComusicCoreTests/"
swift test --package-path "$HARNESS_ROOT"
