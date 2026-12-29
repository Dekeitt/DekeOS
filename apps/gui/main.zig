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
const panels = [_]Rect{
    .{.x=8,.y=32,.w=180,.h=100},
    .{.x=196,.y=32,.w=116,.h=100},
    .{.x=8,.y=140,.w=304,.h=92},
};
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
/// Subrayado bajo la columna donde se escribirá.
fn caretRect(id:usize,caret:u32) ?Rect {
    if(caret==0) return null;
    const row:i32=@intCast((caret-1)/protocol.max_cols);
    const column:i32=@intCast((caret-1)%protocol.max_cols);
    return .{.x=panels[id].x+8+column*6,.y=panels[id].y+40+row*18,.w=5,.h=2};
}
const State = struct {
    views: [3]protocol.View = [_]protocol.View{.{}} ** 3,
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
        const r=panels[id];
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
        s.views[id]=.{};
        s.views[id].set(0,"CLIENT LOST");
        s.mark(panels[id]);
    }
    fn receive(s:*State,id:usize) void {
        var v=protocol.View{};
        const got=nano_call(13,id+2,@intFromPtr(&v),@sizeOf(protocol.View));
        if(got==-32) {
            s.lost(id);
            return;
        }
        if(got!=@sizeOf(protocol.View) or !v.valid()) {
            s.lost(id);
            return;
        }
        if(!std.mem.eql(u8,std.mem.asBytes(&v),std.mem.asBytes(&s.views[id]))) {
            if(optimized) {
                const panel=panels[id];
                for(s.views[id].text,v.text,0..) |old,new,row| {
                    const y=panel.y+32+@as(i32,@intCast(row))*(if(row==2) @as(i32,20) else 18);
                    if(damage.textDiff(&old,&new,panel.x+8,y,panel.w-16)) |r| s.mark(r);
                }
                if(v.caret!=s.views[id].caret) {
                    for([_]u32{s.views[id].caret,v.caret}) |caret| if(caretRect(id,caret)) |r| s.mark(r);
                }
            } else s.mark(panels[id]);
            s.views[id]=v;
        }
    }
    fn sendKey(s:*State,key:u16) void {
        const id=s.focus;
        if(!s.alive[id]) return;
        var key_message=key;
        const sent=nano_call(8,id+2,@intFromPtr(&key_message),@sizeOf(u16));
        if(sent==-32) {
            s.lost(id);
            return;
        }
        if(sent!=@sizeOf(u16)) exit(2);
        s.receive(id);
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
                for(panels,0..) |r,id| {
                    if(r.intersect(.{.x=s.x,.y=s.y,.w=1,.h=1})!=null) s.focusTo(id);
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
    for(panels,0..) |r,id| {
        // Cuatro bordes y el cuerpo bajo el título: nada se pinta dos veces.
        p.box(r.x,r.y,r.w,1,0x445568);
        p.box(r.x,r.y+r.h-1,r.w,1,0x445568);
        p.box(r.x,r.y,1,r.h,0x445568);
        p.box(r.x+r.w-1,r.y,1,r.h,0x445568);
        p.box(r.x+1,r.y+23,r.w-2,r.h-24,0x152334);
        p.box(r.x+1,r.y+1,r.w-2,22,if(s.focus==id and s.alive[id]) accents[id] else 0x33465a);
        p.text(r.x+8,r.y+5,titles[id],2,if(s.focus==id and s.alive[id]) 0x102032 else 0xf3f6fa,r.w-16);
        p.box(r.x+8,r.y+65,r.w-16,1,0x33465a);
        for(s.views[id].text,0..) |row,index| {
            p.text(r.x+8,r.y+32+@as(i32,@intCast(index)) * (if(index==2) @as(i32,20) else 18),&row,1,if(index==2) 0x9caec2 else 0xf3f6fa,r.w-16);
        }
        if(caretRect(id,s.views[id].caret)) |c| p.box(c.x,c.y,c.w,c.h,0xffd166);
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
