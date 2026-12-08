// Catch - a wex arcade cart.
//
// Catch the falling orbs, keep the combo alive, and don't let three drops
// slip past you. Gold orbs restore a life, bombs cost one.

const wex = @import("wex.zig");

const W = wex.WIDTH;
const H = wex.HEIGHT;

const PADDLE_W = 44;
const PADDLE_H = 5;
const PADDLE_Y = 158;
const PADDLE_SPEED = 4;

const MAX_DROPS = 10;
const MAX_PARTS = 64;
const STAR_COUNT = 48;
const MAX_LIVES = 5;
const MAX_STRIKES = 3;

// Palette roles (set in set_palette).
const C_BG = 0;
const C_PANEL = 1;
const C_EMBER = 2;
const C_RED = 3;
const C_ORANGE = 4;
const C_YELLOW = 5;
const C_LIME = 6;
const C_GREEN = 7;
const C_TEAL = 8;
const C_BLUE = 9;
const C_SKY = 10;
const C_ICE = 11;
const C_WHITE = 12;
const C_LIGHT = 13;
const C_GRAY = 14;
const C_GRID = 15;

const Kind = enum(u8) { normal, gold, bomb };
const State = enum { title, playing, paused, game_over };

const Drop = struct {
    active: bool,
    kind: Kind,
    x: i32,
    y: i32,
    vy: i32,
    r: i32,
    color: i32,
};

const Particle = struct {
    active: bool,
    x: i32,
    y: i32,
    vx: i32,
    vy: i32,
    life: i32,
    color: i32,
};

const Star = struct {
    x: i32,
    y: i32,
    color: i32,
    phase: u32,
};

var drops: [MAX_DROPS]Drop = undefined;
var parts: [MAX_PARTS]Particle = undefined;
var stars: [STAR_COUNT]Star = undefined;

var state: State = .title;
var frames: u32 = 0;
var paddle_x: i32 = (W - PADDLE_W) / 2;
var score: u32 = 0;
var hiscore: u32 = 0;
var lives: i32 = 3;
var strikes: i32 = 0;
var combo: u32 = 0;
var level: i32 = 1;
var spawn_timer: i32 = 0;
var banner: i32 = 0;
var hurt: i32 = 0;
var over_timer: i32 = 0;

fn set_palette() void {
    wex.pal(C_BG, 0x0B1020);
    wex.pal(C_PANEL, 0x1B2440);
    wex.pal(C_EMBER, 0x4A1F45);
    wex.pal(C_RED, 0xE84A5F);
    wex.pal(C_ORANGE, 0xFF9F45);
    wex.pal(C_YELLOW, 0xFFE66D);
    wex.pal(C_LIME, 0xA8E05F);
    wex.pal(C_GREEN, 0x4FB06D);
    wex.pal(C_TEAL, 0x2A8C82);
    wex.pal(C_BLUE, 0x3B5DC9);
    wex.pal(C_SKY, 0x5FC9F8);
    wex.pal(C_ICE, 0xB9F6FF);
    wex.pal(C_WHITE, 0xF4F4F4);
    wex.pal(C_LIGHT, 0xC3C8DE);
    wex.pal(C_GRAY, 0x7A819C);
    wex.pal(C_GRID, 0x343A52);
}

fn init_stars() void {
    for (&stars) |*s| {
        s.x = @intCast(wex.rndint(W));
        s.y = @intCast(wex.rndint(H));
        s.phase = wex.rndint(90);

        const roll = wex.rndint(100);
        s.color = if (roll < 50) C_GRID else if (roll < 80) C_GRAY else if (roll < 95) C_LIGHT else C_TEAL;
    }
}

fn draw_stars() void {
    for (&stars) |*s| {
        const twinkle = (frames + s.phase) % 90;
        wex.pset(s.x, s.y, if (twinkle < 8) C_WHITE else s.color);
    }
}

fn normal_color() i32 {
    const colors = [_]i32{ C_LIME, C_TEAL, C_BLUE, C_SKY, C_ICE };
    return colors[@intCast(wex.rndint(@intCast(colors.len)))];
}

fn multiplier() i32 {
    return 1 + @as(i32, @intCast(@min(combo / 4, 3)));
}

