#!/bin/zsh
# Build PingStats.app natively for Apple Silicon (arm64) – or pass --universal
set -e
cd "${0:A:h}"

APP="build/PingStats.app"
ARCH="${ARCH:-$(uname -m)}"
MIN_OS="14.0"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/ModuleCache
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"

if [[ "$1" == "--universal" ]]; then
  for a in arm64 x86_64; do
    swiftc -O \
      -module-cache-path build/ModuleCache \
      -target "${a}-apple-macos${MIN_OS}" \
      -framework Cocoa -framework IOKit -framework ServiceManagement \
      Sources/*.swift \
      -o "build/PingStats_${a}"
    swiftc -O -parse-as-library \
      -module-cache-path build/ModuleCache \
      -target "${a}-apple-macos${MIN_OS}" \
      -framework IOKit \
      Helper/FanControl.swift \
      -o "build/PingStatsFan_${a}"
  done
  lipo -create -output "$APP/Contents/MacOS/PingStats" build/PingStats_arm64 build/PingStats_x86_64
  lipo -create -output "$APP/Contents/MacOS/PingStatsFan" build/PingStatsFan_arm64 build/PingStatsFan_x86_64
  rm -f build/PingStats_arm64 build/PingStats_x86_64 build/PingStatsFan_arm64 build/PingStatsFan_x86_64
else
  swiftc -O \
    -module-cache-path build/ModuleCache \
    -target "${ARCH}-apple-macos${MIN_OS}" \
    -framework Cocoa -framework IOKit -framework ServiceManagement \
    Sources/*.swift \
    -o "$APP/Contents/MacOS/PingStats"
  swiftc -O -parse-as-library \
    -module-cache-path build/ModuleCache \
    -target "${ARCH}-apple-macos${MIN_OS}" \
    -framework IOKit \
    Helper/FanControl.swift \
    -o "$APP/Contents/MacOS/PingStatsFan"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PingStats</string>
  <key>CFBundleDisplayName</key><string>PingStats</string>
  <key>CFBundleIdentifier</key><string>com.local.pingstats</string>
  <key>CFBundleExecutable</key><string>PingStats</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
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
echo "✅ Built $APP ($(file -b "$APP/Contents/MacOS/PingStats"))"
echo "   Run:     open $APP"
echo "   Install: cp -R $APP /Applications/"
