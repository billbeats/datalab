#!/bin/bash
# Builds build/DataLab.app (Apple Silicon), signed to run on this Mac.
# SIGN_ID="Developer ID Application: …" signs it for other Macs (tools/make_release.sh does that).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)/DataLab"
app=${1:-build/DataLab.app}
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/DataLab"
strip -S "$app/Contents/MacOS/DataLab"   # drops debug records, which name folders on the Mac that built it
cp tools/Info.plist "$app/Contents/Info.plist"
[ -f tools/DataLab.icns ] && cp tools/DataLab.icns "$app/Contents/Resources/"
cp -R Themes "$app/Contents/Resources/Themes"
rm -f "$app/Contents/Resources/Themes/night-drive.jpg"   # not in shared copies
mkdir -p "$app/Contents/Resources/Licenses"
mv "$app/Contents/Resources/Themes/VT323-OFL.txt" "$app/Contents/Resources/Licenses/"
cp Vendor/lame/COPYING* "$app/Contents/Resources/Licenses/"
cp LICENSE "$app/Contents/Resources/Licenses/DataLab-LICENSE"
cp Vendor/lame/SOURCE.txt "$app/Contents/Resources/Licenses/lame-SOURCE.txt"
cp Vendor/libkeyfinder/COPYING "$app/Contents/Resources/Licenses/libkeyfinder-COPYING"
if [ -n "${SIGN_ID:-}" ]; then codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$app"
else codesign --force --sign - "$app"; fi
echo "$app"
