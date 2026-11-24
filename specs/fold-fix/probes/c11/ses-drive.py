#!/usr/bin/env python3
# drive THE SESSION on the :redef dev image: each request file's forms (separated by a line ";;;;") sent as one eval;
# prints every R / E / X row (and W / trace lines the session writes) with its request id
import subprocess, sys, os, hashlib
EMBED, IMG, SES, CWASM = sys.argv[1:5]
reqs = sys.argv[5:]
p = subprocess.Popen([EMBED, '--exec-load', 'abi', '--cwasm', CWASM, '--dir', SES + '::/', IMG, 'session', 'exec', 'lazy',
                      'session.vs'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(SES + '/err', 'ab'))
rid = 1
def send(op, i, payload):
    b = payload.encode()
    p.stdin.write(f'{op} {i} {len(b)}\n'.encode() + b); p.stdin.flush()
for path in reqs:
    for form in open(path).read().split('\n;;;;\n'):
        if not form.strip():
            continue
        send('eval', rid, form); send('stat', rid + 1, '')
        while True:
            l = p.stdout.readline().decode(errors='replace')
            if not l:
                print('EOF'); sys.exit(1)
            t = l.split(' ', 2)
            if t[0] in ('R', 'E', 'X') or not (len(t[0]) == 1 and t[0].isupper()):
                print(f'[{rid}] ' + l.rstrip()[:1500], flush=True)
            if t[0] == 'S' and t[1] == str(rid + 1):
                break
        rid += 2
send('quit', rid, '')
p.stdin.close(); p.wait()
