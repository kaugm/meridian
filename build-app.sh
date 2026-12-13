#!/bin/sh
# Builds Meridian.app (with the mrd launcher inside) into ./build.
# Usage: ./build-app.sh [--install]
#   --install  copy the app to /Applications and link ~/.local/bin/mrd to it
set -eu
cd "$(dirname "$0")"

VERSION=$(sed -n 's/.*static let string = "\(.*\)".*/\1/p' Sources/MeridianCore/Version.swift)
BUNDLE_ID=dev.meridian.app

swift build -c release --product Meridian
swift build -c release --product mrd
BIN="$(swift build -c release --show-bin-path)"

APP=build/Meridian.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
cp "$BIN/Meridian" "$APP/Contents/MacOS/Meridian"
cp "$BIN/mrd" "$APP/Contents/Resources/bin/mrd"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# File type icons (Material Icon Theme, MIT) for the Files tree and tabs.
cp -R Resources/FileIcons "$APP/Contents/Resources/FileIcons"

# CFBundleDocumentTypes (public.folder) lets folders be dropped on the Dock
# icon; CFBundleURLTypes registers the meridian:// scheme mrd sends.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Meridian</string>
  <key>CFBundleDisplayName</key><string>Meridian</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Meridian</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 Karl Martin</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict>
  </array>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
      <key>CFBundleURLSchemes</key><array><string>meridian</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Sign the nested launcher first so the bundle signature seals a signed binary.
codesign --force --sign - "$APP/Contents/Resources/bin/mrd" >/dev/null 2>&1
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Built $APP ($VERSION)"

if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Meridian.app
  cp -R "$APP" /Applications/
  mkdir -p "$HOME/.local/bin"
  ln -sf /Applications/Meridian.app/Contents/Resources/bin/mrd "$HOME/.local/bin/mrd"
  # Make LaunchServices prefer the installed copy for the bundle id and scheme.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Meridian.app
  echo "Installed /Applications/Meridian.app and ~/.local/bin/mrd"
fi
