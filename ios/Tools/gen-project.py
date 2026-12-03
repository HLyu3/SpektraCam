#!/usr/bin/env python3
"""Regenerate ios/SpektraLab.xcodeproj/project.pbxproj from the filesystem.

    python3 ios/Tools/gen-project.py            # write
    python3 ios/Tools/gen-project.py --check    # exit 1 if the checked-in file is stale

The upstream macOS project generates its own Xcode project the same way
(`Tools/gen-project.py` there), and for the same reasons: the project file is
derived from what is on disk, so adding a source file cannot be forgotten, and
the file is reviewable as a diff rather than as whatever Xcode happened to
write.

Object ids are derived from paths *relative to the project* (the first 24 hex
characters of a sha1), so two checkouts of the same tree agree and a worktree's
regeneration does not conflict with the main one's. Running this twice
produces a byte-identical file.

**The engine's C++ joins the app target as sources**, the way it does on
macOS: the engine is a set of translation units under `engine/src/`, and a
separate static-library target would add a second place for the include paths
to drift. Three groups are excluded, and the reasons are not the same:

  * `src/io/` and `src/desktop/` -- the Windows hosts' LibRaw/native-TIFF I/O
    and the desktop controller. iOS decodes ordinary files with ImageIO and
    camera RAW with `ImageDecoder.swift`; the two files it needs from `io/`
    are added explicitly below.
  * `src/gpu/vulkan_gpu.cpp` -- the Vulkan backend. iOS is Metal.
  * `src/pipeline/windows_unported.cpp` and `src/pipeline/imprint_raster.cpp`
    -- Windows-only stubs and the non-Apple imprint rasteriser. The Apple
    path rasterises the edge print and the date with CoreText, in
    `overscan.cpp`.

Two things about the engine are *not* handled here, on purpose:

  * its Metal kernels are compiled by `ios/Tools/build-engine.sh`, not by
    Xcode -- with safe-math, which the engine's startup probe insists on.
  * its baked constants and profiles are packed into
    `ios/SpektraLab/Resources/engine-assets.bin` by the same script. Xcode
    copies that file to the root of the shallow iOS app bundle.
"""

from __future__ import annotations

import hashlib
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]          # ios/
REPO = ROOT.parent                                   # the repository root
ENGINE = REPO / "engine"
LIBRAW = Path(os.environ.get("SPEKTRALAB_LIBRAW_SOURCE",
                             REPO / "build/deps/LibRaw-0.22.2"))

APP = "SpektraLab"
PRODUCT_NAME = "SpektraLab"
IOS_MIN = "18.0"
MARKETING_VERSION = "2.1.10"
BUILD_NUMBER = "18"

# Signing, from the environment: a development certificate is not in this
# repository and must not be.
#
#     SPEKTRAFILM_SIGN_IDENTITY="Apple Development: NAME (TEAMID)" \
#     SPEKTRAFILM_TEAM_ID=TEAMID python3 ios/Tools/gen-project.py
#
# The CI workflow passes these from its secrets, so the same project file
# builds signed on the runner without anyone editing it.
SIGN_IDENTITY = os.environ.get("SPEKTRAFILM_SIGN_IDENTITY", "-")
TEAM_ID = os.environ.get("SPEKTRAFILM_TEAM_ID", "")
PROVISIONING_PROFILE = os.environ.get("SPEKTRAFILM_PROVISIONING_PROFILE", "")
SIGNING_STYLE = os.environ.get("SPEKTRAFILM_SIGNING_STYLE", "Manual")

# The bundle id the provisioning profile is bound to. It has to match the
# profile exactly -- a profile is issued for one bundle id -- so it is
# configuration rather than a constant here.
BUNDLE_ID = os.environ.get("SPEKTRAFILM_BUNDLE_ID") or "io.github.hlyu3.spektracam"


# The App Group the share extension hands pictures to the app through.
GROUP_ID = "group." + BUNDLE_ID

