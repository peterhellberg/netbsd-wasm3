// wex - a minimal wasm3 fantasy console for NetBSD wscons framebuffers.
// Usage: wex cart.wasm   (cart exports boot() and update())
#include <sys/types.h>

#include <dev/wscons/wsconsio.h>
#include <dev/wscons/wsksymdef.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include "wasm3.h"

#define WEX_W 320
#define WEX_H 180

static uint8_t palette[16][3] = {
    {26, 28, 44},    {93, 39, 93},    {177, 62, 83},  {239, 125, 87},
    {255, 205, 117}, {167, 240, 112}, {56, 183, 100}, {37, 113, 121},
    {41, 54, 111},   {59, 93, 201},   {65, 166, 246}, {115, 239, 247},
    {244, 244, 244}, {148, 176, 194}, {86, 108, 134}, {51, 60, 87},
};

// From vex/cmd/vex/main.c: ASCII 32..127, one 64-bit value per glyph. The
// top byte is the top row; the high bit of each byte is the left pixel.
#define WEX_FONT_FIRST 32
static const uint64_t FONT8[96] = {
    0x0000000000000000ULL, // 32  space
    0x1818181818001800ULL, // 33  !
    0x2828000000000000ULL, // 34  "
    0x28287C287C282800ULL, // 35  #
    0x103C5038147C1000ULL, // 36  $
    0x6264081020460600ULL, // 37  %
    0x304848304A443A00ULL, // 38  &
    0x1010000000000000ULL, // 39  '
    0x1020404040201000ULL, // 40  (
    0x1008040404081000ULL, // 41  )
    0x00141C3E1C140000ULL, // 42  *
    0x0010107C10100000ULL, // 43  +
    0x0000000000101020ULL, // 44  ,
    0x0000007C00000000ULL, // 45  -
    0x0000000000100000ULL, // 46  .
    0x0204081020408000ULL, // 47  /
    0x3C66666E76663C00ULL, // 48  0
    0x1838181818183C00ULL, // 49  1
    0x3C66061C30607E00ULL, // 50  2
    0x3C66061C06663C00ULL, // 51  3
    0x0C1C2C4C7E0C0C00ULL, // 52  4
    0x7E607C0606663C00ULL, // 53  5
    0x3C66607C66663C00ULL, // 54  6
    0x7E060C1830303000ULL, // 55  7
    0x3C66663C66663C00ULL, // 56  8
    0x3C66663E06663C00ULL, // 57  9
    0x0000200000200000ULL, // 58  :
    0x0000200000202040ULL, // 59  ;
    0x0C18306030180C00ULL, // 60  <
    0x00007C007C000000ULL, // 61  =
    0x6030180C18306000ULL, // 62  >
    0x3C66060C10001000ULL, // 63  ?
    0x3C666E6E6E603C00ULL, // 64  @
    0x183C66667E666600ULL, // 65  A
    0x7C66667C66667C00ULL, // 66  B
    0x3C66606060663C00ULL, // 67  C
    0x786C6666666C7800ULL, // 68  D
    0x7E60607860607E00ULL, // 69  E
    0x7E60607860606000ULL, // 70  F
    0x3C66606E66663C00ULL, // 71  G
    0x6666667E66666600ULL, // 72  H
    0x3C18181818183C00ULL, // 73  I
    0x1E0C0C0C6C6C3800ULL, // 74  J
    0x666C7878786C6600ULL, // 75  K
    0x6060606060607E00ULL, // 76  L
    0x63777F6B63636300ULL, // 77  M
    0x66767E7E6E666600ULL, // 78  N
    0x3C66666666663C00ULL, // 79  O
    0x7C66667C60606000ULL, // 80  P
    0x3C6666666A6C3A00ULL, // 81  Q
    0x7C66667C786C6600ULL, // 82  R
    0x3C66603C06663C00ULL, // 83  S
    0x7E18181818181800ULL, // 84  T
    0x6666666666663C00ULL, // 85  U
    0x66666666663C1800ULL, // 86  V
    0x6363636B7F776300ULL, // 87  W
    0x66663C3C66666600ULL, // 88  X
    0x6666663C18181800ULL, // 89  Y
    0x7E060C1830607E00ULL, // 90  Z
    0x3C30303030303C00ULL, // 91  [
    0x8040201008040200ULL, // 92  backslash
    0x3C0C0C0C0C0C3C00ULL, // 93  ]
    0x10386C0000000000ULL, // 94  ^
    0x000000000000007FULL, // 95  _
    0x2010080000000000ULL, // 96  `
    0x00003C063E663E00ULL, // 97  a
    0x60607C6666667C00ULL, // 98  b
    0x00003C6660663C00ULL, // 99  c
    0x06063E6666663E00ULL, // 100 d
    0x00003C667E603C00ULL, // 101 e
    0x1C30307830303000ULL, // 102 f
    0x00003E66663E063CULL, // 103 g
    0x60607C6666666600ULL, // 104 h
    0x1800181818183C00ULL, // 105 i
    0x060006060666663CULL, // 106 j
    0x6060666C786C6600ULL, // 107 k
    0x1818181818181E00ULL, // 108 l
    0x0000667F7F6B6300ULL, // 109 m
    0x00007C6666666600ULL, // 110 n
    0x00003C6666663C00ULL, // 111 o
    0x00007C66667C6060ULL, // 112 p
    0x00003E66663E0606ULL, // 113 q
    0x00006C7660606000ULL, // 114 r
    0x00003E603C067C00ULL, // 115 s
    0x30307C3030301C00ULL, // 116 t
    0x0000666666663E00ULL, // 117 u
    0x00006666663C1800ULL, // 118 v
    0x0000636B7F7F3600ULL, // 119 w
    0x0000663C183C6600ULL, // 120 x
    0x00006666663E0C38ULL, // 121 y
    0x00007E0C18307E00ULL, // 122 z
    0x0E18183018180E00ULL, // 123 {
    0x1818180018181800ULL, // 124 |
    0x7018180C18187000ULL, // 125 }
    0x000000324C000000ULL, // 126 ~
    0x0000000000000000ULL  // 127 DEL
};

