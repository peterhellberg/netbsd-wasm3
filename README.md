# Wii WASM

**wasm3 + wex on NetBSD/powerpc**

A small toolkit for running WebAssembly on a Nintendo Wii running NetBSD,
cross-compiled from a host machine with [Zig](https://ziglang.org).

> [!NOTE]
> Builds target `powerpc-netbsd`; the binaries are intended to run on NetBSD
> 11.1 on the Wii.

## Contents

```
.
├── bin/wasm3           wasm3 CLI, cross-built for NetBSD/powerpc (750 CPU)
├── build.sh            Cross-builds wasm3 via Zig, applying the NetBSD WASI patch
├── netbsd-wasi.patch   Keeps a fresh wasm3 checkout buildable on NetBSD
├── examples/           Zig sources + prebuilt .wasm modules (fib, hello, sum)
└── wex/                wex: a tiny fantasy console running on the Wii
```

## wasm3 CLI

`build.sh` cross-compiles [wasm3](https://github.com/peterhellberg/wasm3) for
`powerpc-netbsd.11.0` with `-Dcpu=750` (the Wii's Broadway core) in
`ReleaseFast`:

```sh
./build.sh
```

Run a module on the Wii:

```sh
./bin/wasm3 examples/fib.wasm 30
```

> [!NOTE]
> `netbsd-wasi.patch` is applied before building so WASI works on NetBSD.
> Zig 0.17's bundled NetBSD libc stops at 11.0; the resulting binaries run on
> 11.1.

## wex

`wex` is a small fantasy console that runs `cart.wasm` inside wasm3. It draws
to the framebuffer and reads keyboard and mouse input through wscons:

```c
#include <dev/wscons/wsconsio.h>
#include <dev/wscons/wsksymdef.h>
```

Build it with:

```sh
./wex/build.sh
```

> [!TIP]
> `wex/cart.zig` is the starter cart template. Carts can also be written in
> [Wig](#wig).

## wig

Wig now lives in its own repository:
[peterhellberg/wig](https://github.com/peterhellberg/wig).

Wig is a small, Zig-like language for wex carts. It compiles `.wig` directly to
WebAssembly and provides the wex host API through the `wex` namespace. Build
instructions, examples, editor support and the language specification are in
that repository.

> [!NOTE]
> The Wig compiler, examples and editor files are no longer part of this
> repository.

## Requirements

- Zig (built with 0.17.1) with `powerpc-netbsd` target support
- A wasm3 checkout at `../../GitHub/peterhellberg/wasm3` (see `build.sh`)
- NetBSD 11.1 on the Wii to run the binaries

## License

Same terms as the respective upstream projects (wasm3: MIT).