# App extensions: (target/folder name under ios/, product type, embedded in, bundle id suffix, has entitlements,
# compiles ios/Shared). The share extension feeds the app's Inbox; the control and the capture extension are the
# Camera Control button's camera (the control runs SpektraCaptureIntent, which all three of its users compile).
EXTENSIONS = [
    ("ShareExtension", "com.apple.product-type.app-extension", "plugins", "share", True, False),
    ("ControlExtension", "com.apple.product-type.app-extension", "plugins", "control", False, True),
    ("CaptureExtension", "com.apple.product-type.extensionkit-extension", "extensions", "capture", False, True),
]
# A side-loaded IPA (SideStore / AltStore re-sign with a new bundle id): those tools rewrite the ids of the
# extensions in PlugIns/ but not of ExtensionKit extensions in Extensions/, and the install then fails with
# "Mismatched bundle IDs ... com.….capture". SPEKTRAFILM_SIDELOAD=1 leaves out the capture extension and the
# Camera Control control that needs it; the share extension stays.
# Camera Control launch (the control + the capture extension) is off for now (2026-11-16, the owner): SideStore
# cannot install the capture extension, and the feature is not essential. SPEKTRAFILM_CAMERA_CONTROL=1 builds it in.
if os.environ.get("SPEKTRAFILM_CAMERA_CONTROL") != "1" or os.environ.get("SPEKTRAFILM_SIDELOAD") == "1":
    EXTENSIONS = [e for e in EXTENSIONS if e[0] == "ShareExtension"]


def uid(key: str) -> str:
    return hashlib.sha1(key.encode()).hexdigest()[:24].upper()


def engine_sources() -> list[Path]:
    """The engine's translation units for iOS, in a stable order."""
    excluded_dirs = {"io", "desktop"}
    excluded_files = {
        "gpu/vulkan_gpu.cpp",
        "pipeline/windows_unported.cpp",
        "pipeline/imprint_raster.cpp",
    }
    root = ENGINE / "src"
    return sorted(
        p for p in root.rglob("*.cpp")
        if p.relative_to(root).parts[0] not in excluded_dirs
        and p.relative_to(root).as_posix() not in excluded_files
    )


def libraw_sources() -> list[Path]:
    """The pinned LibRaw implementation used by the camera-RAW fallback.

    Core Image's RAW support is a camera-profile table and rejects several
    formats that the Mac app can decode. LibRaw is the same release and the
    same compatibility policy as the Mac/Windows engine, so it is compiled
    into the iOS target rather than introducing a second colour path.
    """
    if not (LIBRAW / "libraw/libraw.h").is_file():
        raise SystemExit(
            f"LibRaw headers not found at {LIBRAW}/libraw/libraw.h.\n"
            "Run engine/setup-libraw.sh first. The iOS RAW fallback needs "
            "the pinned LibRaw 0.22.2 source; omitting it makes the project "
            "generate successfully and fail later at link time."
        )
    sources = sorted((LIBRAW / "src").rglob("*.cpp"))
    sources = [p for p in sources if not p.name.endswith("_ph.cpp")]
    if not sources:
        raise SystemExit(
            f"LibRaw source tree at {LIBRAW} has no .cpp files. "
            "Remove it and rerun engine/setup-libraw.sh."
        )
    return sources


def relative_to_project(path: Path) -> str:
    """A path spelled relative to the .xcodeproj's directory."""
    return Path(os.path.relpath(path, ROOT)).as_posix()


def file_type(p: Path) -> str:
    return {
        ".swift": "sourcecode.swift",
        ".metal": "sourcecode.metal",
        ".m": "sourcecode.c.objc",
        ".mm": "sourcecode.cpp.objcpp",
        ".cpp": "sourcecode.cpp.cpp",
        ".h": "sourcecode.c.h",
        ".hpp": "sourcecode.cpp.h",
        ".plist": "text.plist.xml",
        ".entitlements": "text.plist.entitlements",
        ".xcassets": "folder.assetcatalog",
        ".xcstrings": "text.json.xcstrings",
        ".bin": "file",
        ".md": "net.daringfireball.markdown",
        ".py": "text.script.python",
        ".sh": "text.script.sh",
    }.get(p.suffix, "folder")


class Project:
    def __init__(self):
        self.objects: list[str] = []

    def add(self, id_: str, body: str, comment: str = ""):
        c = f" /* {comment} */" if comment else ""
        self.objects.append(f"\t\t{id_}{c} = {body};")

    def group(self, dir_: Path, target_files: list[tuple[str, Path]],
              name: str | None = None) -> str:
        gid = uid("group:" + relative_to_project(dir_))
        children = []
        for entry in sorted(dir_.iterdir(), key=lambda p: (p.is_file(), p.name.lower())):
            if entry.name.startswith("."):
                continue
            if entry.is_dir() and entry.suffix != ".xcassets":
                if entry.name in ("build", "DerivedData"):
                    continue
                children.append((self.group(entry, target_files), entry.name))
            else:
                fid = uid("file:" + relative_to_project(entry))
                ft = file_type(entry)
                self.add(fid,
                         f'{{isa = PBXFileReference; lastKnownFileType = {ft}; '
                         f'path = "{entry.name}"; sourceTree = "<group>"; }}',
                         entry.name)
                children.append((fid, entry.name))
                target_files.append((fid, entry))
        kids = ",\n".join(f"\t\t\t\t{cid} /* {cname} */" for cid, cname in children)
        self.add(gid,
                 f'{{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{kids}\n\t\t\t);\n'
                 f'\t\t\tpath = "{name or dir_.name}";\n\t\t\tsourceTree = "<group>";\n\t\t}}',
                 name or dir_.name)
        return gid


