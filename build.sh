#!/bin/bash
# Builds everything into ./build (no root needed).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"
OUT=build
rm -rf "$OUT"; mkdir -p "$OUT"

# Icon: regenerate Icon/AppIcon.icns from Icon/make-icon.swift if it's missing.
if [[ ! -f Icon/AppIcon.icns ]]; then
  tmp="$(mktemp -d)"; set_dir="$tmp/AppIcon.iconset"; mkdir "$set_dir"
  # Compiled rather than run with `swift file.swift`, whose interpreter can crash on it.
  xcrun swiftc -O Icon/make-icon.swift -o "$tmp/make-icon"
  "$tmp/make-icon" Icon/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s Icon/icon-1024.png --out "$set_dir/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Icon/icon-1024.png --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set_dir" -o Icon/AppIcon.icns
  rm -rf "$tmp"
fi

make_app() { # name exec bundle-id extra-plist-xml
  local app="$OUT/$1.app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$BIN/$2" "$app/Contents/MacOS/$1"
  cp Icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$3</string>
  <key>CFBundleName</key><string>$1</string>
  <key>CFBundleExecutable</key><string>$1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  $4
</dict></plist>
PLIST
  codesign --force --sign - "$app" >/dev/null
}

make_app Deadbolt Deadbolt com.deadbolt.app ""
make_app DeadboltAgent DeadboltAgent com.deadbolt.agent \
  "<key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Deadbolt checks your open tabs during a block so blocked searches and sites get closed.</string>"
cp "$BIN/deadboltd" "$BIN/deadboltctl" "$OUT/"
codesign --force --sign - "$OUT/deadboltd" "$OUT/deadboltctl" >/dev/null
echo "Built into $OUT/"
