# M1 on workerd: first answer, then per (backend, test) the request wall with reps=R minus reps=0-ish baseline (ping), in the Worker and in a DO
import subprocess, time, urllib.request, json, statistics, os
W = '/workspace/image-runner-spike/tools/node_modules/.bin/workerd'; P = 18932
def get(path):
    s = time.perf_counter(); b = urllib.request.urlopen(f'http://127.0.0.1:{P}{path}', timeout=60).read(); return (time.perf_counter() - s) * 1e3, b
t0 = time.perf_counter(); p = subprocess.Popen([W, 'serve', 'config.capnp'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while True:
    try: get('/ping'); break
    except Exception: time.sleep(0.01)
first = (time.perf_counter() - t0) * 1e3
dofirst, _ = get('/do/ping')
def hwm(): return int([l for l in open(f'/proc/{p.pid}/status') if l.startswith('VmHWM')][0].split()[1]) // 1024
base_hwm = hwm()
CALLS = {'fib': 2692537, 'sum': 1 << 20}; REPS = {'fib': 10, 'sum': 20}
print(f'M1-WD first answer {first:.0f} ms from spawn · DO first {dofirst:.1f} ms · VmHWM after start {base_hwm} MB')
for where in ['', '/do']:
    for k in ['aot', 'reg', 'clo']:
        for t in ['fib', 'sum']:
            pings = [get(where + '/ping')[0] for _ in range(5)]
            walls, inner = [], []
            for _ in range(5):
                w, b = get(f'{where}/b?k={k}&t={t}&reps={REPS[t]}'); j = json.loads(b); walls.append(w); inner.append(j['inner_ms'])
            ok = j['v'] == (832040 if t == 'fib' else 536346624)
            net = statistics.median(walls) - statistics.median(pings)
            print(f"M1-WD {'DO' if where else 'worker'} {k} {t}: {net * 1e6 / (REPS[t] * CALLS[t]):.2f} ns/{'call' if t == 'fib' else 'el'} (wall {statistics.median(walls):.1f} ms − ping {statistics.median(pings):.2f} ms, reps {REPS[t]}) · inner timer {statistics.median(inner):.1f} ms · ok {ok}")
print(f'M1-WD VmHWM end {hwm()} MB')
p.terminate(); p.wait()
