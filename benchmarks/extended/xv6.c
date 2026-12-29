/* Native xv6-RISC-V user program; uptime ticks, not nanoseconds. */
#include "kernel/types.h"
#include "kernel/fcntl.h"
#include "user/user.h"
#define N 32
static volatile uint seed=1;
static volatile ushort data[256];
static char bytes[4096], reply[4096];
static void check(int ok,const char *s){if(!ok){printf("NB2 FAIL %s\n",s);exit(2);}}
static void emit(const char *s,int k,int ops,int start,int end,int proof){
    check(end>=start,"clock");
    printf("NB2 S %s %d %d %d %d\n",s,k,ops,end-start,proof);
}
static void ioall(int fd,char *p,int n,int writeop){
    while(n){int r=writeop?write(fd,p,n):read(fd,p,n);check(r>0,"io");p+=r;n-=r;}
}
static void ping(int size){
    int a[2],b[2];check(pipe(a)==0&&pipe(b)==0,"pipe");
    int p=fork();check(p>=0,"fork-pipe");
    if(!p){
        close(a[1]);close(b[0]);
        for(int k=0;k<N;k++){
            ioall(a[0],reply,size,0);
            check(memcmp(bytes,reply,size)==0,"child-data");
            ioall(b[1],reply,size,1);
        }
        exit(73);
    }
    close(a[0]);close(b[1]);
    for(int k=0;k<N;k++){
        int t=uptime();ioall(a[1],bytes,size,1);ioall(b[0],reply,size,0);int z=uptime();
        check(memcmp(bytes,reply,size)==0,"pipe-data");
        emit(size==8?"ipc-8":size==64?"ipc-64":"ipc-4096",k,1,t,z,size);
    }
    close(a[1]);close(b[0]);int status;check(wait(&status)==p&&status==73,"wait-pipe");
}
int main(void){
    printf("NB2 START xv6-v1 32 1\n");
    for(int i=0;i<4096;i++)bytes[i]=(char)(i*17+11);
    int fd=open("nb-file",O_CREATE|O_RDWR);check(fd>=0,"init-file");close(fd);
    for(int k=0;k<N;k++){
        int t=uptime();uint x=seed;
        for(int r=0;r<100;r++)for(int i=0;i<10000;i++)x=(x*13+17)&1023;
        int z=uptime();check(x==449,"cpu");emit("cpu",k,1000000,t,z,x);
        t=uptime();uint s=1;
        for(int r=0;r<127;r++){
            for(int i=0;i<256;i++)data[i]=(i+r)&1023;
            for(int i=0;i<256;i++)s=(s*3+data[i])&1023;
        }
        z=uptime();check(s==385,"mem");emit("memory",k,65024,t,z,s);
        t=uptime();int ok=0;
        for(int i=0;i<1000;i++)ok+=(getpid()>0);
        z=uptime();check(ok==1000,"getpid");emit("getpid",k,1000,t,z,ok);
        t=uptime();ok=0;
        for(int i=0;i<1000;i++)ok+=(write(1,bytes,0)==0);
        z=uptime();check(ok==1000,"write-zero");emit("write-zero",k,1000,t,z,ok);
        t=uptime();int p=fork();check(p>=0,"fork");if(!p)exit(73);
        int status;check(wait(&status)==p&&status==73,"wait");z=uptime();emit("fork-wait",k,1,t,z,73);
        t=uptime();for(int i=0;i<64;i++){fd=open("nb-file",O_RDONLY);check(fd>=0,"open");close(fd);}
        z=uptime();emit("open-close",k,64,t,z,64);
        fd=open("nb-file",O_RDWR|O_TRUNC);check(fd>=0,"file-write-open");
        t=uptime();ioall(fd,bytes,512,1);z=uptime();close(fd);emit("file-write-512",k,1,t,z,512);
        fd=open("nb-file",O_RDONLY);check(fd>=0,"file-read-open");
        t=uptime();ioall(fd,reply,512,0);z=uptime();close(fd);
        check(memcmp(bytes,reply,512)==0,"file-data");emit("file-read-512",k,1,t,z,512);
    }
    unlink("nb-file");ping(8);ping(64);ping(4096);
    printf("NB2 DONE xv6-v1\n");
    exit(0);
}
