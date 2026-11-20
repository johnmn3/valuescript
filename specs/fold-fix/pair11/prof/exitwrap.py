# exitwrap.py in.wasm out.wasm: proc_exit -> throw a new tag, caught by a new _start wrapper, so the wasmtime CLI's
# guest profiler (which writes only on a normal return) sees the run end. Profiling aid only (box, pair 11).
import re,subprocess,sys
i,o=sys.argv[1],sys.argv[2]; w=o+'.wat'
subprocess.run(['wasm2wat','--enable-all',i,'-o',w],check=True)
t=open(w).read()
pe=re.search(r'\(import "wasi_snapshot_preview1" "proc_exit" \(func \(;(\d+);\)',t).group(1)
nimp=len(re.findall(r'^  \(import [^\n]*\(func',t,re.M)); nf=len(re.findall(r'^  \(func',t,re.M)); new=nimp+nf
ntag=len(re.findall(r'^  \(tag',t,re.M)); tty=re.search(r'"proc_exit" \(func \(;\d+;\) \(type (\d+)\)',t).group(1)
st=re.search(r'\(export "_start" \(func (\d+)\)\)',t).group(1)
n0=len(re.findall(r'call %s\b'%pe,t)); t=re.sub(r'\bcall %s\b'%pe,'throw %d'%ntag,t)
wrap=f'''  (tag (;{ntag};) (type {tty}) (param i32))
  (func (;{new};)
    block (result i32)
      try_table (catch {ntag} 0)
        call {st}
      end
      return
    end
    drop)
'''
k=t.index('  (tag (;0;)') if ntag else t.index('  (export')
t=t[:k]+wrap+t[k:]
t=t.replace(f'(export "_start" (func {st}))',f'(export "_start" (func {new}))')
open(w,'w').write(t)
subprocess.run(['wat2wasm','--enable-all',w,'-o',o],check=True)
print('exitwrap: proc_exit', pe, 'calls', n0, 'tag', ntag, 'start', st, '->', new)
