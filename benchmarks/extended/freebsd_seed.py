"""Make NoCloud user-data for an offline FreeBSD BASIC-CLOUDINIT guest."""
import argparse
import textwrap
from pathlib import Path
def make_seed(output):
    output.mkdir(parents=True,exist_ok=True)
    source=Path(__file__).with_name("posix.c").read_text()
    if "NANOBENCH_C_EOF" in source: raise ValueError("heredoc collision")
    (output/"meta-data").write_text("instance-id: nanobench-local-v1\nlocal-hostname: nanobench\n")
    script="""exec >/dev/console 2>&1
echo 'NBGUEST READY'
uname -a | sed 's/^/NBMETA kernel /'
sysctl hw.physmem vm.stats.vm.v_free_count hw.pagesize | sed 's/^/NBMETA /'
mkdir -p /tmp/nb-services
cd /tmp/nb-services || exit 1
cat >posix.c <<'NANOBENCH_C_EOF'
"""+source+"""NANOBENCH_C_EOF
cc -std=c99 -O2 -Wall -Wextra posix.c -o bench || { echo 'NBGUEST DONE 125'; exit 125; }
/tmp/nb-services/bench
status=$?
echo "NBGUEST DONE $status"
shutdown -p now
"""
    # FreeBSD nuageinit parses user-data as YAML even if it starts with a
    # shebang. A literal runcmd block preserves shell and C heredoc lines.
    (output/"user-data").write_text("#cloud-config\nruncmd:\n  - |\n"+textwrap.indent(script,"    "))
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("output",type=Path);a=p.parse_args()
    make_seed(a.output)
if __name__=="__main__":main()
