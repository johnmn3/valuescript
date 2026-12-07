import subprocess,time,statistics,os
R='/workspace/image-runner-spike'; A=R+'/vs/src/engine/aot/out'; B=R+'/work/bake/'
env=dict(os.environ,VS_AOT_CACHE=R+'/aot-cache')
def t(cmd,n=5):
    xs=[]
    for _ in range(n):
        s=time.perf_counter(); subprocess.run(cmd,check=True,capture_output=True,env=env); xs.append((time.perf_counter()-s)*1e3)
    return statistics.median(xs)
def bench(label,mk,n=5):
    t0=t(mk('b0'),n); ts=t(mk('s'),n); tf=t(mk('f'),n)
    print(f'S4-PROXY {label}: b0 {t0:.0f} ms · sum {(ts-t0)*1e6/(1000*1048576):.2f} ns/el · fib(30) {(tf-t0)*1e6/(40*2692537):.2f} ns/call  (medians of {n}; start cancelled by b0)',flush=True)
A2=A+'/cc-wasm-boot'; J=R+'/aot-cache/.toolchain/lib/wasm-1.2.0.jar'
for v,cc in (('gcc','gcc'),('clang.wasm (cc-wasm-boot, the vs-aot default)',A2)):
    d=B+'cache-'+('gcc' if cc=='gcc' else 'clang'); env.update(VS_AOT_CACHE=d,VS_AOT_ENDIVE_JAR=J,CC=cc)
    for k in ('b0','s','f'):
        t0=time.perf_counter(); subprocess.run([A+'/vs-aot','--build',B+k+'.wasm'],capture_output=True,env=env); print(f'NATIVE-BUILD {v} {k}: {(time.perf_counter()-t0)*1e3:.0f} ms (cached: emit already done by an earlier build in that cache dir)',flush=True)
    bench('native vs-aot, cc = '+v,lambda k:[A+'/vs-aot',B+k+'.wasm'])
env.update(VS_AOT_CACHE=R+'/aot-cache'); env.pop('CC',None)
vsi={k:subprocess.run([A+'/vs-aot','--ir',B+k+'.wasm'],capture_output=True,text=True,env=env).stdout.strip().splitlines()[-1] for k in ('b0','s','f')}
bench('vs-interp (ModI tier 0, no promotion)',lambda k:[A+'/vs-interp',vsi[k],k],3)
