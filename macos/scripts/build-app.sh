#!/usr/bin/env bash
# Builds "Open Mailbox.app" into build/: a universal (arm64 + x86_64) release of the Swift app,
# linked with the core from scripts/build-core.sh, signed ad hoc unless SIGN_IDENTITY is set.
# Usage: scripts/build-app.sh [--native] [--install]
#   --native   only the architecture of this Mac (the core must contain it)
#   --install  also copy the app to /Applications
# Environment: BUNDLE_ID (default io.github.openmailbox.macos), SIGN_IDENTITY (default "-", ad hoc)
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/env.sh"
cd "$root"

bundle_id="${BUNDLE_ID:-io.github.openmailbox.macos}"
identity="${SIGN_IDENTITY:--}"
version="$(tr -d '[:space:]' < VERSION)"
build_number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

architectures=(arm64 x86_64)
install=false
for argument in "$@"; do
  case "$argument" in
    --native) architectures=("$(uname -m)") ;;
    --install) install=true ;;
    *) echo "unknown option: $argument" >&2 && exit 64 ;;
  esac
done

if [[ ! -f Sources/MailCore/mail_ffi.swift ]]; then
  echo "The core is not built yet: run scripts/build-core.sh first." >&2
  exit 1
fi

binaries=()
for architecture in "${architectures[@]}"; do
  swift build -c release --triple "$architecture-apple-macosx$MACOSX_DEPLOYMENT_TARGET" --product OpenMailbox
  binaries+=("$(swift build -c release --triple "$architecture-apple-macosx$MACOSX_DEPLOYMENT_TARGET" --show-bin-path)/OpenMailbox")
done

app="$root/build/Open Mailbox.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/OpenMailbox"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
printf 'APPL????' > "$app/Contents/PkgInfo"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Open Mailbox</string>
  <key>CFBundleExecutable</key>
  <string>OpenMailbox</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$bundle_id</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Open Mailbox</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$version</string>
  <key>CFBundleVersion</key>
  <string>$build_number</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>Email Address</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>mailto</string>
      </array>
    </dict>
  </array>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MACOSX_DEPLOYMENT_TARGET</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>MPL-2.0 app, Apache-2.0 core. Based on Open Mailbox by Soluce Technologies.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key>
  <false/>
</dict>
</plist>
PLIST

codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Built $app ($(lipo -archs "$app/Contents/MacOS/OpenMailbox"), version $version)"

if $install; then
  rm -rf "/Applications/Open Mailbox.app"
  cp -R "$app" /Applications/
  echo "Installed /Applications/Open Mailbox.app"
fi
