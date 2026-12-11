#!/bin/bash
# Bygger en App Store-signerad SCA.ipa utan att någon iPhone behöver vara
# registrerad på kontot.
#
#   scripts/testflight.sh          bygger build/export/SCA.ipa
#   scripts/testflight.sh upload   bygger och laddar upp till App Store Connect
#
# Varför så här: automatisk signering i ett vanligt arkiv kräver en
# utvecklingsprofil, och den kräver en registrerad enhet. I stället arkiveras
# appen osignerad, signeras ad hoc med appens rättigheter (så att iCloud
# följer med) och signeras sedan om med Apple Distribution vid exporten.
# Xcode skapar certifikat och App Store-profil i molnet via -allowProvisioningUpdates.
set -euo pipefail
cd "$(dirname "$0")/.."

setting() { grep -E "^$1[[:space:]]*=" Config/Shared.xcconfig | head -1 | sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]*$//'; }
TEAM=$(setting DEVELOPMENT_TEAM)
BUNDLE=$(setting SCA_BUNDLE_ID)
[ -n "$TEAM" ] || { echo "DEVELOPMENT_TEAM saknas i Config/Shared.xcconfig" >&2; exit 1; }
[ -n "$BUNDLE" ] || { echo "SCA_BUNDLE_ID saknas i Config/Shared.xcconfig" >&2; exit 1; }
CONTAINER="iCloud.$BUNDLE"
DESTINATION="export"
[ "${1:-}" = "upload" ] && DESTINATION="upload"
BUILD_NUMBER=$(date +%Y%m%d%H%M)

ARCHIVE=build/SCA.xcarchive
rm -rf "$ARCHIVE" build/export
mkdir -p build

echo "== Arkiverar (build $BUILD_NUMBER) =="
xcodebuild -project SCA.xcodeproj -scheme SCA -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  archive -quiet

APP="$ARCHIVE/Products/Applications/SCA.app"
cat > build/entitlements.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>application-identifier</key>
	<string>$TEAM.$BUNDLE</string>
	<key>aps-environment</key>
	<string>production</string>
	<key>com.apple.developer.team-identifier</key>
	<string>$TEAM</string>
	<key>com.apple.developer.icloud-container-identifiers</key>
	<array><string>$CONTAINER</string></array>
	<key>com.apple.developer.icloud-services</key>
	<array><string>CloudKit</string></array>
	<key>com.apple.developer.icloud-container-environment</key>
	<string>Production</string>
</dict>
</plist>
PLIST

echo "== Signerar ad hoc med rättigheter =="
codesign --force --sign - --entitlements build/entitlements.plist "$APP"

cat > build/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM</string>
	<key>destination</key><string>$DESTINATION</string>
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

# I GitHub Actions finns inget inloggat Apple-konto i Xcode. Då signerar
# Xcode med App Store Connect-API-nyckeln i ASC_KEY_PATH.
AUTH=()
if [ -n "${ASC_KEY_PATH:-}" ]; then
  AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

echo "== Exporterar ($DESTINATION) =="
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath build/export \
  -exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"}

if [ "$DESTINATION" = "export" ]; then
  echo "== Kontrollerar rättigheter i build/export/SCA.ipa =="
  rm -rf build/ipa && mkdir -p build/ipa && unzip -q build/export/SCA.ipa -d build/ipa
  ENTITLEMENTS=$(codesign -d --entitlements - build/ipa/Payload/SCA.app 2>/dev/null || true)
  echo "$ENTITLEMENTS" | grep -q "$CONTAINER" \
    && echo "OK: iCloud-containern $CONTAINER finns med." \
    || { echo "FEL: iCloud-rättigheten saknas i appen." >&2; exit 1; }
  # Utan push-rättigheten kommer inga pushar från iCloud, och då ingen notis
  # när en vän delar en bild.
  echo "$ENTITLEMENTS" | grep -q "aps-environment" \
    && echo "OK: push-rättigheten (aps-environment) finns med." \
    || { echo "FEL: push-rättigheten (aps-environment) saknas i appen." >&2; exit 1; }
fi
echo "Klart. Build $BUILD_NUMBER."
if [ "$DESTINATION" = "upload" ]; then
  echo "Glöm inte: externa testare (gruppen Vänner, även via den offentliga länken) får bygget"
  echo "först när det lagts till i gruppen: App Store Connect > TestFlight > Vänner > Byggen > +."
fi