fn level_for(s: u32) i32 {
    return 1 + @as(i32, @intCast(@min(s / 250, 11)));
}

fn spawn_interval() i32 {
    const base = 58 - level * 4;
    return (if (base < 20) 20 else base) + @as(i32, @intCast(wex.rndint(10)));
}

fn burst(x: i32, y: i32, color: i32, count: i32) void {
    var made: i32 = 0;
    for (&parts) |*p| {
        if (p.active) continue;
        if (made >= count) break;

        made += 1;
        p.active = true;
        p.x = x;
        p.y = y;
        p.vx = @as(i32, @intCast(wex.rndint(5))) - 2;
        p.vy = -1 - @as(i32, @intCast(wex.rndint(3)));
        p.life = 12 + @as(i32, @intCast(wex.rndint(12)));
        p.color = color;
    }
}

fn update_particles() void {
    for (&parts) |*p| {
        if (!p.active) continue;

        p.x += p.vx;
        p.y += p.vy;
        p.vy += 1;
        p.life -= 1;
        if (p.life <= 0) p.active = false;
    }
}

fn draw_particles() void {
    for (&parts) |*p| {
        if (p.active) wex.pset(p.x, p.y, p.color);
    }
}

fn spawn_drop() void {
    var index: usize = 0;
    while (index < MAX_DROPS and drops[index].active) : (index += 1) {}
    if (index == MAX_DROPS) return;

    const d = &drops[index];
    const roll = wex.rndint(100);

    var bomb_chance: u32 = 0;
    if (level >= 2) {
        bomb_chance = @intCast(@min(6 + level * 2, 18));
        if (lives <= 1) bomb_chance /= 2;
    }
    const gold_chance: u32 = if (lives <= 2) 14 else 7;

    d.kind = if (roll < bomb_chance) .bomb else if (roll < bomb_chance + gold_chance) .gold else .normal;
    d.r = if (d.kind == .normal) 3 else 4;
    d.x = d.r + 2 + @as(i32, @intCast(wex.rndint(@intCast(W - 2 * (d.r + 2)))));
    d.y = -d.r - @as(i32, @intCast(wex.rndint(20)));
    d.vy = 1 + @divTrunc(level - 1, 3) + @as(i32, @intCast(wex.rndint(2)));
    if (d.vy > 5) d.vy = 5;
    d.color = switch (d.kind) {
        .normal => normal_color(),
        .gold => C_YELLOW,
        .bomb => C_RED,
    };
    d.active = true;
}

fn add_strike() void {
    if (lives <= 0) return;

    combo = 0;
    strikes += 1;
    if (strikes >= MAX_STRIKES) {
        strikes = 0;
        damage();
    }
}

fn damage() void {
    if (lives <= 0) return;

    lives -= 1;
    hurt = 30;
}

fn catch_drop(d: *Drop) void {
    switch (d.kind) {
        .normal => {
            combo += 1;
            score +%= @as(u32, @intCast(10 * multiplier()));
            burst(d.x, d.y, d.color, 6);
        },
        .gold => {
            combo += 1;
            score +%= @as(u32, @intCast(50 * multiplier()));
            if (lives < MAX_LIVES) lives += 1;
            strikes = 0;
            burst(d.x, d.y, C_YELLOW, 12);
        },
        .bomb => {
            combo = 0;
            strikes = 0;
            damage();
            burst(d.x, d.y, C_ORANGE, 12);
        },
    }
}

fn update_drops() void {
    for (&drops) |*d| {
        if (!d.active) continue;

        d.y += d.vy;

        const hit_v = d.y + d.r >= PADDLE_Y and d.y - d.r <= PADDLE_Y + PADDLE_H;
        const hit_h = d.x + d.r >= paddle_x and d.x - d.r <= paddle_x + PADDLE_W;
        if (hit_v and hit_h) {
            catch_drop(d);
            d.active = false;
            continue;
        }

        if (d.y - d.r > PADDLE_Y + PADDLE_H) {
            // Bombs are meant to fall past; the rest cost a strike.
            if (d.kind != .bomb) {
                add_strike();
                burst(d.x, PADDLE_Y + 6, C_RED, 4);
            }
            d.active = false;
        }
    }
}

