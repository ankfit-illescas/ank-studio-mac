#!/bin/bash
# Compila CreAnk-Te (universal: chip Apple + Intel), arma el .app y el instalador .pkg.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.1.0}"
OUT="$PWD/out"
APP="$OUT/CreAnk-Te.app"
mkdir -p "$OUT"
[ -d "$APP" ] && rm -r "$APP"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/ANKStudio"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CreAnk-Te"
cp Resources/splash.jpg "$APP/Contents/Resources/splash.jpg"
mkdir -p "$APP/Contents/Resources/es.lproj"
printf '"CFBundleName" = "CreAnk-Te";\n"CFBundleDisplayName" = "CreAnk-Te";\n' > "$APP/Contents/Resources/es.lproj/InfoPlist.strings"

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
  <key>CFBundleName</key><string>CreAnk-Te</string>
  <key>CFBundleDisplayName</key><string>CreAnk-Te</string>
  <key>CFBundleExecutable</key><string>CreAnk-Te</string>
  <key>CFBundleDevelopmentRegion</key><string>es</string>
  <key>CFBundleLocalizations</key><array><string>es</string></array>
  <key>CFBundleAllowMixedLocalizations</key><true/>
  <key>CFBundleIdentifier</key><string>es.ankfit.ankstudio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCameraUsageDescription</key><string>CreAnk-Te usa la cámara (o tu iPhone) para grabar con el Teleprompter.</string>
  <key>NSCameraUseContinuityCameraDeviceType</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>CreAnk-Te usa el micrófono para grabar con el Teleprompter.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>CreAnk-Te escucha tu voz para que el texto del Teleprompter avance a tu ritmo, sin internet.</string>
</dict></plist>
PLIST

codesign --force --deep --sign - "$APP"

# Instalar siempre en /Applications/CreAnk-Te.app (sin "reubicar" sobre versiones antiguas)
ROOT="$OUT/root"
[ -d "$ROOT" ] && rm -r "$ROOT"
mkdir -p "$ROOT"
cp -R "$APP" "$ROOT/"
pkgbuild --analyze --root "$ROOT" "$OUT/comp.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$OUT/comp.plist"
pkgbuild --root "$ROOT" --component-plist "$OUT/comp.plist" --install-location /Applications \
  --identifier es.ankfit.ankstudio --version "$VERSION" \
  "$OUT/CreAnk-Te ${VERSION} (instalador).pkg"

ls -la "$OUT"
