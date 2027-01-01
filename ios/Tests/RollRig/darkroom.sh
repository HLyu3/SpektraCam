#!/bin/zsh
# Pictures of 一卷's darkroom, off screen on the Mac: darkroom.sh <folder> name:pitch,yaw,distance,x,y,z,fov[:part=value,…] …
# Parts: set (0 tank, 1 trays, 2 the shelf with its rolls) light (0 dark, 1 white, 2 red, 3 amber) wound lid cap reel pour=0…1 tilt tray=k beam hang; they stay as set.
set -e
cd "${0:h}"; app=../../SpektraLab/Roll; out=${1:A}; shift
mkdir -p "$out" "$out/src"
cp darkroom.swift "$out/src/main.swift"
swiftc -O -swift-version 6 -suppress-warnings -o "$out/darkroom" $app/{Geo,RollMaterials,RollCamera,RollFilm,Darkroom,Shelf}.swift "$out/src/main.swift"
"$out/darkroom" "$out" "$@"