fn draw_drop(d: *const Drop) void {
    switch (d.kind) {
        .normal => {
            wex.circ(d.x, d.y, d.r, d.color);
            wex.pset(d.x - 1, d.y - 1, C_WHITE);
        },
        .gold => {
            wex.circ(d.x, d.y, d.r, C_YELLOW);
            wex.circ(d.x, d.y, d.r - 2, C_ORANGE);
            if ((frames / 8) % 2 == 0) {
                wex.pset(d.x, d.y - d.r - 2, C_WHITE);
                wex.pset(d.x + d.r + 2, d.y, C_WHITE);
            }
        },
        .bomb => {
            wex.circ(d.x, d.y, d.r, C_RED);
            wex.circ(d.x, d.y, d.r - 2, C_EMBER);
            wex.line(d.x - 2, d.y - 2, d.x + 2, d.y + 2, C_YELLOW);
            wex.line(d.x + 2, d.y - 2, d.x - 2, d.y + 2, C_YELLOW);
        },
    }
}

fn draw_drops() void {
    for (&drops) |*d| {
        if (d.active) draw_drop(d);
    }
}

fn draw_paddle() void {
    const color: i32 = if (hurt > 0 and @mod(hurt, 8) < 4) C_RED else C_BLUE;

    wex.rect(paddle_x, PADDLE_Y, PADDLE_W, PADDLE_H, color);
    wex.rect(paddle_x + 2, PADDLE_Y, PADDLE_W - 4, 2, C_SKY);
    wex.rect(paddle_x + PADDLE_W / 2 - 2, PADDLE_Y - 1, 4, 2, C_ICE);
}

fn draw_hud() void {
    wex.rect(0, 0, W, 16, C_PANEL);
    wex.line(0, 16, W - 1, 16, C_GRID);

    wex.text("SCORE", 4, 2, C_TEAL);
    wex.num(score, 44, 2, C_WHITE);

    wex.text("LV", 132, 2, C_TEAL);
    wex.num(@intCast(level), 148, 2, C_WHITE);

    const m = multiplier();
    if (m > 1) {
        wex.text("X", 184, 2, C_YELLOW);
        wex.num(@intCast(m), 192, 2, C_YELLOW);
    }

    var i: i32 = 0;
    while (i < lives) : (i += 1) {
        wex.circ(250 + i * 10, 6, 3, C_RED);
        wex.pset(249 + i * 10, 5, C_ORANGE);
    }

    i = 0;
    while (i < MAX_STRIKES) : (i += 1) {
        wex.rect(250 + i * 8, 12, 5, 2, if (i < strikes) C_RED else C_GRID);
    }
}

fn draw_banner() void {
    if (banner <= 0) return;

    wex.rect(96, 72, 128, 24, C_PANEL);
    wex.rect(96, 72, 128, 1, C_YELLOW);
    wex.rect(96, 95, 128, 1, C_YELLOW);
    wex.text("LEVEL", 112, 80, C_YELLOW);
    wex.num(@intCast(level), 160, 80, C_WHITE);
}

fn draw_hurt() void {
    if (hurt <= 0 or @mod(hurt, 8) >= 4) return;

    wex.line(0, 17, W - 1, 17, C_RED);
    wex.line(0, H - 1, W - 1, H - 1, C_RED);
    wex.line(0, 17, 0, H - 1, C_RED);
    wex.line(W - 1, 17, W - 1, H - 1, C_RED);
}

fn draw_game() void {
    wex.cls(C_BG);
    draw_stars();
    draw_drops();
    draw_particles();
    draw_paddle();
    draw_hud();
    draw_banner();
    draw_hurt();
}

fn draw_title() void {
    wex.cls(C_BG);
    draw_stars();

    const bob = @as(i32, @intCast((frames / 8) % 6)) - 3;
    wex.circ(160, 52 + bob, 20, C_BLUE);
    wex.circ(160, 52 + bob, 14, C_SKY);
    wex.circ(160, 52 + bob, 7, C_ICE);
    wex.pset(154, 46 + bob, C_WHITE);

    wex.text("C A T C H", 116, 84, C_YELLOW);
    wex.text("A WEX ARCADE GAME", 92, 98, C_TEAL);

    wex.text("ARROWS MOVE", 116, 118, C_LIGHT);
    wex.text("CATCH ORBS  DODGE BOMBS", 84, 130, C_LIGHT);
    wex.text("GOLD ORB RESTORES A LIFE", 84, 142, C_ORANGE);

    if (hiscore > 0) {
        wex.text("BEST", 128, 156, C_TEAL);
        wex.num(hiscore, 168, 156, C_YELLOW);
    }

    if ((frames / 30) % 2 == 0) {
        wex.text("PRESS Z TO START", 96, 168, C_WHITE);
    }
}

