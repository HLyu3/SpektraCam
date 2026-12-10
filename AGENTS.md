# AGENTS.md — working on Spektra Cam

Spektra Cam is an iPhone / iPad app (`ios/`) that develops photos through upstream SpektraLab's film engine
(`engine/`, C++ / Metal, gitignored, GPL-3). How it is put together: `ARCHITECTURE.md`. The engine's own design
and traps are upstream's: https://github.com/JamesQiu2005/SpektraLab.

## Build

1. Engine: `git -C <upstream clone> archive <release commit> engine | tar -x`, then
   `python3 tools/apply-ios-patch.py engine` (refuses an already patched tree). LibRaw 0.22.2:
   `bash engine/setup-libraw.sh` (into `build/deps`).
2. `ios/Tools/build-engine.sh bundle device` — Metal kernels (safe maths: the engine refuses a fast-math library)
   and `ios/SpektraLab/Resources/engine-assets.bin`. Before step 3, or the app waits for its engine forever.
3. `python3 ios/Tools/gen-project.py` with `SPEKTRAFILM_BUNDLE_ID`, `SPEKTRAFILM_TEAM_ID`,
   `SPEKTRAFILM_SIGNING_STYLE=Automatic`, `SPEKTRAFILM_SIGN_IDENTITY="Apple Development"` (a re-run without the team
   id clears it). `SPEKTRAFILM_CAMERA_CONTROL=1` adds the Camera Control pair.
4. `xcodebuild -project ios/SpektraLab.xcodeproj -scheme SpektraLab -destination 'id=<device>' -allowProvisioningUpdates
   build`, then `xcrun devicectl device install app …`.

## Rules

- Swift 6, strict concurrency. After adding, moving or splitting a Swift file: re-run gen-project and build every
  target (the app, ShareExtension, and with `SPEKTRAFILM_CAMERA_CONTROL=1` the Camera Control pair).
- Saved data stays readable: library.json, recipes, UserDefaults keys — new fields optional, nothing renamed.
  `ios/Tests/CoreLogic/run.sh` checks the recipe JSON, curves, HDR maths and gates on the Mac.
- New UI text: `String(localized: "中文")`, then sync `ios/SpektraLab/Localizable.xcstrings` and add en + zh-Hans.
- Files marked verbatim from upstream (`Adjustments`, `CurveMath`, `Layer2Kernel`, …) are re-copied, not edited.
- The engine holds one session: anything that renders takes its turn with the editor, exports and the develop
  queue (`ARCHITECTURE.md` §5).
- Test on a device: `DebugHooks.swift` lists the launch variables (open photos headless and log timings, compare
  decoders, …). The editor hooks change the open photo; `SPEKTRAFILM_UI_TEST_HISTORY_TO=0` takes it back.

## Traps worth knowing

- The engine aborts in any simulator (a texture over a shared buffer); layout can be checked there only with a
  temporary early return in `metal_gpu.cpp`.
- `PHPhotoLibrary.performChanges` blocks run on Photos' queue: keep them in nonisolated functions, or Swift's
  executor check crashes the app.
- An off-screen MTKView that keeps drawing blocks the main thread waiting for drawables: pause it.
- In a Debug build a deeply nested SwiftUI view value can overflow the main thread's stack: break big pages into
  `AnyView` pieces.