def build() -> str:
    p = Project()
    app_files: list[tuple[str, Path]] = []
    tools_files: list[tuple[str, Path]] = []
    app_group = p.group(ROOT / APP, app_files)
    tools_group = p.group(ROOT / "Tools", tools_files)
    shared_files: list[tuple[str, Path]] = []
    shared_group = p.group(ROOT / "Shared", shared_files)
    ext_files: dict[str, list[tuple[str, Path]]] = {}
    ext_groups: list[str] = []
    for name, *_ in EXTENSIONS:
        ext_files[name] = []
        ext_groups.append(p.group(ROOT / name, ext_files[name]))

    # The engine's translation units, as references outside the project tree.
    engine_files: list[tuple[str, Path]] = []
    engine_children = []
    # The RAW decoder itself is ios/SpektraLab/Import/LibRaw/ (upstream 2.4.2's helper copy), not engine/src/io.
    native_sources = engine_sources() + libraw_sources()
    for src in native_sources:
        fid = uid("file:engine:" + relative_to_project(src))
        p.add(fid,
              f'{{isa = PBXFileReference; lastKnownFileType = sourcecode.cpp.cpp; '
              f'name = "{src.name}"; path = "{relative_to_project(src)}"; '
              f'sourceTree = SOURCE_ROOT; }}', src.name)
        engine_children.append((fid, src.name))
        engine_files.append((fid, src))
    engine_group = uid("group:engine")
    kids = ",\n".join(f"\t\t\t\t{cid} /* {cname} */" for cid, cname in engine_children)
    p.add(engine_group,
          f'{{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{kids}\n\t\t\t);\n'
          f'\t\t\tname = Engine;\n\t\t\tsourceTree = "<group>";\n\t\t}}', "Engine")

    app_product = uid("product:app")
    p.add(app_product,
          f'{{isa = PBXFileReference; explicitFileType = wrapper.application; '
          f'includeInIndex = 0; path = {PRODUCT_NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }}',
          f"{PRODUCT_NAME}.app")
    ext_products: dict[str, str] = {}
    for name, ptype, *_ in EXTENSIONS:
        ext_products[name] = uid(f"product:{name}")
        wrapper = "wrapper.extensionkit-extension" if "extensionkit" in ptype else "wrapper.app-extension"
        p.add(ext_products[name],
              f'{{isa = PBXFileReference; explicitFileType = "{wrapper}"; '
              f'includeInIndex = 0; path = {name}.appex; sourceTree = BUILT_PRODUCTS_DIR; }}', f"{name}.appex")
    products = uid("group:products")
    product_kids = "".join(f",\n\t\t\t\t{pid}" for pid in ext_products.values())
    p.add(products,
          f'{{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t{app_product}{product_kids}\n\t\t\t);\n'
          f'\t\t\tname = Products;\n\t\t\tsourceTree = "<group>";\n\t\t}}', "Products")
    main_group = uid("group:main")
    ext_kids = "".join(f"\t\t\t\t{g},\n" for g in [shared_group] + ext_groups)
    p.add(main_group,
          f'{{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t{app_group},\n{ext_kids}'
          f'\t\t\t\t{engine_group},\n\t\t\t\t{tools_group},\n\t\t\t\t{products}\n\t\t\t);\n'
          f'\t\t\tsourceTree = "<group>";\n\t\t}}')

    def phase(kind: str, files: list[tuple[str, Path]], pred, tag: str) -> str:
        ids = []
        for fid, path in files:
            if pred(path):
                bid = uid(f"build:{tag}:{relative_to_project(path)}")
                p.add(bid, f"{{isa = PBXBuildFile; fileRef = {fid}; }}", path.name)
                ids.append(f"\t\t\t\t{bid} /* {path.name} */")
        pid = uid(f"phase:{tag}:{kind}")
        p.add(pid,
              f'{{\n\t\t\tisa = {kind};\n\t\t\tbuildActionMask = 2147483647;\n'
              f'\t\t\tfiles = (\n' + ",\n".join(ids) + "\n\t\t\t);\n"
              f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}}', tag)
        return pid

    is_src = lambda q: q.suffix in (".swift", ".metal", ".cpp", ".m", ".mm")
    # `.png` included: `CFBundleIconFiles` names `AppIcon60x60`, and iOS looks
    # that up as `AppIcon60x60@2x.png` at the bundle root. Without this the
    # staged icons never made it into the .app.
    # Keep engine-assets.bin as one root-level bundle resource. A top-level
    # `Resources/` directory makes CoreFoundation classify a shallow iOS app
    # as a deep macOS-style bundle and look for Info.plist in the wrong place.
    is_res = lambda q: q.suffix in (".xcassets", ".png", ".xcstrings") or q.name == "engine-assets.bin"
    app_sources = phase("PBXSourcesBuildPhase", app_files + shared_files + engine_files, is_src, "app-sources")
    app_resources = phase("PBXResourcesBuildPhase", app_files, is_res, "app-resources")
    app_frameworks = phase("PBXFrameworksBuildPhase", [], lambda q: False, "app-frameworks")

    # The engine's build settings.
    engine_cfg = {
        "CLANG_CXX_LANGUAGE_STANDARD": '"c++20"',
        "CLANG_CXX_LIBRARY": '"libc++"',
        "GCC_C_LANGUAGE_STANDARD": "c11",
        # `$(SRCROOT)` is the directory holding the .xcodeproj, which is
        # `ios/`. The engine is at the repository root, so the path up from
        # there is one level, not two: `$(SRCROOT)/../engine/...`. Two
        # levels points above the repository, and the bridging header's
        # `#import "spektralab/spk_engine.h"` then fails with "file not
        # found" -- which is what it did.
        "HEADER_SEARCH_PATHS": "(\n" + "".join(
            f'\t\t\t\t\t"$(SRCROOT)/../engine/{sub}",\n'
            for sub in ("include", "src", "src/core", "third_party/metal-cpp")
        ) + f'\t\t\t\t\t"{relative_to_project(LIBRAW)}",\n'
            + "\t\t\t\t)",
        "GCC_PREPROCESSOR_DEFINITIONS": "(\n"
            "\t\t\t\t\t\"$(inherited)\",\n"
            "\t\t\t\t\t\"LIBRAW_NODLL=1\",\n"
            "\t\t\t\t\t\"LIBRAW_NOTHREADS=1\",\n"
            "\t\t\t\t)",
        "SWIFT_OBJC_BRIDGING_HEADER": f'"{APP}/Service/{APP}-Bridging-Header.h"',
        # Metal, QuartzCore and Accelerate are the ones the engine links;
        # CoreGraphics and CoreText are what `overscan.cpp` rasterises the
        # edge print and the date with. All five exist on iOS.
        "OTHER_LDFLAGS": '"-framework Metal -framework QuartzCore -framework CoreText '
                         '-framework CoreGraphics -framework Accelerate"',
        # metal-cpp's headers use `objc_msgSend` directly and manage their own
        # retain/release; ARC must not be applied to them.
        "CLANG_ENABLE_OBJC_ARC": "NO",
    }

    common = {
        **engine_cfg,
        "SWIFT_VERSION": "6.0",
        "SWIFT_STRICT_CONCURRENCY": "complete",
        # Chinese is the source language, English a translation (Localizable.xcstrings); the compiler lists every
        # String(localized:) for the catalog.
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": IOS_MIN,
        "SDKROOT": "iphoneos",
        # iPhone only, matching the build that installs. `TARGETED_DEVICE_FAMILY`
        # writes UIDeviceFamily into Info.plist and would otherwise override it.
        "TARGETED_DEVICE_FAMILY": '"1"',
        # CI stays manual and receives its certificate/profile from the
        # environment. A developer can opt into Xcode's account-backed
        # signing with SPEKTRAFILM_SIGNING_STYLE=Automatic.
        "CODE_SIGN_STYLE": SIGNING_STYLE,
        "CODE_SIGN_IDENTITY": f'"{SIGN_IDENTITY}"',
        "DEVELOPMENT_TEAM": f'"{TEAM_ID}"',
        "CLANG_ENABLE_MODULES": "YES",
        "MARKETING_VERSION": MARKETING_VERSION,
        "CURRENT_PROJECT_VERSION": BUILD_NUMBER,
        "GENERATE_INFOPLIST_FILE": "NO",
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        # The app's own canvas shader may use fast math; the engine's kernels
        # never go through Xcode's metal compiler, so they cannot inherit it.
        "MTL_FAST_MATH": "YES",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        # The engine reads its resources out of the bundle at runtime.
        "ENABLE_BITCODE": "NO",
    }
    if PROVISIONING_PROFILE:
        common["PROVISIONING_PROFILE_SPECIFIER"] = f'"{PROVISIONING_PROFILE}"'

    app_cfg = {
        **common,
        "PRODUCT_NAME": PRODUCT_NAME,
        "PRODUCT_BUNDLE_IDENTIFIER": '"$(SPEKTRA_APP_ID)"',
        "INFOPLIST_FILE": f"{APP}/Info.plist",
        "CODE_SIGN_ENTITLEMENTS": f"{APP}/{APP}.entitlements",
        "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"',
        "SUPPORTS_MACCATALYST": "NO",
        "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
        # Without this actool compiles the catalog's colours but never its
        # icons, and the bundle ships with no `CFBundleIcons` and no
        # `CFBundleIconName`. iOS 27's installer refuses such a bundle, and
        # the failure surfaces as "Failed to get bundle ID" from
        # `IXPlaceholder` -- nowhere near the actual cause.
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        # Off, so the hand-written CFBundleIcons in Info.plist survives.
        # actool's merge only emits CFBundleIconName, which this device
        # ignored -- the home screen fell back to the placeholder icon.
        "INFOPLIST_ENABLE_CFBUNDLEICONS_MERGE": "NO",
    }

    def cfg(tag: str, name: str, settings: dict, extra: dict) -> str:
        cid = uid(f"cfg:{tag}:{name}")
        merged = {**settings, **extra}
        body = "\n".join(f"\t\t\t\t{k} = {v};" for k, v in sorted(merged.items()))
        p.add(cid,
              f'{{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{body}\n'
              f'\t\t\t}};\n\t\t\tname = {name};\n\t\t}}', name)
        return cid

    debug = {"SWIFT_OPTIMIZATION_LEVEL": '"-Onone"', "DEBUG_INFORMATION_FORMAT": "dwarf",
             "ENABLE_TESTABILITY": "YES", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
             # Keep the executable directly launchable for simulator tests.
             "ENABLE_DEBUG_DYLIB": "NO",
             # The engine's C++ is -O2 in Debug too: at -O0 its host-side work
             # is an order of magnitude slower, and the Debug app is judged
             # by that. Swift stays -Onone for debugging.
             "GCC_OPTIMIZATION_LEVEL": "2",
             "ONLY_ACTIVE_ARCH": "YES",
             # Xcode 27 treats compiled Metal and asset payloads as nested
             # code. Seal those resources together with the enclosing app.
             "CODE_SIGNING_ALLOWED": "YES",
             "OTHER_CODE_SIGN_FLAGS": '"--deep"'}
    # No VALIDATE_PRODUCT: it makes `archive` run builtin-validationUtility,
    # which cannot validate an app on a runner with no signing certificate and
    # fails with the misleading "Archive Missing Bundle Identifier". Export
    # validates/signs later, where it has the ExportOptions to do so.
    release = {"SWIFT_OPTIMIZATION_LEVEL": '"-O"', "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"',
               "SWIFT_COMPILATION_MODE": "wholemodule",
               "ONLY_ACTIVE_ARCH": "NO"}

    def cfg_list(tag: str, settings: dict) -> str:
        d = cfg(tag, "Debug", settings, debug)
        r = cfg(tag, "Release", settings, release)
        lid = uid(f"cfglist:{tag}")
        p.add(lid,
              f'{{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n'
              f'\t\t\t\t{d} /* Debug */,\n\t\t\t\t{r} /* Release */\n\t\t\t);\n'
              f'\t\t\tdefaultConfigurationIsVisible = 0;\n'
              f'\t\t\tdefaultConfigurationName = Release;\n\t\t}}', tag)
        return lid

    # A pre-build check, not a build step: it reports rather than bakes, so a
    # build that skipped the kernel compilation fails with a sentence instead
    # of an engine error at runtime.
    check_script = uid("phase:app:check-resources")
    p.add(check_script,
          '{\n\t\t\tisa = PBXShellScriptBuildPhase;\n\t\t\tbuildActionMask = 2147483647;'
          '\n\t\t\tfiles = (\n\t\t\t);\n\t\t\tinputPaths = (\n\t\t\t);'
          '\n\t\t\tname = "Check engine resources";\n\t\t\toutputPaths = (\n\t\t\t);'
          '\n\t\t\trunOnlyForDeploymentPostprocessing = 0;'
          '\n\t\t\tshellPath = /bin/sh;'
          '\n\t\t\tshellScript = "\\"$SRCROOT/Tools/check-engine-resources.sh\\"\\n";'
          '\n\t\t}', "Check engine resources")

    # Xcode 27 leaves some compiled resources executable. codesign then treats
    # them as nested code and refuses to seal the app. They are data, so clear
    # that bit; only a metallib needs its own ad-hoc signature before Xcode
    # applies the normal enclosing-app signature.
    sign_resources_script = uid("phase:app:sign-compiled-resources")
    p.add(sign_resources_script,
          '{\n\t\t\tisa = PBXShellScriptBuildPhase;\n'
          '\t\t\tbuildActionMask = 2147483647;\n'
          '\t\t\tfiles = (\n\t\t\t);\n\t\t\tinputPaths = (\n\t\t\t);\n'
          '\t\t\tname = "Prepare compiled resources";\n\t\t\toutputPaths = (\n\t\t\t);\n'
          '\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
          '\t\t\tshellPath = /bin/sh;\n'
          '\t\t\tshellScript = "app=\\"$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH\\"\\n'
          'if [ \\"$PLATFORM_NAME\\" = \\"iphonesimulator\\" ]; then\\n'
          '\texit 0\\n'
          'fi\\n'
          'if [ -d \\"$app\\" ]; then\\n'
          '\tfind \\"$app\\" -type f ! -name \\"$EXECUTABLE_NAME\\" -exec chmod a-x {} +\\n'
          'fi\\n'
          'if [ -n \\"$EXPANDED_CODE_SIGN_IDENTITY\\" ]; then\\n'
          '\tfor resource in \\"$app\\"/*.metallib \\"$app\\"/Assets.car; do\\n'
          '\t\tif [ -f \\"$resource\\" ]; then\\n'
          '\t\t\t/usr/bin/codesign --force --sign \\"$EXPANDED_CODE_SIGN_IDENTITY\\" '
          '--timestamp=none \\"$resource\\"\\n'
          '\t\tfi\\n'
          '\tdone\\n'
          'fi\\n";\n'
          '\t\t}', "Prepare compiled resources")

    project = uid("project")
    ext_targets: list[str] = []
    embed = {"plugins": [], "extensions": []}
    dependencies: list[str] = []
    for name, ptype, where, suffix, has_ent, uses_shared in EXTENSIONS:
        files = ext_files[name] + (shared_files if uses_shared else [])
        sources = phase("PBXSourcesBuildPhase", files, is_src, f"{name}-sources")
        resources = phase("PBXResourcesBuildPhase", ext_files[name], lambda q: q.suffix in (".xcassets", ".xcstrings"), f"{name}-resources")
        frameworks = phase("PBXFrameworksBuildPhase", [], lambda q: False, f"{name}-frameworks")
        settings = {k: common[k] for k in (
            "SWIFT_VERSION", "SWIFT_STRICT_CONCURRENCY", "IPHONEOS_DEPLOYMENT_TARGET", "SDKROOT",
            "TARGETED_DEVICE_FAMILY", "CODE_SIGN_STYLE", "CODE_SIGN_IDENTITY", "DEVELOPMENT_TEAM",
            "CLANG_ENABLE_MODULES", "MARKETING_VERSION", "CURRENT_PROJECT_VERSION", "SWIFT_EMIT_LOC_STRINGS",
            "GENERATE_INFOPLIST_FILE")}
        settings.update({
            "PRODUCT_NAME": name,
            # The app's id + a suffix, through one project-level variable, so the prefix cannot drift.
            "PRODUCT_BUNDLE_IDENTIFIER": f'"$(SPEKTRA_APP_ID).{suffix}"',
            "INFOPLIST_FILE": f"{name}/Info.plist",
            "SKIP_INSTALL": "YES",
            "APPLICATION_EXTENSION_API_ONLY": "YES",
            "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
        })
        if has_ent:
            settings["CODE_SIGN_ENTITLEMENTS"] = f"{name}/{name}.entitlements"
        if PROVISIONING_PROFILE:
            settings["PROVISIONING_PROFILE_SPECIFIER"] = common["PROVISIONING_PROFILE_SPECIFIER"]
        tid = uid(f"target:{name}")
        p.add(tid,
              f'{{\n\t\t\tisa = PBXNativeTarget;\n'
              f'\t\t\tbuildConfigurationList = {cfg_list(name, settings)};\n'
              f'\t\t\tbuildPhases = (\n\t\t\t\t{sources},\n\t\t\t\t{frameworks},\n\t\t\t\t{resources}\n\t\t\t);\n'
              f'\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t);\n'
              f'\t\t\tname = {name};\n\t\t\tproductName = {name};\n'
              f'\t\t\tproductReference = {ext_products[name]};\n'
              f'\t\t\tproductType = "{ptype}";\n\t\t}}', name)
        ext_targets.append(tid)
        proxy = uid(f"proxy:{name}")
        p.add(proxy, f'{{\n\t\t\tisa = PBXContainerItemProxy;\n\t\t\tcontainerPortal = {project};\n'
                     f'\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = {tid};\n\t\t\tremoteInfo = {name};\n\t\t}}',
              "PBXContainerItemProxy")
        dep = uid(f"dependency:{name}")
        p.add(dep, f'{{\n\t\t\tisa = PBXTargetDependency;\n\t\t\ttarget = {tid};\n\t\t\ttargetProxy = {proxy};\n\t\t}}',
              "PBXTargetDependency")
        dependencies.append(dep)
        bid = uid(f"build:embed:{name}")
        p.add(bid, f'{{isa = PBXBuildFile; fileRef = {ext_products[name]}; '
                   f'settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }}', f"{name}.appex")
        embed[where].append(f"\t\t\t\t{bid} /* {name}.appex */")

    def embed_phase(where: str, spec: int, dst: str, title: str) -> str:
        pid = uid(f"phase:app:embed-{where}")
        p.add(pid,
              f'{{\n\t\t\tisa = PBXCopyFilesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n'
              f'\t\t\tdstPath = "{dst}";\n\t\t\tdstSubfolderSpec = {spec};\n'
              f'\t\t\tfiles = (\n' + ",\n".join(embed[where]) + '\n\t\t\t);\n'
              f'\t\t\tname = "{title}";\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}}', title)
        return pid
    # After "Prepare compiled resources": that script clears the executable bit of every file in the bundle.
    embed_plugins = embed_phase("plugins", 13, "", "Embed Foundation Extensions")
    embed_extensions = embed_phase("extensions", 16, "$(EXTENSIONS_FOLDER_PATH)", "Embed ExtensionKit Extensions")

    app_target = uid("target:app")
    p.add(app_target,
          f'{{\n\t\t\tisa = PBXNativeTarget;\n'
          f'\t\t\tbuildConfigurationList = {cfg_list("app", app_cfg)};\n'
          f'\t\t\tbuildPhases = (\n\t\t\t\t{check_script},\n\t\t\t\t{app_sources},\n'
          f'\t\t\t\t{app_frameworks},\n\t\t\t\t{app_resources},\n'
          f'\t\t\t\t{sign_resources_script},\n\t\t\t\t{embed_plugins},\n\t\t\t\t{embed_extensions}\n\t\t\t);\n'
          f'\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n'
          + "".join(f"\t\t\t\t{d},\n" for d in dependencies) + f'\t\t\t);\n'
          f'\t\t\tname = {APP};\n\t\t\tproductName = {APP};\n'
          f'\t\t\tproductReference = {app_product};\n'
          f'\t\t\tproductType = "com.apple.product-type.application";\n\t\t}}', APP)

    proj_cfg = cfg_list("project", {
        # Every target's bundle id starts with this (the app's own id).
        "SPEKTRA_APP_ID": BUNDLE_ID,
        "SWIFT_VERSION": "6.0", "IPHONEOS_DEPLOYMENT_TARGET": IOS_MIN,
        "SDKROOT": "iphoneos", "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_OBJC_ARC": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "GCC_NO_COMMON_BLOCKS": "YES", "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "ONLY_ACTIVE_ARCH": "YES",
    })
    p.add(project,
          f'{{\n\t\t\tisa = PBXProject;\n'
          f'\t\t\tattributes = {{\n\t\t\t\tBuildIndependentTargetsInParallel = 1;\n'
          f'\t\t\t\tLastSwiftUpdateCheck = 1600;\n\t\t\t\tLastUpgradeCheck = 1600;\n'
          f'\t\t\t}};\n'
          f'\t\t\tbuildConfigurationList = {proj_cfg};\n'
          f'\t\t\tcompatibilityVersion = "Xcode 14.0";\n'
          f'\t\t\tdevelopmentRegion = "zh-Hans";\n'
          f'\t\t\thasScannedForEncodings = 0;\n'
          f'\t\t\tknownRegions = (\n\t\t\t\t"zh-Hans",\n\t\t\t\ten,\n\t\t\t\tBase\n\t\t\t);\n'
          f'\t\t\tmainGroup = {main_group};\n'
          f'\t\t\tproductRefGroup = {products};\n'
          f'\t\t\tprojectDirPath = "";\n\t\t\t\tprojectRoot = "";\n'
          f'\t\t\ttargets = (\n\t\t\t\t{app_target}' + "".join(f",\n\t\t\t\t{t}" for t in ext_targets)
          + '\n\t\t\t);\n\t\t}', "Project object")

    body = "\n".join(p.objects)
    return (f"// !$*UTF8*$!\n{{\n\tarchiveVersion = 1;\n\tclasses = {{\n\t}};\n"
            f"\tobjectVersion = 56;\n\tobjects = {{\n{body}\n\t}};\n"
            f"\trootObject = {project} /* Project object */;\n}}\n")


