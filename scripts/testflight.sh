#!/bin/zsh
# Archives the iPhone app, exports it for App Store Connect and uploads it to TestFlight.
# Bump MARKETING_VERSION / CURRENT_PROJECT_VERSION in iOS/project.yml first; the build number must be new.
# Needs: the App Store provisioning profile installed, the company's Apple Distribution key in the login keychain,
# and `asc` signed in. Work files go to build/ios (git-ignored).
set -euo pipefail
cd "${0:A:h}/.."
team=KT2Z279LC8
app_id=6840284345
bundle=com.opsidatech.notchban.ios
# always the company's Apple Distribution certificate (owner ruling, 15 Nov 2026)
identity=92129FE0E676D6FA8A16CFF5A7E8DF5AB67A0E92
profile=${PROFILE_UUID:-ff18ea0c-1192-4471-9e78-5cc12073ec20}
[[ -f "$HOME/Library/MobileDevice/Provisioning Profiles/$profile.mobileprovision" ]] || {
  echo "provisioning profile $profile is not installed" >&2; exit 1; }

out=build/ios
rm -rf $out && mkdir -p $out
(cd iOS && xcodegen generate >/dev/null)
xcodebuild archive -project iOS/Notchban.xcodeproj -scheme Notchban -configuration Release \
  -destination generic/platform=iOS -archivePath $out/Notchban.xcarchive -derivedDataPath $out/dd \
  DEVELOPMENT_TEAM=$team CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=$identity PROVISIONING_PROFILE_SPECIFIER=$profile \
  > $out/archive.log 2>&1 || { grep -E "error:" $out/archive.log >&2; exit 1; }

built=$out/Notchban.xcarchive/Products/Applications/Notchban.app
signer=$(codesign -dvv $built 2>&1)
[[ $signer == *"Authority=Apple Distribution: OPSIDA"* ]] || { echo "not signed with the company certificate" >&2; exit 1; }
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $built/Info.plist)
build=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" $built/Info.plist)

cat > $out/export.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>teamID</key><string>$team</string>
<key>signingStyle</key><string>manual</string>
<key>signingCertificate</key><string>$identity</string>
<key>provisioningProfiles</key><dict><key>$bundle</key><string>$profile</string></dict>
<key>uploadSymbols</key><true/>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath $out/Notchban.xcarchive -exportOptionsPlist $out/export.plist -exportPath $out/ipa \
  > $out/export.log 2>&1 || { grep -E "error" $out/export.log >&2; exit 1; }

# asc, not altool: altool can refuse a good IPA over the build number (-19232)
asc builds upload --app $app_id --ipa $out/ipa/Notchban.ipa
echo "uploaded $version ($build); it reaches TestFlight's Owner group once App Store Connect has processed it"
rm -rf $out/dd $out/Notchban.xcarchive
