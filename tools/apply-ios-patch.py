#!/usr/bin/env python3
"""The app's changes to upstream's engine, applied to a fresh copy of it.

    python3 tools/apply-ios-patch.py [engine-dir]      (default: engine)

A C++ exception that reaches `extern "C"` ends in std::terminate: the app dies with SIGABRT instead of showing an
error (a bad_alloc on a large frame, a malformed profile). The calls the app makes to open and render a frame are
wrapped so an exception becomes that call's failure, with its message in `spk_last_error`.

Second (2026-12-20): `tools/engine-striped-edge.patch` lets the striped executor render the film edge (overscan):
the plan follows the canvas after the whole-frame edge stage, the edge lettering's halo is sliced per band, and the
two per-pixel edge kernels take the band's row offset. Checked on the Mac dylib: striped = unstriped within 6/65535.

Nothing else needs changing for iOS: the memory-pressure source and GPU family the Metal back end uses exist in the
iOS SDK too. Every edit must match exactly the number of times expected, or nothing is written: a patched tree (or
an upstream that moved the code) stops here rather than building something half-patched.
"""
import subprocess
import sys
from pathlib import Path

GUARD = '''thread_local std::string g_error;

// iOS app: an exception must not cross the C API (it would abort the app); it becomes the call's error instead.
template <class Result, class Body>
Result spk_guarded(const char* call, Result failed, Body&& body) {
    try {
        return body();
    } catch (const std::exception& e) {
        g_error = std::string(call) + ": " + e.what();
    } catch (...) {
        g_error = std::string(call) + ": unknown C++ exception";
    }
    return failed;
}
'''

# file -> [(old, new, times)]
EDITS = {
    "src/pipeline/engine.cpp": [
        ("#include <cstring>\n", "#include <cstring>\n#include <exception>\n", 1),
        ("thread_local std::string g_error;\n", GUARD, 1),
        ("    return open_frame(engine, frame, params_delta_json, out_json);\n",
         "    return spk_guarded(__func__, static_cast<spk_session*>(nullptr),\n"
         "                       [&] { return open_frame(engine, frame, params_delta_json, out_json); });\n", 2),
        ("    return render_tier(session, tier, /*use_reprint=*/true, out);\n",
         "    return spk_guarded(__func__, spk_status{SPK_ERR_GPU},\n"
         "                       [&] { return render_tier(session, tier, /*use_reprint=*/true, out); });\n", 1),
        ("    return render_tier(session, tier, /*use_reprint=*/false, out);\n",
         "    return spk_guarded(__func__, spk_status{SPK_ERR_GPU},\n"
         "                       [&] { return render_tier(session, tier, /*use_reprint=*/false, out); });\n", 1),
    ],
}


def main() -> None:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "engine")
    patched = {}
    for rel, edits in EDITS.items():
        text = (root / rel).read_text(encoding="utf-8")
        if "spk_guarded" in text:
            sys.exit(f"{rel} is already patched")
        for old, new, times in edits:
            found = text.count(old)
            if found != times:
                sys.exit(f"{rel}: expected {times} of {old.strip()[:60]!r}, found {found}; nothing written")
            text = text.replace(old, new)
        patched[rel] = text
    patch = Path(__file__).with_name("engine-striped-edge.patch")
    subprocess.run(["patch", "-p1", "--dry-run", "-s", "-i", str(patch)], cwd=root, check=True)
    for rel, text in patched.items():
        (root / rel).write_text(text, encoding="utf-8")
        print(f"patched {root / rel}")
    subprocess.run(["patch", "-p1", "-s", "-i", str(patch)], cwd=root, check=True)
    print(f"patched {root} with {patch.name}")


if __name__ == "__main__":
    main()
