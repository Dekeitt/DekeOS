/* NanoBench services v1: guest-side POSIX workload. No network, root or SDK required. */
#define _POSIX_C_SOURCE 200809L
#define _DEFAULT_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define N 32
#define FAIR_N 3
static volatile unsigned seed = 1;
static volatile uint16_t cells[256];
static volatile uint64_t sink;
static char scratch[] = "./nb-services-XXXXXX";
static unsigned char pattern[4096], verify[4096];

static void fail(const char *what) { perror(what); exit(2); }
static void check(int ok, const char *what) {
    if (!ok) { fprintf(stderr, "NB2 FAIL %s\n", what); exit(2); }
}
static uint64_t now(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) fail("clock_gettime");
    return (uint64_t)t.tv_sec*1000000000u+(uint64_t)t.tv_nsec;
}
static void emit(const char *name,int i,unsigned ops,uint64_t ns,unsigned proof) {
    printf("NB2 S %s %d %u %" PRIu64 " %u\n",name,i,ops,ns,proof);
}
static void skip(const char *name,const char *reason) {
    printf("NB2 NA %s %s\n",name,reason);
}
static void ioall(int fd, void *ptr, size_t n, int writing) {
    unsigned char *p=ptr;
    while(n) {
        ssize_t got=writing?write(fd,p,n):read(fd,p,n);
        if(got<0 && errno==EINTR) continue;
        if(got<=0) fail(writing?"write":"read");
        p+=got; n-=(size_t)got;
    }
}
static void closefd(int fd) { if(close(fd)) fail("close"); }
static void waitcode(pid_t child,int code) {
    int status; pid_t w;
    do { w=waitpid(child,&status,0); } while(w<0 && errno==EINTR);
    check(w==child && WIFEXITED(status) && WEXITSTATUS(status)==code,"child-status");
}
static pid_t childfork(void) {
    pid_t p=fork();
    if(p<0) fail("fork");
    return p;
}
static void makepipe(int p[2]) { if(pipe(p)) fail("pipe"); }
static void simple(void) {
    for(int k=0;k<N;k++) {
        uint64_t t=now(), z=now();
        emit("clock",k,1,z-t,1);
        t=now();
        unsigned x=seed;
        for(unsigned r=0;r<100;r++) for(unsigned i=0;i<10000;i++)
            x=(x*13+17)&1023;
        z=now(); check(x==449,"cpu"); emit("cpu",k,1000000,z-t,x);
        t=now();
        unsigned s=1;
        for(unsigned r=0;r<127;r++) {
            for(unsigned i=0;i<256;i++) cells[i]=(i+r)&1023;
            for(unsigned i=0;i<256;i++) s=(s*3+cells[i])&1023;
        }
        z=now(); check(s==385,"mem"); emit("memory",k,65024,z-t,s);
        unsigned passed=0;
        t=now();
        for(unsigned i=0;i<1000;i++) passed+=(getpid()>0);
        z=now(); check(passed==1000,"getpid"); emit("getpid",k,1000,z-t,passed);
        t=now(); passed=0;
        for(unsigned i=0;i<1000;i++) passed+=(write(STDOUT_FILENO,pattern,0)==0);
        z=now(); check(passed==1000,"write-zero"); emit("write-zero",k,1000,z-t,passed);
        t=now(); passed=0;
        for(unsigned i=0;i<1000;i++) passed+=(sched_yield()==0);
        z=now(); check(passed==1000,"yield"); emit("yield",k,1000,z-t,passed);
    }
}
static void allocbench(void) {
    for(int k=0;k<N;k++) {
        void *a[64]; unsigned passed=0; uint64_t t=now();
        for(unsigned i=0;i<64;i++) {
            a[i]=malloc(64+(i%4)*128);
            check(a[i]!=NULL,"malloc");
            *(volatile unsigned char*)a[i]=(unsigned char)i;
        }
        for(unsigned i=0;i<64;i++){
            passed+=(*(volatile unsigned char*)a[i]==i); free(a[i]);
        }
        uint64_t z=now(); check(passed==64,"allocation-data");
        emit("alloc-free-touch",k,64,z-t,passed);
        for(unsigned i=0;i<64;i++) { a[i]=malloc(128+(i%4)*128); check(a[i]!=NULL,"fragment-setup"); }
        for(unsigned i=0;i<64;i+=2) free(a[i]);
        t=now();
        for(unsigned i=0;i<64;i+=2) { a[i]=malloc(256); check(a[i]!=NULL,"fragment-alloc"); *(volatile char *)a[i]=42; }
        z=now();
        passed=0;
        for(unsigned i=0;i<64;i++){ if(!(i%2))passed+=(*(volatile char*)a[i]==42); free(a[i]); }
        check(passed==32,"fragment-data"); emit("alloc-after-holes",k,32,z-t,passed);
    }
}
static void files(void) {
    int fd=mkstemp(scratch);
    if(fd<0) fail("mkstemp");
    for(size_t i=0;i<sizeof(pattern);i++) pattern[i]=(unsigned char)(i*17u+11u);
    closefd(fd);
    for(int k=0;k<N;k++) {
        uint64_t t=now();
        for(unsigned i=0;i<64;i++) { fd=open(scratch,O_RDONLY); if(fd<0)fail("open"); closefd(fd); }
        uint64_t z=now(); emit("open-close",k,64,z-t,64);
        char name[sizeof(scratch)+9];
        snprintf(name,sizeof(name),"%s.create",scratch);
        t=now(); fd=open(name,O_CREAT|O_EXCL|O_RDWR,0600);
        if(fd<0) fail("create");
        closefd(fd); if(unlink(name))fail("unlink");
        z=now(); emit("create-delete",k,1,z-t,1);
        for(unsigned size=512;size<=4096;size*=8) {
            char key[32]; fd=open(scratch,O_RDWR|O_TRUNC); if(fd<0)fail("file-open");
            t=now(); ioall(fd,pattern,size,1); z=now();
            snprintf(key,sizeof(key),"file-write-%u",size);
            emit(key,k,1,z-t,size);
            t=now(); int f=fsync(fd); z=now();
            snprintf(key,sizeof(key),"file-fsync-%u",size);
            check(f==0,"fsync"); emit(key,k,1,z-t,size);
            check(lseek(fd,0,SEEK_SET)==0,"seek");
            t=now(); ioall(fd,verify,size,0); z=now();
            snprintf(key,sizeof(key),"file-read-%u",size);
            check(memcmp(pattern,verify,size)==0,"file-data"); emit(key,k,1,z-t,size);
            closefd(fd);
        }
    }
    if(unlink(scratch))fail("unlink scratch");
}
static void processes(const char *self) {
    for(int k=0;k<N;k++) {
        uint64_t t=now(); pid_t p=childfork();
        if(p==0) _exit(73);
        waitcode(p,73); uint64_t z=now(); emit("fork-wait",k,1,z-t,73);
        t=now(); p=childfork();
        if(p==0) { execl(self,self,"--child",(char*)0); _exit(74); }
        waitcode(p,73); z=now(); emit("exec-wait",k,1,z-t,73);
    }
}
static void faults(void) {
    int fd=open("/dev/zero",O_RDONLY);
    if(fd<0) { skip("fault-isolation","no-dev-zero"); return; }
    long page=sysconf(_SC_PAGESIZE);
    if(page<=0) { closefd(fd); skip("fault-isolation","no-page-size"); return; }
    void *p=mmap(NULL,(size_t)page,PROT_NONE,MAP_PRIVATE,fd,0);
    closefd(fd);
    if(p==MAP_FAILED) { skip("fault-isolation","no-prot-none-map"); return; }
    struct rlimit limit={0,0};
    if(setrlimit(RLIMIT_CORE,&limit))fail("core-limit");
    for(int k=0;k<N;k++) {
        uint64_t t=now(); pid_t child=childfork();
        if(child==0) { sink=*(volatile unsigned char*)p; _exit(75); }
        int status; check(waitpid(child,&status,0)==child,"fault-wait");
        uint64_t z=now();
        check(WIFSIGNALED(status)&&(WTERMSIG(status)==SIGSEGV||WTERMSIG(status)==SIGBUS),"fault-not-isolated");
        emit("fault-isolation",k,1,z-t,1);
    }
    if(munmap(p,(size_t)page))fail("munmap");
}
static void worker(void) {
    volatile uint32_t v=1;
    for(;;) v=v*1664525u+1013904223u;
}
static void ping(unsigned size,int load) {
    int a[2],b[2]; makepipe(a); makepipe(b);
    pid_t busy[3];
    for(int i=0;i<(load?3:0);i++) if((busy[i]=childfork())==0) worker();
    pid_t p=childfork();
    if(p==0) {
        closefd(a[1]);closefd(b[0]);
        for(int k=0;k<N;k++) {
            ioall(a[0],verify,size,0);
            uint64_t wake=now();
            check(memcmp(pattern,verify,size)==0,"pipe-child-data");
            ioall(b[1],&wake,sizeof(wake),1);
            ioall(b[1],verify,size,1);
        }
        _exit(73);
    }
    closefd(a[0]);closefd(b[1]);
    for(int k=0;k<N;k++) {
        uint64_t t=now(),wake;
        ioall(a[1],pattern,size,1); ioall(b[0],&wake,sizeof(wake),0); ioall(b[0],verify,size,0);
        uint64_t z=now();
        check(t<=wake&&wake<=z&&memcmp(pattern,verify,size)==0,"pipe-proof");
        char key[32]; snprintf(key,sizeof(key),"ipc-%u%s",size,load?"-load":"");
        emit(key,k,1,z-t,size);
        if(size==64) emit(load?"wake-load":"wake-idle",k,1,wake-t,size);
    }
    closefd(a[1]); closefd(b[0]); waitcode(p,73);
    for(int i=0;i<(load?3:0);i++) {
        check(kill(busy[i],SIGTERM)==0,"kill-load");
        int status; check(waitpid(busy[i],&status,0)==busy[i]&&WIFSIGNALED(status),"load-exit");
    }
}
static void fairness(unsigned workers,int round) {
    int gates[8][2],results[2];
    makepipe(results);
    for(unsigned i=0;i<workers;i++) makepipe(gates[i]);
    pid_t children[8];
    for(unsigned i=0;i<workers;i++) {
        if((children[i]=childfork())==0) {
            int id=(int)i;
            closefd(results[0]);
            for(unsigned j=0;j<workers;j++){closefd(gates[j][1]); if(i!=j)closefd(gates[j][0]);}
            uint64_t deadline; ioall(gates[i][0],&deadline,sizeof(deadline),0);
            uint64_t count=0,x=1;
            while(now()<deadline) { for(unsigned j=0;j<256;j++)x=x*1664525u+1013904223u; count+=256; }
            sink=x;
            uint64_t record[2]={(uint64_t)id,count};
            ioall(results[1],record,sizeof(record),1); _exit(73);
        }
    }
    closefd(results[1]);
    uint64_t start=now(),deadline=start+200000000u,counts[8]={0};
    unsigned mask=0;
    for(unsigned i=0;i<workers;i++){closefd(gates[i][0]);ioall(gates[i][1],&deadline,sizeof(deadline),1);closefd(gates[i][1]);}
    for(unsigned i=0;i<workers;i++){
        uint64_t record[2]; ioall(results[0],record,sizeof(record),0);
        check(record[0]<workers&&!(mask&(1u<<record[0])),"fairness-child");
        mask|=1u<<record[0]; counts[record[0]]=record[1];
    }
    closefd(results[0]);
    for(unsigned i=0;i<workers;i++)waitcode(children[i],73);
    printf("NB2 F %u %d 200000000",workers,round);
    for(unsigned i=0;i<workers;i++)printf(" %" PRIu64,counts[i]);
    puts("");
}
static void idle(void) {
    for(int k=0;k<N;k++) {
        struct rusage a,b;
        check(getrusage(RUSAGE_SELF,&a)==0,"rusage");
        uint64_t t=now();
        struct timespec req={0,20000000},rem;
        while(nanosleep(&req,&rem)) { if(errno!=EINTR)fail("nanosleep"); req=rem; }
        uint64_t z=now(); check(getrusage(RUSAGE_SELF,&b)==0,"rusage");
        uint64_t ua=(uint64_t)a.ru_utime.tv_sec*1000000u+a.ru_utime.tv_usec+(uint64_t)a.ru_stime.tv_sec*1000000u+a.ru_stime.tv_usec;
        uint64_t ub=(uint64_t)b.ru_utime.tv_sec*1000000u+b.ru_utime.tv_usec+(uint64_t)b.ru_stime.tv_sec*1000000u+b.ru_stime.tv_usec;
        check(ub>=ua,"idle-cpu-clock");
        emit("idle-process-cpu",k,1,(ub-ua)*1000u,1);
        emit("idle-sleep-wall",k,1,z-t,1);
    }
}
int main(int argc,char **argv) {
    if(argc==2 && !strcmp(argv[1],"--child"))return 73;
    setvbuf(stdout,NULL,_IONBF,0);
    struct timespec res; if(clock_getres(CLOCK_MONOTONIC,&res))fail("clock_getres");
    printf("NB2 START posix-v1 %d %" PRIu64 "\n",N,(uint64_t)res.tv_sec*1000000000u+res.tv_nsec);
    simple(); allocbench(); files(); processes(argv[0]); faults();
    ping(8,0); ping(64,0); ping(4096,0); ping(64,1);
    for(unsigned n=1;n<=8;n*=2)for(int k=0;k<FAIR_N;k++)fairness(n,k);
    idle();
    puts("NB2 DONE posix-v1");
    return 0;
}
