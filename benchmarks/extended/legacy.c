/* ANSI C89 / 16-bit compatible. Run only on a disposable working disk.
   For CP/M or AmigaOS SDKs. Output is proof, not a timed guest report. */
#include <stdio.h>
#include <stdlib.h>
static volatile unsigned seed=1;
static volatile unsigned short cells[256];
static unsigned char bytes[512], got[512];
int main(void){
    unsigned i,r,x,s;
    FILE *f;
    puts("NBLEG START legacy-v1");
    x=seed;
    for(r=0;r<100;r++)for(i=0;i<10000;i++)x=(x*13+17)&1023;
    printf("NBLEG CPU %u\n",x);
    s=1;
    for(r=0;r<127;r++){
        for(i=0;i<256;i++)cells[i]=(i+r)&1023;
        for(i=0;i<256;i++)s=(s*3+cells[i])&1023;
    }
    printf("NBLEG MEM %u\n",s);
    if(x!=449||s!=385)return 2;
    f=fopen("NBBENCH.DAT","rb");
    if(f){fclose(f);puts("NBLEG FAIL file-exists");return 2;}
    for(i=0;i<512;i++)bytes[i]=(unsigned char)(i*17u+11u);
    f=fopen("NBBENCH.DAT","wb");
    if(!f)return 2;
    if(fwrite(bytes,1,512,f)!=512||fclose(f))return 2;
    f=fopen("NBBENCH.DAT","rb");
    if(!f)return 2;
    if(fread(got,1,512,f)!=512||fclose(f))return 2;
    for(i=0;i<512;i++)if(bytes[i]!=got[i])return 2;
    if(remove("NBBENCH.DAT"))return 2;
    puts("NBLEG FILE 512");
    puts("NBLEG DONE legacy-v1");
    return 0;
}
