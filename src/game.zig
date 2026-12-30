//! Arkanoid. Su estado son unos pocos números; la pantalla se deduce siempre de ellos.
const hw = @import("hw.zig");
const draw = @import("draw.zig");
const main = @import("main.zig");
const calc = @import("calc.zig");

const columns = 10;
const rows = 6;
const cell_w = draw.width / columns;
const cell_h = 12;
const size = 5; // la bola
const paddle_w = 48;
const paddle_y = 222;
const start_y = paddle_y - size;

const State = extern struct {
    bricks: u64, // un bit por ladrillo
    x: i32,
    y: i32,
    vx: i32,
    vy: i32, // cero: la bola espera sobre la pala
    paddle: i32,
    push: i32, // lo que se mueve la pala en cada paso por las flechas
    lives: i32,
    score: i32,
    speed: i32,
};
/// Tiene nombre para que las pruebas lo lean desde fuera.
export var game_state: State = undefined;
const s = &game_state;

/// La partida sigue donde se dejó, salvo que hubiera acabado.
pub fn enter() void {
    if (s.lives == 0) begin();
    s.push = 0;
    tick();
}
fn begin() void {
    s.bricks = 0; // el siguiente paso pone los ladrillos
    s.score = 0;
    s.speed = 2;
    s.lives = 3;
}
/// Mueve la pala.
pub fn slide(x: i32) void {
    s.paddle = @min(@max(x, 0), draw.width - paddle_w);
    main.damage(comptime draw.rect(0, paddle_y, draw.width, paddle_y + size));
}
pub fn key(code: u16, down: bool) void {
    if (code == 57 and down) launch();
    const way = @as(i32, code) * 2 - 211; // 105 izquierda, 106 derecha
    if (way * way == 1) s.push = if (down) way * 5 else 0;
}
pub fn launch() void {
    if (s.vy != 0) return;
    if (s.lives == 0) return begin();
    s.vx = 1;
    s.vy = -s.speed;
    main.everything();
}
/// Rompe el ladrillo que haya en ese punto.
fn hit(x: i32, y: i32) bool {
    const column = @divTrunc(x, cell_w);
    const row = @divTrunc(y, cell_h);
    if (row >= 64 / columns) return false;
    const bit = @as(u64, 1) << @intCast(row * columns + column);
    if (s.bricks & bit == 0) return false;
    s.bricks ^= bit;
    s.score += 1;
    main.damage(draw.rect(column * cell_w, row * cell_h, column * cell_w + cell_w, row * cell_h + cell_h));
    main.damage(comptime draw.rect(260, 0, draw.width, cell_h));
    return true;
}
pub fn tick() void {
    hw.arm(1_041_667); // 60 pasos por segundo
    if (s.push != 0) slide(s.paddle + s.push);
    mark();
    if (s.vy == 0) {
        s.x = s.paddle + (paddle_w - size) / 2;
        s.y = start_y;
    } else fly();
    mark();
    if (s.bricks == 0) {
        s.bricks = ((1 << columns * (rows - 1)) - 1) << columns; // la primera fila es el marcador
        s.speed = @min(s.speed + 1, 4); // más deprisa atravesaría la pala
    } else if (s.y >= draw.height) {
        s.lives -= 1;
    } else return;
    s.vy = 0;
    main.everything();
}
inline fn mark() void {
    main.damage(draw.rect(s.x, s.y, s.x + size, s.y + size));
}
fn fly() void {
    const x = s.x + s.vx;
    if (x < 0 or x > draw.width - size or hit(x + 2, s.y + 2)) s.vx = -s.vx else s.x = x;
    const y = s.y + s.vy;
    if (y < cell_h or hit(s.x + 2, y + 2)) s.vy = -s.vy else s.y = y;
    const middle = s.x - s.paddle + 4;
    if (s.vy > 0 and y > start_y and y < paddle_y and middle >= 0 and middle < paddle_w + 4) {
        s.vy = -s.vy;
        s.vx = @divTrunc(middle, 8) - 3; // cuanto más al borde, más de lado
        s.y = start_y;
    }
}

pub fn paint() void {
    draw.fill(draw.clip, .desk);
    var bits = s.bricks;
    while (bits != 0) : (bits &= bits - 1) {
        const i: i32 = @ctz(bits);
        const x = @rem(i, columns) * cell_w;
        const row = @divTrunc(i, columns);
        draw.fill(draw.rect(x + 1, row * cell_h + 1, x + cell_w - 1, row * cell_h + cell_h - 1), if (row & 1 == 0) .accent else .dim);
    }
    draw.fill(draw.rect(s.paddle, paddle_y, s.paddle + paddle_w, paddle_y + size), .accent);
    draw.fill(draw.rect(s.x, s.y, s.x + size, s.y + size), .accent);
    calc.number(14, 2, s.lives, .desk);
    calc.number(draw.width - 8, 2, s.score, .desk);
    if (s.vy == 0) draw.text(139, 150, if (s.lives == 0) "  Fin  " else "Espacio", 0xe8eef5, .desk);
}