static uint8_t screen[WEX_W * WEX_H];
static uint8_t held_buttons, prev_buttons, pressed_buttons;
static volatile sig_atomic_t quit_requested;

static void on_signal(int signal_number) {
  (void)signal_number;
  quit_requested = 1;
}

static int fb_fd = -1, kbd_fd = -1, mouse_fd = -1;
static uint8_t *fb_mem;
static size_t fb_size, fb_stride;
static int fb_depth, fb_w, fb_h, scale, ox, oy, view_w, view_h;
static uint32_t red_off, red_size, green_off, green_size, blue_off, blue_size;

// Mouse state in logical screen coordinates. The device is optional: a Wii
// without a USB mouse or pointer just leaves these at zero.
static int mouse_x, mouse_y;
static uint32_t mouse_buttons;
static int mouse_min_x, mouse_max_x, mouse_min_y, mouse_max_y;

static void die(const char *what) {
  fprintf(stderr, "wex: %s: %s\n", what, strerror(errno));
  exit(1);
}

static void open_framebuffer(void) {
  // Wii's genfb is a wsdisplay, not an fb(4) device: the mmap-able memory
  // hangs off /dev/ttyE0 and is described by WSDISPLAYIO_GET_FBINFO.
  fb_fd = open("/dev/ttyE0", O_RDWR);
  if (fb_fd < 0) {
    die("/dev/ttyE0");
  }

  struct wsdisplayio_fbinfo info;
  memset(&info, 0, sizeof(info));
  if (ioctl(fb_fd, WSDISPLAYIO_GET_FBINFO, &info) < 0) {
    die("WSDISPLAYIO_GET_FBINFO");
  }
  if (!info.fbi_width || !info.fbi_height) {
    fprintf(stderr, "wex: bad framebuffer geometry\n");
    exit(1);
  }

  fb_w = (int)info.fbi_width;
  fb_h = (int)info.fbi_height;
  fb_depth = (int)info.fbi_bitsperpixel;
  fb_size = (size_t)info.fbi_fbsize;
  fb_stride = info.fbi_stride;
  int bpp = fb_depth / 8;
  if ((fb_depth % 8) || bpp < 2 || bpp > 4 || info.fbi_pixeltype != WSFB_RGB) {
    fprintf(stderr, "wex: unsupported framebuffer pixel format\n");
    exit(1);
  }
  if (!fb_stride) {
    fb_stride = (size_t)fb_w * (size_t)bpp;
  }

  // Offsets are from the right edge of the pixel, in bits.
  red_off = info.fbi_subtype.fbi_rgbmasks.red_offset;
  red_size = info.fbi_subtype.fbi_rgbmasks.red_size;
  green_off = info.fbi_subtype.fbi_rgbmasks.green_offset;
  green_size = info.fbi_subtype.fbi_rgbmasks.green_size;
  blue_off = info.fbi_subtype.fbi_rgbmasks.blue_offset;
  blue_size = info.fbi_subtype.fbi_rgbmasks.blue_size;
  if (!red_size || !green_size || !blue_size) { // driver gave no masks
    red_off = fb_depth == 16 ? 11 : 16;
    red_size = fb_depth == 16 ? 5 : 8;
    green_off = fb_depth == 16 ? 5 : 8;
    green_size = fb_depth == 16 ? 6 : 8;
    blue_off = 0;
    blue_size = fb_depth == 16 ? 5 : 8;
  }

  // Graphics mode must be set before mmap, and it also hands the keyboard
  // over from the terminal emulator to wskbd.
  unsigned int mode = WSDISPLAYIO_MODE_DUMBFB;
  if (ioctl(fb_fd, WSDISPLAYIO_SMODE, &mode) < 0) {
    mode = WSDISPLAYIO_MODE_MAPPED;
    if (ioctl(fb_fd, WSDISPLAYIO_SMODE, &mode) < 0) {
      die("WSDISPLAYIO_SMODE");
    }
  }

  fb_mem = mmap(NULL, fb_size, PROT_READ | PROT_WRITE, MAP_SHARED, fb_fd,
                (off_t)info.fbi_fboffset);
  if (fb_mem == MAP_FAILED) {
    die("mmap /dev/ttyE0");
  }

  scale = fb_w / WEX_W;
  int vscale = fb_h / WEX_H;
  if (vscale < scale) {
    scale = vscale;
  }
  if (scale < 1) {
    scale = 1;
  }
  if (scale > 8) {
    scale = 8; // row buffer in present() is sized for this
  }
  view_w = fb_w / scale;
  if (view_w > WEX_W) {
    view_w = WEX_W;
  }
  view_h = fb_h / scale;
  if (view_h > WEX_H) {
    view_h = WEX_H;
  }
  ox = (fb_w - view_w * scale) / 2;
  oy = (fb_h - view_h * scale) / 2;
}

