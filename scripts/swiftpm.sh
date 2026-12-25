#!/usr/bin/env bash
# Keep app, MCP and test builds on the same SDK and scratch directory.
set -euo pipefail
CONFIG="$1"
ACTION="$2"
shift 2
SWIFT_BUILD=(swift "$ACTION")
# Some restricted macOS runners cannot create SwiftPM's nested sandbox.
# Opt in for those environments; ordinary local builds retain the default.
if [ "${FOGLIO_DISABLE_SWIFT_SANDBOX:-0}" = "1" ]; then
  SWIFT_BUILD+=(--disable-sandbox)
fi
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if [ "$CONFIG" = "dev" ]; then
  SWIFT_BUILD+=(--scratch-path "$ROOT/.build/dev" -Xswiftc -DFOGLIO_DEV)
fi

# The standalone macOS 27 command line tools can omit the SwiftUI macro plugin.
CLT=/Library/Developer/CommandLineTools
if [ "$(xcode-select -p)" = "$CLT" ] && [ -d "$CLT/SDKs/MacOSX26.sdk" ] &&
     [[ "$(xcrun --sdk macosx --show-sdk-version)" == 27.* ]] &&
     [ ! -f "$CLT/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]; then
    SWIFT_BUILD+=(--build-system native --sdk "$CLT/SDKs/MacOSX26.sdk")
else
  # Xcode 27's SwiftPM records the oldest supported macOS as the SDK. macOS then
  # treats Foglio as an old app and leaves out Liquid Glass and current controls.
  SWIFT_BUILD+=(-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --sdk macosx --show-sdk-version)")
fi

exec "${SWIFT_BUILD[@]}" "$@"
