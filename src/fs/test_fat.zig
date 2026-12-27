//! Backend disperso: no crear imagen de 4 MiB en la pila de pruebas.
const std = @import("std");
const fat = @import("fat16.zig");
const vfs = @import("fat_vfs.zig");
const t = std.testing;
const Sector = fat.Sector;
fn w16(b: []u8, off: usize, n: u16) void {
    std.mem.writeInt(u16,b[off..][0..2],n,.little);
}
fn w32(b: []u8, off: usize,n: u32) void {
    std.mem.writeInt(u32,b[off..][0..4],n,.little);
}
const Fake = struct {
    capacity: u64 = 8192,
    read_only: bool = false,
    boot: Sector = [_]u8{0} ** 512,
    first: Sector = [_]u8{0} ** 512,
    second: Sector = [_]u8{0} ** 512,
    root: Sector = [_]u8{0} ** 512,
    a: Sector = [_]u8{'a'} ** 512,
    b: Sector = [_]u8{'b'} ** 512,
    note: Sector = [_]u8{0xa5} ** 512,
    ro: Sector = [_]u8{'R'} ** 512,
    writes: usize = 0,
    flushes: usize = 0,
    fn chain(s: *Fake, c:u16, next:u16) void {
        w16(&s.first,@as(usize,c)*2,next);
        w16(&s.second,@as(usize,c)*2,next);
    }
    fn entry(s:*Fake, index:usize, name:*const [11]u8, attr:u8,c:u16,size:u32) void {
        const d=s.root[index*32..][0..32];
        @memcpy(d[0..11],name);
        d[11]=attr;
        w16(d,26,c);
        w32(d,28,size);
    }
    fn init(s:*Fake) void {
        s.boot[0]=0xeb;
        s.boot[2]=0x90;
        w16(&s.boot,11,512);
        s.boot[13]=1;
        w16(&s.boot,14,1);
        s.boot[16]=2;
        w16(&s.boot,17,64);
        w16(&s.boot,19,8192);
        s.boot[21]=0xf8;
        w16(&s.boot,22,32);
        s.boot[38]=0x29;
        s.boot[510]=0x55;
        s.boot[511]=0xaa;
        s.chain(0,0xfff8);
        s.chain(1,0xffff);
        s.chain(2,9);
        s.chain(9,0xffff);
        s.chain(7,0xffff);
        s.chain(5,0xffff);
        s.entry(0,"WELCOME TXT",0x20,2,700);
        s.entry(1,"NOTE    TXT",0x20,7,16);
        s.entry(2,"RO      TXT",1,5,8);
        s.entry(3,"EMPTY   TXT",0x20,0,0);
        @memcpy(s.note[0..16],"ORIGINAL NOTE   ");
    }
    pub fn readSector(s:*Fake,lba:u64,dest:*Sector) !void {
        if (lba>=s.capacity) return error.OutOfRange;
        dest.*=switch(lba) {
            0=>s.boot,
            1=>s.first,
            33=>s.second,
            65=>s.root,
            69=>s.a,
            76=>s.b,
            74=>s.note,
            72=>s.ro,
            else=>[_]u8{0} ** 512,
        };
    }
    pub fn writeSector(s:*Fake,lba:u64,src:*const Sector) !void {
        if (s.read_only or lba!=74) return error.AccessDenied;
        s.note=src.*;
        s.writes+=1;
    }
    pub fn flush(s:*Fake) !void {
        s.flushes+=1;
    }
};
test "BPB FAT16 y cadena fragmentada, lectura cruzando clusters y EOF" {
    var fake=Fake{};
    fake.init();
    var store=vfs.Store(Fake){.device=&fake};
    try store.mount();
    try t.expectEqual(@as(u32,8123),store.vol.geometry.clusters);
    try t.expectEqual(@as(usize,4),store.vol.count);
    try t.expectEqualStrings("welcome.txt",store.nameAt(0).?);
    try t.expect(store.nameAt(4)==null);
    var table:vfs.Table=.{};
    const fd=try store.open(&table,"/WELCOME.TXT",1);
    try t.expectEqual(@as(usize,256),(try store.peekRead(&table,fd,256)).len);
    store.commitRead(&table,fd,256);
    store.commitRead(&table,fd,200);
    const peek=try store.peekRead(&table,fd,256);
    try t.expectEqual(@as(usize,244),peek.len);
    try t.expectEqualSlices(u8,&([_]u8{'a'} ** 56),peek[0..56]);
    try t.expectEqualSlices(u8,&([_]u8{'b'} ** 188),peek[56..]);
    try t.expectEqual(@as(usize,244),(try store.peekRead(&table,fd,256)).len);
    store.commitRead(&table,fd,244);
    try t.expectEqual(@as(usize,0),(try store.peekRead(&table,fd,1)).len);
    try table.close(fd);
    const empty=try store.open(&table,"/empty.txt",1);
    try t.expectEqual(@as(usize,0),(try store.peekRead(&table,empty,1)).len);
    try t.expectEqual(@as(usize,1),table.closeAll());
}
test "escritura acotada, RMW y flush, permisos y reap" {
    var fake=Fake{};
    fake.init();
    var store=vfs.Store(Fake){.device=&fake};
    try store.mount();
    var table:vfs.Table=.{};
    try t.expectError(error.AccessDenied,store.open(&table,"/ro.txt",2));
    try t.expectError(error.AccessDenied,store.open(&table,"/welcome.txt",2));
    try t.expectError(error.AccessDenied,store.open(&table,"/note.txt",14));
    const fd=try store.open(&table,"/note.txt",3);
    const before=fake.note;
    try t.expectError(error.NoSpace,store.write(&table,fd,"TOO LONG 123456789"));
    try t.expectEqualSlices(u8,&before,&fake.note);
    try t.expectEqual(@as(usize,3),try store.write(&table,fd,"NEW"));
    try t.expectEqualSlices(u8,"NEW",fake.note[0..3]);
    try t.expectEqualSlices(u8,before[3..],fake.note[3..]);
    try t.expectEqual(@as(usize,1),fake.writes);
    try t.expectEqual(@as(usize,1),fake.flushes);
    try t.expectEqual(@as(usize,1),table.closeAll());
    fake.read_only=true;
    try t.expectError(error.AccessDenied,store.open(&table,"/note.txt",2));
    try t.expectError(error.BadFd,store.peekRead(&table,fd,1));
}
test "rechazo de geometría, firma, capacidad y FAT12" {
    var fake=Fake{};
    fake.init();
    _=try fat.Geometry.parse(&fake.boot,8192);
    try t.expectError(error.VolumeBounds,fat.Geometry.parse(&fake.boot,8191));
    fake.boot[510]=0;
    try t.expectError(error.UnsupportedBpb,fat.Geometry.parse(&fake.boot,8192));
    fake.boot[510]=0x55;
    w16(&fake.boot,19,4096);
    try t.expectError(error.NotFat16,fat.Geometry.parse(&fake.boot,8192));
}
test "espejos, ciclos, clúster cruzado y entradas no soportadas" {
    var fake=Fake{};
    fake.init();
    var volume:fat.Volume=.{};
    w16(&fake.second,4,0xffff);
    try t.expectError(error.FatMirror,volume.mount(&fake));
    try t.expectEqual(@as(usize,0),volume.count);
    fake.chain(2,2);
    try t.expectError(error.InvalidChain,volume.mount(&fake));
    fake.chain(2,9);
    w16(&fake.root,32+26,9);
    try t.expectError(error.InvalidChain,volume.mount(&fake));
    w16(&fake.root,32+26,7);
    fake.root[32+11]=0x10;
    try t.expectError(error.UnsupportedEntry,volume.mount(&fake));
    try t.expectEqual(@as(usize,0),fake.writes);
}
test "duplicados, cadena demasiado larga, archivo vacío inválido" {
    var fake=Fake{};
    fake.init();
    var volume:fat.Volume=.{};
    @memcpy(fake.root[32..43],"WELCOME TXT");
    try t.expectError(error.DuplicateName,volume.mount(&fake));
    @memcpy(fake.root[32..43],"NOTE    TXT");
    fake.chain(7,5);
    try t.expectError(error.InvalidChain,volume.mount(&fake));
    fake.chain(7,0xffff);
    w16(&fake.root,3*32+26,8);
    try t.expectError(error.EmptyCluster,volume.mount(&fake));
}