// ukbd delivers HID usage IDs in wscons_event.value: left 0x50, right 0x4f,
// up 0x52, down 0x51, Z 0x1d, X 0x1b, Space 0x2c. Keysyms are accepted too
// for a keyboard whose driver translates events.
static int button_for(int value) {
  switch (value) {
  case KS_Z:
  case 0x1d:
  case 0x2c:
    return 4; // Z / Space
  case KS_X:
  case 0x1b:
    return 5;
  case KS_Left:
  case 0x50:
    return 0;
  case KS_Right:
  case 0x4f:
    return 1;
  case KS_Up:
  case 0x52:
    return 2;
  case KS_Down:
  case 0x51:
    return 3;
  }
  return -1;
}

static bool is_quit_key(int value) {
  return value == 0x29 || value == 0x14; // HID Escape / Q
}

static void open_keyboard(void) {
  static const char *paths[] = {
      "/dev/wskbd0",
      "/dev/wskbd1",
      "/dev/wsmux1",
      "/dev/wsmux0",
  };
  for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
    kbd_fd = open(paths[i], O_RDONLY | O_NONBLOCK);
    if (kbd_fd >= 0) {
      break;
    }
    fprintf(stderr, "wex: %s: %s\n", paths[i], strerror(errno));
  }
  if (kbd_fd < 0) {
    fprintf(stderr, "wex: no keyboard device (check dmesg for wskbd0)\n");
    exit(1);
  }

  int version = WSKBDIO_EVENT_VERSION;
  (void)ioctl(kbd_fd, WSKBDIO_SETVERSION, &version);
}

static void poll_keys(void) {
  struct wscons_event event;
  while (read(kbd_fd, &event, sizeof(event)) == (ssize_t)sizeof(event)) {
    if (event.type == WSCONS_EVENT_KEY_DOWN && is_quit_key(event.value)) {
      quit_requested = 1;
      continue;
    }
    int button = button_for(event.value);
    if (button < 0) {
      continue;
    }
    if (event.type == WSCONS_EVENT_KEY_DOWN) {
      held_buttons |= (uint8_t)(1u << button);
    } else if (event.type == WSCONS_EVENT_KEY_UP) {
      held_buttons &= (uint8_t) ~(1u << button);
    } else if (event.type == WSCONS_EVENT_ALL_KEYS_UP) {
      held_buttons = 0;
    }
  }
  pressed_buttons = (uint8_t)(held_buttons & ~prev_buttons);
  prev_buttons = held_buttons;
}

