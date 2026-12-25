#!/usr/bin/env bash
# Assembles Foglio.app by hand — this is what replaces Xcode.
# Usage: scripts/bundle.sh [debug|release|dev]
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
SWIFT_BUILD=("$ROOT/scripts/swiftpm.sh" "$CONFIG" build)
APP="$ROOT/build/Foglio.app"
if [ "$CONFIG" = "dev" ]; then
  CONFIG=debug
  APP="$ROOT/build/Foglio Dev.app"
fi

# Just the app product. Building everything drags in the FoglioTests target,
# whose `@testable import` fails under -c release, where testability is off.
"${SWIFT_BUILD[@]}" -c "$CONFIG" --product Foglio
"${SWIFT_BUILD[@]}" -c "$CONFIG" --product FoglioMCP

BIN="$("${SWIFT_BUILD[@]}" -c "$CONFIG" --show-bin-path)"

# macOS reads this to decide whether an app gets Liquid Glass.
SDK="$(vtool -show-build "$BIN/Foglio" | awk '$1 == "sdk" { print int($2); exit }')"
[ "${SDK:-0}" -ge 26 ] || echo "warning: built for macOS SDK ${SDK:-unknown}, so the app has no Liquid Glass" >&2

# Refresh the known contents in place. macOS can protect signed application
# directories from removal even when their files are writable.
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Leave any running process mapped to its original executable during rebuilds.
for product in Foglio FoglioMCP; do
  target="$APP/Contents/MacOS/$product"
  cp "$BIN/$product" "$target.next.$$"
  mv -f "$target.next.$$" "$target"
done

# SwiftPM emits resources as a .bundle next to the binary; fold its contents
# into Contents/Resources so Bundle.main can find them (fonts, etc).
# SwiftPM names it <package>_<target>.bundle. Copy it wholesale rather than
# flattening it: Bundle.module looks for the bundle itself, not loose files.
for res in "$BIN"/Foglio_*.bundle; do
  [ -d "$res" ] && cp -R "$res" "$APP/Contents/Resources/"
done

# Icon: refresh when its source changes; compiler cache lives in the build
# folder so restricted runners can generate the same resource locally.
if [ ! -f "$ROOT/build/Foglio.icns" ] || [ "$ROOT/scripts/make-icon.swift" -nt "$ROOT/build/Foglio.icns" ]; then
  mkdir -p "$ROOT/build/IconModuleCache"
  swift -module-cache-path "$ROOT/build/IconModuleCache" scripts/make-icon.swift >/dev/null
fi
[ -f "$ROOT/build/Foglio.icns" ] && cp "$ROOT/build/Foglio.icns" "$APP/Contents/Resources/Foglio.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>              <string>Foglio</string>
  <key>CFBundleDisplayName</key>       <string>Foglio</string>
  <key>CFBundleExecutable</key>        <string>Foglio</string>
  <key>CFBundleIconFile</key>          <string>Foglio</string>
  <key>CFBundleIdentifier</key>        <string>com.priyadharshan.foglio</string>
  <key>CFBundlePackageType</key>       <string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.5.0</string>
  <key>CFBundleVersion</key>           <string>10</string>
  <key>LSMinimumSystemVersion</key>    <string>14.0</string>
  <key>NSHighResolutionCapable</key>   <true/>
  <key>ATSApplicationFontsPath</key>   <string>Fonts</string>

  <!-- EventKit refuses to prompt (and the app traps) without these. -->
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Foglio shows today's meetings beside your notes and tasks. Your calendar data stays on this Mac.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>Foglio shows today's meetings beside your notes and tasks. Your calendar data stays on this Mac.</string>
</dict>
</plist>
PLIST

if [ "$APP" = "$ROOT/build/Foglio Dev.app" ]; then
  plutil -replace CFBundleIdentifier -string com.priyadharshan.foglio.dev "$APP/Contents/Info.plist"
  plutil -replace CFBundleName -string "Foglio Dev" "$APP/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "Foglio Dev" "$APP/Contents/Info.plist"

  # Sign-in settings come from the environment or .env. Nothing else in .env is read.
  setting() {
    if [ -n "${!1:-}" ]; then echo "${!1}"; elif [ -f .env ]; then sed -n "s/^$1=//p" .env | tail -1; fi
  }
  ISSUER="$(setting FOGLIO_SIGN_IN_ISSUER)"
  CLIENT_ID="$(setting FOGLIO_SIGN_IN_CLIENT_ID)"
  SERVER="$(setting FOGLIO_SERVER_URL)"
  if [ -n "$CLIENT_ID$SERVER" ]; then
    if [ -z "$ISSUER" ] || [ -z "$CLIENT_ID" ]; then
      echo "Set both FOGLIO_SIGN_IN_ISSUER and FOGLIO_SIGN_IN_CLIENT_ID to use sign-in or another server." >&2
      exit 1
    fi
    plutil -replace FoglioSignInIssuer -string "$ISSUER" "$APP/Contents/Info.plist"
    plutil -replace FoglioSignInClientID -string "$CLIENT_ID" "$APP/Contents/Info.plist"
    [ -z "$SERVER" ] || plutil -replace FoglioServerURL -string "$SERVER" "$APP/Contents/Info.plist"
    echo "sign-in: $ISSUER, server: ${SERVER:-http://127.0.0.1:8788}"
  fi
fi

# Ad-hoc signature — enough to run locally. A real identity is only needed once
# we ship or once EventKit's permission prompt comes into play.
codesign --force --sign - "$APP/Contents/MacOS/FoglioMCP" >/dev/null 2>&1
codesign --force --sign - "$APP" >/dev/null 2>&1

echo "built $APP"
du -sh "$APP" | awk '{print "size: " $1}'