fn draw_pause() void {
    wex.rect(104, 68, 112, 32, C_PANEL);
    wex.rect(104, 68, 112, 1, C_SKY);
    wex.rect(104, 99, 112, 1, C_SKY);
    wex.text("PAUSED", 128, 76, C_WHITE);
    wex.text("Z RESUME", 120, 88, C_TEAL);
}

fn draw_game_over() void {
    wex.cls(C_BG);
    draw_stars();

    wex.rect(60, 36, 200, 118, C_PANEL);
    wex.rect(60, 36, 200, 2, C_RED);
    wex.rect(60, 152, 200, 2, C_EMBER);

    wex.text("GAME OVER", 112, 48, C_RED);

    wex.text("SCORE", 92, 72, C_TEAL);
    wex.num(score, 148, 72, C_WHITE);

    wex.text("BEST", 92, 88, C_TEAL);
    wex.num(hiscore, 148, 88, C_YELLOW);

    if (score >= hiscore and score > 0) {
        wex.text("NEW BEST!", 116, 106, C_YELLOW);
    }

    if (over_timer <= 0 and (frames / 30) % 2 == 0) {
        wex.text("Z RETRY", 124, 126, C_WHITE);
    }
    wex.text("X TITLE", 128, 138, C_TEAL);
}

fn start_game() void {
    state = .playing;
    score = 0;
    lives = 3;
    strikes = 0;
    combo = 0;
    level = 1;
    paddle_x = (W - PADDLE_W) / 2;
    spawn_timer = 45;
    banner = 0;
    hurt = 0;
    over_timer = 0;

    for (&drops) |*d| d.active = false;
    for (&parts) |*p| p.active = false;
}

fn end_game() void {
    if (score > hiscore) hiscore = score;

    state = .game_over;
    over_timer = 30;
    hurt = 0;
}

fn update_title() void {
    if (wex.btnp(wex.Z) != 0 or wex.btnp(wex.X) != 0) {
        start_game();
        return;
    }

    draw_title();
}

fn update_playing() void {
    if (wex.btnp(wex.Z) != 0) {
        state = .paused;
        draw_game();
        draw_pause();
        return;
    }

    if (wex.btn(wex.LEFT) != 0) paddle_x -= PADDLE_SPEED;
    if (wex.btn(wex.RIGHT) != 0) paddle_x += PADDLE_SPEED;
    paddle_x = wex.clamp(paddle_x, 0, W - PADDLE_W);

    if (banner > 0) banner -= 1;
    if (hurt > 0) hurt -= 1;

    spawn_timer -= 1;
    if (spawn_timer <= 0) {
        spawn_drop();
        spawn_timer = spawn_interval();
    }

    update_drops();
    update_particles();

    const next_level = level_for(score);
    if (next_level != level) {
        level = next_level;
        banner = 60;
        strikes = 0;
    }

    draw_game();

    if (lives <= 0) end_game();
}

fn update_paused() void {
    if (wex.btnp(wex.Z) != 0) {
        state = .playing;
        return;
    }

    draw_game();
    draw_pause();
}

fn update_game_over() void {
    if (over_timer > 0) over_timer -= 1;

    if (over_timer <= 0) {
        if (wex.btnp(wex.Z) != 0) {
            start_game();
            return;
        }
        if (wex.btnp(wex.X) != 0) {
            state = .title;
            return;
        }
    }

    draw_game_over();
}

export fn boot() void {
    wex.srand(0xCA7C_1234);
    set_palette();
    init_stars();

    for (&drops) |*d| d.active = false;
    for (&parts) |*p| p.active = false;
}

export fn update() void {
    frames +%= 1;

    switch (state) {
        .title => update_title(),
        .playing => update_playing(),
        .paused => update_paused(),
        .game_over => update_game_over(),
    }
}
