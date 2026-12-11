#!/bin/zsh
set -euo pipefail

# Xcode Cloud runs this after xcodebuild and before distributing the archive to
# TestFlight. "What to Test" is read from TestFlight/WhatToTest.<locale>.txt.
if [[ -z "${CI_APP_STORE_SIGNED_APP_PATH:-}" ]]; then
  exit 0
fi

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
testflight_dir="${project_dir}/TestFlight"

mkdir -p "$testflight_dir"

notes="$(git -C "$project_dir" log -1 --pretty=format:%B)"
if [[ -z "$notes" ]]; then
  notes="$(git -C "$project_dir" log -1 --pretty=format:%s)"
fi

# TestFlight accepts at most 4000 characters for this field.
notes="${notes[1,3900]}"

for locale in en-US zh-Hans; do
  printf '%s\n' "$notes" > "${testflight_dir}/WhatToTest.${locale}.txt"
done
