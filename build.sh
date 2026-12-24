#!/bin/zsh
# Build NanoStats.app natively for Apple Silicon (arm64) – pass --universal and/or --release
set -e
cd "${0:A:h}"

APP="build/NanoStats.app"
ARCH="${ARCH:-$(uname -m)}"
MIN_OS="13.0"
VERSION="1.5"
BUILD="6"
UNIVERSAL=0
RELEASE=0

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --release)   RELEASE=1 ;;
  esac
done

rm -rf "$APP" build/PingStats.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons" build/ModuleCache
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"

if [[ "$UNIVERSAL" -eq 1 ]]; then
  for a in arm64 x86_64; do
    swiftc -O \
      -module-cache-path build/ModuleCache \
      -target "${a}-apple-macos${MIN_OS}" \
      -framework Cocoa -framework IOKit -framework ServiceManagement \
      Shared/*.swift Sources/*.swift \
      -o "build/NanoStats_${a}"
    swiftc -O -parse-as-library \
      -module-cache-path build/ModuleCache \
      -target "${a}-apple-macos${MIN_OS}" \
      -framework IOKit \
      Shared/*.swift Helper/FanControl.swift \
      -o "build/NanoStatsFan_${a}"
  done
  lipo -create -output "$APP/Contents/MacOS/NanoStats" build/NanoStats_arm64 build/NanoStats_x86_64
  lipo -create -output "$APP/Contents/MacOS/NanoStatsFan" build/NanoStatsFan_arm64 build/NanoStatsFan_x86_64
  rm -f build/NanoStats_arm64 build/NanoStats_x86_64 build/NanoStatsFan_arm64 build/NanoStatsFan_x86_64
else
  swiftc -O \
    -module-cache-path build/ModuleCache \
    -target "${ARCH}-apple-macos${MIN_OS}" \
    -framework Cocoa -framework IOKit -framework ServiceManagement \
    Shared/*.swift Sources/*.swift \
    -o "$APP/Contents/MacOS/NanoStats"
  swiftc -O -parse-as-library \
    -module-cache-path build/ModuleCache \
    -target "${ARCH}-apple-macos${MIN_OS}" \
    -framework IOKit \
    Shared/*.swift Helper/FanControl.swift \
    -o "$APP/Contents/MacOS/NanoStatsFan"
fi

if [[ -f "Resources/AppIcon.icns" ]]; then
  cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>NanoStats</string>
  <key>CFBundleDisplayName</key><string>NanoStats</string>
  <key>CFBundleIdentifier</key><string>com.local.nanostats</string>
  <key>CFBundleExecutable</key><string>NanoStats</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>${MIN_OS}</string>
  <key>LSArchitecturePriority</key>
  <array>
    <string>$(if [[ "$UNIVERSAL" -eq 1 || "$ARCH" == "arm64" ]]; then echo "arm64"; else echo "${ARCH}"; fi)</string>
  </array>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

cat > "$APP/Contents/Library/LaunchDaemons/com.local.nanostats.fan.plist" <<DAEMON_PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.local.nanostats.fan</string>
  <key>BundleProgram</key><string>Contents/MacOS/NanoStatsFan</string>
  <key>MachServices</key>
  <dict>
    <key>com.local.nanostats.fan</key><true/>
  </dict>
  <key>RunAtLoad</key><false/>
</dict>
</plist>
DAEMON_PLIST

# Sign inner helper first, then app bundle (avoid --deep for SMAppService compatibility)
codesign --force --sign - -i com.local.nanostats.fan "$APP/Contents/MacOS/NanoStatsFan"
codesign --force --sign - -i com.local.nanostats "$APP"
echo "✅ Built $APP ($(file -b "$APP/Contents/MacOS/NanoStats"))"
echo "   Run:     open $APP"
echo "   Install: cp -R $APP /Applications/"

if [[ "$RELEASE" -eq 1 ]]; then
  SUFFIX="${ARCH}"
  if [[ "$UNIVERSAL" -eq 1 ]]; then SUFFIX="universal"; fi
  ZIP="build/NanoStats-v${VERSION}-${SUFFIX}.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "📦 Packaged release archive: $ZIP"
fi
