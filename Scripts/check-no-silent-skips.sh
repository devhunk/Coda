#!/bin/bash
#
# check-no-silent-skips.sh — fail when the playback tests quietly stop testing.
#
# WHY THIS EXISTS
# ---------------
# PlaybackEngineSmokeTests and TransitionSegmentTests begin most of their tests
# with
#
#     guard await audioOutputAvailable.value else { return }
#
# A bare `return` is recorded by Swift Testing as a PASS, not a skip. On a
# machine with no usable audio output — a GitHub-hosted macOS runner exposes an
# output that starts but whose clock never advances — every one of those tests
# goes green without running a single assertion. The largest test file in the
# repo then reports 100% green while having checked nothing.
#
# The real fix is `try throw Skip(...)` in the test sources. That is a test
# source change, so until it happens CI proves the situation instead of
# trusting it: count the silent-skip sites and compare against the number
# committed below. When the count moves, someone has to confirm which coverage
# was added or lost before bumping EXPECTED.
#
# USAGE
#   Scripts/check-no-silent-skips.sh              # CI and local default
#   EXPECTED=36 Scripts/check-no-silent-skips.sh  # local experiment only
#
# EXIT STATUS
#   0  count matches the committed expectation
#   1  count differs, or no expectation can be read

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ ! -d Tests ]; then
    echo "ERROR: no Tests directory at $ROOT" >&2
    exit 1
fi

# Committed number of silent-skip sites in the test tree.
# At the time this check was added: 29 in PlaybackEngineSmokeTests.swift and
# 6 in TransitionSegmentTests.swift.
EXPECTED="${EXPECTED:-35}"

# The guard that swallows a missing audio device. Spacing-tolerant and blind to
# a trailing comment, so reformatting alone does not move the number.
PATTERN='guard[[:space:]]+(await[[:space:]]+)?audioOutputAvailable\.value[[:space:]]+else[[:space:]]*\{[[:space:]]*return[[:space:]]*\}'

# Every line that mentions the probe in a guard, whatever form the body takes.
# If this outnumbers the one-line form above, someone rewrote a guard and the
# count would otherwise fall without anyone noticing.
GUARD_PATTERN='guard.*audioOutputAvailable'

# One match per line; -o means each hit is exactly one output line, so a plain
# line count is the site count.
MATCHES="$(grep -rnoE "$PATTERN" Tests --include='*.swift' || true)"
if [ -n "$MATCHES" ]; then
    FOUND="$(printf '%s\n' "$MATCHES" | wc -l | tr -d ' ')"
else
    FOUND=0
fi

GUARDS="$(grep -rnoE "$GUARD_PATTERN" Tests --include='*.swift' || true)"
if [ -n "$GUARDS" ]; then
    GUARD_TOTAL="$(printf '%s\n' "$GUARDS" | wc -l | tr -d ' ')"
else
    GUARD_TOTAL=0
fi

echo "Silent playback-test skips (guard ... audioOutputAvailable.value else { return })"
echo "  expected:      $EXPECTED"
echo "  found:         $FOUND"
echo "  guards total:  $GUARD_TOTAL  (every 'guard ... audioOutputAvailable' line)"
echo ""
if [ "$FOUND" -gt 0 ]; then
    echo "  Per file:"
    # Derived from the same match list, so these always add up to "found".
    printf '%s\n' "$MATCHES" | cut -d: -f1 | sort | uniq -c | while read -r count file; do
        printf '    %4s  %s\n' "$count" "$file"
    done
fi

if [ "$GUARD_TOTAL" -ne "$FOUND" ]; then
    echo ""
    echo "UNCLASSIFIED: $GUARD_TOTAL guards mention the audio probe but only $FOUND have" >&2
    echo "the counted one-line form 'guard await audioOutputAvailable.value else { return }'." >&2
    echo "" >&2
    echo "A guard was rewritten across lines or in a different shape, so this check" >&2
    echo "can no longer see it and its count would silently drop. Restore the one-line" >&2
    echo "form, or teach PATTERN in Scripts/check-no-silent-skips.sh the new shape." >&2
    echo "" >&2
    echo "Guards found:" >&2
    printf '%s\n' "$GUARDS" | sed 's/^/  /' >&2
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        echo "::error::The silent-skip check cannot classify all guards: $GUARD_TOTAL guards, $FOUND in the expected one-line form. Update Scripts/check-no-silent-skips.sh."
    fi
    exit 1
fi

if [ "$FOUND" -ne "$EXPECTED" ]; then
    echo ""
    echo "MISMATCH: the playback suite's silent-skip count changed." >&2
    echo "" >&2
    echo "  expected: $EXPECTED" >&2
    echo "  found:    $FOUND" >&2
    echo "" >&2
    echo "Every 'guard await audioOutputAvailable.value else { return }' is a test" >&2
    echo "that PASSES without asserting anything whenever the machine has no usable" >&2
    echo "audio output — which is the normal state of a hosted CI runner. A change in" >&2
    echo "this count means playback coverage grew or silently disappeared." >&2
    echo "" >&2
    echo "A human must confirm what changed, then update EXPECTED in" >&2
    echo "Scripts/check-no-silent-skips.sh (and preferably replace the bare return" >&2
    echo "with 'throw Skip(...)' so the skip is visible in the test report)." >&2
    echo "" >&2
    echo "Sites found:" >&2
    if [ -n "$MATCHES" ]; then
        printf '%s\n' "$MATCHES" | sed 's/^/  /' >&2
    else
        echo "  (none)" >&2
    fi
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        echo "::error::Playback tests silently skip themselves: found $FOUND silent-skip sites, expected $EXPECTED. Confirm coverage before updating Scripts/check-no-silent-skips.sh."
    fi
    exit 1
fi

echo ""
echo "OK: $FOUND silent-skip sites, same as the committed expectation."
echo "Playback tests still return early without asserting on an audio-less runner;"
echo "this check pins the count so it cannot grow unnoticed."
exit 0
