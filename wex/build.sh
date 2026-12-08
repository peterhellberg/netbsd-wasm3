#!/bin/sh
# Build wex for NetBSD/Wii and the demo cart.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo="$here/../../../GitHub/peterhellberg/wasm3"
target=powerpc-netbsd.11.0

(cd "$repo" && zig build --prefix "$here/m3" -Dlibm3 -Dbuild_wasi=none \
    -Dtarget="$target" -Dcpu=750 -Doptimize=ReleaseFast)

zig cc -target "$target" -mcpu=750 -O2 -std=c11 -Wall -Wextra \
    -Wno-unused-parameter -I"$repo/source" -I"$here" \
    "$here/wex.c" "$here/m3/lib/libm3.a" -lm -o "$here/wex"

zig build-exe "$here/cart.zig" -target wasm32-freestanding -O ReleaseSmall \
    -fno-entry --export=boot --export=update -femit-bin="$here/cart.wasm"

zig build-exe "$here/teapot.zig" -target wasm32-freestanding -O ReleaseSmall \
    -fno-entry --export=boot --export=update -femit-bin="$here/teapot.wasm"
