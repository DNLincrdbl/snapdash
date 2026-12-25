#!/bin/bash
# Builds Snapdash, installs it to ~/Applications and starts it.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --sdk macosx --find swiftc >/dev/null 2>&1; then
  echo "No Swift compiler found. Run: xcode-select --install"; exit 1
fi

APP="build/Snapdash.app"
DEST="$HOME/Applications/Snapdash.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$HOME/Applications"

TARGET="$(uname -m)-apple-macos26.0"
LIB="build/lib"
mkdir -p "$LIB"

# The terminal engine is only rebuilt when its source or the compiler changes.
STAMP="$( (xcrun swiftc --version 2>/dev/null; find Vendor/SwiftTerm -name '*.swift' | LC_ALL=C sort | xargs cat) | shasum | cut -d' ' -f1)"
if [ "$(cat "$LIB/stamp" 2>/dev/null || true)" != "$STAMP" ] || [ ! -f "$LIB/libSwiftTerm.a" ]; then
  echo "Building the terminal engine (first time only, this takes longer)…"
  find Vendor/SwiftTerm -name '*.swift' | LC_ALL=C sort > "$LIB/sources.txt"
  xcrun --sdk macosx swiftc -O -whole-module-optimization -swift-version 5 -suppress-warnings -parse-as-library \
    -target "$TARGET" -module-name SwiftTerm -emit-module -emit-module-path "$LIB/SwiftTerm.swiftmodule" \
    -emit-library -static -o "$LIB/libSwiftTerm.a" @"$LIB/sources.txt"
  echo "$STAMP" > "$LIB/stamp"
fi

echo "Building Snapdash…"
xcrun --sdk macosx swiftc -O -whole-module-optimization -swift-version 5 \
  -target "$TARGET" -module-name Snapdash -I "$LIB" -L "$LIB" -lSwiftTerm \
  Sources/*.swift -o "$APP/Contents/MacOS/Snapdash"

cp Info.plist "$APP/Contents/Info.plist"
cp Snapdash.icns "$APP/Contents/Resources/Snapdash.icns"
cp Vendor/SwiftTerm/LICENSE "$APP/Contents/Resources/SwiftTerm-LICENSE.txt"

# A stable signature lets macOS recognise the app after an update, so permissions are kept.
ID="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development|Mac Developer|Developer ID Application/ && !f {print $2; f=1}')"
if [ -n "$ID" ]; then
  echo "Signing with your developer certificate (if asked for a password, choose Always Allow)…"
  codesign --force --timestamp=none --sign "$ID" "$APP"
else
  codesign --force --sign - "$APP"
  echo "NOTE: no developer certificate found, so macOS will ask for permissions again after every build."
  echo "Xcode > Settings > Accounts > Manage Certificates > + > Apple Development, then run this again."
fi

RUNNING="$HOME/Library/Application Support/Snapdash/running"
if pgrep -x Snapdash >/dev/null && [ -s "$RUNNING" ]; then
  echo; echo "These are running in Snapdash's terminal and will stop if you update now:"; sed 's/^/  /' "$RUNNING"; echo
  read -r -p "Update anyway? [y/N] " A
  case "$A" in i|I|y|Y) ;; *) echo "OK. The new build is waiting here: $APP"; exit 0 ;; esac
fi
pkill -x Snapdash 2>/dev/null && sleep 0.5 || true
ditto "$APP" "$DEST"
open "$DEST"
echo "Done! Press ⌘ ⇧ Space to open Snapdash, unless you changed the shortcut."
