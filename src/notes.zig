//! Editor: texto seguido en memoria, sin índice de líneas ni copia de la pantalla.
const std = @import("std");
const disk = @import("disk.zig");
const draw = @import("draw.zig");
const main = @import("main.zig");

pub const columns = 26;
pub const rows = 21;
pub const line = 9;
const left = 4;
const first = 17;

/// Principio de la fila visible que contiene `at`.
fn rowStart(at: usize) usize {
    var i = at;
    while (i > 0 and disk.text[i - 1] != '\n') i -= 1;
    return at - (at - i) % columns;
}
/// Final de la fila: salto de línea, ancho completo o fin del texto. De 32 en 32 bytes.
fn rowEnd(start: usize) usize {
    const v: @Vector(32, u8) = disk.text[start..][0..32].*;
    const found: u32 = @bitCast(v == @as(@Vector(32, u8), @splat('\n')));
    return @min(start + @min(@ctz(found), columns), disk.len);
}
fn nextRow(start: usize) ?usize {
    const end = rowEnd(start);
    if (end == start + columns) return end;
    return if (end < disk.len) end + 1 else null;
}

var caret_row: usize = undefined;

/// Coloca la vista para que se vea el cursor. Devuelve si se ha desplazado.
fn follow() bool {
    const s = disk.session;
    const target = rowStart(s.cursor);
    var moved = false;
    if (target < s.top) {
        s.top = @intCast(target);
        moved = true;
    }
    var row = @as(usize, s.top);
    caret_row = 0;
    while (row < target) : (caret_row += 1) row = nextRow(row) orelse break;
    while (caret_row >= rows) : (caret_row -= 1) {
        s.top = @intCast(nextRow(s.top) orelse break);
        moved = true;
    }
    return moved;
}
pub fn reset() void {
    disk.session.cursor = @intCast(@min(disk.session.cursor, disk.len));
    disk.session.top = @intCast(rowStart(@min(disk.session.top, disk.session.cursor)));
    _ = follow();
}

fn damageRows(from: usize, to: usize, column: usize) void {
    const o = main.origin(.notes);
    const y = o.y + first + @as(i32, @intCast(from * line));
    main.damage(draw.rect(o.x + left - 1 + @as(i32, @intCast(column * 6)), y - 1, o.x + left + columns * 6 + 1, o.y + first + @as(i32, @intCast(to * line)) - 1));
}

/// Lleva el cursor a `to` y repinta lo justo. En una edición sin saltos, las letras de
/// antes del cursor no cambian. `lines`: pudo mover también las filas de debajo.
fn go(to: usize, lines: bool) void {
    const s = disk.session;
    const old_row = caret_row;
    const old_column = s.cursor - rowStart(s.cursor);
    s.cursor = @intCast(to);
    if (follow()) return damageRows(0, rows, 0);
    if (old_row != caret_row or lines) {
        damageRows(@min(old_row, caret_row), if (lines) rows else @max(old_row, caret_row) + 1, 0);
    } else damageRows(caret_row, caret_row + 1, @min(old_column, to - rowStart(to)));
}

pub fn insert(c: u8) void {
    const at = disk.session.cursor;
    if (disk.len == disk.capacity) return;
    // Desplaza el final un byte, de 16 en 16 desde atrás.
    var i = disk.len;
    while (i >= at + @as(usize, 16)) : (i -= 16) {
        const v: @Vector(16, u8) = disk.text[i - 16 ..][0..16].*;
        disk.text[i - 15 ..][0..16].* = v;
    }
    while (i > at) : (i -= 1) @as(*volatile u8, &disk.text[i]).* = disk.text[i - 1];
    disk.text[at] = c;
    disk.len += 1;
    go(at + 1, c == '\n' or wraps(at));
    main.changed();
}
fn wraps(at: usize) bool {
    const start = rowStart(at);
    return rowEnd(start) == start + columns;
}
fn erase(at: usize) void {
    const lost = disk.text[at];
    const lines = lost == '\n' or wraps(at);
    var i = at;
    while (i < disk.len) : (i += 16) {
        const v: @Vector(16, u8) = disk.text[i + 1 ..][0..16].*;
        disk.text[i..][0..16].* = v;
    }
    disk.len -= 1;
    go(at, lines);
    main.changed();
}

pub fn key(code: u16) void {
    const s = disk.session;
    const at = @as(usize, s.cursor);
    const start = rowStart(at);
    const to = switch (code) {
        14 => return if (at > 0) erase(at - 1), // retroceso
        111 => return if (at < disk.len) erase(at), // suprimir
        102 => start, // inicio
        107 => lastOf(start), // fin
        105 => at -| 1,
        106 => @min(at + 1, disk.len),
        103 => if (start == 0) 0 else inRow(rowStart(start - 1), at - start),
        108 => if (nextRow(start)) |n| inRow(n, at - start) else disk.len,
        else => return,
    };
    go(to, false);
}
/// Última posición que todavía pertenece a la fila.
fn lastOf(start: usize) usize {
    const end = rowEnd(start);
    return if (end == start + columns) end - 1 else end;
}
fn inRow(start: usize, column: usize) usize {
    return @min(start + column, lastOf(start));
}
pub fn click(x: i32, y: i32) void {
    var row = @as(usize, disk.session.top);
    var n = @divFloor(y - first + 1, line);
    while (n > 0) : (n -= 1) row = nextRow(row) orelse break;
    const column: usize = @intCast(@max(0, @divFloor(x - left + 3, 6)));
    go(inRow(row, column), false);
}

pub fn paint(x: i32, y: i32) void {
    var row: ?usize = disk.session.top;
    var at = y + first;
    for (0..rows) |n| {
        const start = row orelse break;
        if (at >= -@as(i32, draw.clip[3])) break;
        draw.text(x + left, at, disk.text[start..rowEnd(start)], 0xe8eef5, .panel);
        if (n == caret_row) {
            const cx = x + left - 1 + @as(i32, @intCast((disk.session.cursor - start) * 6));
            draw.fill(draw.rect(cx, at - 1, cx + 1, at + 8), .accent);
        }
        row = nextRow(start);
        at += line;
    }
}
