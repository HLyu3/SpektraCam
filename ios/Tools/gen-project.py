#!/usr/bin/env python3
"""Write ios/SpektraLab.xcodeproj (project.pbxproj + the shared scheme) from what is on disk.

    SPEKTRAFILM_BUNDLE_ID=… SPEKTRAFILM_TEAM_ID=… SPEKTRAFILM_SIGNING_STYLE=Automatic \\
    SPEKTRAFILM_SIGN_IDENTITY="Apple Development" python3 ios/Tools/gen-project.py

Every file under ios/SpektraLab, ios/Shared and each extension's folder is in the project; a new file needs only a
re-run. Object ids are hashes of what each object is (a path, a role), so the output depends only on the tree.

Also compiled into the app: the engine's C++ (engine/src, minus the Windows / desktop / Vulkan parts — the RAW
decoder is ios/SpektraLab/Import/LibRaw) and LibRaw 0.22.2 (build/deps). The engine's Metal kernels and resources are
NOT built here: `ios/Tools/build-engine.sh` packs them into Resources/engine-assets.bin, which ships as one file.

Environment: SPEKTRAFILM_BUNDLE_ID (the app's id; extensions add .share / .control / .capture, the App Group is
"group." + it), SPEKTRAFILM_TEAM_ID, SPEKTRAFILM_SIGNING_STYLE (Manual), SPEKTRAFILM_SIGN_IDENTITY ("-" = ad hoc),
SPEKTRAFILM_CAMERA_CONTROL=1 (also build the Camera Control pair; off by default: SideStore cannot re-sign an
ExtensionKit extension), SPEKTRALAB_LIBRAW_SOURCE (LibRaw's folder).
"""
import hashlib
import os
import re
from pathlib import Path

IOS = Path(__file__).resolve().parents[1]
REPO = IOS.parent
ENGINE = REPO / "engine"
LIBRAW = Path(os.environ.get("SPEKTRALAB_LIBRAW_SOURCE", REPO / "build/deps/LibRaw-0.22.2"))

APP = "SpektraLab"
IOS_MIN = "17.0"
VERSION, BUILD = "2.2.7", "28"

BUNDLE_ID = os.environ.get("SPEKTRAFILM_BUNDLE_ID") or "io.github.hlyu3.spektracam"
TEAM_ID = os.environ.get("SPEKTRAFILM_TEAM_ID", "")
SIGNING_STYLE = os.environ.get("SPEKTRAFILM_SIGNING_STYLE", "Manual")
SIGN_IDENTITY = os.environ.get("SPEKTRAFILM_SIGN_IDENTITY", "-")

# (folder under ios/, product type, embedded under, bundle id suffix, has entitlements, compiles ios/Shared)
EXTENSIONS = [("ShareExtension", "com.apple.product-type.app-extension", "plugins", "share", True, False)]
if os.environ.get("SPEKTRAFILM_CAMERA_CONTROL") == "1":
    EXTENSIONS += [("ControlExtension", "com.apple.product-type.app-extension", "plugins", "control", False, True),
                   ("CaptureExtension", "com.apple.product-type.extensionkit-extension", "extensions", "capture",
                    False, True)]

FILE_TYPES = {".swift": "sourcecode.swift", ".metal": "sourcecode.metal", ".m": "sourcecode.c.objc",
              ".mm": "sourcecode.cpp.objcpp", ".cpp": "sourcecode.cpp.cpp", ".h": "sourcecode.c.h",
              ".hpp": "sourcecode.cpp.h", ".plist": "text.plist.xml", ".entitlements": "text.plist.entitlements",
              ".xcassets": "folder.assetcatalog", ".xcstrings": "text.json.xcstrings", ".bin": "file",
              ".md": "net.daringfireball.markdown", ".py": "text.script.python", ".sh": "text.script.sh"}
SOURCE = {".swift", ".metal", ".cpp", ".m", ".mm"}


def uid(key):
    return hashlib.sha1(key.encode()).hexdigest()[:24].upper()


def rel(path):
    """A path as the project spells it: relative to ios/."""
    return Path(os.path.relpath(path, IOS)).as_posix()


# ---- the project as data ------------------------------------------------------------------------------------------

