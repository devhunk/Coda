#!/bin/bash
#
# check-no-silent-skips.sh — keep playback tests from passing without testing.
#
# WHY THIS EXISTS
# ---------------
# PlaybackEngineSmokeTests and TransitionSegmentTests begin most of their tests
# with a guard on a shared audio-output probe. That guard used to read
#
#     guard await audioOutputAvailable.value else { return }
#
# A bare `return` is recorded by Swift Testing as a PASS, not a skip. On a
# machine with no usable audio output — a GitHub-hosted macOS runner exposes an
# output that starts but whose clock never advances — every one of those tests
# went green without running a single assertion. The largest test file in the
# repo then reported 100% green while having checked nothing.
#
# The guard now calls `Test.cancel(...)`, which Swift Testing records as a
# genuine skip: the test report says so, and the count of skips is visible.
#
# This script therefore has two jobs:
#   1. FAIL if any silent `else { return }` form comes back.
#   2. FAIL if the number of visible skips drops, which would mean playback
#      coverage disappeared without anyone deciding to remove it.
#
# USAGE
#   Scripts/check-no-silent-skips.sh              # CI and local default
#   EXPECTED=36 Scripts/check-no-silent-skips.sh  # local experiment only
#
# EXIT STATUS
#   0  no silent skips, and the visible-skip count matches the expectation
#   1  a silent skip reappeared, or the visible-skip count changed

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ ! -d Tests ]; then
    echo "ERROR: no Tests directory at $ROOT" >&2
    exit 1
fi

# Committed number of visible audio-probe skips in the test tree.
# At the time this check was added: 29 in PlaybackEngineSmokeTests.swift and
# 6 in TransitionSegmentTests.swift.
EXPECTED="${EXPECTED:-35}"

# The form that must never come back: a guard on the probe whose body is a bare
# return. Spacing-tolerant and blind to a trailing comment.
SILENT_PATTERN='guard[[:space:]]+(await[[:space:]]+)?audioOutputAvailable\.value[[:space:]]+else[[:space:]]*\{[[:space:]]*return[[:space:]]*\}'

# The form that is correct: the guard cancels the test, which the reporter
# records as a skip. Two lines, so it is counted per opening guard line.
VISIBLE_PATTERN='guard[[:space:]]+(await[[:space:]]+)?audioOutputAvailable\.value[[:space:]]+else[[:space:]]*\{'

count() {
    local matches count
    matches="$(grep -rnoE "$1" Tests --include='*.swift' || true)"
    if [ -n "$matches" ]; then
        count="$(printf '%s\n' "$matches" | wc -l | tr -d ' ')"
    else
        count=0
    fi
    printf '%s' "$count"
}

SILENT="$(count "$SILENT_PATTERN")"
VISIBLE="$(count "$VISIBLE_PATTERN")"

# Any guard mentioning the probe, whatever shape its body takes.
GUARDS="$(count 'guard.*audioOutputAvailable')"

echo "Playback-test audio-probe guards"
echo "  guards total:        $GUARDS"
echo "  visible skips:       $VISIBLE  (guard ... else { Test.cancel(...) })"
echo "  silent returns:      $SILENT   (guard ... else { return }) — must be 0"
echo "  expected visible:    $EXPECTED"
echo ""

if [ "$SILENT" -ne 0 ]; then
    echo "REGRESSION: a silent audio-probe skip came back." >&2
    echo "" >&2
    echo "A guard whose body is a bare 'return' is recorded by Swift Testing as a" >&2
    echo "PASS. On a machine with no usable audio clock the test then proves nothing" >&2
    echo "while the report stays green." >&2
    echo "" >&2
    echo "Use 'Test.cancel(\"no usable audio output clock on this machine\")' instead." >&2
    echo "" >&2
    echo "Sites:" >&2
    grep -rnoE "$SILENT_PATTERN" Tests --include='*.swift' | sed 's/^/  /' >&2 || true
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        echo "::error::Playback tests are silently passing again: $SILENT bare-return skip(s). Use Test.cancel(...)."
    fi
    exit 1
fi

# A guard that is neither the silent form nor a two-line Test.cancel body would
# be invisible to both counts, so make sure every guard is accounted for.
if [ "$VISIBLE" -ne "$GUARDS" ]; then
    echo "UNCLASSIFIED: $GUARDS guards mention the audio probe but only $VISIBLE open" >&2
    echo "a block this script recognises." >&2
    echo "" >&2
    echo "A guard was rewritten in a shape the patterns do not cover, so its body is" >&2
    echo "unchecked. Restore 'guard await audioOutputAvailable.value else { ... }', or" >&2
    echo "teach VISIBLE_PATTERN in Scripts/check-no-silent-skips.sh the new shape." >&2
    echo "" >&2
    echo "Guards found:" >&2
    grep -rnoE 'guard.*audioOutputAvailable' Tests --include='*.swift' | sed 's/^/  /' >&2 || true
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        echo "::error::The skip check cannot classify all guards: $GUARDS guards, $VISIBLE recognised. Update Scripts/check-no-silent-skips.sh."
    fi
    exit 1
fi

if [ "$VISIBLE" -ne "$EXPECTED" ]; then
    echo "MISMATCH: the number of visibly skipped playback tests changed." >&2
    echo "" >&2
    echo "  expected: $EXPECTED" >&2
    echo "  found:    $VISIBLE" >&2
    echo "" >&2
    echo "Each of these is a test that skips itself when the machine has no usable" >&2
    echo "audio clock — the normal state of a hosted CI runner. A drop means playback" >&2
    echo "coverage disappeared without anyone deciding to remove it." >&2
    echo "" >&2
    echo "Confirm what changed, then update EXPECTED in" >&2
    echo "Scripts/check-no-silent-skips.sh." >&2
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        echo "::error::Playback skip count changed: $VISIBLE visible skips, expected $EXPECTED. Confirm coverage before updating the script."
    fi
    exit 1
fi

echo "OK: no silent skips; $VISIBLE guards skip visibly, as committed."
echo "Playback tests report a real skip (not a pass) when there is no audio clock."
exit 0
