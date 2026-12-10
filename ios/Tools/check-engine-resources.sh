#!/usr/bin/env bash
#  check-engine-resources.sh — Xcode build phase: stop the build when the engine archive is missing, rather than
#  ship an app that waits for its engine forever. `ios/Tools/build-engine.sh bundle` makes it.
archive="$(cd "$(dirname "$0")/../.." && pwd)/build/engine-assets.bin"
if [ ! -f "$archive" ]; then
  echo "error: $archive is missing: run ios/Tools/build-engine.sh bundle first."
  exit 1
fi
echo "engine archive: $(du -h "$archive" | cut -f1)"
