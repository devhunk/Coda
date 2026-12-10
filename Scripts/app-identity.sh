#!/bin/bash
# Read the literal shared settings without evaluating configuration as shell code.
COMUSIC_IDENTITY_CONFIG="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/Config/AppIdentity.xcconfig"
comusic_setting() {
  awk -v key="$1" '$1 == key && $2 == "=" { sub(/^[^=]*=[[:space:]]*/, ""); sub(/[[:space:]]*$/, ""); print; exit }' "$COMUSIC_IDENTITY_CONFIG"
}
APP_NAME="$(comusic_setting COMUSIC_APP_NAME)"
BUNDLE_ID="$(comusic_setting COMUSIC_BUNDLE_IDENTIFIER)"
DEV_BUNDLE_ID="$BUNDLE_ID.dev"
REPO="$(comusic_setting COMUSIC_REPOSITORY)"
DEVELOPER_NAME="$(comusic_setting COMUSIC_DEVELOPER_NAME)"
