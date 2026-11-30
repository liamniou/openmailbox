#!/usr/bin/env bash
# Builds an unsigned build/ios/OpenMailbox.ipa to sideload with AltStore, which signs it with your
# own Apple ID when it installs it. Needs macOS with Xcode (licence accepted) and CocoaPods.
# Usage: tools/build-ipa.sh [build number]
#   build number  CFBundleVersion of the app (default: the number of commits), which AltStore
#                 compares with its source to offer updates
# Also writes build/ios/app-info.json for tools/altstore-source.mjs.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
# rustup installs into ~/.cargo/bin, which a fresh shell may not have on its PATH.
export PATH="$HOME/.cargo/bin:$PATH"
cd "$root"
build_number="${1:-$(git rev-list --count HEAD)}"
out="$root/build/ios"

# xcodebuild and pod need a full Xcode, not only the Command Line Tools.
if [[ -z ${DEVELOPER_DIR:-} ]] && [[ "$(xcode-select -p)" == */CommandLineTools ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
command -v pod >/dev/null || { echo "CocoaPods is missing: brew install cocoapods" >&2; exit 1; }

tools/build-core.sh ios --release

# The iOS project is generated from app.config.ts; it is not kept in the repository.
CI=1 node_modules/.bin/expo prebuild --platform ios --clean --no-install
(cd ios && pod install)

workspace="$(ls -d ios/*.xcworkspace | head -1)"
scheme="$(basename "$workspace" .xcworkspace)"
rm -rf "$out" && mkdir -p "$out"
xcodebuild -workspace "$workspace" -scheme "$scheme" -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$out/$scheme.xcarchive" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  archive > "$out/xcodebuild.log" 2>&1 || {
    grep -E 'error:|ARCHIVE FAILED' "$out/xcodebuild.log" | tail -30 >&2
    echo "The archive failed; full log in $out/xcodebuild.log" >&2
    exit 1
  }

app="$(ls -d "$out/$scheme.xcarchive/Products/Applications/"*.app | head -1)"
# The app and its extensions carry the same build number.
for plist in "$app/Info.plist" "$app"/PlugIns/*.appex/Info.plist; do
  [[ -f $plist ]] && /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$plist"
done

mkdir -p "$out/Payload"
cp -R "$app" "$out/Payload/"
(cd "$out" && zip -qry OpenMailbox.ipa Payload)
rm -rf "$out/Payload"

read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }
cat > "$out/app-info.json" <<JSON
{
  "bundleIdentifier": "$(read_plist CFBundleIdentifier)",
  "version": "$(read_plist CFBundleShortVersionString)",
  "buildVersion": "$build_number",
  "minOSVersion": "$(read_plist MinimumOSVersion)",
  "size": $(stat -f%z "$out/OpenMailbox.ipa")
}
JSON
echo "Built $out/OpenMailbox.ipa ($(cat "$out/app-info.json" | tr -d '\n '))"