class Project:
    def __init__(self):
        self.objects = {}           # id -> (comment, fields)

    def add(self, key, comment, **fields):
        oid = uid(key)
        self.objects[oid] = (comment, fields)
        return oid

    def folder(self, path, files, name=None):
        """A group for `path`, recursively; every file in it is appended to `files` as (ref id, path)."""
        children = []
        for item in sorted(path.iterdir(), key=lambda p: (p.is_file(), p.name.lower())):
            if item.name.startswith(".") or item.name in ("build", "DerivedData"):
                continue
            if item.is_dir() and item.suffix != ".xcassets":
                children.append(self.folder(item, files))
            else:
                ref = self.add("file:" + rel(item), item.name, isa="PBXFileReference",
                               lastKnownFileType=FILE_TYPES.get(item.suffix, "folder"), path=item.name,
                               sourceTree="<group>")
                children.append(ref)
                files.append((ref, item))
        return self.add("group:" + rel(path), name or path.name, isa="PBXGroup", children=children,
                        path=name or path.name, sourceTree="<group>")

    def phase(self, isa, tag, files, keep):
        built = [self.add(f"build:{tag}:{rel(p)}", p.name, isa="PBXBuildFile", fileRef=ref)
                 for ref, p in files if keep(p)]
        return self.add(f"phase:{tag}:{isa}", tag, isa=isa, buildActionMask=2147483647, files=built,
                        runOnlyForDeploymentPostprocessing=0)

    def script(self, key, name, text):
        return self.add(key, name, isa="PBXShellScriptBuildPhase", buildActionMask=2147483647, files=[],
                        inputPaths=[], name=name, outputPaths=[], runOnlyForDeploymentPostprocessing=0,
                        shellPath="/bin/sh", shellScript=text)

    def configurations(self, tag, settings):
        ids = [self.add(f"cfg:{tag}:{name}", name, isa="XCBuildConfiguration", buildSettings={**settings, **extra},
                        name=name) for name, extra in (("Debug", DEBUG), ("Release", RELEASE))]
        return self.add(f"cfglist:{tag}", tag, isa="XCConfigurationList", buildConfigurations=ids,
                        defaultConfigurationIsVisible=0, defaultConfigurationName="Release")

    # ---- writing it out (Xcode's old-style plist) ----

    def text(self, root):
        lines = [f"\t\t{oid}{self.note(oid)} = {self.value(fields, 2)};" for oid, (_, fields) in self.objects.items()]
        return ("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n"
                "\tobjects = {\n" + "\n".join(lines) + f"\n\t}};\n\trootObject = {root}{self.note(root)};\n}}\n")

    def note(self, value):
        return f" /* {self.objects[value][0]} */" if value in self.objects and self.objects[value][0] else ""

    def value(self, v, depth):
        pad = "\t" * (depth + 1)
        if isinstance(v, dict):
            if v.get("isa") in ("PBXBuildFile", "PBXFileReference"):        # Xcode's one-line objects
                return "{" + "".join(f"{k} = {self.value(x, depth)}; " for k, x in v.items()) + "}"
            return ("{\n" + "".join(f"{pad}{k} = {self.value(x, depth + 1)};\n" for k, x in self.sorted(v))
                    + "\t" * depth + "}")
        if isinstance(v, list):
            return "(\n" + "".join(f"{pad}{self.value(x, depth + 1)},\n" for x in v) + "\t" * depth + ")"
        if isinstance(v, str) and v in self.objects:
            return v + self.note(v)
        return quote(v)

    @staticmethod
    def sorted(fields):
        # isa first, the rest in order; build settings alphabetically.
        if "isa" in fields:
            return [("isa", fields["isa"])] + [(k, x) for k, x in fields.items() if k != "isa"]
        return sorted(fields.items())


def quote(v):
    s = str(v)
    if re.fullmatch(r"[A-Za-z0-9_./]+", s):
        return s
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


# ---- build settings -----------------------------------------------------------------------------------------------

DEBUG = {"SWIFT_OPTIMIZATION_LEVEL": "-O",              # the build on the owner's phone: at -Onone a mask or a crop takes seconds
         "SWIFT_COMPILATION_MODE": "wholemodule",       # file by file, -O leaves callers of a changed `some View` stale: a crash at launch
         "DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES",
         "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "ENABLE_DEBUG_DYLIB": "NO",
         "GCC_OPTIMIZATION_LEVEL": "2",                 # the engine's C++ at -O0 is far too slow even to debug
         "ONLY_ACTIVE_ARCH": "YES", "CODE_SIGNING_ALLOWED": "YES", "OTHER_CODE_SIGN_FLAGS": "--deep"}
RELEASE = {"SWIFT_OPTIMIZATION_LEVEL": "-O", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
           "SWIFT_COMPILATION_MODE": "wholemodule", "ONLY_ACTIVE_ARCH": "NO"}

