//! Editor: texto seguido en memoria, sin índice de líneas ni copia de la pantalla.
const std = @import("std");
const disk = @import("disk.zig");
const draw = @import("draw.zig");
const main = @import("main.zig");

/// Medidas de la ventana, o de la pantalla entera: 24 filas de 10 píxeles la llenan justa.
const Layout = struct { columns: usize, rows: usize, line: i32, first: i32 };
var columns: usize = undefined;
var rows: usize = undefined;
var line: i32 = undefined;
var first: i32 = undefined;
const left = 4;

pub fn arrange() void {
    const l: Layout = if (main.full()) .{ .columns = 52, .rows = 24, .line = 10, .first = 1 } else .{ .columns = 26, .rows = 21, .line = 9, .first = 17 };
    columns = l.columns;
    rows = l.rows;
    line = l.line;
    first = l.first;
    reset();
}

/// Saltos de línea en 16 bytes: cuatro bits a uno por cada letra que lo sea.
inline fn breaks(at: usize) u64 {
    const Bytes = @Vector(16, u8);
    const v: Bytes = disk.text[at..][0..16].*;
    const found: @Vector(8, u16) = @bitCast(@select(u8, v == @as(Bytes, @splat('\n')), @as(Bytes, @splat(255)), @as(Bytes, @splat(0))));
    return @bitCast(@as(@Vector(8, u8), @truncate(found >> @splat(4))));
}
/// Principio de la fila visible que contiene `at`. Busca hacia atrás el salto anterior de
/// 16 en 16 bytes: así un párrafo de 4 KiB son 256 pasos y no 4.096.
fn rowStart(at: usize) usize {
    var block = at & ~@as(usize, 15);
    var found = breaks(block) & ((@as(u64, 1) << @truncate(at % 16 * 4)) - 1);
    while (found == 0) {
        if (block == 0) return at - at % columns;
        block -= 16;
        found = breaks(block);
    }
    return at - (at - (block + 16 - @clz(found) / 4)) % columns;
}
/// Final de la fila: salto de línea, ancho completo o fin del texto.
fn rowEnd(start: usize) usize {
    var n: usize = 0;
    while (n < columns) : (n += 16) {
        const found = breaks(start + n);
        if (found != 0) {
            n += @ctz(found) / 4;
            break;
        }
    }
    return @min(start + @min(n, columns), disk.len);
}
fn nextRow(start: usize) ?usize {
    const end = rowEnd(start);
    if (end == start + columns) return end;
    return if (end < disk.len) end + 1 else null;
}

var caret_row: usize = undefined;

/// Coloca la vista para que se vea el cursor. Devuelve cuántas filas se ha desplazado
/// (hacia abajo, positivo), o `far` si ha saltado más de una hacia arriba.
const far = 99;
fn follow() i32 {
    const s = disk.session;
    const target = rowStart(s.cursor);
    var moved: i32 = 0;
    if (target < s.top) {
        moved = if (nextRow(target) == @as(usize, s.top)) -1 else far;
        s.top = @intCast(target);
    }
    var row = @as(usize, s.top);
    caret_row = 0;
    while (row < target) : (caret_row += 1) row = nextRow(row) orelse break;
    while (caret_row >= rows) : (caret_row -= 1) {
        s.top = @intCast(nextRow(s.top) orelse break);
        moved += 1;
    }
    return moved;
}
pub fn reset() void {
    disk.session.cursor = @intCast(@min(disk.session.cursor, disk.len));
    disk.session.top = @intCast(rowStart(@min(disk.session.top, disk.session.cursor)));
    _ = follow();
}

fn damageRows(from: usize, to: usize, column: usize) void {
    damageText(from, to, column, columns);
}
fn damageText(from: usize, to: usize, column: usize, last: usize) void {
    const o = main.origin(.notes);
    const x = o.x + left - 1;
    const y = o.y + first - 1;
    main.damage(draw.rect(x + @as(i32, @intCast(column * 6)), y + @as(i32, @intCast(from)) * line, x + 1 + @as(i32, @intCast(last * 6)), y + @as(i32, @intCast(to)) * line));
}

/// Lleva el cursor a `to` y repinta lo justo. En una edición sin saltos, las letras de
/// antes del cursor no cambian. `lines`: pudo mover también las filas de debajo.
fn go(to: usize, lines: bool) void {
    const s = disk.session;
    const old_row = caret_row;
    const old_column = s.cursor - rowStart(s.cursor);
    s.cursor = @intCast(to);
    const moved = follow();
    if (moved != 0) {
        // A pantalla completa se mueve la vista y solo se dibuja lo que entra.
        if (!main.full() or (moved != 1 and moved != -1)) return damageRows(0, rows, 0);
        main.pan(moved * line);
        // Una tecla mueve el cursor una fila como mucho: la suya de antes sigue a la vista.
        const row: usize = @intCast(@as(i32, @intCast(old_row)) - moved);
        if (lines) return damageRows(@min(row, caret_row), rows, 0);
        damageText(row, row + 1, old_column, old_column); // el cursor viejo
        return damageRows(caret_row, caret_row + 1, 0);
    }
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

pub inline fn key(code: u16) void {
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