// Map one raw absolute coordinate into 0..size-1 using the device's reported
// range. Calibration is where wsmouse exposes that range; without it we assume
// the device already speaks logical screen coordinates.
static int scale_coord(int v, int lo, int hi, int size) {
  if (v <= lo)
    return 0;
  if (v >= hi)
    return size - 1;
  return (int)(((int64_t)(v - lo) * (size - 1)) / (hi - lo));
}

static void open_mouse(void) {
  static const char *paths[] = {
      "/dev/wsmouse0",
      "/dev/wsmouse1",
      "/dev/wsmouse",
  };
  for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
    mouse_fd = open(paths[i], O_RDONLY | O_NONBLOCK);
    if (mouse_fd >= 0) {
      break;
    }
  }
  if (mouse_fd < 0) {
    return; // no mouse is not an error
  }

  int version = WSMOUSE_EVENT_VERSION;
  (void)ioctl(mouse_fd, WSMOUSEIO_SETVERSION, &version);

  mouse_min_x = 0;
  mouse_max_x = WEX_W - 1;
  mouse_min_y = 0;
  mouse_max_y = WEX_H - 1;

  struct wsmouse_calibcoords calib;
  memset(&calib, 0, sizeof(calib));
  if (ioctl(mouse_fd, WSMOUSEIO_GCALIBCOORDS, &calib) == 0) {
    if (calib.maxx > calib.minx) {
      mouse_min_x = calib.minx;
      mouse_max_x = calib.maxx;
    }
    if (calib.maxy > calib.miny) {
      mouse_min_y = calib.miny;
      mouse_max_y = calib.maxy;
    }
  }
}

static void poll_mouse(void) {
  if (mouse_fd < 0) {
    return;
  }
  struct wscons_event event;
  while (read(mouse_fd, &event, sizeof(event)) == (ssize_t)sizeof(event)) {
    int value = (int)event.value;
    switch (event.type) {
    case WSCONS_EVENT_MOUSE_DELTA_X:
      mouse_x += value;
      break;
    case WSCONS_EVENT_MOUSE_DELTA_Y:
      mouse_y += value;
      break;
    case WSCONS_EVENT_MOUSE_ABSOLUTE_X:
      mouse_x = scale_coord(value, mouse_min_x, mouse_max_x, WEX_W);
      break;
    case WSCONS_EVENT_MOUSE_ABSOLUTE_Y:
      mouse_y = scale_coord(value, mouse_min_y, mouse_max_y, WEX_H);
      break;
    case WSCONS_EVENT_MOUSE_DOWN:
      mouse_buttons |= 1u << (value & 31);
      break;
    case WSCONS_EVENT_MOUSE_UP:
      mouse_buttons &= ~(1u << (value & 31));
      break;
    case WSCONS_EVENT_ALL_KEYS_UP:
      mouse_buttons = 0;
      break;
    }
  }
  if (mouse_x < 0)
    mouse_x = 0;
  if (mouse_x >= WEX_W)
    mouse_x = WEX_W - 1;
  if (mouse_y < 0)
    mouse_y = 0;
  if (mouse_y >= WEX_H)
    mouse_y = WEX_H - 1;
}

static void put_pixel(uint8_t *dst, uint8_t index) {
  const uint8_t *rgb = palette[index & 15];
  uint32_t r = (uint32_t)rgb[0] >> (8 - red_size);
  uint32_t g = (uint32_t)rgb[1] >> (8 - green_size);
  uint32_t b = (uint32_t)rgb[2] >> (8 - blue_size);
  uint32_t pixel = (r << red_off) | (g << green_off) | (b << blue_off);

  // Big-endian bytes, matching the masks wscons reports.
  switch (fb_depth) {
  case 16:
    dst[0] = (uint8_t)(pixel >> 8);
    dst[1] = (uint8_t)pixel;
    break;
  case 24:
    dst[0] = (uint8_t)(pixel >> 16);
    dst[1] = (uint8_t)(pixel >> 8);
    dst[2] = (uint8_t)pixel;
    break;
  default:
    dst[0] = (uint8_t)(pixel >> 24);
    dst[1] = (uint8_t)(pixel >> 16);
    dst[2] = (uint8_t)(pixel >> 8);
    dst[3] = (uint8_t)pixel;
    break;
  }
}

