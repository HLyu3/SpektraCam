#!/bin/zsh
# Pictures of 一卷's camera, off screen on the Mac: run.sh <folder> name:pitch,yaw,distance,x,y,z,fov[:part=value,…] …
# e.g. run.sh /tmp/roll hand:56,0,355,2,-5,-12,21 back:24,-3,395,1,-10,4,21:door=112,loose=-24
# Parts: door lever reach loose tilt dial ap fo crank knob count out stop fill fy; they stay as set for the pictures after.
set -e
cd "${0:h}"; app=../../SpektraLab/Roll; out=${1:A}; shift
mkdir -p "$out"
swiftc -O -swift-version 6 -suppress-warnings -o "$out/rig" $app/{Geo,RollMaterials,RollCamera,RollFilm}.swift main.swift
"$out/rig" "$out" "$@"
