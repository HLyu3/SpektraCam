# ARCHITECTURE.md

How Spektra Cam (`ios/`) is put together: a SwiftUI app with upstream SpektraLab's C++ / Metal engine compiled
into it. The engine itself (its physical model, pipeline, kernels, caches) is documented upstream:
https://github.com/JamesQiu2005/SpektraLab (`ARCHITECTURE.md`, `AGENTS.md`). This file covers the app.

The engine is `engine/` (gitignored): upstream's release 2.5.1 (commit `a65c0ad`) with `tools/apply-ios-patch.py` applied
(exceptions become errors; a full-size render's big planes go in files; planes the GPU refused to make are made again
next time; the simulator can render; A10 and A12 GPUs can). Pieces of upstream's
Mac app were copied and trimmed where a file says so. Minimum iOS 17 (`OlderSystems.swift` holds what that takes), iPhone and iPad, Swift 6 with strict concurrency. Published as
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
| `SpektraLabApp.swift`, `ContentView.swift`, `DebugHooks.swift`, `LabTheme.swift` | app entry + root view (`ContentView`: editor while a photo is open, else `MainTabs`); the pages stay mounted under the editor, which fades over them; the editor page (`EditorView`: state, body, top bar — its picture, notices and leaf views are in `Edit/`); the launch-time test hooks (DEBUG, `SPEKTRAFILM_UI_TEST_*`); the palette (`Color.lab*`, `labDim` for secondary words, glass helpers, `LabBackdrop`, `staysInContent()` for a scroll view whose content can shrink under it, `LabSlider`: filled from the middle where its range spans zero) and `LabLayout` (window-size layout: `labWindowWidth` / `labWindowSize` measured at the root by `LabWindowWidth`; ≥ 600 pt is wide — on its side (`toolsBeside`) the editor's deck sits beside the picture; the camera picks its layout in `CameraView.body`: the phone's (top bar, viewfinder, rows), `sidewaysLayout` (the open Duo on its side: a bar at each side of the box), `foldedLayout` (a phone-width window with a status bar strip on the right, `cameraInStrip`, inset `labTrailingInset` from the root: the picture fills the screen, its controls float) or `padLayout` (≥ 700 pt both ways: controls straight on the picture); pages parked beside each other are spaced by the width INCLUDING the side insets; `AppDelegate` in `SpektraLabApp.swift` lets a screen ≥ 600 pt both ways (Duo inner, iPad) turn, phones stay portrait; the wall's tiles a row scale by `tilesPerRow`; `anchoredPanel` = a popover by its button on a wide window, a sheet on a phone) |
| `OlderSystems.swift` | what iOS 17 does not do by itself: `View.touch(_:)` with a `PageTouch` (every UIKit recognizer over a SwiftUI view goes through it), `floatsOverPicture()` for a control lying over such a picture, `shutterButtons`, `pageSized`, `Older.hasFilmCamera` / `smallGPU`, `cover` (compute dispatch on a GPU without non-uniform threadgroups). `SPEKTRAFILM_UI_TEST_OLD=1` takes these ways on a newer system |
| `PhotoLibraryView.swift`, `SettingsView.swift`, `ExportSheet.swift`, `StockArtwork.swift` | the wall (底片): state, body, header (banners, wall, selection bars, overlays are `Library/PhotoLibraryView+*.swift`); Settings (`SettingsPage`s in a `NavigationSplitView`); the export sheet; film-canister art |
| `Service/` | `SpektraEngine.swift` = the one Swift door onto `spk_engine.h` (sessions, renders, solves, pool trim, HDR curve) on its own queue; `GPUWork.swift` = every off-screen GPU job runs inside `GPUWork.run { }`: iOS refuses the GPU to an app in the background, so a job waits while the app is away and is done again whole if it was left meanwhile; `EngineAssets.swift` unpacks `engine-assets.bin` into Caches; `CrashLog` |
| `Canvas/` | `Canvas.metal` + `CanvasRenderer` (draws the picture: fit, zoom, pan, HDR gain, and the zoom's detail over it) + `MetalCanvas` (the editor's one MTKView, EDR layer); `PictureFit` (where the picture lies, the fingers' arithmetic, which part a zoom needs — CoreGraphics only, tested); `ZoomPlate` (the open photo at full size in a mapped, unlinked file while zoomed); `TextureHistogram` |
| `Model/` | `ViewModel` (`@Observable`) — the coordinator and the single door views use (`recipe`, `edit { }` → `respond`); its methods by domain: editor `ViewModel+Editor` (the look) / `+WhiteBalance` / `+Parameters` (+ film grid) / `+Render` (render loop, HDR, 后期, histogram) / `+Zoom` (the zoom's detail: the part on screen developed from the full-size photo) / `+Repair` (修复 / 仿制 on the open photo) / `+History` (undo, crop); library `+Library` (load, save, import) / `+Wall` (wall, negatives, culling, 导出原片) / `+Trash` (最近删除: `trash.json`, restore, 30-day purge; 虚拟副本 `makeVariant`) / `+EditHistory` (编辑历史, `history/<id>.json`) / `+Develop` (develop queue) / `+Pairs`; `+Capture` (shots, viewfinder LUT); `+Export`; its state in three stores under `Model/Stores/` (below), forwarded by the ViewModel's properties so callers are unchanged; `FilmScene` (the original decoded and set up as the look says, one way for the export and the zoom); `ExportMemory` (how large a render fits, in memory or with its planes in files — pure, tested); `EdgeWords` (what each film prints on its edge); `FilmCharacter` (a line on how each film shown looks, written from measurements); `PhotoLibrary` (photo + manifest entry); `PhotoRecipe` (the saved look + its engine wire, with `CameraBody` / `LensCharacter`) and `SavedRecipe` — Foundation only; `Params` / `FilmEffects` / `StockCatalog` (controls → engine wire); `ExportOptions`; `RecipeLibrary`; `FrameCache`; `LibraryBackup` (`AutoBackup`); `UpdateCheck`; `Experimental` (Settings › 通用 › 实验性功能: a switch for video mode, one for the held films) |
| `Edit/` | the 后期 pass (`Adjustments`, `CurveMath`, `Layer2Kernel` verbatim from upstream; `Layer2Renderer` trimmed), `LocalAdjustment` (a saved layer and its mask parts — brush strokes, luminance range, add / subtract / intersect — Foundation only), `LocalAdjust` (the GPU mask + blend, Vision subject/person, `BrushMasks`) and `LocalPanel` (panel, handles, painting), `EditorDeck` (stages + `EditTool` registry; a full-height `sidebar` column on a wide window on its side; `DeckPanels` = panel building blocks, `FilmGridSheet`), the editor page's pieces (`EditorPicture` — canvas, overlays; `PictureTouch` — the picture's fingers, all UIKit recognizers; `EditorNotices`; `EditorLeafViews` — `CanvasLayer`, `BusyBadge`, `UndoButtons`…), the strip and browsers (`StockTile` + `ParamSlider`, `StockBrowser` + `TileFlow`, `FilmEffectsSheet`), `FinishPanel`, crop / straighten / perspective (`FrameCrop`, `CropScreen`, `AutoUpright`), `SceneBalance`, `WatermarkPlacement` (saved, Foundation only) and `Watermark` (drawing, shelf, UI; 底片 marks burnt into the decoded frame, `DecodedFrame.burned`), `HalfFramePair`, `DoubleExposure`, `EditHistorySheet`; upstream 2.5.0's 3D LUTs (`CubeLUT`, `Layer2LUT` from upstream; `LUTShelf` = `<library>/luts/` + the panel), 后期预设 (`EditPresets`, `<library>/edit-presets.json`), 修复 / 仿制 (`Repair` model + `RepairPass` and the dust finder `RepairDetect` from upstream + `RepairApply` / `RepairPanel` / `RepairOverlay`: spots and strokes healed or cloned in the whole decoded frame before the crop and the film), 局部 › 天空 (`SkyMask`, no model) and 局部 › 在底片上 (`SceneLayers`: a layer's exposure multiplied into the decoded frame before the film) |
| `Import/` | `ImageDecoder` (Core Image first, LibRaw fallback) → `DecodedFrame` (linear ProPhoto float); `ImageDecoder+Debug` (DEBUG measurements); `RAWDecodeSupport.m`, `LibRawDecodeSupport.mm`; `RAWTypes`; `SonyLens` (镜头校正 for Sony ARW: the distortion the file records, on Core Image's decode and the 无胶片 picture alike); `CameraStars` (stars given in the camera); `LibRaw/` = upstream 2.4.2's raw-helper decoder (`raw_decoder`, `raw_headroom`, `raw_camera.hpp`, re-copy to update, then put `chosen_wb` back in: a file without its own white balance — gen-project compiles these, not the engine's `src/io` ones). A RAW's size is LibRaw's (`SPKLibRawSize`), never ImageIO's |
| `Capture/` | `CameraMode` (the phone's camera or the film camera: the question, the row that changes over), `CameraController` (AVFoundation, lenses, formats, manual controls; `ShutterGate` says whether a press is taken now; `Meter` = the values that change 4 times a second, read by small views only), `CameraView` (state, body, top bar; `+Viewfinder`, `+Controls` — Pro panel, roll shelf, shutter —, `+Landscape` — the Duo's and the iPad's layouts —, `+Zoom`), `CameraPieces` (preview bridge, histogram, grid, level, roll / paper / format sheets, aperture blades, `RisingCard` = the phone's two cards under the picture, moved by Core Animation), `FilmViewfinder` (the roll's look as a colour cube over live video), `ShotPlace` (记录拍摄地点, off by default: where the phone is while a camera is open, into each shot's file), `VideoSettings` (视频模式, an experimental feature: size, rate, codec, colour space, 拍完再冲 or 实时, and what a lens offers of them; the choices are pure, tested), `VideoSheet`, `FilmVideoRecorder` (the camera's frames as they come, the film's colours at once through the viewfinder's cube, or an Apple Log original with the exposures the viewfinder showed), `AppleLog` (the curve and the matrices, pure, tested), `ViewfinderCalibration` (undoes Apple's video look before the cube's film: measured tone + chroma by tone; meters the live levels as the engine will) |
| `Library/` | `MainTabs` (navigation: 底片 home, camera from the bottom, 观片台 from the right; what a page starts waits until it has come to rest), `OpenedPhoto` (a tile's picture into 查看 and back) with `ClosedPhoto` (the editor's picture back into its tile), `PhotoViewer`, `PhotosWall` + `PhotoAssets` (system Photos in place), `CullView`, `TrashView` (最近删除), `PasteGroupsSheet` (选择性复制), `RecipesView`, `InfoSheet`, `HandOver`, `BarTile`; the wall of 底片 and 系统相册, as Photos': `WallLattice` (pure: where every photo lies at rest, under a pinch and on its way to a stop — 1 / 3 / 5 / 15 a row), `PhotoGrid` (one UIKit scroll view over it; `+Tiles`, `+Touch`: pinch, slide-select, menus, `+Names`: the floating names), `PhotoTile` (one tile's face), `OpenedPhoto` (the tapped photo's flight between its cell and 查看); `WallPicture` (THE way to draw a library picture: a copy at the tile's size, made off the main thread; `WallCopies` keeps small ones ahead of the scrolling; large views take `photo.picture`) |
| `Roll/` | 一卷, the film camera worked by hand (RealityKit, nothing but code: no model or sound files). `RollState` (pure: what the mechanism allows, tested), `RollStage` (springs, the eye, what is kept) + `+Hand` (which part a finger is on, how it follows, 示范) + `+Eye` (the phone's camera behind it: when it runs, meter, focus, the exposure a press makes), `RollFinder` (the page with the camera at the eye), `RollMeter` (pure, tested: light and distance in numbers), `RollShots` (the pictures on the film: in `<library>/roll/`; the rolls that are out, their negatives, a print onto the wall, 冲印店), `RollCamera` + `RollFilm` (the model, in millimetres; the film's path), `Geo` (mesh building), `RollMaterials` (materials, engravings, the studio's light), `RollLabel` (cassette and box labels), `RollSounds` (synthesised), `RollGuide` (the finger that shows a step), `RollView` (the page). The darkroom: `FilmRoll` (pure, tested: a roll that is out, the developing tank step by step, what the bath and the enlarger's time do to the look; kept in `roll/rolls.json`), `DarkroomStage` (springs, the eye, the lamps) + `+Work` (the baths, the enlarger, the trays) + `+Hand` (the finger, the guide), `Darkroom` (the bench in millimetres), `PrintFace` (the paper while its picture comes out, drawn into one texture), `FilmTable` (strips, light box, slide mount), `DarkroomView` (the page). 胶卷架, where rolls wait until somebody has the time: `RollShelf` (`Shelf.swift`: board, wall, cassettes, coils, tags), `ShelfStage` (which one is picked, pushing the board along), `ShelfView` (the page). `SceneView`: a 3D scene on the screen, gone with its page. `RollPieces`: what these pages share (`SidewaysPage`, turned a quarter while the window stays upright, buttons, the line of help, sight, sway) |
| `Video/` | 拍完再冲, videos developed after the shooting: `FilmClip` (pure, tested: an original, its look, its exposures, the engine's parameters for a moment of it), `ViewModel+Clips` (the list and the originals in `<library>-video/`, the queue, when it gives way), `ClipDeveloper` (original → engine → 后期 → print, in pieces of 60 frames put together at the end), `ClipPixels` (Metal: log frames to linear ProPhoto, the print to video), `ClipsView` (the page, the wall's card), `ClipCheck` (DEBUG: a made-up or a real recording, measured) |
| `LightTable/` | 观片台: upstream's model / renderer / gestures trimmed. Pure Swift: `LightTableModel` (films, placing), `LightTableLayout` (the layout engine: Tidy Up grid, random, scatter, hit tests), `LightTableViewport` (view, rubber band, shown state, glide, size steps). `LightTableController` = stored state + library/view wiring; its intents, loupe/lamp, gesture state machine and per-picture `advance` are `LightTableController+Intents/+Loupe/+Gestures/+Frames`. `LightTableView` owns the MTKView. Ours: `LightTablePane` (+ `+Controls`: band, tray, actions; `LightTableSheets`: add / export sheets, loupe opener; `LightTableDevelops`: library frames + `LargeDevelops`), `LightTableFrames`, `LightTableSlideShow`, exports |
| `HDR/` | upstream HDR maths + gain-map writer, `HDRExport` (ours) |
| `Resources/engine-assets.bin` | the engine's profiles, LUTs and metallib packed by `ios/Tools/build-engine.sh` + `pack-engine-assets.py` |

**State stores** (`Model/Stores/`, each `@MainActor @Observable`; views read them through `ViewModel` or directly):

- `EditorSessionStore` — the open photo: `recipe`, crop, the rendered texture + render identity, Layer 2 source, 局部
  mask flashes, undo / redo stacks. Narrow mirrors (`pictureSize`, `noFilm`, `hasLocals`, `watermarks`) are set only
  when they change, so the editor page's chrome does not redraw on every render or slider tick.
- `LibraryStore` — the library list, 最近删除 (`trash`), saved recipes, favourite films, clipboard, import progress / failures, batch
  export, cull snoozes.
- `CaptureSessionStore` — the develop queue (pending / running ids), the per-roll viewfinder LUTs, the videos and their queue.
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
`WatermarkPlacement`, `Model/RecipeGroups`, `EdgeWords`, `FilmCharacter`, `Capture/ShotPlace` (its GPS fields), `ExportMemory`, `HDR/HDRMath`, `Canvas/PictureFit`, `Edit/SkyMask`,
`Repair` + `RepairPass` + `RepairDetect` + `RepairApply`, `FrameCrop`, `Library/WallLattice`, `Roll/RollState` + `RollMeter` + `FilmRoll`, `Video/FilmClip`, `Capture/AppleLog` + `VideoSettings`, `Import/DecodedFrame` + `CameraStars` + `SonyLens`, `CubeLUT` + `Layer2LUT` (the LUT checks run on the Mac's GPU). `ios/Tests/CoreLogic/run.sh` compiles them for the Mac with `main.swift`
(plain asserts) and `Stubs.swift` (the one outside name they reach, `SpektraEngine.defaultResources()`) and runs:
old-recipe decoding and defaults, round trips of every saved type, the engine wire's always-sent keys, curve
interpolation at its edges, HDR transfer / half floats / gain-curve validation. Keep these files free of UI
imports; a type that needs one moves its UI half to another file.

## 4. Data that must stay readable

Saved by older versions and read by every newer one — fields are only ever ADDED, as optionals:

- the library folder (`Application Support/SpektraLabLibrary/`): `library.json` (manifest of `LibraryPhoto`,
  each with its `PhotoRecipe`, crop, pair / double spec, export record), the originals, `recipes.json`,
  `lighttable.json`, `history/<id>.json` (编辑历史), `trash.json` (最近删除: manifest rows + `deletedAt`, and `vanished` for one that left Photos and comes back when its original does; their files kept beside the rest), `watermarks/`,
  `luts/` + `luts.json`, `edit-presets.json` (upstream's format),
  develop caches (disposable);
- UserDefaults keys under `SpektraLab.*` (settings, camera, filters, calibrations, one-time migration flags);
- the App Group container's Inbox (share extension → app).

## 5. One engine session

The engine holds ONE session. The editor preview, the zoom's detail, thumbnails, slides, the film grid, the viewfinder chart
bake, auto-develop and exports take turns on it; `ViewModel` guards it (`exporting`, `engineLent`, `libraryBusy`, the
develop queue; `openingPhotoID` and `thumbnailRenders` while a photo opens; `clipMayWork`: a video gives way to all of them, frame by frame). Anything new that renders through the engine has to join that turn-taking, and inside `GPUWork.run`.
A large develop trims the engine's pool after itself (`trimPool`), as does leaving the app.

## 6. Build, install, release

`ios/Tools/build-engine.sh bundle device` (engine kernels + resources), then `ios/Tools/gen-project.py`, then build in
Xcode. Install to a phone with `xcodebuild` + `xcrun devicectl`. Release IPAs are packed by `ios/Tools/repack-ipa.py`.

