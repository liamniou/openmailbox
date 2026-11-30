#!/usr/bin/env bash
# Runs the Swift tests. With only the Command Line Tools, SwiftPM does not find Swift Testing by
# itself, so its framework directory is passed explicitly.
# Usage: scripts/test.sh [swift test options]
# Integration tests also need: tools/mail-server/mail-server.sh start
#                              scripts/build-core.sh --debug --native --test-ca
#                              OPENMAILBOX_TEST_SERVER=1 scripts/test.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/env.sh"
cd "$root"

flags=()
developer="$(xcode-select -p 2>/dev/null || true)"
frameworks="$developer/Library/Developer/Frameworks"
if [[ -d $frameworks/Testing.framework ]]; then
  flags+=(-Xswiftc -F -Xswiftc "$frameworks" -Xlinker -rpath -Xlinker "$frameworks")
  flags+=(-Xlinker -rpath -Xlinker "$developer/Library/Developer/usr/lib")
fi

swift test ${flags[@]+"${flags[@]}"} "$@"
