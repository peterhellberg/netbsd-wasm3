# Wii WASM

**wasm3 + wex + wig on NetBSD/powerpc**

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
├── wig/                Wig compiler, editor support and examples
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

`wig` is a deliberately small, Zig-like language for wex carts. It compiles
`.wig` directly to WebAssembly and can also emit the intermediate WAT.

The compiler is written in Zig:

```sh
cd wig
zig build
./zig-out/bin/wig examples/bounce.wig -o examples/bounce.wasm
```

> [!TIP]
> The `wig/Makefile` wraps the common tasks: `make`, `make install`
> (to `$(HOME)/.local/bin/wig` by default), `make wii`, `make test` and
> `make clean`.

### Cross-compile for the Wii

From the `wig/` directory:

```sh
zig build -Dtarget=powerpc-netbsd.11.0 -Dcpu=750 -Doptimize=ReleaseFast
```

> [!IMPORTANT]
> This produces the `wig` compiler itself for NetBSD/powerpc. The `.wasm`
> carts it produces are separate and run under `wex`.

### Commands

| Command | Purpose |
| --- | --- |
| `wig game.wig -o game.wasm` | Compile a cart |
| `wig game.wig -o game.wasm --wat game.wat` | Compile and write WAT |
| `wig check game.wig` | Parse and compile without writing output |
| `wig builtins` | Print the wex API |
| `wig init mygame` | Create `mygame.wig` from the starter cart |

### Editor support

For Vim/Neovim, source `wig/editors/wig.vim`.

- `.wig` filetype detection and syntax highlighting
- `wex.*` completion: `<Tab>` after `wex.`, `<Tab>`/`<S-Tab>` to move,
  `<CR>` to accept
- `§` on a function name to show its signature

### Language

Wig has i32 values, globals, functions, locals, `if`/`else`, `while`,
`break`/`continue`, arithmetic, comparisons and string literals.

The wex host API uses the reserved `wex` namespace:

```wig
wex.cls(0);
wex.text("HELLO", 4, 4, 12);

if (wex.btn(wex.LEFT) != 0) { }
```

It includes `wex.cls`, `wex.pset`, `wex.rect`, `wex.circ`, `wex.line`, `wex.tri`,
`wex.blit`, `wex.pal`, `wex.text`, `wex.btn`, `wex.btnp`, `wex.mx`, `wex.my` and
`wex.mbtn`, plus `wex.WIDTH`, `wex.HEIGHT` and the button constants
`wex.LEFT` through `wex.X`.

There are no structs, arrays, pointers or user-defined types: every value is
an i32 (or `void` for a function result).

### Examples and documentation

- `wig/examples/bounce.wig` - a small wex cart
- `wig/examples/tour.wig` - uses every wex builtin
- `wig/examples/wig-test.wig` - a pure-Wig smoke test
- `wig/docs/WIG.md` - the full language specification

## Requirements

- Zig (built with 0.17.1) with `powerpc-netbsd` target support
- A wasm3 checkout at `../../GitHub/peterhellberg/wasm3` (see `build.sh`)
- NetBSD 11.1 on the Wii to run the binaries

## License

Same terms as the respective upstream projects (wasm3: MIT).
