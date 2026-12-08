// Catch — a wex example cart.
//
// Arrows move the paddle. Catch the drops; they're worth points and
// each catch nudges the difficulty. Golden drops are worth 50 and
// restore a life (max 5). Miss a drop and you lose a life. The combo
// meter doubles your points for a short streak.
//
// Z/X also moves the paddle (keyboard-only fallback).

const wex = @import("wex.zig");

const W = wex.WIDTH;
const H = wex.HEIGHT;

const N = 6; // max drops in flight
const PADDLE_W = 28;
const PADDLE_Y = H - 14;
const FLOOR_Y = H - 8;
const MAX_LIVES = 5;

// ---- Drop kinds ----
const Kind = enum(u8) {
    normal,
    golden,
};

const Drop = struct {
    x: i32,
    y: i32,
    speed: i32,
    color: i32,
    kind: Kind,
    active: bool,
};

// ---- Game state ----
const State = enum {
    title,
    playing,
    game_over,
};

var state: State = .title;

var drops: [N]Drop = undefined;

var paddle_x: i32 = (W - PADDLE_W) / 2;
var score: u32 = 0;
var hiscore: u32 = 0;
var lives: i32 = 3;
var level: u32 = 1;

// Combo: catching without missing fills the meter; while full, points x2.
var combo: u32 = 0;
var combo_flash: u32 = 0;

// Simple screen-flash / pause timers.
var flash: i32 = 0;
var frames: u32 = 0;

fn reset_drop(d: *Drop) void {
    d.x = @intCast(wex.rndint(W - 8));
    d.y = -wex.rndrange(4, 60);

    // Speed scales gently with level so the game stays playable.
    const base: i32 = 1 + @as(i32, @intCast(wex.rndint(3)));
    const bonus: i32 = @intCast(@min(level - 1, 8) / 2);

    d.speed = base + bonus;

    // Golden drops are rare, less so on the title demo.
    const gold: bool = wex.rndint(100) < (if (level >= 3) @as(u32, 8) else 5);

    d.kind = if (gold) .golden else .normal;
    d.color = if (gold) 10 else 1 + @as(i32, @intCast(wex.rndint(13)));
    d.active = true;
}

fn start_game() void {
    score = 0;
    lives = 3;
    level = 1;
    combo = 0;
    paddle_x = (W - PADDLE_W) / 2;

    for (&drops) |*d| reset_drop(d);

    state = .playing;
}

// ---- Drawing helpers ----

fn draw_background() void {
    wex.cls(0);

    // Twinkling stars; frames offset keeps them from being deterministic-per-cell.
    for (0..5) |_| {
        wex.pset(@intCast(wex.rndint(W)), @intCast(wex.rndint(70)), 6);
    }

    wex.line(0, FLOOR_Y, W - 1, FLOOR_Y, 5);
}

fn draw_paddle() void {
    const hot = combo >= 3;
    const color: i32 = if (hot) 10 else 8;

    wex.rect(paddle_x, PADDLE_Y, PADDLE_W, 4, color);
    // A bright center marker makes the sweet spot readable.
    wex.rect(paddle_x + PADDLE_W / 2 - 2, PADDLE_Y, 4, 4, 11);
}

fn draw_drop(d: *const Drop) void {
    if (!d.active) return;

    wex.circ(d.x, d.y, 3, d.color);

    if (d.kind == .golden) {
        // Sparkle ring on golden drops so they read instantly.
        wex.pset(d.x, d.y - 5, 10);
        wex.pset(d.x, d.y + 5, 10);
        wex.pset(d.x - 5, d.y, 10);
        wex.pset(d.x + 5, d.y, 10);
    }
}

fn draw_hud() void {
    wex.text("SCORE", 4, 4, 6);
    wex.num(score, 48, 4, 11);
    wex.text("HI", 100, 4, 6);
    wex.num(hiscore, 116, 4, 7);
    wex.text("LIVES", 240, 4, 6);
    wex.numi(lives, 288, 4, if (lives <= 1) 9 else 8);
    wex.text("LV", 150, 4, 6);
    wex.num(level, 168, 4, 12);

    // Combo meter: one tick per catch, drains one per ~40 misses-frames.
    if (combo > 0) {
        const ticks: i32 = @intCast(@min(combo, 8));

        for (0..8) |i| {
            const on = @as(i32, @intCast(i)) < ticks;

            wex.rect(4 + 8 * @as(i32, @intCast(i)), 14, 6, 3, if (on) 10 else 3);
        }
    }

    if (combo >= 3 and combo_flash > 0) {
        wex.text("2X", 220, 14, 10);
    }
}

