#!/bin/bash
# Builds Discodrome and assembles a double-clickable .app bundle.
# No Xcode required — just the Swift toolchain from the Command Line Tools.
#
#   ./build.sh              release, this Mac's architecture
#   ./build.sh universal    release, Apple silicon + Intel in one binary
#   ./build.sh debug        debug, this Mac's architecture — much faster to build
set -euo pipefail
cd "$(dirname "$0")"

MODE=${1:-release}
APP="build/Discodrome.app"

# The single source of truth for the app's version.
APP_VERSION="1.0.3"
DEPLOYMENT=15.0

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

case "$MODE" in
  debug)
    echo "▸ Compiling (debug)…"
    swift build -c debug --product Discodrome
    cp "$(swift build -c debug --show-bin-path)/Discodrome" "$APP/Contents/MacOS/Discodrome"
    ;;
  universal)
    # A build folder per architecture: SwiftPM puts every triple's product at the same path, so the
    # second build would overwrite the first.
    SLICES=()
    for arch in arm64 x86_64; do
      echo "▸ Compiling (release, $arch)…"
      FOLDER=".build/universal-$arch"
      swift build -c release --product Discodrome --triple "$arch-apple-macosx$DEPLOYMENT" --scratch-path "$FOLDER"
      SLICES+=("$(swift build -c release --triple "$arch-apple-macosx$DEPLOYMENT" --scratch-path "$FOLDER" --show-bin-path)/Discodrome")
    done
    echo "▸ Joining into a universal binary…"
    lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/Discodrome"
    ;;
  *)
    echo "▸ Compiling (release)…"
    swift build -c release --product Discodrome
    cp "$(swift build -c release --show-bin-path)/Discodrome" "$APP/Contents/MacOS/Discodrome"
    ;;
esac

if [ "$MODE" != debug ]; then
  # Drop the debug map: it lists every object file and source folder by its path on this Mac.
  strip -S "$APP/Contents/MacOS/Discodrome"
fi

echo "▸ Writing Info.plist…"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Discodrome</string>
  <key>CFBundleDisplayName</key><string>Discodrome</string>
  <key>CFBundleExecutable</key><string>Discodrome</string>
  <key>CFBundleIdentifier</key><string>com.discodrome.app</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <!-- Without a language of its own, the app formats dates in the Mac's first language (French
       "12 sept. 2026") inside its English interface. -->
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string></array>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleVersion</key><string>$APP_VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$DEPLOYMENT</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Discodrome</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <!-- Home servers are often plain HTTP behind names like music.home or a LAN address. -->
    <key>NSAllowsArbitraryLoads</key><true/>
  </dict>
  <key>NSLocalNetworkUsageDescription</key>
  <string>Discodrome streams and copies music from your Navidrome server on the local network.</string>
  <key>NSRemovableVolumesUsageDescription</key>
  <string>Discodrome reads and writes the music on your SNOWSKY DISC's memory card.</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.discodrome.library-item</string>
      <key>UTTypeDescription</key><string>Discodrome Library Item</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# The icon is an Icon Composer document (Tools/MakeIconArt.swift writes it). Xcode's actool turns it
# into the Assets.car that macOS 26 and later light, darken and tint from its layers, and into the
# .icns for macOS 15 — kept in the repository for builds made without Xcode.
if xcrun --find actool >/dev/null 2>&1; then
  echo "▸ Compiling the app icon…"
  rm -rf build/icon && mkdir -p build/icon
  xcrun actool --output-format human-readable-text --notices --warnings --app-icon AppIcon \
    --output-partial-info-plist build/icon/AppIcon.plist --platform macosx \
    --minimum-deployment-target "$DEPLOYMENT" --compile build/icon Resources/AppIcon.icon > /dev/null
  cp build/icon/AppIcon.icns Resources/AppIcon.icns
  cp build/icon/Assets.car "$APP/Contents/Resources/Assets.car"
else
  echo "▸ Xcode not selected: using the icon from the last build, without its macOS 26 lighting."
fi
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# Developer ID + hardened runtime when the certificate is in the keychain (then notarize with
# ../DeveloperID/notarize.sh); ad hoc otherwise.
SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application/ {print $2; exit}')
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  codesign --force --sign - "$APP" 2>/dev/null || echo "  (ad-hoc signing skipped)"
fi
touch "$APP"

echo "▸ Done: $APP"
lipo -archs "$APP/Contents/MacOS/Discodrome" | sed 's/^/  architectures: /'
