#!/bin/bash
# Makes the files for a release in build/release/<version>: a .dmg for new people, and the zipped app with a signed
# latest.json that installed copies look at. Signed with the Developer ID and notarized by Apple. Uploads nothing to GitHub.
#   tools/make_release.sh "What's new"      (set the version in tools/Info.plist first)
set -euo pipefail
cd "$(dirname "$0")/.."
notes=${1:?say what is new}
export SIGN_ID="${SIGN_ID:-Developer ID Application}"
key="${DATALAB_UPDATE_KEY:-$HOME/Developer/.signing/datalab-update.key}"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' tools/Info.plist)
macos=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' tools/Info.plist)
out=build/release/$version
rm -rf "$out"; mkdir -p "$out/dmg"
app=$out/dmg/DataLab.app
tools/build_app.sh "$app"
codesign --verify --deep --strict "$app"
swift tools/sign_update.swift sign "$key" tools/Info.plist && rm tools/Info.plist.sig   # stops here if the key is missing

ln -s /Applications "$out/dmg/Applications"
dmg="$out/DataLab-$version.dmg"
hdiutil create -quiet -volname "DataLab $version" -srcfolder "$out/dmg" -ov -format UDZO "$dmg"
codesign --force --timestamp --sign "$SIGN_ID" "$dmg"
answer=$(xcrun notarytool submit "$dmg" --keychain-profile stemlab-notary --wait 2>&1) || true
echo "$answer"
grep -q "status: Accepted" <<<"$answer" || { echo "Apple did not accept it"; exit 1; }
xcrun stapler staple -q "$dmg"
xcrun stapler staple -q "$app"
spctl -a -vv -t exec "$app"

zip="DataLab-$version.zip"
ditto -c -k --keepParent "$app" "$out/$zip"
sha=$(shasum -a 256 "$out/$zip" | cut -d' ' -f1)
python3 -c 'import json,sys; print(json.dumps(dict(zip(("version","file","sha256","macos","notes"), sys.argv[1:])), indent=1))' "$version" "$zip" "$sha" "$macos" "$notes" > "$out/latest.json"
swift tools/sign_update.swift sign "$key" "$out/latest.json"
ls -l "$out"
