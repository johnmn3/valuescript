#!/usr/bin/env python3
"""run.py — run one probe program under the eve-mmap host on a fresh slab directory and print its output.
usage: run.py <probe.vs> [KEY=VAL ...]     (KEY=VAL are --env settings of the program; VS_HEAP_CAPACITY defaults to 64 MiB)
Needs vs/.work/eve-mmap/vs-eve-host (vs/hosts/eve-mmap/build). Product tooling for the unit-7 attribution probes in this
directory (gp_attrib.vs, peak_regions.vs, peak_trace.vs, map_pages.vs): the numbers the work doc and commit bodies quote
re-run with `run.py gp_attrib.vs GP_N=20000` etc."""
import atexit, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.realpath(os.path.join(HERE, "..", "..", "..", ".."))
sys.path.insert(0, os.path.join(VSROOT, "test", "hosts"))
import hostlib  # noqa: E402

HOST = os.path.join(VSROOT, ".work", "eve-mmap", "vs-eve-host")


def main():
    src = os.path.abspath(sys.argv[1])
    env = {"VS_HEAP_CAPACITY": str(64 * 1048576)}
    env.update(dict(a.split("=", 1) for a in sys.argv[2:]))
    root = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, root, True)
    wasm = hostlib.compile_vs(src)
    cmd = [HOST, "--eve-root", root, "--cache-path", os.path.join(root, "slab")]
    for k, v in env.items():
        cmd += ["--env", "%s=%s" % (k, v)]
    r = subprocess.run(cmd + [wasm], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    sys.stdout.write(r.stdout.decode("utf-8", "replace"))
    sys.stderr.write(r.stderr.decode("utf-8", "replace")[-600:])
    sys.exit(r.returncode)


main()
