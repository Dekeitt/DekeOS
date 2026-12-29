/* K&R C; all intermediate values fit a signed 16-bit int. */
int cells[256];

main()
{
    int r,i,x,s;
    write(1,"HIST BEGIN CPU\n",15);
    x=1;
    for(r=0;r<100;r++)
        for(i=0;i<10000;i++)
            x=(x*13+17)&1023;
    result("HIST CPU ",x);
    write(1,"HIST BEGIN MEM\n",15);
    s=1;
    for(r=0;r<127;r++) {
        for(i=0;i<256;i++)
            cells[i]=(i+r)&1023;
        for(i=0;i<256;i++)
            s=(s*3+cells[i])&1023;
    }
    result("HIST MEM ",s);
    exit(0);
}

result(label,value)
char *label;
int value;
{
    char digits[4];
    digits[0]='0'+value/100;
    digits[1]='0'+(value/10)%10;
    digits[2]='0'+value%10;
    digits[3]='\n';
    write(1,label,9);
    write(1,digits,4);
}
