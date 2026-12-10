#!/usr/bin/env python3
"""Pack a folder of engine resources into the app's one archive file.

    pack-engine-assets.py <resource-dir> <out.bin>

One file rather than a folder: SideStore failed to install a bundle holding the engine's dozens of loose files
("Failed to get bundle ID"). The format is read by `Service/EngineAssets.swift`:

    "SPKA", u32 count, then per file (sorted by path): u16 name length, UTF-8 name, u32 size, bytes
    (all integers little-endian, names with forward slashes)
"""
import struct
import sys
from pathlib import Path


def pack(folder: Path, out: Path) -> int:
    files = sorted(p for p in folder.rglob("*") if p.is_file())
    if not files:
        sys.exit(f"nothing to pack in {folder}")
    with out.open("wb") as f:
        f.write(b"SPKA" + struct.pack("<I", len(files)))
        for path in files:
            name = path.relative_to(folder).as_posix().encode()
            data = path.read_bytes()
            f.write(struct.pack("<H", len(name)) + name + struct.pack("<I", len(data)) + data)
    return len(files)


if __name__ == "__main__":
    if len(sys.argv) != 3 or not Path(sys.argv[1]).is_dir():
        sys.exit("usage: pack-engine-assets.py <resource-dir> <out.bin>")
    out = Path(sys.argv[2])
    count = pack(Path(sys.argv[1]), out)
    print(f"    {count} files -> {out} ({out.stat().st_size / 1048576:.1f} MB)")
