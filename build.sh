#!/bin/sh
# Cross-build the wasm3 CLI for the Wii (NetBSD/powerpc, 750 CPU).
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo="$here/../../GitHub/peterhellberg/wasm3"
patch="$here/netbsd-wasi.patch"

# Keep the NetBSD WASI fix in a patch so a fresh checkout builds too.
git -C "$repo" apply --reverse --check "$patch" 2>/dev/null || git -C "$repo" apply "$patch"

# Zig 0.17's bundled NetBSD libc stops at 11.0; those binaries run on 11.1.
cd "$repo"
zig build --prefix "$here" \
    -Dtarget=powerpc-netbsd.11.0 \
    -Dcpu=750 \
    -Doptimize=ReleaseFast
