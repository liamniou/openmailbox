# Sourced by the other scripts. The build only needs the Command Line Tools (or Xcode): cargo,
# clang, lipo, swift and the macOS SDK. It never calls xcodebuild.

export PATH="$HOME/.cargo/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