static void present(void) {
  size_t bpp = (size_t)(fb_depth / 8);
  size_t row_len = (size_t)view_w * (size_t)scale * bpp;
  uint8_t row[WEX_W * 8 * 4]; // scale is capped at 8 in open_framebuffer()

  for (int y = 0; y < view_h; y++) {
    for (int x = 0; x < view_w; x++) {
      uint8_t pixel[4];
      put_pixel(pixel, screen[y * WEX_W + x]);
      for (int sx = 0; sx < scale; sx++) {
        memcpy(row + ((size_t)x * (size_t)scale + (size_t)sx) * bpp, pixel,
               bpp);
      }
    }
    for (int sy = 0; sy < scale; sy++) {
      uint8_t *dst =
          fb_mem + (size_t)(oy + y * scale + sy) * fb_stride + (size_t)ox * bpp;
      memcpy(dst, row, row_len);
    }
  }
}

// Drawing into the console's palette-index screen.
static void fb_set(int32_t x, int32_t y, uint8_t color) {
  if (x >= 0 && x < WEX_W && y >= 0 && y < WEX_H) {
    screen[y * WEX_W + x] = color & 15;
  }
}

static void fb_hline(int32_t y, int32_t x0, int32_t x1, uint8_t color) {
  if (y < 0 || y >= WEX_H) {
    return;
  }
  if (x0 < 0)
    x0 = 0;
  if (x1 >= WEX_W)
    x1 = WEX_W - 1;
  if (x1 < x0) {
    return;
  }
  memset(screen + (size_t)y * WEX_W + x0, color & 15, (size_t)(x1 - x0 + 1));
}

// The host API the cart imports from module "env".
m3ApiRawFunction(host_cls) {
  m3ApiGetArg(int32_t, color) memset(screen, (int)(color & 15), sizeof(screen));
  m3ApiSuccess();
}

m3ApiRawFunction(host_pset) {
  m3ApiGetArg(int32_t, x) m3ApiGetArg(int32_t, y) m3ApiGetArg(int32_t, color)
      fb_set(x, y, (uint8_t)color);
  m3ApiSuccess();
}

m3ApiRawFunction(host_rect) {
  m3ApiGetArg(int32_t, x) m3ApiGetArg(int32_t, y) m3ApiGetArg(int32_t, w)
      m3ApiGetArg(int32_t, h) m3ApiGetArg(int32_t, color) int x0 =
          x < 0 ? 0 : x;
  int y0 = y < 0 ? 0 : y;
  if (x0 > WEX_W)
    x0 = WEX_W;
  if (y0 > WEX_H)
    y0 = WEX_H;
  int64_t end_x = (int64_t)x + w;
  int64_t end_y = (int64_t)y + h;
  if (end_x < x0)
    end_x = x0;
  if (end_y < y0)
    end_y = y0;
  if (end_x > WEX_W)
    end_x = WEX_W;
  if (end_y > WEX_H)
    end_y = WEX_H;
  int x1 = (int)end_x;
  int y1 = (int)end_y;
  for (int yy = y0; yy < y1; yy++) {
    memset(screen + (size_t)yy * WEX_W + x0, (int)(color & 15),
           (size_t)(x1 - x0));
  }
  m3ApiSuccess();
}

m3ApiRawFunction(host_circ) {
  m3ApiGetArg(int32_t, cx) m3ApiGetArg(int32_t, cy) m3ApiGetArg(int32_t, r)
      m3ApiGetArg(int32_t, color) uint8_t c = (uint8_t)color;
  if (r < 0) {
    m3ApiSuccess();
  }
  if (r > WEX_W)
    r = WEX_W;
  int32_t rx = r, ry = 0, err = 0;
  while (rx >= ry) {
    fb_hline(cy + ry, cx - rx, cx + rx, c);
    fb_hline(cy - ry, cx - rx, cx + rx, c);
    fb_hline(cy + rx, cx - ry, cx + ry, c);
    fb_hline(cy - rx, cx - ry, cx + ry, c);
    ry++;
    if (err <= 0) {
      err += 2 * ry + 1;
    } else {
      rx--;
      err += 2 * (ry - rx) + 1;
    }
  }
  m3ApiSuccess();
}

m3ApiRawFunction(host_line) {
  m3ApiGetArg(int32_t, x0) m3ApiGetArg(int32_t, y0) m3ApiGetArg(int32_t, x1)
      m3ApiGetArg(int32_t, y1) m3ApiGetArg(int32_t, color) uint8_t c =
          (uint8_t)color;
  int32_t dx = x1 > x0 ? x1 - x0 : x0 - x1;
  int32_t sx = x0 < x1 ? 1 : -1;
  int32_t dy = y1 > y0 ? y1 - y0 : y0 - y1;
  int32_t sy = y0 < y1 ? 1 : -1;
  int32_t err = dx - dy;
  for (;;) {
    fb_set(x0, y0, c);
    if (x0 == x1 && y0 == y1) {
      break;
    }
    int32_t e2 = err * 2;
    if (e2 > -dy) {
      err -= dy;
      x0 += sx;
    }
    if (e2 < dx) {
      err += dx;
      y0 += sy;
    }
  }
  m3ApiSuccess();
}