def scheme(text: str) -> str:
    """The shared scheme, which `xcodebuild` needs for `-archivePath`.

    A generated project has no scheme unless something writes one, and
    `xcodebuild` insists on a scheme for anything that names an output path:
    "-archivePath is required when not using -exportArchive" and
    "-derivedDataPath" wants one too.

    The scheme's `BlueprintIdentifier` is the target's id, which is a sha1 of
    a fixed string -- so it is the same on every machine and does not have to
    be read back out of the project file.
    """
    target = uid("target:app")
    product = uid("product:app")
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target}"
               BuildableName = "{APP}.app"
               BlueprintName = "{APP}"
               ReferencedContainer = "container:{APP}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target}"
            BuildableName = "{APP}.app"
            BlueprintName = "{APP}"
            ReferencedContainer = "container:{APP}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target}"
            BuildableName = "{APP}.app"
            BlueprintName = "{APP}"
            ReferencedContainer = "container:{APP}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
"""


def write_infoplist_bundle_id() -> None:
    """Put the concrete bundle id in Info.plist.

    `$(PRODUCT_BUNDLE_IDENTIFIER)` is normally expanded by
    `builtin-infoPlistUtility -expandbuildsettings`, but an archive can still
    end up with "Archive Missing Bundle Identifier" when the validation pass
    reads the app's Info.plist and the key did not survive. Writing the value
    literally removes the build-setting substitution from the archive path
    altogether; the `PRODUCT_BUNDLE_IDENTIFIER` setting stays for anything
    else that wants it. Idempotent, and driven by the same BUNDLE_ID (secret
    or default) as the build setting.
    """
    path = ROOT / APP / "Info.plist"
    text = path.read_text(encoding="utf-8")
    pattern = re.compile(
        r"(<key>CFBundleIdentifier</key>\s*<string>)[^<]*(</string>)")
    replaced, hits = pattern.subn(
        lambda m: m.group(1) + BUNDLE_ID + m.group(2), text)
    assert hits == 1, f"expected one CFBundleIdentifier in {path}, found {hits}"
    if replaced != text:
        path.write_text(replaced, encoding="utf-8")
        print(f"wrote {path} (CFBundleIdentifier = {BUNDLE_ID})")


def write_entitlements() -> None:
    """The app's and the share extension's entitlements, with the App Group named from the bundle id."""
    plist = ('<?xml version="1.0" encoding="UTF-8"?>\n'
             '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
             '<plist version="1.0">\n<dict>\n{}</dict>\n</plist>\n')
    group = (f'\t<key>com.apple.security.application-groups</key>\n\t<array>\n'
             f'\t\t<string>{GROUP_ID}</string>\n\t</array>\n')
    files = {
        ROOT / APP / f"{APP}.entitlements": group + '\t<key>com.apple.developer.kernel.increased-memory-limit</key>\n\t<true/>\n',
        ROOT / "ShareExtension" / "ShareExtension.entitlements": group,
    }
    for path, body in files.items():
        text = plist.format(body)
        if not path.exists() or path.read_text(encoding="utf-8") != text:
            path.write_text(text, encoding="utf-8")
            print(f"wrote {path}")


def main() -> None:
    out = ROOT / f"{APP}.xcodeproj" / "project.pbxproj"
    text = build()
    scheme_text = scheme(text)
    scheme_dir = ROOT / f"{APP}.xcodeproj" / "xcshareddata" / "xcschemes"
    scheme_path = scheme_dir / f"{APP}.xcscheme"

    if "--check" in sys.argv:
        stale = False
        ip = ROOT / APP / "Info.plist"
        if BUNDLE_ID not in ip.read_text(encoding="utf-8"):
            print("Info.plist has no concrete bundle id; run ios/Tools/gen-project.py")
            stale = True
        if not out.exists() or out.read_text(encoding="utf-8") != text:
            print("project.pbxproj is stale; run ios/Tools/gen-project.py")
            stale = True
        if not scheme_path.exists() or scheme_path.read_text(encoding="utf-8") != scheme_text:
            print(f"{APP}.xcscheme is stale; run ios/Tools/gen-project.py")
            stale = True
        if stale:
            sys.exit(1)
        print("project.pbxproj and the scheme are current")
        return

    write_infoplist_bundle_id()
    write_entitlements()
    out.parent.mkdir(exist_ok=True)
    out.write_text(text, encoding="utf-8")
    print(f"wrote {out}")
    scheme_dir.mkdir(parents=True, exist_ok=True)
    scheme_path.write_text(scheme_text, encoding="utf-8")
    print(f"wrote {scheme_path}")


if __name__ == "__main__":
    main()
