#!/usr/bin/env bash
# S4 (fuse_rows.vs, the linked arm compiled to one wasm) on each backend: compile/translate time, then the rows (n 100000, 5 runs).
R=/workspace/image-runner-spike; cd $R; W=$R/work/bake/fuse_rows.wasm; export VS_AOT_CACHE=$R/aot-cache
A=vs/src/engine/aot/out; WF=threads=y,shared-memory=y,exceptions=y,max-wasm-stack=67108864
ts() { python3 - "$@" <<'P'
import subprocess,sys,time
t=time.perf_counter(); r=subprocess.run(sys.argv[1:]); print(f"WALL {(time.perf_counter()-t):.1f} s rc={r.returncode} :: {' '.join(sys.argv[1:])[:120]}",flush=True)
P
}
hdr() { echo; echo "## S4 $1 · $(date '+%H:%M:%S ET') · load1 $(cut -d' ' -f1 /proc/loadavg) · free $(df -h /workspace | tail -1 | awk '{print $4}')"; }
ls -la $W
hdr "wasmtime Cranelift compile (whole program)"; ts wasmtime compile -W $WF -o work/bake/fr-cl.cwasm $W
hdr "wasmtime Cranelift rows"; ts wasmtime run --allow-precompiled -W $WF --dir /::/ work/bake/fr-cl.cwasm 100000 5 2>&1 | grep -E 'ROW|WALL|rror' 
hdr "wasmtime Winch compile (exceptions on, as the program needs)"; ts wasmtime compile -W $WF -C compiler=winch -o work/bake/fr-wi.cwasm $W 2>&1 | tail -2
hdr "wasmtime Cranelift opt-level=0 compile"; ts wasmtime compile -W $WF -O opt-level=0 -o work/bake/fr-c0.cwasm $W
hdr "wasmtime Cranelift opt-level=0 rows"; ts wasmtime run --allow-precompiled -W $WF --dir /::/ work/bake/fr-c0.cwasm 100000 5 2>&1 | grep -E 'ROW|WALL|rror'
hdr "vs-interp (ModI tier 0): translate"; ts $A/vs-aot --ir $W
V=$($A/vs-aot --ir $W | tail -1)
hdr "vs-interp rows"; ts $A/vs-interp --dir /::/ $V fuse_rows 100000 5 2>&1 | grep -E 'ROW|WALL|rror'
hdr "native vs-aot cold build (emit-c + cc = the vs-aot default, which is clang.wasm via cc-wasm-boot; VS_AOT_JOBS=4)"; VS_AOT_JOBS=4 ts timeout 2400 $A/vs-aot --build $W 2>&1 | tail -3
hdr "native rows"; ts $A/vs-aot --dir /::/ $W 100000 5 2>&1 | grep -E 'ROW|WALL|rror'
rm -f work/bake/fr-*.cwasm
echo S4RUN-DONE