// Integer scanline triangle fill: per row, track the truncated leftmost and
// rightmost edge crossing and draw one span. Independent of vertex order or
// winding. Only visible rows are tracked; fb_hline clips the columns.
static int32_t tri_l[WEX_H];
static int32_t tri_r[WEX_H];

// Reject absurd coordinates so a malformed cart cannot overflow the fill math.
#define WEX_COORD_MAX (WEX_W * 16)

static bool coord_ok(int32_t v) {
  return v >= -WEX_COORD_MAX && v <= WEX_COORD_MAX;
}

static void tri_add_edge(int32_t ax, int32_t ay, int32_t bx, int32_t by,
                         int32_t ymin, int32_t ymax, int32_t *l, int32_t *r) {
  if (ay == by) {
    return; // horizontal edge: its endpoints are covered by the others
  }
  double slope = (double)(bx - ax) / (double)(by - ay);
  int32_t ys = ay < by ? ay : by;
  int32_t ye = ay < by ? by : ay;
  if (ys < ymin)
    ys = ymin;
  if (ye > ymax)
    ye = ymax;
  for (int32_t y = ys; y <= ye; y++) {
    int32_t xi = (int32_t)((double)ax + (double)(y - ay) * slope);
    int32_t i = y - ymin;
    if (xi < l[i])
      l[i] = xi;
    if (xi > r[i])
      r[i] = xi;
  }
}

m3ApiRawFunction(host_tri) {
  m3ApiGetArg(int32_t, x1) m3ApiGetArg(int32_t, y1) m3ApiGetArg(int32_t, x2)
      m3ApiGetArg(int32_t, y2) m3ApiGetArg(int32_t, x3) m3ApiGetArg(int32_t, y3)
          m3ApiGetArg(int32_t, color) if (!coord_ok(x1) || !coord_ok(y1) ||
                                          !coord_ok(x2) || !coord_ok(y2) ||
                                          !coord_ok(x3) || !coord_ok(y3))
              m3ApiSuccess();
  int32_t ymin = y1 < y2 ? (y1 < y3 ? y1 : y3) : (y2 < y3 ? y2 : y3);
  int32_t ymax = y1 > y2 ? (y1 > y3 ? y1 : y3) : (y2 > y3 ? y2 : y3);
  if (ymax < 0 || ymin >= WEX_H) {
    m3ApiSuccess(); // entirely off-screen
  }
  if (ymin < 0)
    ymin = 0;
  if (ymax >= WEX_H)
    ymax = WEX_H - 1;
  int n = ymax - ymin + 1;

  const int32_t inf = 1 << 30;
  for (int i = 0; i < n; i++) {
    tri_l[i] = inf;
    tri_r[i] = -inf;
  }
  tri_add_edge(x1, y1, x2, y2, ymin, ymax, tri_l, tri_r);
  tri_add_edge(x2, y2, x3, y3, ymin, ymax, tri_l, tri_r);
  tri_add_edge(x3, y3, x1, y1, ymin, ymax, tri_l, tri_r);

  uint8_t c = (uint8_t)color;
  for (int i = 0; i < n; i++) {
    if (tri_l[i] <= tri_r[i])
      fb_hline(ymin + i, tri_l[i], tri_r[i], c);
  }
  m3ApiSuccess();
}

// Stamp the on-screen part of a w x h palette-index bitmap (row stride w) at
// (x, y). Pixels equal to key are skipped.
static void blit_rows(const uint8_t *data, int32_t x, int32_t y, int32_t w,
                      int32_t h, int32_t key) {
  int64_t col0 = x < 0 ? -(int64_t)x : 0;
  int64_t col1 = (int64_t)x + w > WEX_W ? (int64_t)WEX_W - x : w;
  int64_t row0 = y < 0 ? -(int64_t)y : 0;
  int64_t row1 = (int64_t)y + h > WEX_H ? (int64_t)WEX_H - y : h;
  if (col0 >= col1 || row0 >= row1) {
    return;
  }
  for (int64_t row = row0; row < row1; row++) {
    const uint8_t *src = data + (size_t)row * (size_t)w;
    uint8_t *dst = screen + (size_t)(y + row) * WEX_W;
    for (int64_t col = col0; col < col1; col++) {
      uint8_t v = src[col];
      if ((uint32_t)v != (uint32_t)key)
        dst[x + col] = v & 15;
    }
  }
}

