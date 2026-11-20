import time,sys,os
t0=time.perf_counter()
from wasmtime import Engine,Config,Module
t1=time.perf_counter()
def cfg():
    c=Config()
    for k in ("wasm_threads","shared_memory","wasm_exceptions"):
        try: setattr(c,k,True)
        except Exception: pass
    c.cranelift_opt_level="speed"; return c
mode,path=sys.argv[1],sys.argv[2]
c=cfg()
if mode=="cache": c.cache=True
e=Engine(c); t2=time.perf_counter()
if mode=="cwasm-build":
    m=Module(e,open(path,'rb').read()); open(path+'.cwasm','wb').write(m.serialize()); print('built',os.path.getsize(path+'.cwasm')); sys.exit()
if mode=="cwasm": m=Module.deserialize_file(e,path+'.cwasm')
else: m=Module(e,open(path,'rb').read())
t3=time.perf_counter()
print(f"{mode}: import {1000*(t1-t0):.1f} engine {1000*(t2-t1):.1f} module {1000*(t3-t2):.1f} ms")