SHARED_SETTINGS = {
    "SWIFT_VERSION": "6.0", "SWIFT_STRICT_CONCURRENCY": "complete",
    "SWIFT_EMIT_LOC_STRINGS": "YES",                    # Chinese source strings, English in Localizable.xcstrings
    "IPHONEOS_DEPLOYMENT_TARGET": IOS_MIN, "SDKROOT": "iphoneos",
    "TARGETED_DEVICE_FAMILY": "1,2",
    "CODE_SIGN_STYLE": SIGNING_STYLE, "CODE_SIGN_IDENTITY": SIGN_IDENTITY, "DEVELOPMENT_TEAM": TEAM_ID,
    "CLANG_ENABLE_MODULES": "YES", "MARKETING_VERSION": VERSION, "CURRENT_PROJECT_VERSION": BUILD,
    "GENERATE_INFOPLIST_FILE": "NO",
}

APP_SETTINGS = {
    **SHARED_SETTINGS,
    # The engine and LibRaw.
    "CLANG_CXX_LANGUAGE_STANDARD": "c++20", "CLANG_CXX_LIBRARY": "libc++", "GCC_C_LANGUAGE_STANDARD": "c11",
    "HEADER_SEARCH_PATHS": [f"$(SRCROOT)/../engine/{d}" for d in ("include", "src", "src/core", "third_party/metal-cpp")]
                           + [rel(LIBRAW)],
    "GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)", "LIBRAW_NODLL=1", "LIBRAW_NOTHREADS=1"],
    "OTHER_LDFLAGS": "-framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics "
                     "-framework Accelerate -weak_framework LockedCameraCapture",       # iOS 18's: linked hard, iOS 17 would not open the app
    "CLANG_ENABLE_OBJC_ARC": "NO",                      # metal-cpp does its own retain / release
    "SWIFT_OBJC_BRIDGING_HEADER": f"{APP}/Service/{APP}-Bridging-Header.h",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE", "MTL_FAST_MATH": "YES",   # the canvas shader only
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "ENABLE_USER_SCRIPT_SANDBOXING": "NO", "ENABLE_BITCODE": "NO",
    "PRODUCT_NAME": APP, "PRODUCT_BUNDLE_IDENTIFIER": "$(SPEKTRA_APP_ID)",
    "INFOPLIST_FILE": f"{APP}/Info.plist", "CODE_SIGN_ENTITLEMENTS": f"{APP}/{APP}.entitlements",
    "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
    "SUPPORTS_MACCATALYST": "NO", "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
    # The icon: actool must compile it, and Info.plist's own CFBundleIcons must survive (iOS 27's installer refuses
    # a bundle without them: "Failed to get bundle ID").
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "INFOPLIST_ENABLE_CFBUNDLEICONS_MERGE": "NO",
}

PROJECT_SETTINGS = {"SPEKTRA_APP_ID": BUNDLE_ID, "SWIFT_VERSION": "6.0", "IPHONEOS_DEPLOYMENT_TARGET": IOS_MIN,
                    "SDKROOT": "iphoneos", "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_OBJC_ARC": "YES",
                    "ENABLE_STRICT_OBJC_MSGSEND": "YES", "GCC_NO_COMMON_BLOCKS": "YES",
                    "ENABLE_USER_SCRIPT_SANDBOXING": "NO", "ONLY_ACTIVE_ARCH": "YES"}

# Xcode 27 leaves some compiled resources executable and codesign then takes them for nested code: clear the bit
# on everything but the executable, and sign the metallib / asset car before the app is sealed.
PREPARE_RESOURCES = """app="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
if [ "$PLATFORM_NAME" = "iphonesimulator" ]; then
\texit 0
fi
if [ -d "$app" ]; then
\tfind "$app" -type f ! -name "$EXECUTABLE_NAME" -exec chmod a-x {} +
fi
if [ -n "$EXPANDED_CODE_SIGN_IDENTITY" ]; then
\tfor resource in "$app"/*.metallib "$app"/Assets.car; do
\t\tif [ -f "$resource" ]; then
\t\t\t/usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$resource"
\t\tfi
\tdone
fi
"""


# ---- what goes in -------------------------------------------------------------------------------------------------

def engine_sources():
    src = ENGINE / "src"
    skip = {"gpu/vulkan_gpu.cpp", "pipeline/windows_unported.cpp", "pipeline/imprint_raster.cpp"}
    return sorted(p for p in src.rglob("*.cpp")
                  if p.relative_to(src).parts[0] not in ("io", "desktop") and p.relative_to(src).as_posix() not in skip)


