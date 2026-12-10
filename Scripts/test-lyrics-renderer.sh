#!/bin/bash
# Host-only tests of the actual typography/timing sources, independent of
# unrelated application test targets. Never invokes iOS automation.
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS_ROOT="$(mktemp -d /tmp/comusic-lyrics-tests.XXXXXX)"
trap 'rm -rf "$HARNESS_ROOT"' EXIT
mkdir -p "$HARNESS_ROOT/Sources/ComusicCore" "$HARNESS_ROOT/Tests/ComusicCoreTests"
cat > "$HARNESS_ROOT/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.1
import PackageDescription
let package = Package(name: "ComusicLyricsChecks", platforms: [.macOS(.v15)], targets: [
    .target(name: "ComusicCore", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "ComusicCoreTests", dependencies: ["ComusicCore"], swiftSettings: [.swiftLanguageMode(.v5)])
])
PACKAGE
for source in \
    Sources/Comusic/Core/PlatformCompatibility.swift \
    Sources/Comusic/DesignSystem/RubyText.swift \
    Sources/Comusic/Features/Player/KaraokeGlyphRenderer.swift \
    Sources/ComusicMusicKit/Lyrics/LyricModels.swift \
    Sources/ComusicMusicKit/Lyrics/LyricTimingTextAttribute.swift \
    Sources/ComusicMusicKit/Lyrics/TimedLyricTextBuilder.swift \
    Sources/ComusicMusicKit/Lyrics/LyricWordSegmenter.swift \
    Sources/ComusicMusicKit/Lyrics/LyricLongToneEmphasis.swift \
    Sources/ComusicMusicKit/Lyrics/LyricHighlightRevealProgress.swift; do
    cp "$PROJECT_ROOT/$source" "$HARNESS_ROOT/Sources/ComusicCore/"
done
# Use the production model declarations without the API/parser dependencies.
python3 - "$PROJECT_ROOT" "$HARNESS_ROOT" <<'PY'
import pathlib, re, sys
root, harness = map(pathlib.Path, sys.argv[1:])
models = re.split(r'(?:public\s+)?struct ParsedLyrics:', (root / 'Sources/ComusicMusicKit/Models/LyricsParser.swift').read_text())[0]
ruby = (root / 'Sources/ComusicMusicKit/Models/Furigana/RubyAligner.swift').read_text().split('/// Splits a word')[0]
(harness / 'Sources/ComusicCore/Models.swift').write_text(models + '\n' + ruby)
PY
cp "$PROJECT_ROOT/Tests/ComusicCoreTests/KaraokeGlyphVisualStateTests.swift" "$HARNESS_ROOT/Tests/ComusicCoreTests/"
cp "$PROJECT_ROOT/Tests/ComusicCoreTests/KaraokeGlyphRendererTests.swift" "$HARNESS_ROOT/Tests/ComusicCoreTests/"
swift test --package-path "$HARNESS_ROOT"
