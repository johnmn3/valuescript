# drive.py <req-file> [<ses-dir>] : THE SESSION under vs-embed --exec-load abi in a dev image; the request file's blocks
# are separated by lines '----'; each block one eval; prints "ANSWER <k> <ms> <R/E text>" per block
import sys, subprocess, os, time
IMG = os.environ.get('IMG', '/root/.cache/vs-hosts/dev-image/77077c91dd84f4df-23239ad946798279/byform.wasm')
CW = os.environ.get('CW', '/root/.cache/vs-hosts/vs-embed/9ad8883a54dcaa21.cwasm')
EMB = '/home/user/valuescript/term/hosts/c/vs-embed'
SES = sys.argv[2] if len(sys.argv) > 2 else '/tmp/claude-0/-home-user/3fe9c832-a4f7-5a9e-bc2c-14cfd3d03c19/scratchpad/ses'
os.makedirs(SES, exist_ok=True)
blocks = [b.strip('\n') for b in open(sys.argv[1], encoding='utf-8').read().split('\n----\n') if b.strip()]
p = subprocess.Popen([EMB, '--exec-load', 'abi', '--cwasm', CW, '--dir', SES + '::/', IMG, 'session', 'exec', 'lazy',
                      'session.vs'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(SES + '.err', 'w'))
i = 1
def send(op, id, body):
    b = body.encode()
    p.stdin.write(f'{op} {id} {len(b)}\n'.encode() + b); p.stdin.flush()
for k, b in enumerate(blocks, 1):
    t0 = time.time()
    send('eval', i, b); send('stat', i + 1, '')
    ans = '-'
    while True:
        l = p.stdout.readline().decode('utf-8', 'replace')
        if not l: ans = 'DIED'; break
        l = l.rstrip('\n')
        if l.startswith(f'R {i} '): ans = 'R ' + l.split(' ', 7)[-1]
        elif l.startswith(f'E {i} ') or l.startswith(f'X {i} '): ans = l
        elif l.startswith(f'S {i+1} '): break
    print(f'ANSWER {k} {int((time.time()-t0)*1000)}ms {ans}', flush=True)
    if ans == 'DIED': break
    i += 2
p.stdin.close()
try: p.wait(timeout=30)
except Exception: p.kill()