m3ApiRawFunction(host_blit) {
  m3ApiGetArgMem(const uint8_t *, data) m3ApiGetArg(int32_t, x)
      m3ApiGetArg(int32_t, y) m3ApiGetArg(int32_t, w) m3ApiGetArg(int32_t, h)
          m3ApiGetArg(int32_t, key) if (w <= 0 || h <= 0) m3ApiSuccess();
  // The whole bitmap must be in guest memory, even if only part is visible.
  m3ApiCheckMem(data, (uint64_t)w * (uint64_t)h);
  blit_rows(data, x, y, w, h, key);
  m3ApiSuccess();
}

m3ApiRawFunction(host_pal) {
  m3ApiGetArg(int32_t, index) m3ApiGetArg(int32_t, rgb) uint8_t *entry =
      palette[index & 15];
  entry[0] = (uint8_t)((rgb >> 16) & 0xFF);
  entry[1] = (uint8_t)((rgb >> 8) & 0xFF);
  entry[2] = (uint8_t)(rgb & 0xFF);
  m3ApiSuccess();
}

m3ApiRawFunction(host_text) {
  m3ApiGetArgMem(const char *, s) m3ApiGetArg(int32_t, x)
      m3ApiGetArg(int32_t, y) m3ApiGetArg(int32_t, color)

      // Guest strings are untrusted: find the NUL inside guest memory
      // before checking the whole span.
      size_t mem_size = m3_GetMemorySizeAt(_mem);
  uintptr_t offset = (uintptr_t)(const void *)s - (uintptr_t)_mem;
  if (offset >= mem_size) {
    m3ApiTrap(m3Err_trapOutOfBoundsMemoryAccess);
  }
  const char *nul = memchr(s, 0, mem_size - offset);
  if (!nul) {
    m3ApiTrap(m3Err_trapOutOfBoundsMemoryAccess);
  }
  size_t len = (size_t)(nul - s);
  m3ApiCheckMem(s, len + 1);

  uint8_t c = (uint8_t)color;
  for (size_t i = 0; i < len; i++) {
    int idx = (unsigned char)s[i] - WEX_FONT_FIRST;
    if (idx < 0 || idx >= 96) {
      continue;
    }
    uint64_t glyph = FONT8[idx];
    for (int row = 0; row < 8; row++) {
      unsigned bits = (unsigned)(glyph >> ((7 - row) * 8)) & 0xFFu;
      for (int col = 0; col < 8; col++) {
        if (bits & (0x80u >> col)) {
          fb_set(x + (int32_t)i * 8 + col, y + row, c);
        }
      }
    }
  }
  m3ApiSuccess();
}

m3ApiRawFunction(host_btn) {
  m3ApiReturnType(int32_t) m3ApiGetArg(int32_t, button) int down =
      button >= 0 && button < 6 ? (held_buttons >> button) & 1 : 0;
  m3ApiReturn(down);
}

m3ApiRawFunction(host_btnp) {
  m3ApiReturnType(int32_t) m3ApiGetArg(int32_t, button) int down =
      button >= 0 && button < 6 ? (pressed_buttons >> button) & 1 : 0;
  m3ApiReturn(down);
}

m3ApiRawFunction(host_mx) { m3ApiReturnType(int32_t) m3ApiReturn(mouse_x); }

m3ApiRawFunction(host_my) { m3ApiReturnType(int32_t) m3ApiReturn(mouse_y); }

m3ApiRawFunction(host_mbtn) {
  m3ApiReturnType(int32_t) m3ApiGetArg(int32_t, button) int held =
      button >= 0 && button < 32 ? (mouse_buttons >> button) & 1 : 0;
  m3ApiReturn(held);
}

