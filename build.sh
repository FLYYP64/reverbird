#!/bin/sh
# Buduje Reverbird.app w folderze projektu.
set -e
cd "$(dirname "$0")"
swift build -c release
app=Reverbird.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Reverbird" "$app/Contents/MacOS/"
mkdir -p "$app/Contents/Resources"
cp -R Resources/*.lproj Resources/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Reverbird</string>
  <key>CFBundleIdentifier</key><string>local.reverbird</string>
  <key>CFBundleExecutable</key><string>Reverbird</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.audio</string><string>public.folder</string></array>
  </dict><dict>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>CFBundleTypeExtensions</key><array>
      <string>ogg</string><string>oga</string><string>opus</string><string>spx</string><string>ape</string><string>wv</string>
      <string>wma</string><string>mpc</string><string>tta</string><string>tak</string><string>ac3</string><string>dts</string>
      <string>mka</string><string>dsf</string><string>dff</string><string>mod</string><string>xm</string><string>it</string>
      <string>s3m</string><string>cue</string>
    </array>
  </dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Gotowe: $PWD/$app"
