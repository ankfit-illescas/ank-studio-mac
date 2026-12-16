#!/bin/bash
# Compila ANK Studio (universal: chip Apple + Intel), arma el .app y el instalador .pkg.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.0.0}"
OUT="$PWD/out"
APP="$OUT/ANK Studio.app"
mkdir -p "$OUT"
[ -d "$APP" ] && rm -r "$APP"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/ANKStudio"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ANK Studio"

# Icono
ICONSET="$OUT/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s*2)); sips -z $d $d Resources/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>ANK Studio</string>
  <key>CFBundleDisplayName</key><string>ANK Studio</string>
  <key>CFBundleExecutable</key><string>ANK Studio</string>
  <key>CFBundleIdentifier</key><string>es.ankfit.ankstudio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCameraUsageDescription</key><string>ANK Studio usa la cámara para el Plató.</string>
  <key>NSMicrophoneUsageDescription</key><string>ANK Studio usa el micrófono para grabar en el Plató y dictar subtítulos.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>ANK Studio reconoce tu voz para crear subtítulos automáticos.</string>
</dict></plist>
PLIST

codesign --force --deep --sign - "$APP"

pkgbuild --component "$APP" --install-location /Applications \
  --identifier es.ankfit.ankstudio --version "$VERSION" \
  "$OUT/ANK Studio ${VERSION} (instalador).pkg"

ls -la "$OUT"
