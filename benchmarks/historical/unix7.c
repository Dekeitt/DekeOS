/* UNIX V7 (1979): mide cada servicio entre dos llamadas nice(0). El
 * simulador se para en el manejador de nice y anota las instrucciones. */
int cells[256];
char buf[512], got[512];
int p[2], q[2];

main(argc, argv)
char **argv;
{
	int k;
	if(argc > 1) exit(73);
	for(k=0;k<512;k++) buf[k] = k&127;
	for(k=0;k<6;k++) one(argv[0]);
	write(1, "V7 DONE\n", 8);
	exit(0);
}

bad(n) { write(1, "V7 FAIL\n", 8); exit(n); }

child()
{
	int st;
	if(wait(&st) < 0 || (st>>8) != 73) bad(3);
}

one(self)
char *self;
{
	register i, x, r;
	int s, fd;

	nice(0); nice(0);			/* 0 calibración */
	x = 1;
	nice(0);				/* 1 cpu */
	for(r=0;r<100;r++) for(i=0;i<10000;i++) x = (x*13+17)&1023;
	nice(0);
	if(x != 449) bad(4);
	s = 1;
	nice(0);				/* 2 memory */
	for(r=0;r<127;r++) {
		for(i=0;i<256;i++) cells[i] = (i+r)&1023;
		for(i=0;i<256;i++) s = (s*3+cells[i])&1023;
	}
	nice(0);
	if(s != 385) bad(5);
	nice(0);				/* 3 getpid */
	for(i=0;i<1000;i++) getpid();
	nice(0);
	nice(0);				/* 4 open-close */
	for(i=0;i<64;i++) { fd = open("/etc/passwd", 0); if(fd<0) bad(6); close(fd); }
	nice(0);
	fd = creat("nbfile", 0600);
	nice(0);				/* 5 file-write-512 */
	i = write(fd, buf, 512);
	nice(0);
	if(i != 512) bad(7);
	close(fd);
	fd = open("nbfile", 0);
	nice(0);				/* 6 file-read-512 */
	i = read(fd, got, 512);
	nice(0);
	if(i != 512) bad(8);
	close(fd);
	unlink("nbfile");
	for(i=0;i<512;i++) if(got[i] != buf[i]) bad(9);
	nice(0);				/* 7 fork-wait */
	if((i = fork()) == 0) exit(73);
	if(i < 0) bad(10);
	child();
	nice(0);
	nice(0);				/* 8 exec-wait */
	if((i = fork()) == 0) { execl(self, self, "c", 0); exit(74); }
	if(i < 0) bad(11);
	child();
	nice(0);
	ping(8);				/* 9 ipc-8 */
	ping(64);				/* 10 ipc-64 */
}

ping(n)
{
	register i;
	int r;
	if(pipe(p) < 0 || pipe(q) < 0) bad(12);
	if((r = fork()) == 0) {
		for(i=0;i<33;i++) {
			if(read(p[0], got, n) != n) exit(1);
			write(q[1], got, n);
		}
		exit(73);
	}
	if(r < 0) bad(13);
	write(p[1], buf, n); if(read(q[0], got, n) != n) bad(14);
	nice(0);
	for(i=0;i<32;i++) {
		write(p[1], buf, n);
		if(read(q[0], got, n) != n) bad(15);
	}
	nice(0);
	child();
	close(p[0]); close(p[1]); close(q[0]); close(q[1]);
	for(i=0;i<n;i++) if(got[i] != buf[i]) bad(16);
}
