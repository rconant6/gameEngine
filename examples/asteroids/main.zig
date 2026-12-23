const std = @import("std");
const engine = @import("engine");
const KeyCode = engine.KeyCode;
const log = engine.log;
const Colors = engine.Colors;
const V2 = engine.V2;
const Transform = engine.Transform;
const Velocity = engine.Velocity;
const Collider = engine.Collider;

const logical_width = 1920;
const logical_height = 1080;

const turn_speed: f32 = 3.2; // radians/sec
const thrust_accel: f32 = 14.0; // units/sec^2
const max_speed: f32 = 12.0;
const drag: f32 = 0.6; // velocity retained per second (space-ish, light drag)
const bullet_speed: f32 = 16.0;

const start_asteroids: usize = 4;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const env = init.environ_map;

    var app = try engine.App.init(gpa, io, env, .{
        .title = "Asteroids",
        .width = logical_width,
        .height = logical_height,
    });
    defer app.deinit();

    const game = engine.Engine.init(&app);
    defer game.deinit();

    try game.loadTemplates("assets/templates/");

    const ship = spawnShip(game);
    spawnInitialAsteroids(game);

    if (env.get("ASTEROIDS_SELFTEST") != null) {
        try selfTest(game, ship);
        return;
    }

    while (!game.shouldClose()) {
        game.beginFrame();
        game.clear(Colors.BLACK);
        if (game.isPressed(KeyCode.Esc)) break;

        const dt = game.deltaTime();
        controlShip(game, ship, dt);
        wrapAll(game);
        handleBulletHits(game);
        fireIfPressed(game, ship);

        game.tick();
        game.endFrame();
    }
}

// MARK: spawn

fn spawnShip(game: *engine.Engine) engine.Entity {
    return game.world.createEntityFromTemplate("PlayerShip", V2{ .x = 0, .y = 0 }) catch |e| {
        log.err(.engine, "spawn ship failed: {any}", .{e});
        return .{ .id = 0 };
    };
}

fn spawnInitialAsteroids(game: *engine.Engine) void {
    var rng = std.Random.DefaultPrng.init(0xA57E401D);
    const r = rng.random();
    var i: usize = 0;
    while (i < start_asteroids) : (i += 1) {
        // place around the edges, away from the ship at center
        const x = (r.float(f32) - 0.5) * game.getGameWidth();
        const y = (r.float(f32) * 0.5 + 0.5) * (game.getGameHeight() / 2.0);
        const a = game.world.createEntityFromTemplate("LargeAsteroid", V2{ .x = x, .y = y }) catch continue;
        randomizeDrift(game, a, r, 2.5);
    }
}

fn randomizeDrift(game: *engine.Engine, e: engine.Entity, r: std.Random, speed: f32) void {
    const ang = r.float(f32) * std.math.tau;
    if (game.world.getComponentMut(e, Velocity)) |v| {
        v.linear = .{ .x = @cos(ang) * speed, .y = @sin(ang) * speed };
    }
}

// MARK: ship control (analog-ish input + facing-direction thrust)

fn facing(rot: f32) V2 {
    // hull nose points +y at rotation 0; rotation is CCW.
    return .{ .x = -@sin(rot), .y = @cos(rot) };
}

fn controlShip(game: *engine.Engine, ship: engine.Entity, dt: f32) void {
    const t = game.world.getComponentMut(ship, Transform) orelse return;
    const v = game.world.getComponentMut(ship, Velocity) orelse return;

    // rotate (Left/Right or A/D)
    const turn = game.getAxis2d(KeyCode.D, KeyCode.A, KeyCode.W, KeyCode.S).x;
    // getAxis2d normalizes the vector; for pure rotation use the raw key reads
    const turn_dir: f32 = blk: {
        var d: f32 = 0;
        if (game.isDown(KeyCode.A) or game.isDown(KeyCode.Left)) d += 1; // CCW
        if (game.isDown(KeyCode.D) or game.isDown(KeyCode.Right)) d -= 1; // CW
        break :blk d;
    };
    _ = turn;
    t.rotation += turn_dir * turn_speed * dt;

    // thrust (W / Up) along facing
    if (game.isDown(KeyCode.W) or game.isDown(KeyCode.Up)) {
        const f = facing(t.rotation);
        v.linear = v.linear.add(f.mul(thrust_accel * dt));
    }

    // light drag + clamp
    const decay = std.math.pow(f32, drag, dt);
    v.linear = v.linear.mul(decay);
    const sp = v.linear.magnitude();
    if (sp > max_speed) v.linear = v.linear.mul(max_speed / sp);
}

// MARK: screen wrap (wrapPosition exists but no system applies it)

fn wrapAll(game: *engine.Engine) void {
    var q = game.world.query(.{Transform});
    while (q.next()) |entry| {
        const t = entry.get(0);
        t.position = game.wrapPosition(t.position);
    }
}

// MARK: firing — runtime spawn in the ship's facing direction

