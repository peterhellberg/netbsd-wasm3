# Wii WASM — wasm3 + wex on NetBSD/powerpc

A small toolkit for running WebAssembly on a Nintendo Wii running NetBSD, cross-compiled from a host machine with [Zig](https://ziglang.org).

## Contents

```
.
├── bin/wasm3           wasm3 CLI, cross-built for NetBSD/powerpc (750 CPU)
├── build.sh            Cross-builds wasm3 via Zig, applying the NetBSD WASI patch
├── netbsd-wasi.patch   Keeps a fresh wasm3 checkout buildable on NetBSD
├── examples/           Zig sources + prebuilt .wasm modules (fib, hello, sum)
├── wig/                Wig compiler and examples
└── wex/                wex: a tiny fantasy console running on the Wii
```

## wasm3 CLI

`build.sh` cross-compiles [wasm3](https://github.com/peterhellberg/wasm3) for `powerpc-netbsd.11.0` with `-Dcpu=750` (the Wii's Broadway core) in `ReleaseFast`:

```sh
./build.sh
```

Before building, it applies `netbsd-wasi.patch` to the wasm3 checkout so WASI works on NetBSD (Zig 0.17's bundled NetBSD libc stops at 11.0; the resulting binaries run on 11.1).

Run a module on the Wii:

```sh
./bin/wasm3 examples/fib.wasm 30
```

## wex — fantasy console

`wex` is a small fantasy console that runs `cart.wasm` inside wasm3. It draws to the framebuffer and reads input from the keyboard, using wscons interfaces:

```c
#include <dev/wscons/wsconsio.h>
#include <dev/wscons/wsksymdef.h>
```

Build it with `wex/build.sh` (links against the prebuilt `wex/m3/lib/libm3.a`). Write your own carts in Zig — `cart.zig` is the starter template.

## Wig

`wig` is a deliberately small, Zig-like language for wex carts. It compiles `.wig`
directly to WebAssembly, and can also write the intermediate WAT when asked.
The compiler itself is written in Zig:

```sh
cd wig
zig build
./zig-out/bin/wig examples/bounce.wig -o examples/bounce.wasm
./zig-out/bin/wig examples/bounce.wig -o examples/bounce.wasm --wat examples/bounce.wat
```

Cross-compile it for a Wii running NetBSD:

```sh
zig build -Dtarget=powerpc-netbsd.11.0 -Dcpu=750 -Doptimize=ReleaseFast
```

Check a cart without writing an output file:

```sh
./zig-out/bin/wig check examples/bounce.wig
```

List the built-in wex API:

```sh
./zig-out/bin/wig builtins
```

Create a starter cart:

```sh
./zig-out/bin/wig init mygame
# writes mygame.wig
```

For Vim/Neovim syntax highlighting and completion of `wex.*`, source
`wig/editors/wig.vim`. After `wex.`, press `<Tab>` to open completion;
`<Tab>`/`<S-Tab>` move through the list and `<CR>` accepts. Press `§` on a
function name to show its signature.

The `wig/Makefile` wraps the common tasks: `make`, `make install`
(to `$(HOME)/.local/bin/wig` by default), `make wii`, `make test` and
`make clean`.

Wig has i32 values, globals, functions, locals, `if`/`else`, `while`,
`break`/`continue`, arithmetic, comparisons and string literals. The wex host
API is available through the reserved `wex` namespace (`wex.cls`, `wex.pset`,
`wex.text`, `wex.btn`, ...), along with `wex.WIDTH`, `wex.HEIGHT` and the button
constants `wex.LEFT` through `wex.X`.

There are no structs, arrays, pointers or user-defined types: every value is an
i32 (or `void` for a function result).

See `wig/examples/bounce.wig` for a wex cart, `wig/examples/tour.wig` for
one using every wex builtin, and `wig/examples/wig-test.wig` for a pure-Wig
smoke test. The full language specification is in `wig/docs/WIG.md`.

## Requirements

- Zig (built with 0.17.1) with `powerpc-netbsd` target support
- A wasm3 checkout at `../../GitHub/peterhellberg/wasm3` (see `build.sh`)
- NetBSD 11.1 on the Wii to run the binaries

## License

Same terms as the respective upstream projects (wasm3: MIT).
