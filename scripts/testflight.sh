#!/bin/zsh
# Archives the iPhone app, exports it for App Store Connect and uploads it to TestFlight.
# Bump MARKETING_VERSION / CURRENT_PROJECT_VERSION in iOS/project.yml first; the build number must be new.
# Needs: the App Store provisioning profile installed, the company's Apple Distribution key in the login keychain,
# and `asc` signed in. Work files go to build/ios (git-ignored).
# The maintainers' ids live in scripts/release.env (git-ignored): TEAM_ID, APP_ID, DIST_IDENTITY, PROFILE_UUID.
set -euo pipefail
cd "${0:A:h}/.."
[[ -f scripts/release.env ]] && source scripts/release.env
team=${TEAM_ID:?set TEAM_ID in scripts/release.env}
app_id=${APP_ID:?set APP_ID in scripts/release.env}
bundle=com.opsidatech.notchban.ios
identity=${DIST_IDENTITY:?set DIST_IDENTITY in scripts/release.env}
profile=${PROFILE_UUID:?set PROFILE_UUID in scripts/release.env}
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
[[ $signer == *"Authority=Apple Distribution: ${DIST_NAME:-}"* ]] || { echo "not signed with the expected certificate" >&2; exit 1; }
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
