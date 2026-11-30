#!/usr/bin/env bash
# Builds the Rust core (../core, shared with the mobile app) as a universal macOS static library, generates its Swift bindings
# with uniffi and packages both for SwiftPM:
#   Frameworks/mail_ffiFFI.xcframework  static library + C header + module map
#   Sources/MailCore/mail_ffi.swift     Swift bindings
# Usage: scripts/build-core.sh [--debug] [--native] [--test-ca]
#   --debug    unoptimised build, much faster to compile
#   --native   only the architecture of this Mac instead of arm64 + x86_64
#   --test-ca  trust the CA of the local test server (tools/mail-server). Never ship such a build.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
core="$(cd "$root/../core" && pwd)"
source "$root/scripts/env.sh"

profile=release
cargo_profile=(--release)
targets=(aarch64-apple-darwin x86_64-apple-darwin)
features=()
for argument in "$@"; do
  case "$argument" in
    --debug) profile=debug cargo_profile=() ;;
    --test-ca)
      features=(--features test-ca)
      ca="$core/../tools/mail-server/.certificates/ca.pem"
      [[ -f $ca ]] || { echo "Start the test server first: scripts/mail-server.sh start" >&2; exit 1; }
      OPENMAILBOX_TEST_CA="${OPENMAILBOX_TEST_CA:-$(cat "$ca")}"
      export OPENMAILBOX_TEST_CA
      ;;
    --native) [[ $(uname -m) == arm64 ]] && targets=(aarch64-apple-darwin) || targets=(x86_64-apple-darwin) ;;
    *) echo "unknown option: $argument" >&2 && exit 64 ;;
  esac
done

toolchain="$(sed -n 's/^channel = "\(.*\)"/\1/p' "$core/rust-toolchain.toml")"
rustup toolchain install "$toolchain" --profile minimal --no-self-update
rustup target add --toolchain "$toolchain" "${targets[@]}"
# With RUSTUP_TOOLCHAIN set, rustup ignores ../core/rust-toolchain.toml and its mobile targets.
export RUSTUP_TOOLCHAIN="$toolchain"
export CARGO_TARGET_DIR="$root/build/cargo"

target_flags=()
for target in "${targets[@]}"; do target_flags+=(--target "$target"); done
# Without --test-ca, an inherited OPENMAILBOX_TEST_CA must not reach the build.
[[ ${#features[@]} -eq 0 ]] && unset OPENMAILBOX_TEST_CA
cargo build --manifest-path "$core/Cargo.toml" -p mail-ffi --lib \
  ${cargo_profile[@]+"${cargo_profile[@]}"} ${features[@]+"${features[@]}"} "${target_flags[@]}"

out="$root/build/core"
rm -rf "$out" && mkdir -p "$out/headers" "$out/swift"
libraries=()
for target in "${targets[@]}"; do libraries+=("$CARGO_TARGET_DIR/$target/$profile/libmail_ffi.a"); done
lipo -create "${libraries[@]}" -output "$out/libmail_ffi.a"

cargo build --release --manifest-path "$root/tools/uniffi-bindgen/Cargo.toml"
# Library mode reads the interface from the compiled library and the crate layout from cargo metadata.
(cd "$core" && "$CARGO_TARGET_DIR/release/uniffi-bindgen" generate \
  --library "${libraries[0]}" --language swift --out-dir "$out/swift")

mv "$out/swift/mail_ffiFFI.h" "$out/headers/"
mv "$out/swift/mail_ffiFFI.modulemap" "$out/headers/module.modulemap"

# Written by hand rather than with `xcodebuild -create-xcframework`, so that the Command Line
# Tools are enough.
xcframework="$root/Frameworks/mail_ffiFFI.xcframework"
identifier="macos-$(lipo -archs "$out/libmail_ffi.a" | tr ' ' '\n' | sed 's/^aarch64$/arm64/' | sort | paste -sd_ -)"
rm -rf "$xcframework"
mkdir -p "$xcframework/$identifier"
cp "$out/libmail_ffi.a" "$xcframework/$identifier/"
cp -R "$out/headers" "$xcframework/$identifier/Headers"
architectures="$(lipo -archs "$out/libmail_ffi.a" | tr ' ' '\n' | sed 's/.*/        <string>&<\/string>/')"
cat > "$xcframework/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>AvailableLibraries</key>
  <array>
    <dict>
      <key>BinaryPath</key>
      <string>libmail_ffi.a</string>
      <key>HeadersPath</key>
      <string>Headers</string>
      <key>LibraryIdentifier</key>
      <string>$identifier</string>
      <key>LibraryPath</key>
      <string>libmail_ffi.a</string>
      <key>SupportedArchitectures</key>
      <array>
$architectures
      </array>
      <key>SupportedPlatform</key>
      <string>macos</string>
    </dict>
  </array>
  <key>CFBundlePackageType</key>
  <string>XFWK</string>
  <key>XCFrameworkFormatVersion</key>
  <string>1.0</string>
</dict>
</plist>
PLIST
cp "$out/swift/mail_ffi.swift" "$root/Sources/MailCore/mail_ffi.swift"

echo "Core built ($profile, ${targets[*]}${features[*]+, test CA trusted})"