def libraw_sources():
    if not (LIBRAW / "libraw/libraw.h").is_file():
        raise SystemExit(f"no LibRaw at {LIBRAW}: run engine/setup-libraw.sh (the RAW fallback links it)")
    sources = sorted(p for p in (LIBRAW / "src").rglob("*.cpp") if not p.name.endswith("_ph.cpp"))
    if not sources:
        raise SystemExit(f"{LIBRAW}/src has no .cpp files")
    return sources


def build():
    p = Project()
    app_files, tool_files, shared_files = [], [], []
    groups = [p.folder(IOS / APP, app_files), p.folder(IOS / "Shared", shared_files)]
    ext_files = {}
    for name, *_ in EXTENSIONS:
        ext_files[name] = []
        groups.append(p.folder(IOS / name, ext_files[name]))

    native = []
    for src in engine_sources() + libraw_sources():
        native.append((p.add("file:engine:" + rel(src), src.name, isa="PBXFileReference",
                             lastKnownFileType="sourcecode.cpp.cpp", name=src.name, path=rel(src),
                             sourceTree="SOURCE_ROOT"), src))
    groups.append(p.add("group:engine", "Engine", isa="PBXGroup", children=[r for r, _ in native], name="Engine",
                        sourceTree="<group>"))
    groups.append(p.folder(IOS / "Tools", tool_files))

    app_product = p.add("product:app", f"{APP}.app", isa="PBXFileReference", explicitFileType="wrapper.application",
                        includeInIndex=0, path=f"{APP}.app", sourceTree="BUILT_PRODUCTS_DIR")
    ext_products = {name: p.add(f"product:{name}", f"{name}.appex", isa="PBXFileReference",
                                explicitFileType="wrapper.extensionkit-extension" if "extensionkit" in kind
                                else "wrapper.app-extension",
                                includeInIndex=0, path=f"{name}.appex", sourceTree="BUILT_PRODUCTS_DIR")
                    for name, kind, *_ in EXTENSIONS}
    products = p.add("group:products", "Products", isa="PBXGroup", children=[app_product, *ext_products.values()],
                     name="Products", sourceTree="<group>")
    main_group = p.add("group:main", "", isa="PBXGroup", children=groups + [products], sourceTree="<group>")

    is_source = lambda f: f.suffix in SOURCE
    sources = p.phase("PBXSourcesBuildPhase", "app-sources", app_files + shared_files + native, is_source)
    # The archive as one file at the bundle root (a root Resources/ folder makes iOS read the app as a Mac bundle);
    # .png for the CFBundleIconFiles icons.
    resources = p.phase("PBXResourcesBuildPhase", "app-resources", app_files,
                        lambda f: f.suffix in (".xcassets", ".png", ".xcstrings") or f.name == "engine-assets.bin")
    frameworks = p.phase("PBXFrameworksBuildPhase", "app-frameworks", [], is_source)
    check = p.script("phase:app:check-resources", "Check engine resources",
                     '"$SRCROOT/Tools/check-engine-resources.sh"\n')
    prepare = p.script("phase:app:sign-compiled-resources", "Prepare compiled resources", PREPARE_RESOURCES)

    project = uid("project")
    targets, dependencies, embedded = [], [], {"plugins": [], "extensions": []}
    for name, kind, where, suffix, entitled, shared in EXTENSIONS:
        settings = {k: SHARED_SETTINGS[k] for k in SHARED_SETTINGS}
        if shared:
            settings["IPHONEOS_DEPLOYMENT_TARGET"] = "18.0"      # Camera Control and the Lock Screen camera start there
        settings.update(PRODUCT_NAME=name, PRODUCT_BUNDLE_IDENTIFIER=f"$(SPEKTRA_APP_ID).{suffix}",
                        INFOPLIST_FILE=f"{name}/Info.plist", SKIP_INSTALL="YES", APPLICATION_EXTENSION_API_ONLY="YES",
                        LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks "
                                                "@executable_path/../../Frameworks")
        if entitled:
            settings["CODE_SIGN_ENTITLEMENTS"] = f"{name}/{name}.entitlements"
        phases = [p.phase("PBXSourcesBuildPhase", f"{name}-sources",
                          ext_files[name] + (shared_files if shared else []), is_source),
                  p.phase("PBXFrameworksBuildPhase", f"{name}-frameworks", [], is_source),
                  p.phase("PBXResourcesBuildPhase", f"{name}-resources", ext_files[name],
                          lambda f: f.suffix in (".xcassets", ".xcstrings"))]
        target = p.add(f"target:{name}", name, isa="PBXNativeTarget",
                       buildConfigurationList=p.configurations(name, settings), buildPhases=phases, buildRules=[],
                       dependencies=[], name=name, productName=name, productReference=ext_products[name],
                       productType=kind)
        targets.append(target)
        proxy = p.add(f"proxy:{name}", "PBXContainerItemProxy", isa="PBXContainerItemProxy", containerPortal=project,
                      proxyType=1, remoteGlobalIDString=target, remoteInfo=name)
        dependencies.append(p.add(f"dependency:{name}", "PBXTargetDependency", isa="PBXTargetDependency",
                                  target=target, targetProxy=proxy))
        embedded[where].append(p.add(f"build:embed:{name}", f"{name}.appex", isa="PBXBuildFile",
                                     fileRef=ext_products[name],
                                     settings={"ATTRIBUTES": ["RemoveHeadersOnCopy"]}))

    # After "Prepare compiled resources", which clears executable bits.
    embeds = [p.add(f"phase:app:embed-{where}", title, isa="PBXCopyFilesBuildPhase", buildActionMask=2147483647,
                    dstPath=dst, dstSubfolderSpec=spec, files=embedded[where], name=title,
                    runOnlyForDeploymentPostprocessing=0)
              for where, spec, dst, title in (("plugins", 13, "", "Embed Foundation Extensions"),
                                              ("extensions", 16, "$(EXTENSIONS_FOLDER_PATH)",
                                               "Embed ExtensionKit Extensions"))]
    app_target = p.add("target:app", APP, isa="PBXNativeTarget",
                       buildConfigurationList=p.configurations("app", APP_SETTINGS),
                       buildPhases=[check, sources, frameworks, resources, prepare, *embeds], buildRules=[],
                       dependencies=dependencies, name=APP, productName=APP, productReference=app_product,
                       productType="com.apple.product-type.application")

    p.add("project", "Project object", isa="PBXProject",
          attributes={"BuildIndependentTargetsInParallel": 1, "LastSwiftUpdateCheck": 1600, "LastUpgradeCheck": 1600},
          buildConfigurationList=p.configurations("project", PROJECT_SETTINGS), compatibilityVersion="Xcode 14.0",
          developmentRegion="zh-Hans", hasScannedForEncodings=0, knownRegions=["zh-Hans", "en", "Base"],
          mainGroup=main_group, productRefGroup=products, projectDirPath="", projectRoot="",
          targets=[app_target, *targets])
    return p.text(project)