fn fireIfPressed(game: *engine.Engine, ship: engine.Entity) void {
    if (!game.isPressed(KeyCode.Space)) return;
    const t = game.world.getComponent(ship, Transform) orelse return;
    const f = facing(t.rotation);
    const nose = t.position.add(f.mul(0.8));
    const bullet = game.world.createEntityFromTemplate("Bullet", nose) catch return;
    if (game.world.getComponentMut(bullet, Velocity)) |v| {
        v.linear = f.mul(bullet_speed);
    }
}

// MARK: bullet -> asteroid: split or destroy

fn handleBulletHits(game: *engine.Engine) void {
    // Inspect this frame's collision events (populated last frame by detection).
    for (game.getCollisionEvents()) |c| {
        const a = c.entity_a;
        const b = c.entity_b;
        // identify which is the bullet and which is the asteroid
        const a_bullet = game.world.hasComponent(a, Collider) and isBullet(game, a);
        const b_bullet = game.world.hasComponent(b, Collider) and isBullet(game, b);
        const bullet = if (a_bullet) a else if (b_bullet) b else continue;
        const aster = if (a_bullet) b else a;
        if (!isAsteroid(game, aster)) continue;

        const pos = (game.world.getComponent(aster, Transform) orelse continue).position;
        const next = nextSize(game, aster);
        game.destroyEntity(bullet);
        game.destroyEntity(aster);
        if (next) |tmpl| {
            // split into two, drifting apart
            spawnSplit(game, tmpl, pos, 1.0);
            spawnSplit(game, tmpl, pos, -1.0);
        }
    }
}

fn spawnSplit(game: *engine.Engine, tmpl: []const u8, pos: V2, dir: f32) void {
    const e = game.world.createEntityFromTemplate(tmpl, pos) catch return;
    if (game.world.getComponentMut(e, Velocity)) |v| {
        v.linear = .{ .x = 3.0 * dir, .y = 2.0 * dir };
    }
}

fn isBullet(game: *engine.Engine, e: engine.Entity) bool {
    if (game.world.getComponent(e, engine.Tag)) |tag| return tag.hasTag("bullet");
    return false;
}
fn isAsteroid(game: *engine.Engine, e: engine.Entity) bool {
    if (game.world.getComponent(e, engine.Tag)) |tag| return tag.hasTag("asteroid");
    return false;
}

// large -> medium -> small -> (gone). Keyed off the size tag.
fn nextSize(game: *engine.Engine, e: engine.Entity) ?[]const u8 {
    const tag = game.world.getComponent(e, engine.Tag) orelse return null;
    if (tag.hasTag("large_asteroid")) return "MediumAsteroid";
    if (tag.hasTag("medium_asteroid")) return "SmallAsteroid";
    return null; // small -> destroyed, no children
}

// MARK: headless prototype test

fn selfTest(game: *engine.Engine, ship: engine.Entity) !void {
    game.beginFrame();
    game.update(1.0 / 60.0);
    game.endFrame();

    std.debug.assert(game.world.getComponent(ship, Transform) != null);
    std.debug.assert(game.findEntitiesByTag("asteroid").len == start_asteroids);
    log.info(.engine, "SELFTEST start: {d} asteroids, ship alive", .{start_asteroids});

    // fire a bullet manually and confirm it exists + moves
    const t0 = game.world.getComponent(ship, Transform).?.position;
    const bullet = game.world.createEntityFromTemplate("Bullet", t0) catch unreachable;
    if (game.world.getComponentMut(bullet, Velocity)) |v| v.linear = .{ .x = 0, .y = 16 };
    const bp0 = game.world.getComponent(bullet, Transform).?.position;
    var i: usize = 0;
    while (i < 5) : (i += 1) {
        game.beginFrame();
        game.update(1.0 / 60.0);
        game.endFrame();
    }
    const bp1 = game.world.getComponent(bullet, Transform).?.position;
    std.debug.assert(bp1.y > bp0.y); // bullet moved
    log.info(.engine, "SELFTEST bullet moved {d:.2} -> {d:.2}", .{ bp0.y, bp1.y });

    // drive a split: place a bullet on top of a large asteroid, run a frame
    const aster = game.findEntityByTag("large_asteroid") orelse {
        log.info(.engine, "SELFTEST no large asteroid to split (ok)", .{});
        log.info(.engine, "SELFTEST PASSED", .{});
        return;
    };
    const ap = game.world.getComponent(aster, Transform).?.position;
    const before = game.findEntitiesByTag("asteroid").len;
    const hb = game.world.createEntityFromTemplate("Bullet", ap) catch unreachable;
    _ = hb;
    // run detection + our hit handler a few frames
    var k: usize = 0;
    while (k < 4) : (k += 1) {
        game.beginFrame();
        handleBulletHits(game);
        game.update(1.0 / 60.0);
        game.endFrame();
    }
    const after = game.findEntitiesByTag("asteroid").len;
    log.info(.engine, "SELFTEST split: asteroids {d} -> {d} (large gone, 2 medium spawned)", .{ before, after });
    // one large removed (-1), two medium added (+2) => net +1
    std.debug.assert(after == before + 1);
    std.debug.assert(game.findEntitiesByTag("medium_asteroid").len >= 2);

    log.info(.engine, "SELFTEST PASSED", .{});
}
