#!/usr/bin/env python3
# rss.py <cmd...>: run cmd, sample the process tree's summed VmRSS every 50 ms, print PEAK-RSS-MB on stderr at exit
import subprocess, sys, time, os
p = subprocess.Popen(sys.argv[1:])
def tree(pid):
    out = [pid]
    try:
        for c in open('/proc/%d/task/%d/children' % (pid, pid)).read().split(): out += tree(int(c))
    except Exception: pass
    return out
peak = 0
while p.poll() is None:
    tot = 0
    for q in tree(p.pid):
        try:
            for l in open('/proc/%d/status' % q):
                if l.startswith('VmRSS:'): tot += int(l.split()[1])
        except Exception: pass
    peak = max(peak, tot); time.sleep(0.05)
sys.stderr.write('PEAK-RSS-MB %.1f\n' % (peak / 1024.0)); sys.exit(p.returncode)
