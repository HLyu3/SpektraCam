#!/usr/bin/env bash
#  build-engine.sh — compile the engine's Metal kernels for iOS and pack its resources into the app's archive.
#
#      ios/Tools/build-engine.sh bundle [device|simulator]     both steps (what build.sh runs)
#      ios/Tools/build-engine.sh metallib                      kernels only, for device and simulator
#      ios/Tools/build-engine.sh resources [device|simulator]  archive only, from kernels already built
#
#  The kernels are compiled here, not by Xcode, with safe maths: the engine checks its metallib at start and
#  refuses one built with fast maths. The archive goes to ios/SpektraLab/Resources/engine-assets.bin (the file the
#  app ships) and build/engine-assets.bin (the build phase's check).
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
engine="$root/engine"
kernels="$engine/build/ios"
IOS_MIN="18.0"                      # = the app's deployment target
SAFE_MATH=(-fmetal-math-mode=safe -fmetal-math-fp32-functions=precise -Werror)

# compile <sdk> <metal target flag> <output name>
compile() {
  local sdk="$1" target="$2" out="$kernels/$3" airs=()
  mkdir -p "$kernels/air-$sdk"
  for src in "$engine"/src/shaders/*.metal; do
    local air="$kernels/air-$sdk/$(basename "$src" .metal).air"
    xcrun -sdk "$sdk" metal "${SAFE_MATH[@]}" "$target" -c "$src" -o "$air"
    airs+=("$air")
  done
  xcrun -sdk "$sdk" metallib "${airs[@]}" -o "$out"
  echo "    $out"
}

metallib() {
  echo "==> Metal kernels (iOS $IOS_MIN)"
  compile iphoneos "-mios-version-min=$IOS_MIN" spektralab.metallib
  compile iphonesimulator "--target=air64-apple-ios$IOS_MIN-simulator" spektralab-simulator.metallib
}

resources() {
  local lib
  case "${1:-device}" in
    device) lib="$kernels/spektralab.metallib" ;;
    simulator) lib="$kernels/spektralab-simulator.metallib" ;;
    *) echo "platform: device or simulator" >&2; exit 2 ;;
  esac
  [ -f "$lib" ] || { echo "no $lib: run '$0 metallib' first" >&2; exit 1; }

  local res="$engine/resources" product="$engine/resources_product" stage="$engine/build/assets"
  echo "==> staging resources"
  rm -rf "$stage"
  mkdir -p "$stage/profiles" "$stage/io"
  cp "$lib" "$stage/spektralab.metallib"
  cp "$res/spektralab_constants.bin" "$res/print_luts.json" "$res/neutral_print_filters.json" "$stage/"
  cp "$res/io/sRGB.icc" "$stage/io/"
  for dir in minilab cam16; do                          # engine 2.x: minilab catalogue, CAM16 tables
    [ -d "$res/$dir" ] && cp -R "$res/$dir" "$stage/"
  done
  # One profiles folder: the engine looks a stock up there by id, upstream's and the product's alike.
  cp "$res"/profiles/*.json "$stage/profiles/"
  [ -d "$product/profiles" ] && cp "$product"/profiles/*.json "$stage/profiles/"
  # Product extras read from the root: B&W paper grades, and the Portra NC/VC filters (2.4.1; without them those
  # films print far too cyan on Endura).
  for f in paper_grades.json neutral_print_filters_colour.json; do
    [ -f "$product/$f" ] && cp "$product/$f" "$stage/"
  done
  echo "    $(ls "$stage/profiles" | wc -l | tr -d ' ') profiles"

  echo "==> packing"
  mkdir -p "$root/build" "$root/ios/SpektraLab/Resources"
  python3 "$root/ios/Tools/pack-engine-assets.py" "$stage" "$root/build/engine-assets.bin"
  cp "$root/build/engine-assets.bin" "$root/ios/SpektraLab/Resources/engine-assets.bin"
}

case "${1:-bundle}" in
  metallib) metallib ;;
  resources) resources "${2:-device}" ;;
  bundle) metallib; resources "${2:-device}" ;;
  *) echo "usage: $0 bundle|metallib|resources [device|simulator]" >&2; exit 2 ;;
esac
