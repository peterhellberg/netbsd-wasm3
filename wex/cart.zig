// Catch: arrows move the paddle, Z/X/Space double the score, Esc/Q quit.
const W = 320;
const H = 180;

const LEFT = 0;
const RIGHT = 1;
const Z = 4;
const X = 5;

extern fn cls(color: i32) void;
extern fn pset(x: i32, y: i32, color: i32) void;
extern fn rect(x: i32, y: i32, w: i32, h: i32, color: i32) void;
extern fn circ(x: i32, y: i32, r: i32, color: i32) void;
extern fn line(x0: i32, y0: i32, x1: i32, y1: i32, color: i32) void;
extern fn text(s: [*:0]const u8, x: i32, y: i32, color: i32) void;
extern fn btn(button: i32) i32;
extern fn btnp(button: i32) i32;

var seed: u32 = 0x1234_5678;
fn rnd() u32 {
    seed = seed *% 1664525 +% 1013904223;
    return seed;
}

const N = 6;
var drop_x: [N]i32 = undefined;
var drop_y: [N]i32 = undefined;
var drop_speed: [N]i32 = undefined;
var drop_color: [N]i32 = undefined;

var paddle_x: i32 = 148;
var score: u32 = 0;
var lives: i32 = 3;

fn reset_drop(i: usize) void {
    drop_x[i] = @intCast(rnd() % (W - 8));
    drop_y[i] = -@as(i32, @intCast(rnd() % 80));
    drop_speed[i] = 1 + @as(i32, @intCast(rnd() % 3));
    drop_color[i] = 1 + @as(i32, @intCast(rnd() % 14));
}

fn num(value: u32, x: i32, y: i32, color: i32) void {
    var buf: [12:0]u8 = undefined;
    var i: usize = 11;
    buf[i] = 0;
    i -= 1;
    var v = value;
    if (v == 0) {
        buf[i] = '0';
        i -= 1;
    }
    while (v > 0) : (v /= 10) {
        buf[i] = @intCast(@as(u32, '0') + (v % 10));
        i -= 1;
    }
    text(@ptrCast(&buf[i + 1]), x, y, color);
}

export fn boot() void {
    for (0..N) |i| reset_drop(i);
    cls(0);
}

export fn update() void {
    if (lives <= 0) {
        cls(0);
        text("GAME OVER", 96, 72, 8);
        text("PRESS Z", 112, 90, 10);
        if (btnp(Z) != 0 or btnp(X) != 0) {
            score = 0;
            lives = 3;
            for (0..N) |i| reset_drop(i);
        }
        return;
    }

    if (btn(LEFT) != 0) paddle_x -= 3;
    if (btn(RIGHT) != 0) paddle_x += 3;
    if (paddle_x < 0) paddle_x = 0;
    if (paddle_x > W - 24) paddle_x = W - 24;

    const boost: u32 = if (btn(Z) != 0 or btn(X) != 0) 2 else 1;

    cls(0);
    for (0..4) |_| {
        pset(@intCast((rnd() >> 8) % W), @intCast((rnd() >> 8) % 60), 6);
    }
    line(0, H - 8, W - 1, H - 8, 5);

    for (0..N) |i| {
        drop_y[i] += drop_speed[i];
        if (drop_y[i] > H - 8) {
            if (drop_x[i] + 6 >= paddle_x and drop_x[i] <= paddle_x + 24) {
                score += 10 * boost;
            } else {
                lives -= 1;
            }
            reset_drop(i);
        }
        circ(drop_x[i], drop_y[i], 3, drop_color[i]);
    }

    rect(paddle_x, H - 12, 24, 4, if (boost == 2) 10 else 8);
    text("SCORE", 4, 4, 6);
    num(score, 48, 4, 11);
    text("LIVES", 240, 4, 6);
    num(@intCast(lives), 288, 4, 9);
    if (boost == 2) text("2X", 148, 4, 10);
}
