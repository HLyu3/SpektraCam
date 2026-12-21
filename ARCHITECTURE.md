# ARCHITECTURE.md

How Spektra Cam (`ios/`) is put together: a SwiftUI app with upstream SpektraLab's C++ / Metal engine compiled
into it. The engine itself (its physical model, pipeline, kernels, caches) is documented upstream:
https://github.com/JamesQiu2005/SpektraLab (`ARCHITECTURE.md`, `AGENTS.md`). This file covers the app.

The engine is `engine/` (gitignored): upstream's 2.5.0 development line (commit `8c8a880`, unreleased) with `tools/apply-ios-patch.py` applied. Pieces of upstream's
Mac app were copied and trimmed where a file says so. Minimum iOS 18, iPhone and iPad, Swift 6 with strict concurrency. Published as
**Spektra Cam** (`io.github.hlyu3.spektracam`).

## 1. Targets

| Target | Folder | Job |
|---|---|---|
| SpektraLab (the app) | `ios/SpektraLab/` | everything below |
| ShareExtension | `ios/ShareExtension/` | "Share to Spektra Cam": copies pictures into the App Group's Inbox; the app imports them on becoming active (`Library/HandOver.swift`) |
| ControlExtension | `ios/ControlExtension/` | the Camera Control / Control Center button (`ControlWidgetButton` → `Shared/SpektraCaptureIntent.swift`) |
| CaptureExtension | `ios/CaptureExtension/` | the Lock Screen camera (`com.apple.securecapture`, our own AVFoundation viewfinder) |

The project is GENERATED: `ios/Tools/gen-project.py` writes `ios/SpektraLab.xcodeproj` from the folders, so a new,
split or moved Swift file means a regenerate. Control + Capture are only generated with
`SPEKTRAFILM_CAMERA_CONTROL=1` (SideStore re-signs `PlugIns/`, never `Extensions/`), so the default and public
builds hold the app and the share extension. `ios/Shared/` is compiled into every target that needs the intent.

## 2. The app's folders

