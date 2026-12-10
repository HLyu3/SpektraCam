#!/usr/bin/env python3
"""Zip a Payload folder into an IPA that SideStore / AltStore accept.

    repack-ipa.py <dir-with-Payload> <out.ipa>

`zip` and `ditto` were refused ("Archive appears to be corrupt", "Failed to get bundle ID"): they write extra fields
and version 3.0 headers. This writes plain 2.0 entries with no extra fields, Unix modes (each bundle's executable
755, everything else 644), and strips the build-machine keys from the app's Info.plist (`clean_info_plist`, also
used on its own in the release steps). It then reads the archive back and checks all of that.
"""
import plistlib
import sys
import zipfile
from pathlib import Path

# Keys Xcode stamps from the build machine and SDK; sideloading needs none of them.
DROP_KEYS = {"BuildMachineOSBuild", "CFBundleSupportedPlatforms", "NSAccentColorName", "DTCompiler",
             "DTPlatformBuild", "DTPlatformName", "DTPlatformVersion", "DTSDKBuild", "DTSDKName", "DTXcode",
             "DTXcodeBuild"}


def clean_info_plist(raw: bytes) -> bytes:
    plist = plistlib.loads(raw)
    for key in DROP_KEYS:
        plist.pop(key, None)
    # The asset catalog step leaves only CFBundleIconName; installers also look for the icon files.
    icon = plist.setdefault("CFBundleIcons", {}).setdefault("CFBundlePrimaryIcon", {})
    icon.setdefault("CFBundleIconFiles", ["AppIcon60x60"])
    icon.setdefault("CFBundleIconName", "AppIcon")
    return plistlib.dumps(plist, fmt=plistlib.FMT_XML)


def entry(name: str, mode: int, folder: bool = False) -> zipfile.ZipInfo:
    info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
    info.create_system = 3                      # Unix: the mode below counts
    info.create_version = info.extract_version = 20
    info.compress_type = zipfile.ZIP_STORED if folder else zipfile.ZIP_DEFLATED
    info.external_attr = mode << 16 | (0x10 if folder else 0)
    return info


def executables(payload: Path) -> set:
    """The executable each bundle names (app and extensions), from Info.plist rather than file modes."""
    apps = [p for p in payload.glob("*.app") if p.is_dir()]
    bundles = apps + [x for a in apps for x in [*a.glob("PlugIns/*.appex"), *a.glob("Extensions/*.appex")]]
    found = set()
    for bundle in bundles:
        plist = bundle / "Info.plist"
        name = plist.is_file() and plistlib.loads(plist.read_bytes()).get("CFBundleExecutable")
        if name:
            found.add((bundle / name).resolve())
    return found


def pack(root: Path, out: Path) -> None:
    payload = root / "Payload"
    if not payload.is_dir():
        sys.exit(f"no Payload/ under {root}")
    runnable = executables(payload)
    paths = sorted(payload.rglob("*"), key=lambda p: (not p.is_dir(), p.as_posix()))
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out, "w") as archive:
        for path in paths:
            name = path.relative_to(root).as_posix()
            if path.is_dir():
                archive.writestr(entry(name + "/", 0o40755, folder=True), b"")
                continue
            data = path.read_bytes()
            if name.endswith(".app/Info.plist"):
                data = clean_info_plist(data)
            archive.writestr(entry(name, 0o100755 if path.resolve() in runnable else 0o100644), data)
    check(out, len(paths), len(runnable))


def check(out: Path, count: int, runnable: int) -> None:
    with zipfile.ZipFile(out) as archive:
        entries = archive.infolist()
        problems = [f"{len(entries)} entries for {count} paths"] if len(entries) != count else []
        problems += [f"extra field: {e.filename}" for e in entries if e.extra][:3]
        problems += [f"version {e.create_version}: {e.filename}" for e in entries if e.create_version != 20][:3]
        if (bad := archive.testzip()) is not None:
            problems.append(f"CRC: {bad}")
        app = next((e.filename for e in entries if e.filename.endswith(".app/")), None)
        plist = plistlib.loads(archive.read(app + "Info.plist")) if app else {}
        if not plist.get("CFBundleIdentifier"):
            problems.append("no app or no CFBundleIdentifier")
        problems += [f"kept {k}" for k in DROP_KEYS & plist.keys()]
        marked = [e.filename.rsplit("/", 1)[-1] for e in entries if e.external_attr >> 16 & 0o111 and not e.is_dir()]
        if len(marked) != runnable:
            problems.append(f"{len(marked)} executables marked, {runnable} expected")
    if problems:
        sys.exit("bad IPA: " + "; ".join(problems))
    print(f"{out.name}: {len(entries)} entries, {out.stat().st_size / 1048576:.1f} MB, executables {marked}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: repack-ipa.py <dir-with-Payload> <out.ipa>")
    pack(Path(sys.argv[1]), Path(sys.argv[2]))
