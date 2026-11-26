#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
swift build -c release --disable-sandbox
APP="$PWD/dist/HappyCon.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/HappyCon "$APP/Contents/MacOS/HappyCon"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HappyCon</string>
<key>CFBundleIdentifier</key><string>local.happycon.clicker</string>
<key>CFBundleName</key><string>HappyCon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
# A stable identity keeps macOS privacy permissions across rebuilds (see scripts/create-signing-cert.sh).
IDENTITY="${HAPPYCON_SIGN_IDENTITY:-HappyCon Local Signing}"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
    echo "Note: ad-hoc signed. Permissions reset on every rebuild; run ./scripts/create-signing-cert.sh once to avoid that."
fi
printf 'Built %s\n' "$APP"
