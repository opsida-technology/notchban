#!/bin/zsh
# Builds Notchban.app (release) with its icon into ./build and prints the path.
# With NOTARY_PROFILE set (a `xcrun notarytool store-credentials` profile) it signs with the Developer ID,
# notarizes, staples and leaves build/Notchban-<version>.zip and build/Notchban-<version>.dmg for a release;
# otherwise it signs ad hoc. The version is the VERSION file's unless VERSION is set.
set -euo pipefail
cd "${0:A:h}/.."
VERSION=${VERSION:-$(<VERSION)}
[[ -f scripts/release.env ]] && source scripts/release.env  # git-ignored: SIGN_IDENTITY, the Developer ID to sign with
swift build -c release
app=build/Notchban.app
rm -rf "$app" build/icon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/icon.iconset
cp "$(swift build -c release --show-bin-path)/notchban" "$app/Contents/MacOS/notchban"
for s in 16 32 128 256 512; do
  sips -z $s $s assets/icon-1024.png --out build/icon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) assets/icon-1024.png --out build/icon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/icon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Notchban</string>
<key>CFBundleDisplayName</key><string>Notchban</string>
<key>CFBundleIdentifier</key><string>com.opsidatech.notchban</string>
<key>CFBundleExecutable</key><string>notchban</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHumanReadableCopyright</key><string>© 2026 Opsida Teknoloji</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Notchban sends your boards to your paired iPhone over Wi-Fi or Bluetooth, with no server in between.</string>
<key>NSBonjourServices</key><array><string>_notchban._tcp</string><string>_notchban._udp</string></array>
</dict></plist>
PLIST
if [[ -z "${NOTARY_PROFILE:-}" ]]; then
  codesign --force --sign - "$app" >/dev/null
  echo "$PWD/$app"
  exit
fi
identity=${SIGN_IDENTITY:?set SIGN_IDENTITY (scripts/release.env) to the Developer ID Application certificate}
codesign --force --options runtime --timestamp --sign "$identity" "$app"
zip=build/Notchban-$VERSION.zip
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
# (grep reads to the end: an early -q exit would break tee's pipe and, under pipefail, a good release)
# a failed submit leaves a signed but unnotarized app: Gatekeeper must accept it before it ships
spctl -a -vvv -t exec "$app" 2>&1 | tee /dev/stderr | grep "source=Notarized Developer ID" >/dev/null
rm "$zip"
ditto -c -k --keepParent "$app" "$zip"
# the download on the website: the app beside an Applications link, signed, notarized and stapled itself
dmg=build/Notchban-$VERSION.dmg
stage=build/dmg
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
ditto "$app" "$stage/Notchban.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Notchban -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
rm -rf "$stage"
codesign --force --timestamp --sign "$identity" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
spctl -a -vvv -t open --context context:primary-signature "$dmg" 2>&1 | tee /dev/stderr | grep "source=Notarized Developer ID" >/dev/null
echo "$PWD/$zip"
echo "$PWD/$dmg"