fn draw_title() void {
    wex.cls(0);
    wex.text("C A T C H", 116, 40, 11);
    wex.line(100, 56, 220, 56, 5);
    wex.text("ARROWS  MOVE PADDLE", 76, 80, 7);
    wex.text("CATCH DROPS FOR POINTS", 64, 92, 7);
    wex.text("GOLDEN = 50 + LIFE", 88, 104, 10);
    wex.text("Z OR X TO START", 92, 130, 12);

    if (hiscore > 0) {
        wex.text("BEST", 120, 152, 6);
        wex.num(hiscore, 160, 152, 7);
    }

    // A little demo paddle drifting under the title.
    const dx: i32 = @as(i32, @intCast((frames / 4) % (W + PADDLE_W))) - PADDLE_W;

    wex.rect(dx, H - 20, PADDLE_W, 4, 8);
}

fn draw_game_over() void {
    wex.cls(0);
    wex.text("GAME OVER", 112, 60, 9);
    wex.text("SCORE", 120, 84, 6);
    wex.num(score, 168, 84, 11);

    if (score >= hiscore and score > 0) {
        wex.text("NEW BEST!", 120, 98, 10);
    } else {
        wex.text("BEST", 124, 98, 6);
        wex.num(hiscore, 160, 98, 7);
    }

    wex.text("Z TO RETRY", 108, 126, 12);
}

// ---- Entry points ----

export fn boot() void {
    // Vary the seed per boot so runs differ (wex exposes no timer yet;
    // bumping by frames is fine once a real timer lands).
    wex.srand(0xC0FFEE ^ (frames *% 2654435761));

    for (&drops) |*d| reset_drop(d);
}

export fn update() void {
    frames +%= 1;

    if (flash > 0) flash -= 1;

    if (combo_flash > 0) combo_flash -= 1;

    const start_pressed = wex.btnp(wex.Z) != 0 or wex.btnp(wex.X) != 0;

    switch (state) {
        .title => {
            if (start_pressed) start_game() else draw_title();

            return;
        },
        .game_over => {
            if (start_pressed) start_game() else draw_game_over();

            return;
        },
        .playing => {},
    }

    // ---- Paddle ----
    const move: i32 = if (frames % 2 == 0) 3 else 4; // slight sub-pixel feel

    if (wex.btn(wex.LEFT) != 0) paddle_x -= move;

    if (wex.btn(wex.RIGHT) != 0) paddle_x += move;

    if (wex.btn(wex.Z) != 0) paddle_x -= 2; // keyboard fallback

    if (wex.btn(wex.X) != 0) paddle_x += 2;

    paddle_x = wex.clamp(paddle_x, 0, W - PADDLE_W);

    // ---- Level pacing ----
    // Every 500 points, ratchet the level (and grant a small reward).
    const new_level: u32 = score / 500 + 1;

    if (new_level > level) {
        level = new_level;
        flash = 6;
    }

    // ---- Drops ----
    for (&drops) |*d| {
        if (!d.active) {
            reset_drop(d);
        }

        d.y += d.speed;

        if (d.y >= PADDLE_Y - 3 and d.y <= PADDLE_Y + 6 and
            d.x + 3 >= paddle_x and d.x - 3 <= paddle_x + PADDLE_W)
        {
            // Caught.
            if (d.kind == .golden) {
                score += 50 * (if (combo >= 3) @as(u32, 2) else 1);
                lives = @min(lives + 1, MAX_LIVES);
                flash = 4;
            } else {
                score += 10 * (if (combo >= 3) @as(u32, 2) else 1);
            }

            combo += 1;
            combo_flash = 30;

            reset_drop(d);
        } else if (d.y > FLOOR_Y - 3) {
            // Missed.
            combo = 0;
            lives -= 1;
            flash = 8;

            reset_drop(d);

            if (lives <= 0) {
                if (score > hiscore) hiscore = score;

                state = .game_over;
            }
        }
    }

    // ---- Draw ----
    draw_background();

    for (&drops) |*d| draw_drop(d);

    draw_paddle();
    draw_hud();

    if (flash > 0) {
        // Damage/level-up flash: border ticks are cheaper than a full overlay.
        const c: i32 = if (lives <= 1) 9 else 12;

        wex.line(0, 0, W - 1, 0, c);
        wex.line(0, 0, 0, H - 1, c);
        wex.line(W - 1, 0, W - 1, H - 1, c);
        wex.line(0, H - 1, W - 1, H - 1, c);
    }
}
