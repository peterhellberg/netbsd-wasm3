#!/bin/sh
# Rebuild the example wasm modules from their Zig sources.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

zig build-exe hello.zig -target wasm32-wasi -O ReleaseSmall -femit-bin=hello.wasm
zig build-exe fib.zig -target wasm32-wasi -O ReleaseSmall --export=fib -femit-bin=fib.wasm
zig build-exe sum.zig -target wasm32-wasi -O ReleaseSmall -femit-bin=sum.wasm