static M3Result link_host(IM3Module module) {
  M3Result result;
#define LINK(name, sig, fn)                                                    \
  do {                                                                         \
    result = m3_LinkRawFunction(module, "env", name, sig, fn);                 \
    if (result && result != m3Err_functionLookupFailed) {                      \
      return result;                                                           \
    }                                                                          \
  } while (0)

  LINK("cls", "v(i)", &host_cls);
  LINK("pset", "v(iii)", &host_pset);
  LINK("rect", "v(iiiii)", &host_rect);
  LINK("circ", "v(iiii)", &host_circ);
  LINK("line", "v(iiiii)", &host_line);
  LINK("tri", "v(iiiiiii)", &host_tri);
  LINK("blit", "v(*iiiii)", &host_blit);
  LINK("pal", "v(ii)", &host_pal);
  LINK("text", "v(*iii)", &host_text);
  LINK("btn", "i(i)", &host_btn);
  LINK("btnp", "i(i)", &host_btnp);
  LINK("mx", "i()", &host_mx);
  LINK("my", "i()", &host_my);
  LINK("mbtn", "i(i)", &host_mbtn);
  return m3Err_none;
#undef LINK
}

static uint8_t *read_cart(const char *path, size_t *out_size) {
  FILE *file = fopen(path, "rb");
  if (!file) {
    die(path);
  }
  if (fseek(file, 0, SEEK_END) != 0) {
    die("fseek cart");
  }
  long size = ftell(file);
  if (size < 0 || fseek(file, 0, SEEK_SET) != 0) {
    die("ftell cart");
  }
  uint8_t *bytes = malloc((size_t)size);
  if (!bytes || fread(bytes, 1, (size_t)size, file) != (size_t)size) {
    die("read cart");
  }
  fclose(file);
  *out_size = (size_t)size;
  return bytes;
}

static void close_devices(void) {
  if (fb_fd >= 0) {
    unsigned int mode = WSDISPLAYIO_MODE_EMUL;
    (void)ioctl(fb_fd, WSDISPLAYIO_SMODE, &mode);
    if (fb_mem && fb_mem != MAP_FAILED) {
      munmap(fb_mem, fb_size);
    }
    close(fb_fd);
    fb_fd = -1;
  }
  if (kbd_fd >= 0) {
    close(kbd_fd);
    kbd_fd = -1;
  }
  if (mouse_fd >= 0) {
    close(mouse_fd);
    mouse_fd = -1;
  }
}

static void cleanup(IM3Runtime runtime, IM3Environment env, void *cart) {
  close_devices();
  m3_FreeRuntime(runtime);
  m3_FreeEnvironment(env);
  free(cart);
}

int main(int argc, const char *argv[]) {
  if (argc != 2) {
    fprintf(stderr, "usage: wex cart.wasm\n");
    return 1;
  }

  memset(screen, 0, sizeof(screen));

  // Load the cartridge before touching the framebuffer.
  size_t cart_size;
  uint8_t *cart = read_cart(argv[1], &cart_size);

  if (cart_size > UINT32_MAX) {
    fprintf(stderr, "wex: cartridge is too large\n");
    free(cart);
    return 1;
  }

  IM3Environment env = m3_NewEnvironment();
  if (!env) {
    fprintf(stderr, "wex: cannot create wasm environment\n");
    free(cart);
    return 1;
  }

  IM3Runtime runtime = m3_NewRuntime(env, 64 * 1024, NULL);
  if (!runtime) {
    fprintf(stderr, "wex: cannot create wasm runtime\n");
    m3_FreeEnvironment(env);
    free(cart);
    return 1;
  }

  IM3Module module = NULL;
  IM3Function boot = NULL, update = NULL;
  M3Result result;

  result = m3_ParseModule(env, &module, cart, (uint32_t)cart_size);
  if (!result)
    result = m3_LoadModule(runtime, module);
  if (!result)
    result = link_host(module);

  if (!result) {
    result = m3_FindFunction(&boot, runtime, "boot");
    if (result == m3Err_functionLookupFailed) {
      result = m3Err_none; // boot() is optional
    }
  }

  if (!result) {
    result = m3_FindFunction(&update, runtime, "update");
  }

  if (!result && boot) {
    result = m3_CallArgv(boot, 0, NULL);
  }

  if (result) {
    fprintf(stderr, "wex: cannot load cart: %s\n", result);
    cleanup(runtime, env, cart);
    return 1;
  }

  // Only enter graphics mode once the cartridge is ready.
  open_keyboard();
  open_mouse();
  open_framebuffer();

  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);

  struct timespec frame = {0, 16666667}; // 60 Hz

  while (!quit_requested) {
    poll_keys();
    poll_mouse();

    if (quit_requested) {
      break;
    }

    result = m3_CallArgv(update, 0, NULL);
    if (result) {
      fprintf(stderr, "wex: cart update: %s\n", result);
      cleanup(runtime, env, cart);
      return 1;
    }

    present();
    nanosleep(&frame, NULL);
  }

  cleanup(runtime, env, cart);
  return 0;
}