def scheme():
    """The shared scheme xcodebuild needs; its ids are the same hashes as the project's."""
    ref = f"""<BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{uid("target:app")}"
               BuildableName = "{APP}.app"
               BlueprintName = "{APP}"
               ReferencedContainer = "container:{APP}.xcodeproj">
            </BuildableReference>"""
    lldb = ('selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" '
            'selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"')
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" {lldb} shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" {lldb} launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref}
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
"""


def write(path, text):
    if not path.exists() or path.read_text(encoding="utf-8") != text:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        print(f"wrote {path}")


def main():
    # Info.plist carries the literal id (an archive's validation read it before substitution and found none).
    info = IOS / APP / "Info.plist"
    text, hits = re.subn(r"(<key>CFBundleIdentifier</key>\s*<string>)[^<]*(</string>)",
                         lambda m: m.group(1) + BUNDLE_ID + m.group(2), info.read_text(encoding="utf-8"))
    assert hits == 1, f"expected one CFBundleIdentifier in {info}, found {hits}"
    write(info, text)

    # The App Group the share extension hands pictures over through, named from the app's id.
    plist = ('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
             '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n{}</dict>\n</plist>\n')
    group = f"\t<key>com.apple.security.application-groups</key>\n\t<array>\n\t\t<string>group.{BUNDLE_ID}</string>\n\t</array>\n"
    write(IOS / APP / f"{APP}.entitlements",
          plist.format(group + "\t<key>com.apple.developer.kernel.increased-memory-limit</key>\n\t<true/>\n"))
    write(IOS / "ShareExtension/ShareExtension.entitlements", plist.format(group))

    project = IOS / f"{APP}.xcodeproj"
    write(project / "project.pbxproj", build())
    write(project / f"xcshareddata/xcschemes/{APP}.xcscheme", scheme())


if __name__ == "__main__":
    main()