| Folder | Owns |
|---|---|
| `SpektraLabApp.swift`, `ContentView.swift`, `DebugHooks.swift`, `LabTheme.swift` | app entry + root view (`ContentView`: editor while a photo is open, else `MainTabs`); the editor page (`EditorView`: state, body, top bar — its picture, notices and leaf views are in `Edit/`); the launch-time test hooks (DEBUG, `SPEKTRAFILM_UI_TEST_*`); the palette (`Color.lab*`, glass helpers, `LabBackdrop`) and `LabLayout` (window-size layout: `labWindowWidth` / `labWindowSize` measured at the root by `LabWindowWidth`; ≥ 600 pt is wide — on its side (`toolsBeside`) the editor's deck sits beside the picture and the camera takes a landscape layout (`CameraView+Landscape`: every setting in a rail on the left, rolls + shutter in a rail on the right), upright the camera keeps the settings rail beside the viewfinder with rolls + shutter along the bottom (`uprightWideLayout`); a phone-width window with a status bar strip on the right (the folded Duo, `cameraInStrip`, inset `labTrailingInset` from the root) puts the camera's top bar in that strip; `AppDelegate` in `SpektraLabApp.swift` lets a screen ≥ 600 pt both ways (Duo inner, iPad) turn, phones stay portrait; the wall's tiles a row scale by `tilesPerRow`; `anchoredPanel` = a popover by its button on a wide window, a sheet on a phone) |
| `PhotoLibraryView.swift`, `SettingsView.swift`, `ExportSheet.swift`, `StockArtwork.swift` | the wall (底片): state, body, header (banners, wall, selection bars, overlays are `Library/PhotoLibraryView+*.swift`); Settings (`SettingsPage`s in a `NavigationSplitView`); the export sheet; film-canister art |
| `Service/` | `SpektraEngine.swift` = the one Swift door onto `spk_engine.h` (sessions, renders, solves, pool trim, HDR curve) on its own queue; `EngineAssets.swift` unpacks `engine-assets.bin` into Caches; `CrashLog` |
| `Canvas/` | `Canvas.metal` + `CanvasRenderer` (draws the picture: fit, zoom, pan, HDR gain) + `MetalCanvas` (the editor's MTKView, EDR layer); `TextureHistogram` |
| `Model/` | `ViewModel` (`@Observable`) — the coordinator and the single door views use (`recipe`, `edit { }` → `respond`); its methods by domain: editor `ViewModel+Editor` (the look) / `+WhiteBalance` / `+Parameters` (+ film grid) / `+Render` (render loop, HDR, 后期, histogram) / `+History` (undo, crop); library `+Library` (load, save, import) / `+Wall` (wall, negatives, culling, 导出原片) / `+Trash` (最近删除: `trash.json`, restore, 30-day purge; 虚拟副本 `makeVariant`) / `+EditHistory` (编辑历史, `history/<id>.json`) / `+Develop` (develop queue) / `+Pairs`; `+Capture` (shots, viewfinder LUT); `+Export`; its state in three stores under `Model/Stores/` (below), forwarded by the ViewModel's properties so callers are unchanged; `PhotoLibrary` (photo + manifest entry); `PhotoRecipe` (the saved look + its engine wire, with `CameraBody` / `LensCharacter`) and `SavedRecipe` — Foundation only; `Params` / `FilmEffects` / `StockCatalog` (controls → engine wire); `ExportOptions`; `RecipeLibrary`; `FrameCache`; `LibraryBackup` (`AutoBackup`); `UpdateCheck`; `Experimental` (Settings › 通用 › 实验性功能: video mode + the held films) |
| `Edit/` | the 后期 pass (`Adjustments`, `CurveMath`, `Layer2Kernel` verbatim from upstream; `Layer2Renderer` trimmed), `LocalAdjustment` (a saved layer and its mask parts — brush strokes, luminance range, add / subtract / intersect — Foundation only), `LocalAdjust` (the GPU mask + blend, Vision subject/person, `BrushMasks`) and `LocalPanel` (panel, handles, painting), `EditorDeck` (stages + `EditTool` registry; a full-height `sidebar` column on a wide window on its side; `DeckPanels` = panel building blocks, `FilmGridSheet`), the editor page's pieces (`EditorPicture` — canvas, overlays, gestures; `EditorNotices`; `EditorLeafViews` — `CanvasLayer`, `BusyBadge`, `UndoButtons`…), the strip and browsers (`StockTile` + `ParamSlider`, `StockBrowser` + `TileFlow`, `FilmEffectsSheet`), `FinishPanel`, crop / straighten / perspective (`FrameCrop`, `CropScreen`, `AutoUpright`), `SceneBalance`, `WatermarkPlacement` (saved, Foundation only) and `Watermark` (drawing, shelf, UI; 底片 marks burnt into the decoded frame, `DecodedFrame.burned`), `HalfFramePair`, `DoubleExposure`, `EditHistorySheet`; upstream 2.5.0's 3D LUTs (`CubeLUT`, `Layer2LUT` from upstream; `LUTShelf` = `<library>/luts/` + the panel), 后期预设 (`EditPresets`, `<library>/edit-presets.json`), 修复 (`Repair` model + `RepairPass` from upstream + `RepairApply`/`RepairPanel`: dust spots healed in the whole decoded frame before the crop and the film), 局部 › 天空 (`SkyMask`, no model) and 局部 › 在底片上 (`SceneLayers`: a layer's exposure multiplied into the decoded frame before the film) |
| `Import/` | `ImageDecoder` (Core Image first, LibRaw fallback) → `DecodedFrame` (linear ProPhoto float); `ImageDecoder+Debug` (DEBUG measurements); `RAWDecodeSupport.m`, `LibRawDecodeSupport.mm`; `RAWTypes`; `LibRaw/` = upstream 2.4.2's raw-helper decoder (`raw_decoder`, `raw_headroom`, `raw_camera.hpp`, re-copy to update — gen-project compiles these, not the engine's `src/io` ones) |
| `Capture/` | `CameraController` (AVFoundation, lenses, formats, manual controls), `CameraView` (state, body, top bar; `+Viewfinder`, `+Controls` — Pro panel, roll shelf, shutter —, `+Landscape` — the two rails on a wide window on its side —, `+Zoom`), `CameraPieces` (preview bridge, histogram, grid, level, roll / paper / format sheets, aperture blades), `FilmViewfinder` (the roll's look as a colour cube over live video), `FilmVideoRecorder` + `VideoSettings` (视频模式, an experimental feature: live frames through the same cube + exposure, HEVC / H.264 + microphone, saved to Photos; `VideoSheet`), `ViewfinderCalibration` (undoes Apple's video look before the cube's film: measured tone + chroma by tone; meters the live levels as the engine will) |
| `Library/` | `MainTabs` (navigation: 底片 home, camera from the bottom, 观片台 from the right), `PhotoViewer`, `PhotosWall` + `PhotoAssets` (system Photos in place), `CullView`, `TrashView` (最近删除), `PasteGroupsSheet` (选择性复制), `RecipesView`, `InfoSheet`, `HandOver`, `SlideSelectRecognizer` (+ `BarTile`) |
| `LightTable/` | 观片台: upstream's model / renderer / gestures trimmed. Pure Swift: `LightTableModel` (films, placing), `LightTableLayout` (the layout engine: Tidy Up grid, random, scatter, hit tests), `LightTableViewport` (view, rubber band, shown state, glide, size steps). `LightTableController` = stored state + library/view wiring; its intents, loupe/lamp, gesture state machine and per-picture `advance` are `LightTableController+Intents/+Loupe/+Gestures/+Frames`. `LightTableView` owns the MTKView. Ours: `LightTablePane` (+ `+Controls`: band, tray, actions; `LightTableSheets`: add / export sheets, loupe opener; `LightTableDevelops`: library frames + `LargeDevelops`), `LightTableFrames`, `LightTableSlideShow`, exports |
| `HDR/` | upstream HDR maths + gain-map writer, `HDRExport` (ours) |
| `Resources/engine-assets.bin` | the engine's profiles, LUTs and metallib packed by `ios/Tools/build-engine.sh` + `pack-engine-assets.py` |

**State stores** (`Model/Stores/`, each `@MainActor @Observable`; views read them through `ViewModel` or directly):

- `EditorSessionStore` — the open photo: `recipe`, crop, the rendered texture + render identity, Layer 2 source, 局部
  mask flashes, undo / redo stacks. Narrow mirrors (`pictureSize`, `noFilm`, `hasLocals`, `watermarks`) are set only
  when they change, so the editor page's chrome does not redraw on every render or slider tick.
- `LibraryStore` — the library list, 最近删除 (`trash`), saved recipes, favourite films, clipboard, import progress / failures, batch
  export, cull snoozes.
- `CaptureSessionStore` — the develop queue (pending / running ids) and the per-roll viewfinder LUTs.
  `CameraController.shared` still owns the camera hardware (session, lenses, focus / exposure, shutter).

Observation is per property: a view redraws only for what its `body` read. In the editor, the canvas
(`CanvasLayer`), the busy badge, undo buttons, film card / capsule names and the deck's changed-dots (`ModifiedDot`,
`ResetToolButton`) are their own small views for that reason — keep high-rate reads (`renderedTexture`, `state`,
`recipe`) inside leaf views, not in a page's `body`.

Splitting rule (2026-12-03): one responsibility a file, aiming at 300–500 lines. A big view is split by
`extension TheView` files named `TheView+Part.swift` (stored `@State` stays in the main file — extensions cannot hold
it), and its members are internal rather than `private` so the parts can reach them. Left long on purpose:
upstream-verbatim files (`Adjustments`, `CurveMath`, `LightTableGestures`), `SpektraEngine` (the C API door, kept
stable), `CameraController` and `ImageDecoder` (one hardware / decoder object each).

## 3. Pure logic and its tests

The files a recipe is made of compile without UIKit / SwiftUI / Metal: `Model/PhotoRecipe`, `SavedRecipe`, `Params`,
`StockCatalog`, `FilmEffects`, `Edit/CurveMath`, `Adjustments`, `Layer2Shims`, `LocalAdjustment`,
`WatermarkPlacement`, `Model/RecipeGroups`, `HDR/HDRMath`, `Edit/SkyMask`, `Repair` + `RepairPass`, `CubeLUT` + `Layer2LUT` (the LUT
checks run on the Mac's GPU). `ios/Tests/CoreLogic/run.sh` compiles them for the Mac with `main.swift`
(plain asserts) and `Stubs.swift` (the one outside name they reach, `SpektraEngine.defaultResources()`) and runs:
old-recipe decoding and defaults, round trips of every saved type, the engine wire's always-sent keys, curve
interpolation at its edges, HDR transfer / half floats / gain-curve validation. Keep these files free of UI
imports; a type that needs one moves its UI half to another file.

## 4. Data that must stay readable

Saved by older versions and read by every newer one — fields are only ever ADDED, as optionals:

- the library folder (`Application Support/SpektraLabLibrary/`): `library.json` (manifest of `LibraryPhoto`,
  each with its `PhotoRecipe`, crop, pair / double spec, export record), the originals, `recipes.json`,
  `lighttable.json`, `history/<id>.json` (编辑历史), `trash.json` (最近删除: manifest rows + `deletedAt`, their files kept beside the rest), `watermarks/`,
  `luts/` + `luts.json`, `edit-presets.json` (upstream's format),
  develop caches (disposable);
- UserDefaults keys under `SpektraLab.*` (settings, camera, filters, calibrations, one-time migration flags);
- the App Group container's Inbox (share extension → app).

## 5. One engine session

The engine holds ONE session. The editor preview, thumbnails, slides, the film grid, the viewfinder chart bake,
auto-develop and exports take turns on it; `ViewModel` guards it (`exporting`, `engineLent`, `libraryBusy`, the
develop queue). Anything new that renders through the engine has to join that turn-taking.

## 6. Build, install, release

`ios/Tools/build-engine.sh bundle device` (engine kernels + resources), then `ios/Tools/gen-project.py`, then build in
Xcode. Install to a phone with `xcodebuild` + `xcrun devicectl`. Release IPAs are packed by `ios/Tools/repack-ipa.py`.

