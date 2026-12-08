// wex.h - cart SDK. Compile to wasm32-freestanding; export boot() and update().
//
//   zig cc --target=wasm32-freestanding -nostdlib -Os \
//          -Wl,--no-entry -Wl,--export=boot -Wl,--export=update \
//          -I. -o cart.wasm main.c
#ifndef WEX_H
#define WEX_H

#if defined(__wasm__) || defined(__wasm32__)
#  define WEX_IMPORT(name) __attribute__((import_module("env"), import_name(name)))
#  define WEX_EXPORT(name) __attribute__((export_name(name)))
#else
#  define WEX_IMPORT(name)
#  define WEX_EXPORT(name)
#endif

#define WEX_WIDTH  320
#define WEX_HEIGHT 180

// Buttons, as passed to btn()/btnp().
#define WEX_LEFT  0
#define WEX_RIGHT 1
#define WEX_UP    2
#define WEX_DOWN  3
#define WEX_Z     4
#define WEX_X     5

WEX_IMPORT("cls")  void cls(int color);
WEX_IMPORT("pset") void pset(int x, int y, int color);
WEX_IMPORT("rect") void rect(int x, int y, int w, int h, int color);
WEX_IMPORT("circ") void circ(int x, int y, int r, int color);
WEX_IMPORT("line") void line(int x0, int y0, int x1, int y1, int color);
WEX_IMPORT("tri")  void tri(int x1, int y1, int x2, int y2, int x3, int y3, int color);
WEX_IMPORT("blit") void blit(const void* data, int x, int y, int w, int h, int key);
WEX_IMPORT("pal")  void pal(int index, int rgb);
WEX_IMPORT("text") void text(const char* s, int x, int y, int color);
WEX_IMPORT("btn")  int  btn(int button);
WEX_IMPORT("btnp") int  btnp(int button);
WEX_IMPORT("mx")   int  mx(void);
WEX_IMPORT("my")   int  my(void);
WEX_IMPORT("mbtn") int  mbtn(int button);

#endif // WEX_H
