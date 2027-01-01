<p align="center"><img src="docs/icon.png" width="128" alt="Spektra Cam icon"></p>

<h1 align="center">Spektra Cam</h1>

<p align="center">Shoot on iPhone, develop with SpektraLab's physical film engine.</p>

<p align="center"><a href="README.md">简体中文</a> · <b>English</b></p>

<p align="center"><b>Current version:</b> 2.2.7 (Build 28) · <b>Requires:</b> iOS 17+</p>

<p align="center"><img src="https://img.shields.io/badge/iOS-17%2B-1f6feb?style=flat-square" alt="iOS 17+"> <img src="https://img.shields.io/badge/UI-SwiftUI-f05138?style=flat-square" alt="UI SwiftUI"> <img src="https://img.shields.io/badge/Engine-SpektraLab%202.5.1-8e44ad?style=flat-square" alt="Engine SpektraLab 2.5.1"> <img src="https://img.shields.io/badge/Version-2.2.7-555555?style=flat-square" alt="Version 2.2.7"> <img src="https://img.shields.io/badge/License-GPL--3.0-2e7d32?style=flat-square" alt="License GPL-3.0"></p>

<p align="center"><a href="../../releases/latest">Download</a> · <a href="#supported-devices">Devices</a> · <a href="#installation">Install guide</a> · <a href="#5-add-the-spektra-cam-source">Source</a> · <a href="#building-from-source">Build from source</a></p>


If the project helps you, a **Star** is welcome; found a problem or have an idea? Open an [Issue](../../issues).

## Status

