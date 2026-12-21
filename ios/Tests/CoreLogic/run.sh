#!/bin/zsh
# Core logic tests: recipe JSON compatibility, curve interpolation, HDR maths. Compiles the app's pure model files
# with these tests for the Mac (no simulator, no engine) and runs them. Exit status 0 = all passed.
#   ios/Tests/CoreLogic/run.sh
set -euo pipefail
here=${0:A:h}
app=$here/../../SpektraLab
out=${TMPDIR:-/tmp}/spektra-core-logic
sources=(
  $app/Model/PhotoRecipe.swift $app/Model/SavedRecipe.swift $app/Model/Params.swift $app/Model/StockCatalog.swift $app/Model/Experimental.swift
  $app/Model/FilmEffects.swift $app/Edit/CurveMath.swift $app/Edit/Adjustments.swift $app/Edit/Layer2Shims.swift
  $app/Edit/LocalAdjustment.swift $app/Edit/WatermarkPlacement.swift $app/HDR/HDRMath.swift $app/Capture/ViewfinderCalibration.swift $app/Model/RecipeGroups.swift
  $app/Edit/SkyMask.swift $app/Edit/Repair.swift $app/Edit/RepairPass.swift $app/Edit/CubeLUT.swift $app/Edit/Layer2Kernel.swift $app/Edit/Layer2LUT.swift
  $here/Stubs.swift $here/main.swift
)
xcrun swiftc -swift-version 6 -O -o $out $sources
$out
