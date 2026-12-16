#!/bin/zsh
# Build NanoStats.app natively for Apple Silicon (arm64) – or pass --universal
set -e
cd "${0:A:h}"

APP="build/NanoStats.app"
ARCH="${ARCH:-$(uname -m)}"
MIN_OS="14.0"

rm -rf "$APP" build/PingStats.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/ModuleCache
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"

if [[ "$1" == "--universal" ]]; then
  for a in arm64 x86_64; do
    swiftc -O \
      -module-cache-path build/ModuleCache \
      -target "${a}-apple-macos${MIN_OS}" \
      -framework Cocoa -framework IOKit -framework ServiceManagement \
      Sources/*.swift \
      -o "build/NanoStats_${a}"
    swiftc -O -parse-as-library \
      -module-cache-path build/ModuleCache \
      -target "${a}-apple-macos${MIN_OS}" \
      -framework IOKit \
      Helper/FanControl.swift \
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
    Sources/*.swift \
    -o "$APP/Contents/MacOS/NanoStats"
  swiftc -O -parse-as-library \
    -module-cache-path build/ModuleCache \
    -target "${ARCH}-apple-macos${MIN_OS}" \
    -framework IOKit \
    Helper/FanControl.swift \
    -o "$APP/Contents/MacOS/NanoStatsFan"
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
  <key>CFBundleShortVersionString</key><string>1.2</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>${MIN_OS}</string>
  <key>LSArchitecturePriority</key>
  <array>
    <string>arm64</string>
  </array>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP" 2>/dev/null || true
echo "✅ Built $APP ($(file -b "$APP/Contents/MacOS/NanoStats"))"
echo "   Run:     open $APP"
echo "   Install: cp -R $APP /Applications/"