- Current version **2.2.7 (Build 28)**, distributed as an unsigned IPA in GitHub Releases and installed by self-signing with SideStore; or add the [source](#5-add-the-spektra-cam-source) and update from inside SideStore.
- What changed in each version: see the [changelog](CHANGELOG.md).
- The film engine is upstream SpektraLab **2.5.1** (the release, commit `a65c0ad`). On 2.4.3 the same RAW developed to the same colour in the Mac app and in Spektra Cam (compared photo by photo); 2.5.1 has not been compared with the Mac app again, only with the engine before it, on a Mac: the same photos on the 41 films, the papers and the effects show no visible difference.
- Done: camera, a film camera with its own darkroom, an editor in the order light travels, 41 films and 7 papers, film edge and date, local adjustments, repair, HDR, a library with stars, light table, recipe library, batch export, Chinese and English. Each is described under [Features](#features).
- Tested on iPhone 17 Pro Max (iOS 27) and iPhone 14 Pro (iOS 26.5); other models install fine, but focal lengths, capture sizes, export sizes and HDR brightness are unverified there.

## Screenshots

| Negatives | Viewer and stars | Camera |
|:---:|:---:|:---:|
| <img src="docs/screenshots/library.png" width="240"> | <img src="docs/screenshots/viewer.png" width="240"> | <img src="docs/screenshots/camera.png" width="240"> |
| **Editor** | **Film comparison** | **Film edge and date** |
| <img src="docs/screenshots/editor.png" width="240"> | <img src="docs/screenshots/films.png" width="240"> | <img src="docs/screenshots/edge.png" width="240"> |
| **Finish** | **Light Table** | **Export** |
| <img src="docs/screenshots/finish.png" width="240"> | <img src="docs/screenshots/lighttable.png" width="240"> | <img src="docs/screenshots/export.png" width="240"> |

Screenshots of 2.2.5 on an iPhone 17 Pro Max (2026-12-28, Chinese interface; the app also runs in English). The camera page was taken on the phone, the rest in the simulator; the scene in its viewfinder is a photo standing in for the live view, and the shutter and ISO readings are for illustration.

## Features

### Camera

- **Formats**: ProRAW, single-frame RAW (no multi-frame merging or noise reduction), HEIF.
- **Viewfinder**: the roll's colour and exposure live, or the plain view.
- **Focal lengths**: listed for the lenses your phone has — 0.5× / 1× / 2× / 4× / 8× (13–200 mm) on an iPhone 17 Pro Max; drag or pinch to zoom each one up to 5× itself.
- **Manual control**: shutter, ISO, exposure compensation, colour temperature; tap to focus, drag for exposure, long-press to lock; level, grid, histogram; a 3 or 10 second self-timer; the place written into your photos if you want it (off by default); the volume buttons and Camera Control as shutter.
- **Rolls**: load a film, a recipe or “No film” (the original straight to Photos); the paper follows the roll and the recommended paper you pick is remembered; shots develop in the background without blocking you.
- **Front camera**: the iPhone 17's square front sensor — portrait or landscape without turning the phone, 0.6× and 1×, ProRAW.

### Film Camera and darkroom

- **Film Camera**: a film camera in 3D. Load the roll, wind on, focus and rewind with your fingers; set aperture and shutter by its meter, with no auto exposure. Rolls of 12 / 24 / 36; a shot can't be deleted on the spot.
- **Develop and print**: load the film into the tank in the dark, pour the baths and turn it over, then enlarge it onto paper and develop the print; the times change how dense the negative is. Or send it to the lab to have it all done.
- **Film shelf**: leave a finished roll there until you want to develop it. Prints join your other photos in the library and can be edited further.

### Films and papers

- **41 films, 7 papers and 2 cine print films** (Kodak 2383 / 2393): colour negative, slide, cine negative and B&W negative films, by type or by brand, each with a line on how it looks; B&W films on Multigrade paper grades 00–5, slides scanned directly.
- **Film comparison**: the same photo developed on every film, on one page.
- **Film edge**: each film's real edge print and sprockets, or your own words; from 135 and 120 to cine gauges (Super 8 / 16, 35 mm, 65 mm, IMAX).
- **Date back**: the day the photo was taken, with its order, size and brightness adjustable, or written by hand.
- **Effects**: grain, halation, light leaks and edge burn, diffusion filters, lens character (swirl, Petzval, vintage, toy), anti-halation removal.

### Editor

- **Tools in the order light travels**: Frame · Lens · Exposure · Film · Paper · Finish; with No Film only those that apply remain. The picture follows a slider live, and zoomed in, the part on screen is developed at full detail.
- **Frame**: crop, straighten, rotate, flip; vertical and horizontal perspective, and Auto, which squares the picture to its own straight lines.
- **Repair**: finds dust and scratches by itself; or tap, brush or clone, with a source of your choice.
- **Exposure**: metering, a white-balance eyedropper, a decode curve.
- **Finish**: light, colour, HSL, curves, colour balance with four wheels (hold one to enlarge it for finer changes), channel mixer; LUTs (.cube import) and finish presets; watermarks dragged, pinched and turned right on the photo.
- **Local adjustments**: linear, radial, brush and luminance range, plus automatic subject, people and sky masks; combined by add, subtract and intersect; they can also act on the negative, before the exposure.
- **HDR**: brighter than white on HDR screens; exports carry a gain map.
- **Nothing is final**: global undo / redo, an edit history for every photo, everything back to the start in one step, tap or hold to see the original; originals are never changed.

### Negatives (library)

- **Sources**: develop straight from the system library (no copy), import from Files or a card's whole DCIM folder, or share from Photos; RAW from every major maker, Sony files straightened with the lens data the camera recorded.
- **Browsing**: pinch to zoom as in Photos (1 / 3 / 5 / 15 a row); 1–5 stars, favourites, filters and sorting; side-by-side compare; a photo info page.
- **Recipes**: a library of your own; paste only the parts you choose, onto one photo or many; a default film for new photos; virtual copies, each with its own look.
- **Half-frame pairs and double exposures**: two photos on one 135 strip, or added as light into one; both can be edited again.
- **Housekeeping**: culling, batch export, Recently Deleted (30 days), export of the originals; auto backup to a folder you pick (iCloud Drive, say).

### Light Table

- Photos laid on a light box at their negative's real size in millimetres, with an EDR backlight, a lamp switch, a loupe (hold to lean in to 8×) and a full-screen slideshow.
- Export the whole table as one picture, as a sheet with a ruler, or as a poster.

### Export

- JPEG / 10-bit HEIF / 16-bit TIFF / PNG in sRGB / Display P3 / Adobe RGB / ProPhoto, with three presets.
- Choose the size (megapixels, long or short edge), a print resolution and your own file names; a size estimate before you export.
- 48 MP exports at full size, with the film edge too; phones short of memory scale it down by themselves.

### Experimental features (off by default)

- Turned on in Settings › General: video in the film's colours (4K / 1080p, no grain) and 80 more films. Unfinished, and may be unstable.

## Supported devices

Spektra Cam needs **iOS 17 or later** (iPadOS 17 or later on iPad). Anything that runs iOS 17 can install it:

| Device | Models | Notes |
|---|---|---|
| iPhone | iPhone XS, XS Max, XR and later; iPhone SE (2nd generation) and later | The main platform; the interface is designed for an upright iPhone |
| Foldable iPhone | Folded and unfolded | Folded, the viewfinder fills the screen with controls on the picture; unfolded, it turns both ways and the editor's tools move beside the picture |
| iPad | Any iPad, iPad mini, iPad Air or iPad Pro that runs iPadOS 17 | Full-screen viewfinder in either orientation; Split View and Stage Manager windows lay out by window size |

What you get depends on the hardware; the app adapts on its own:

- **Capture format**: models with ProRAW (iPhone 12 Pro and later Pro models) shoot ProRAW by default; others default to single-frame RAW; iPad has no ProRAW and switches to a format it supports. HEIF works everywhere.
- **Lenses and resolution**: focal lengths follow the lenses your phone actually has (ultra-wide, main, telephoto, and the main camera's 2× crop); 48 MP appears only where the main camera is 48 MP.
- **Front camera**: the iPhone 17 series' square front sensor shoots portrait or landscape without turning the phone; elsewhere it is a regular front camera.
- **Shutter buttons**: the volume buttons work as a shutter on every model; the Camera Control button works on models that have it (iPhone 16 and later).
- **HDR**: editing and export work everywhere; the brighter-than-white look needs an HDR-capable display.
- **Export size**: capped by the memory free at the time, so older models with less memory export a little smaller at most.
- **Look**: Liquid Glass on iOS 26 and later; a frosted material before that.
- **Not on iOS 17**: the film camera and darkroom, and HDR editing and export (all need iOS 18); the volume buttons as a shutter need iOS 17.2. Everything else is the same.

Tested on iPhone 17 Pro Max (iOS 27) and iPhone 14 Pro (iOS 26.5). iOS 17 and 18 have not been run on a real device yet. The iPad and foldable layouts were checked only in the simulator, without a live camera; other models install, but focal lengths, capture sizes, export size and HDR brightness have not been checked on each. If something is off on your device, please open an [issue](../../issues) with the model and iOS version.

## How it works

Spektra Cam is not a filter app. Every photo is developed from scratch by the SpektraLab engine (C++ / Metal, on the iPhone's GPU):

1. **Decode**: RAW is decoded by Core Image into scene-linear ProPhoto data with exactly the Mac app's settings; RAWs Core Image can't read go to LibRaw.
2. **Film exposure**: scene light becomes the exposure of three emulsion layers by the film's spectral sensitivity, then dye density by its characteristic curves; grain, halation and coupler inhibition are computed here at their physical size (micrometres).
3. **Printing**: the enlarger's light passes through the negative onto the paper, which is developed again for the final colour and tone; a slide skips this and is scanned.
4. **Finish**: brightness, colour, curves and other adjustments (Layer 2) run again on the GPU over the developed print — no re-developing needed.

Film and paper data come from the measured profiles of [spektrafilm](https://github.com/andreavolpato/spektrafilm).

## Compared with SpektraLab for Mac

| | Spektra Cam | SpektraLab (Mac) |
|---|---|---|
| Device | iPhone | Mac |
| Developing engine | The same engine (upstream 2.5.1) | The original |
| Shooting | Built-in film camera with a live film viewfinder | Develops existing photos |
| Light table | Yes, with EDR backlight and loupe | Yes |
| Full-size film-edge export | Full size (scaled down on phones with little memory) | Full size |
| Distribution | Unofficial, GitHub, self-signed install | Official |

### Which to use

- Shooting on iPhone and want the film look right away: Spektra Cam.
- Processing many photos on a computer: the Mac app.
- Both develop the same, so you can shoot and look on the iPhone and refine on the Mac later.

## Strengths and limitations

Strengths:

- The same physical engine as the Mac app, not a LUT: changing film, paper or exposure behaves like real film.
- Camera, editor and light table all on the phone; no computer needed.
- Photos, recipes and thumbnails stay on the iPhone; nothing is uploaded.
- Develops photos in your system library directly, without copying or changing the originals.

Limitations:

- Requires iOS 17.0, and iOS 18 for the film camera, the darkroom and HDR; the iPad and foldable layouts have not been tested on real hardware yet — see [Supported devices](#supported-devices).
- Video is still an unfinished experimental feature, off by default (Settings › General).
- Sigma Foveon (X3F) and GoPro GPR RAW are not supported; import says so.
- Photos shared from the share menu are imported the next time the app opens (a share extension can't open its app).
- No launching from the Camera Control on the Lock Screen (it needs a Lock Screen extension SideStore can't sign; the code is kept for later).
- SideStore's free signing is bound by Apple's seven-day refresh and limits on apps and App IDs; Spektra Cam uses 2 App IDs (the app and the share extension).

## Before you install

The free route: **iLoader + SideStore (Stable) + LocalDevVPN + Spektra Cam**.

You need:

- An iPhone on iOS 17 or later with a passcode set.
- A Mac, Windows or Linux computer, only for installing SideStore the first time.
- A USB cable that carries data.
- An Apple Account; a free one is fine.
- Wi-Fi. SideStore needs Wi-Fi and LocalDevVPN connected together to install or refresh apps.

Get each tool from its official source:

| Tool | Installed on | Get it from |
|---|---|---|
| iLoader | Computer | [iloader.app](https://iloader.app) |
| SideStore | iPhone, installed by iLoader | [SideStore docs](https://docs.sidestore.io) |
| LocalDevVPN | iPhone | App Store |
| Spektra Cam | iPhone, installed by SideStore | This repository's source or [Releases](../../releases/latest) |

Spektra Cam is not on the App Store or TestFlight. Don't use IPAs from unknown mirrors; they may have been repackaged.

## Installation

### 1. Install LocalDevVPN on the iPhone

1. Install LocalDevVPN from the App Store (it isn't in the China region store; use another region's account).
2. Open it, tap **Connect**, allow the VPN configuration and enter your passcode.
3. Check that it shows connected.

Despite the name it doesn't change your public IP or proxy traffic; it only lets SideStore reach services on the iPhone itself. Turning it on disconnects other proxies or VPNs; you can turn it off after installing or refreshing.

**Can't download LocalDevVPN?** (It left the App Store; if you already have it, keep using it.) Use [WireGuard](https://apps.apple.com/app/wireguard/id1441195209) with SideStore's built-in EMProxy instead. Once SideStore is installed (steps 2–3):

1. In SideStore's **Settings → User Customizations**, tap **Export WireGuard Config** and import it into WireGuard.
2. On the same page, turn on **EMProxy (WireGuard) Server**.
3. Quit SideStore completely, reopen it, and tap **Settings → Developer Options → Start EMProxy**.
4. Turn the tunnel on in WireGuard. Wherever this guide says to turn on LocalDevVPN, turn this tunnel on instead.

### 2. Install SideStore with iLoader

1. Install iLoader on the computer.
2. Connect and unlock the iPhone; if asked “Trust This Computer?”, choose Trust and enter your passcode.
3. Open iLoader and check that the iPhone is listed. If not, try another cable and make sure Finder, iTunes or Apple Devices sees the phone.
4. Sign in with your Apple Account in iLoader and enter the two-factor code.
5. Select the iPhone and click **Install SideStore (Stable)** — the stable release, not another build.
6. Wait for signing and installation to finish; don't unplug the cable.

If iLoader asks whether to revoke existing certificates, check first whether this Apple Account signs apps for other sideloading tools; revoking can stop those apps from opening.

### 3. Trust the developer and turn on Developer Mode

1. Open Settings › General › VPN & Device Management, choose your Apple Account under Developer App and tap Trust.
2. Open Settings › Privacy & Security › Developer Mode and turn it on.
3. Restart when asked, unlock, and confirm once more.

Developer Mode doesn't need the paid Apple Developer Program; every app installed with SideStore needs it. If Apple says the account has no development team, sign in at [developer.apple.com/register](https://developer.apple.com/register) and accept the agreement — it's free.

### 4. Refresh SideStore once

1. Connect to Wi-Fi and turn on LocalDevVPN.
2. Open SideStore and sign in with the same Apple Account you used in iLoader.
3. Go to **My Apps** and tap **7 DAYS** next to SideStore to refresh it once.
4. If asked to create a new certificate, follow the prompts.

Once this refresh succeeds, SideStore is fully set up and you won't need the computer again.

### 5. Add the Spektra Cam source

1. In SideStore, open **Sources** and tap **＋** at the top right.
2. Paste this address and confirm:

```
https://raw.githubusercontent.com/HLyu3/SpektraCam/main/source.json
```

With the source added, SideStore shows an Update in **My Apps** whenever a new version comes out; one tap updates it, no IPA to download.

### 6. Install Spektra Cam

1. Make sure Wi-Fi and LocalDevVPN are both connected.
2. In SideStore's **Sources**, open the Spektra Cam source and tap **FREE** next to Spektra Cam.
3. Wait for SideStore to sign and install it; keep SideStore open and stay on Wi-Fi and LocalDevVPN.
4. Check that the Spektra Cam icon is on the Home Screen.

**Without the source**: download `SpektraCam-2.2.7-unsigned.ipa` from [Releases](../../releases/latest), save it to the Files app first, then in SideStore's **My Apps** tap **＋** and pick it from Files. Don't install by pasting the IPA's download link; some SideStore versions then fail with a Bundle ID mismatch.

## First launch

- Allow the camera and Photos: the camera to shoot; Photos to save prints and to develop photos from your library. With “Limited” access you can change it any time under Settings › Photo Access in the app. The microphone is asked for only when you record video with Experimental features on; location only when you turn on Settings › Camera › Record Location.
- The first launch prepares the engine's resources for a few seconds; no internet needed.
- The shutter button at the bottom opens the camera; the ⋯ menu at the top right has the darkroom, the light table and settings; tap a photo to view it and “Edit” to open the darkroom.
- The app follows your iPhone's language (Chinese or English); to change it for this app only, go to Settings › Spektra Cam › Language.

## Updating Spektra Cam

When a new version is out, a banner at the top of the library takes you to SideStore or GitHub; or look for yourself in Settings › General › Check for Updates. The installing is done in SideStore:

- **With the source**: when **My Apps** in SideStore shows an Update, connect Wi-Fi and LocalDevVPN and tap it.
- **With an IPA**: download the new IPA and install it over the old one with SideStore.

Don't delete the old app first: deleting it erases the photos, recipes and settings in its library.

## Refreshing SideStore

Apps signed with a free Apple Account expire after seven days. As long as SideStore itself hasn't expired, renew on the iPhone, no computer needed:

1. Connect to Wi-Fi and turn on LocalDevVPN.
2. Open SideStore and go to **My Apps**.
3. Tap **Refresh All**, or the days left next to each app.
4. Wait until SideStore and Spektra Cam have both refreshed.

Refreshing only extends the signature; it never deletes Spektra Cam's photos or recipes. If SideStore itself has expired it can't open or renew itself: connect to the computer, reinstall SideStore over itself with iLoader, then refresh the apps on the phone.

The seven-day limit and the limits on apps and App IDs are Apple's rules for free accounts, not Spektra Cam's.

## Troubleshooting

- **SideStore says there's no Wi-Fi or LocalDevVPN**: make sure both are connected, turn off other DNS, proxy or VPN tools, then restart LocalDevVPN and SideStore.
- **A SideStore install hangs**: reopen SideStore, clear its cache, switch the Anisette server or restart the iPhone; if it still fails, re-place the pairing file with iLoader or reinstall SideStore.
- **Not enough App IDs**: a free account can register at most 10 App IDs in seven days, and Spektra Cam needs 2. Wait for old ones to expire, or check SideStore's App IDs page.
- **SideStore's pairing file stopped working**: an iOS update or a restore can invalidate it. Connect to the computer, remove the old pairing in iLoader, trust again, and put the new pairing file into SideStore.
- **The app keeps saying “The engine is still getting ready”**: the install is incomplete. Reinstall from the source or Releases (this clears the library — export what you want to keep first).
- **Exports are smaller than the original**: when full-size developing doesn't fit in memory the export is scaled down. The export page shows the real size.

## Building from source

Needs an Apple silicon Mac, Xcode 27.2+, the iOS 27 SDK and Python 3.10+.

```bash
git clone https://github.com/HLyu3/SpektraCam.git
cd SpektraCam

# Engine: upstream SpektraLab 2.5.1 (commit a65c0ad)
git clone https://github.com/JamesQiu2005/SpektraLab.git /tmp/SpektraLab
git -C /tmp/SpektraLab checkout a65c0ad03e0f280d0e7fdf813c13107545ee3afc
cp -R /tmp/SpektraLab/engine .
python3 tools/apply-ios-patch.py engine      # once, on a freshly fetched engine

bash engine/setup-libraw.sh                  # LibRaw 0.22.2
ios/Tools/build-engine.sh bundle device      # must run before generating the project

SPEKTRAFILM_BUNDLE_ID=<your bundle id> SPEKTRAFILM_SIGNING_STYLE=Automatic \
SPEKTRAFILM_SIGN_IDENTITY="Apple Development" SPEKTRAFILM_TEAM_ID=<your Team ID> \
  python3 ios/Tools/gen-project.py
open ios/SpektraLab.xcodeproj
```

Run `ios/Tools/build-engine.sh bundle device` before `gen-project.py`, or the project lacks `engine-assets.bin` and the app shows “The engine is still getting ready” forever.

For “launch from the Camera Control” (press the Camera Control on the Lock Screen → unlock → the camera page), add `SPEKTRAFILM_CAMERA_CONTROL=1` when generating the project; it builds two more extensions and can only be installed with Xcode's own signing.

A free account can use `com.apple.developer.kernel.increased-memory-limit` (already in the entitlements); 48 MP full-size exports need it.

## Privacy and license

Photos, recipes, thumbnails and the develop cache stay on the iPhone. Spektra Cam collects no usage data and uploads nothing. Recording the location is off by default; turned on, the phone is located only while the camera is open, and the place is written into the photo’s file and its exports, nowhere else. Only when an original lives in iCloud does the system Photos app download it. See and clear the develop cache under Settings › Develop.

Spektra Cam stands on these open-source projects:

| Project | Used for | License |
|---|---|---|
| [SpektraLab](https://github.com/JamesQiu2005/SpektraLab) (JamesQiu2005) | The film-developing engine (C++ / Metal), black-and-white film and Multigrade paper profiles, parts of the light table and HDR code | GPL-3.0-or-later |
| [spektrafilm](https://github.com/andreavolpato/spektrafilm) (Andrea Volpato) | The film process model the SpektraLab engine follows; 28 measured film and paper profiles, enlarger LUTs | Model GPL-3.0-or-later; profiles and LUTs CC BY-SA 4.0 |
| [LibRaw](https://github.com/LibRaw/LibRaw) 0.22.2 | Fallback decoding for RAWs Core Image can't read | LGPL-2.1 / CDDL-1.0 |
| [metal-cpp](https://developer.apple.com/metal/cpp/) (Apple) | The engine's C++ interface to Metal | Apache-2.0 |

Spektra Cam's code is distributed under **GPL-3.0-or-later** (see `LICENSE`); the film and paper profiles under **CC BY-SA 4.0**.

## Trademarks

SpektraLab™ and its icon belong to their owners. Spektra Cam is an independent, unofficial project, not affiliated with or endorsed by SpektraLab or the spektrafilm project; it has its own name and icon and only says “based on the SpektraLab engine”. Film and paper names are their makers' trademarks, used only to say which public data a profile is based on.

## Feedback and contributing

For questions and reproducible bugs, use this repository's [GitHub Issues](../../issues) with your iPhone model, iOS version, Spektra Cam version and the steps to reproduce; leave out any photos you don't want public when attaching screenshots.
