//! Compositor EL0: posee geometría y foco; los clientes solo entregan texto.
const std = @import("std");
const protocol = @import("protocol.zig");
const optimized = @import("gui_options").gpu_optimized;
const idle_benchmark = @import("gui_options").idle_benchmark;
const damage = @import("damage");
extern fn nano_call(u64,u64,u64,u64) i64;
var marker: u64 = 0x4e414e4f;
const W = 320;
const H = 240;
const Rect = damage.Rect;
const screen = Rect{.x=0,.y=0,.w=W,.h=H};
/// Ventana de texto: `lines` filas de `cols` columnas y, bajo la línea, el estado.
const Panel = struct {
    r:Rect, cols:u8, lines:u8, top:u8, step:u8, rule:u8,
    fn rowY(p:*const Panel,row:usize) i32 {
        return p.r.y+(if(row==p.lines) @as(i32,p.rule)+7 else @as(i32,p.top)+@as(i32,@intCast(row))*p.step);
    }
    /// Subrayado bajo la columna donde se escribirá.
    fn caret(p:*const Panel,at:u16) ?Rect {
        if(at==0) return null;
        return .{.x=p.r.x+8+@as(i32,(at-1)%p.cols)*6,.y=p.rowY((at-1)/p.cols)+8,.w=5,.h=2};
    }
};
fn panel(comptime G:type,r:Rect,top:u8,step:u8,rule:u8) Panel {
    if(G.columns*6-1>r.w-16 or top+(G.lines-1)*step+10>rule or rule+15>r.h) @compileError("el texto no cabe en su ventana");
    return .{.r=r,.cols=G.columns,.lines=G.lines,.top=top,.step=step,.rule=rule};
}
const panels = [_]Panel{
    panel(protocol.Page,.{.x=8,.y=32,.w=159,.h=198},27,11,181),
    panel(protocol.View,.{.x=177,.y=32,.w=135,.h=94},32,18,65),
    panel(protocol.View,.{.x=177,.y=136,.w=135,.h=94},32,18,65),
};
const max_cells = protocol.Page.parts*protocol.part_cells;
const titles = [_][]const u8{"EDITOR","CALC","FILES"};
const accents = [_]u32{0x41c7b1,0x91a7ff,0xe8b96c};
const Command = extern struct {x:u16,y:u16,w:u16,h:u16,color:u32,len:u8=0,scale:u8=0,skip_x:u8=0,skip_y:u8=0};
comptime {
    if (@sizeOf(Command)!=16) @compileError("draw ABI");
}
fn exit(status:u64) noreturn {
    _ = nano_call(2,status,0,0);
    unreachable;
}
const State = struct {
    text: [3][max_cells]u8 align(4) = [_][max_cells]u8{[_]u8{' '} ** max_cells} ** 3,
    carets: [3]u16 = .{0,0,0},
    alive: [3]bool = .{true,true,true},
    focus: usize = 0,
    x:i32=4,y:i32=26,dx:i64=0,dy:i64=0,
    dirty:damage.Damage=.{.rects=.{screen,undefined},.count=1},
    fn mark(s:*State,rect:Rect) void {
        const r = rect.intersect(screen) orelse return;
        s.dirty.add(r,optimized);
    }
    fn cursor(s:*const State) Rect {
        return .{.x=s.x,.y=s.y,.w=8,.h=10};
    }
    fn markTitle(s:*State,id:usize) void {
        const r=panels[id].r;
        s.mark(if(optimized) .{.x=r.x+1,.y=r.y+1,.w=r.w-2,.h=22} else r);
    }
    fn focusTo(s:*State,id:usize) void {
        if(id==s.focus or !s.alive[id]) return;
        s.markTitle(s.focus);
        s.focus=id;
        s.markTitle(id);
    }
    fn lost(s:*State,id:usize) void {
        s.alive[id]=false;
        @memset(&s.text[id],' ');
        s.text[id][0..11].*="CLIENT LOST".*;
        s.carets[id]=0;
        s.mark(panels[id].r);
    }
    /// Ventana entera de un cliente: partes en orden hasta la que no anuncia más.
    fn receive(s:*State,id:usize) void {
        const p=&panels[id];
        const cols:usize=p.cols;
        const old:[max_cells]u8 align(4)=s.text[id];
        var least:usize=0;
        while(true) {
            var m:protocol.Message=undefined;
            const got=nano_call(13,id+2,@intFromPtr(&m),@sizeOf(protocol.Message));
            if(got!=@sizeOf(protocol.Message) or !m.valid(cols,p.lines+1,least)) return s.lost(id);
            @memcpy(s.text[id][@as(usize,m.part)*protocol.part_cells..][0..protocol.part_cells],&m.text);
            if(m.more==0) {
                for(0..p.lines+1) |row| {
                    const at=row*cols;
                    const before=old[at..][0..cols];
                    const now=s.text[id][at..][0..cols];
                    if(protocol.same(@alignCast(before),@alignCast(now))) continue;
                    var r=damage.textDiff(before,now,p.r.x+8,p.rowY(row),p.r.w-16) orelse continue;
                    // Variante de control de la medición: la línea entera.
                    if(!optimized) { r.x=p.r.x+8;r.w=p.r.w-16; }
                    s.mark(r);
                }
                if(m.caret!=s.carets[id]) {
                    for([_]u16{s.carets[id],m.caret}) |at| if(p.caret(at)) |r| s.mark(r);
                }
                s.carets[id]=m.caret;
                return;
            }
            least=@as(usize,m.part)+1;
            if(!s.tell(id,0)) return;
        }
    }
    /// Tecla para un cliente, o 0 para pedirle la parte siguiente.
    fn tell(s:*State,id:usize,key:u16) bool {
        var message=key;
        const sent=nano_call(8,id+2,@intFromPtr(&message),@sizeOf(u16));
        if(sent==-32) {
            s.lost(id);
            return false;
        }
        if(sent!=@sizeOf(u16)) exit(2);
        return true;
    }
    fn sendKey(s:*State,key:u16) void {
        const id=s.focus;
        if(key!=0 and s.alive[id] and s.tell(id,key)) s.receive(id);
    }
    fn event(s:*State,kind:u16,code:u16,value:i32) void {
        if(kind==2) {
            if(code==0) s.dx=std.math.clamp(s.dx+value,-4096,4096);
            if(code==1) s.dy=std.math.clamp(s.dy+value,-4096,4096);
        } else if(kind==0 and code==0 and (s.dx!=0 or s.dy!=0)) {
            const nx:i32=@intCast(std.math.clamp(@as(i64,s.x)+s.dx,0,W-1));
            const ny:i32=@intCast(std.math.clamp(@as(i64,s.y)+s.dy,0,H-1));
            s.dx=0;s.dy=0;
            if(optimized and nx==s.x and ny==s.y) return;
            s.mark(s.cursor());
            s.x=nx;s.y=ny;
            s.mark(s.cursor());
        } else if(kind==1 and value==1) {
            if(code==272) {
                for(panels,0..) |p,id| {
                    if(p.r.intersect(.{.x=s.x,.y=s.y,.w=1,.h=1})!=null) s.focusTo(id);
                }
            } else if(code==1) {
                exit(0);
            } else if(code==15) {
                for(1..4) |delta| {
                    const id=(s.focus+delta)%3;
                    if(s.alive[id]) {
                        s.focusTo(id);
                        break;
                    }
                }
            } else s.sendKey(code);
        }
    }
};
const Painter = struct {
    dirty:Rect,
    batch:[16]Command align(16)=undefined,
    count:usize=0,
    area:u32=0,
    fn flush(p:*Painter) void {
        if(p.count==0) return;
        if(nano_call(10,@intFromPtr(&p.batch),p.count,0)!=@as(i64,@intCast(p.count))) exit(3);
        p.count=0;p.area=0;
    }
    fn box(p:*Painter,x:i32,y:i32,w:i32,h:i32,color:u32) void {
        const r=(Rect{.x=x,.y=y,.w=w,.h=h}).intersect(p.dirty) orelse return;
        // Tapa todo lo anterior: no hace falta pintarlo.
        if(std.meta.eql(r,p.dirty)) { p.count=0;p.area=0; }
        const area:u32=@intCast(r.w*r.h);
        if(p.count==16 or p.area+area>W*H*2) p.flush();
        p.batch[p.count]=.{.x=@intCast(r.x),.y=@intCast(r.y),.w=@intCast(r.w),.h=@intCast(r.h),.color=color};
        p.count+=1;p.area+=area;
    }
    /// Una orden por texto: el kernel pone los glifos (5×7, avance 6).
    fn text(p:*Painter,x:i32,y:i32,chars:[]const u8,scale:i32,color:u32,width:i32) void {
        // Casi todas las filas quedan fuera por altura: ni mirar sus letras.
        if(y>=p.dirty.y+p.dirty.h or y+7*scale<=p.dirty.y) return;
        const step=6*scale;
        // Caracteres enteros que caben, sin los espacios finales.
        const line=std.mem.trimRight(u8,chars[0..@min(chars.len,@as(usize,@intCast(@divFloor(width+scale,step))))]," ");
        if(line.len==0) return;
        const r=(Rect{.x=x,.y=y,.w=@as(i32,@intCast(line.len))*step-scale,.h=7*scale}).intersect(p.dirty) orelse return;
        const first=@divFloor(r.x-x,step);
        const last=@divFloor(r.x+r.w-x+step-1,step);
        const shown=line[@intCast(first)..@intCast(last)];
        const slots=(shown.len+15)/16;
        const area:u32=@intCast(r.w*r.h);
        if(p.count+1+slots>16 or p.area+area>W*H*2) p.flush();
        p.batch[p.count]=.{.x=@intCast(r.x),.y=@intCast(r.y),.w=@intCast(r.w),.h=@intCast(r.h),.color=color,
            .len=@intCast(shown.len),.scale=@intCast(scale),.skip_x=@intCast(r.x-x-first*step),.skip_y=@intCast(r.y-y)};
        const tail=std.mem.sliceAsBytes(p.batch[p.count+1..][0..slots]);
        @memset(tail,0);
        @memcpy(tail[0..shown.len],shown);
        p.count+=1+slots;p.area+=area;
    }
};
fn paint(s:*const State,dirty:Rect) void {
    var p=Painter{.dirty=dirty};
    p.box(0,0,W,H,0x0b1725);
    p.box(0,0,W,24,0x203248);
    p.text(8,5,"NANOOS",2,0xf3f6fa,120);
    p.text(236,8,"TAB / ESC",1,0x9caec2,80);
    for(&panels,0..) |*w,id| {
        const r=w.r;
        // Cuatro bordes y el cuerpo bajo el título: nada se pinta dos veces.
        p.box(r.x,r.y,r.w,1,0x445568);
        p.box(r.x,r.y+r.h-1,r.w,1,0x445568);
        p.box(r.x,r.y,1,r.h,0x445568);
        p.box(r.x+r.w-1,r.y,1,r.h,0x445568);
        p.box(r.x+1,r.y+23,r.w-2,r.h-24,0x152334);
        p.box(r.x+1,r.y+1,r.w-2,22,if(s.focus==id and s.alive[id]) accents[id] else 0x33465a);
        p.text(r.x+8,r.y+5,titles[id],2,if(s.focus==id and s.alive[id]) 0x102032 else 0xf3f6fa,r.w-16);
        p.box(r.x+8,r.y+w.rule,r.w-16,1,0x33465a);
        const cols:usize=w.cols;
        for(0..w.lines+1) |row|
            p.text(r.x+8,w.rowY(row),s.text[id][row*cols..][0..cols],1,if(row==w.lines) 0x9caec2 else 0xf3f6fa,r.w-16);
        if(w.caret(s.carets[id])) |c| p.box(c.x,c.y,c.w,c.h,0xffd166);
    }
    p.box(s.x,s.y,2,10,0xf3f6fa);
    p.box(s.x+2,s.y+2,2,6,0xf3f6fa);
    p.box(s.x+4,s.y+4,4,2,0xf3f6fa);
    p.flush();
}
fn render(s:*State) void {
    if(s.dirty.count==0) return;
    for(s.dirty.regions()) |r| paint(s,r);
    if(nano_call(11,0,0,0)<=0) exit(4);
    s.dirty.clear();
}
export fn _start() callconv(.c) noreturn {
    if(@as(*volatile u64,&marker).*!=0x4e414e4f) exit(1);
    var s=State{};
    for(0..3) |id| s.receive(id);
    render(&s);
    var probe_pending = idle_benchmark;
    while(true) {
        const value=nano_call(12,0,0,0);
        if(value<0) exit(5);
        // Solo imagen de benchmark: demostrar que tras dormir vuelve a
        // preemptarse EL0. Un evento inicial de calentamiento, no medido.
        if (idle_benchmark and probe_pending) {
            probe_pending = false;
            const start = nano_call(0,1,0,0);
            if (start < 0) exit(6);
            while (nano_call(0,1,0,0) - start < 3) {
                for (0..256) |_| asm volatile ("nop");
            }
        }
        const bits:u64=@bitCast(value);
        s.event(@truncate(bits>>48),@truncate(bits>>32),@bitCast(@as(u32,@truncate(bits))));
        render(&s);
    }
}
