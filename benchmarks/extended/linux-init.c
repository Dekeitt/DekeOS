/* PID 1 for the disposable kernel+initramfs profile, not a Linux distribution. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <unistd.h>
int main(void){
    setvbuf(stdout,NULL,_IONBF,0);
    (void)mount("proc","/proc","proc",0,NULL);
    struct utsname u;
    if(!uname(&u))printf("NBMETA kernel %s %s\n",u.release,u.machine);
    FILE *f=fopen("/proc/meminfo","r");char buf[256];
    if(f){while(fgets(buf,sizeof(buf),f)){if(!strncmp(buf,"MemTotal:",9)||!strncmp(buf,"MemAvailable:",13))printf("NBMETA %s",buf);}fclose(f);}
    puts("NBGUEST READY");
    int status=127,p=fork();
    if(p==0){
        if(chdir("/tmp"))_exit(125);
        execl("/bench","/bench",(char*)0);_exit(126);
    }
    if(p>0){int w; if(waitpid(p,&w,0)==p&&WIFEXITED(w))status=WEXITSTATUS(w);}
    printf("NBGUEST DONE %d\n",status);
    sync(); reboot(RB_POWER_OFF);
    for(;;)pause();
}
