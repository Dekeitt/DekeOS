//! Daño gráfico acotado: dos rectángulos disjuntos, sin heap ni framebuffer adicional.
//! Entradas recortadas previamente al área visible (320×240 en el compositor).
const std = @import("std");
pub const Rect = struct {
    x: i32, y: i32, w: i32, h: i32,
    pub fn intersect(a: Rect, b: Rect) ?Rect {
        const x = @max(a.x,b.x);
        const y = @max(a.y,b.y);
        const w = @min(a.x+a.w,b.x+b.w)-x;
        const h = @min(a.y+a.h,b.y+b.h)-y;
        return if(w>0 and h>0) .{.x=x,.y=y,.w=w,.h=h} else null;
    }
    pub fn unite(a: Rect,b: Rect) Rect {
        const x = @min(a.x,b.x);
        const y = @min(a.y,b.y);
        return .{.x=x,.y=y,.w=@max(a.x+a.w,b.x+b.w)-x,.h=@max(a.y+a.h,b.y+b.h)-y};
    }
    pub fn area(r: Rect) i32 { return r.w*r.h; }
    fn contains(a: Rect,b: Rect) bool {
        return b.x>=a.x and b.y>=a.y and b.x+b.w<=a.x+a.w and b.y+b.h<=a.y+a.h;
    }
};
// 1 KiB de píxeles extra como heurística, no como modelo de tiempo de GPU.
// La superposición se fusiona siempre para no transferir un píxel dos veces.
const merge_pixels: i32 = 256;
fn cost(a: Rect,b: Rect) i32 {
    if(a.intersect(b)!=null) return -1;
    return a.unite(b).area()-a.area()-b.area();
}
pub const Damage = struct {
    rects: [2]Rect = undefined,
    count: usize = 0,
    pub fn clear(d:*Damage) void { d.count=0; }
    pub fn regions(d:*const Damage) []const Rect { return d.rects[0..d.count]; }
    pub fn bounds(d:*const Damage) ?Rect {
        return switch(d.count) { 0=>null,1=>d.rects[0],2=>d.rects[0].unite(d.rects[1]),else=>unreachable };
    }
    fn coalesce(d:*Damage) void {
        if(d.count==2 and cost(d.rects[0],d.rects[1])<=merge_pixels) {
            d.rects[0]=d.rects[0].unite(d.rects[1]);
            d.count=1;
        }
    }
    pub fn add(d:*Damage,r:Rect,split:bool) void {
        if(r.w<=0 or r.h<=0) return;
        // Caso habitual: el fondo ya marcó toda la zona y el resto cae dentro.
        // Unir un rectángulo contenido no cambiaría ninguna región.
        for(d.regions()) |old| if(old.contains(r)) return;
        if(d.count==0) { d.rects[0]=r; d.count=1; return; }
        if(!split) { d.rects[0]=d.bounds().?.unite(r);d.count=1;return; }
        if(d.count==1) {
            d.rects[1]=r;d.count=2;d.coalesce();return;
        }
        // Tres pares posibles; mantener las dos regiones de menor área extra.
        const ab=cost(d.rects[0],d.rects[1]);
        const ar=cost(d.rects[0],r);
        const br=cost(d.rects[1],r);
        if(ar<=ab and ar<=br) d.rects[0]=d.rects[0].unite(r)
        else if(br<=ab) d.rects[1]=d.rects[1].unite(r)
        else { d.rects[0]=d.rects[0].unite(d.rects[1]);d.rects[1]=r; }
        d.coalesce();
    }
};

/// Intervalo de glifos de una fila monoespaciada que realmente cambia.
/// El último carácter visible es el último glifo de 5 px que cabe.
pub fn textDiff(old:[]const u8,new:[]const u8,x:i32,y:i32,width:i32) ?Rect {
    if(width<5) return null;
    const n=@min(old.len,new.len,@as(usize,@intCast(@divTrunc(width-5,6)+1)));
    var first:usize=n;
    var last:usize=0;
    for(0..n) |i| if(old[i]!=new[i]) { first=@min(first,i);last=i; };
    if(first==n) return null;
    return .{.x=x+@as(i32,@intCast(first))*6,.y=y,.w=@as(i32,@intCast(last-first))*6+5,.h=7};
}

test "dos daños lejanos, zona cercana, unión de referencia" {
    const t=std.testing;
    const a=Rect{.x=1,.y=1,.w=8,.h=10};
    const b=Rect{.x=280,.y=200,.w=8,.h=10};
    var d=Damage{};
    d.add(a,true);d.add(b,true);
    try t.expectEqual(@as(usize,2),d.count);
    try t.expectEqual(a.unite(b),d.bounds().?);
    d.add(.{.x=3,.y=2,.w=8,.h=10},true);
    try t.expectEqual(@as(usize,2),d.count);
    try t.expect(d.rects[0].intersect(d.rects[1])==null);
    d.clear(); d.add(a,false);d.add(b,false);
    try t.expectEqual(@as(usize,1),d.count);
    try t.expectEqual(a.unite(b),d.bounds().?);
}
test "cobertura y disjunción tras saturar dos regiones" {
    const t=std.testing;
    var d=Damage{};
    var expected: ?Rect=null;
    const rects=[_]Rect{.{.x=1,.y=1,.w=3,.h=4},.{.x=100,.y=8,.w=5,.h=8},.{.x=230,.y=100,.w=7,.h=8},.{.x=3,.y=3,.w=200,.h=100},.{.x=310,.y=220,.w=10,.h=20}};
    for(rects,0..) |r,i| {
        d.add(r,true);
        expected=if(expected) |old| old.unite(r) else r;
        try t.expectEqual(expected.?,d.bounds().?);
        try t.expect(d.count<=2);
        if(d.count==2) try t.expect(d.rects[0].intersect(d.rects[1])==null);
        for(rects[0..i+1]) |prior| {
            var covered:i32=0;
            for(d.regions()) |region| if(region.intersect(prior)) |hit| { covered+=hit.area(); };
            try t.expectEqual(prior.area(),covered);
        }
    }
}
test "rectángulo ya contenido: mismo resultado que fusionarlo" {
    const t=std.testing;
    var d=Damage{};
    d.add(.{.x=0,.y=0,.w=40,.h=40},true);
    d.add(.{.x=200,.y=100,.w=40,.h=40},true);
    const before=d;
    for([_]Rect{.{.x=0,.y=0,.w=40,.h=40},.{.x=39,.y=39,.w=1,.h=1},.{.x=210,.y=110,.w=30,.h=30}}) |r| {
        d.add(r,true);
        try t.expectEqual(before,d);
    }
    d.add(.{.x=239,.y=139,.w=2,.h=1},true); // sobresale un píxel
    try t.expectEqual(Rect{.x=200,.y=100,.w=41,.h=40},d.rects[1]);
}
test "intervalo visible de texto, espacios, cambio fuera de recorte" {
    const t=std.testing;
    try t.expectEqual(Rect{.x=16,.y=9,.w=5,.h=7},textDiff("ABC","AXC",10,9,20).?);
    try t.expectEqual(Rect{.x=10,.y=9,.w=17,.h=7},textDiff("ABC","XBY",10,9,20).?);
    try t.expect(textDiff("ABC","ABX",0,0,10)==null);
    try t.expectEqual(Rect{.x=0,.y=0,.w=5,.h=7},textDiff("A"," ",0,0,5).?);
    try t.expect(textDiff("ABC","ABC",0,0,100)==null);
}
