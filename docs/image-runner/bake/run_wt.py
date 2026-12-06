import subprocess,time,statistics,sys
def t(cmd,n=5):
    xs=[]
    for _ in range(n):
        s=time.perf_counter(); subprocess.run(cmd,check=True,capture_output=True); xs.append((time.perf_counter()-s)*1e3)
    return statistics.median(xs)
def bench(label,mk):
    t0=t(mk('b0')); ts=t(mk('s')); tf=t(mk('f'))
    print(f'S4-PROXY {label}: b0 {t0:.0f} ms · sum {(ts-t0)*1e6/(1000*1048576):.2f} ns/el · fib {(tf-t0)*1e6/(40*2692537):.2f} ns/call  (medians of 5; start+compile cancelled by b0)')
bench('wasmtime cranelift (default speed)',lambda k:['wasmtime','run','/workspace/image-runner-spike/work/bake/'+k+'.wasm'])
bench('wasmtime cranelift opt-level=0',lambda k:['wasmtime','run','-O','opt-level=0','/workspace/image-runner-spike/work/bake/'+k+'.wasm'])
bench('wasmtime winch',lambda k:['wasmtime','run','-C','compiler=winch','/workspace/image-runner-spike/work/bake/'+k+'.wasm'])
