#!/usr/bin/env bash
# JIT bake-off, every leg in sequence under one heavy.lock hold; each leg prints load1 at its start.  Logs: logs/bake-all.log
R=/workspace/image-runner-spike; cd $R
leg() { echo; echo "## LEG $1 · $(date '+%H:%M:%S ET') · load1 $(cut -d' ' -f1 /proc/loadavg) · foreign wasmtime $(pgrep -c wasmtime) · free $(df -h /workspace | tail -1 | awk '{print $4}')"; shift; "$@" 2>&1 | grep -v '^WARNING' ; }
CP=work/bake/classes:aot-cache/.toolchain/modi-038537a002e3dae3:aot-cache/.toolchain/lib/wasm-1.2.0.jar
leg "e endive-jit 3212 records" env EJ_MAIN=vs.spike.bake-endive sh work/ejf.sh $R/work/ex-core-u1 $R/work/core.manifest
leg "tier0 ModI" java -Xss64m -Xmx3g -XX:+UseSerialGC -cp $CP spike.modc.BakeEmit modi work/ex-core-u1 work/core.manifest
leg "ModC (wasm->C only)" java -Xss64m -Xmx3g -XX:+UseSerialGC -cp $CP spike.modc.BakeEmit modc work/ex-core-u1 work/core.manifest
leg "ModI again" java -Xss64m -Xmx3g -XX:+UseSerialGC -cp $CP spike.modc.BakeEmit modi work/ex-core-u1 work/core.manifest
leg "c cranelift CLI 1 job (opt speed, exceptions on)" python3 work/bake/wt_bake.py work/ex-core-u1 work/core.manifest cranelift all 1
leg "c cranelift CLI 4 jobs" python3 work/bake/wt_bake.py work/ex-core-u1 work/core.manifest cranelift all 4
leg "c cranelift opt-level=0 CLI 1 job" python3 work/bake/wt_bake.py work/ex-core-u1 work/core.manifest cranelift-O0 all 1 -O opt-level=0
export WFLAGS=threads=y,shared-memory=y
leg "d winch CLI 1 job (exceptions off: winch refuses the feature)" python3 work/bake/wt_bake.py work/ex-core-u1 work/core.manifest winch all 1 -C compiler=winch
leg "d winch CLI 4 jobs" python3 work/bake/wt_bake.py work/ex-core-u1 work/core.manifest winch all 4 -C compiler=winch
leg "c cranelift CLI 1 job, exceptions off (same flags as winch)" python3 work/bake/wt_bake.py work/ex-core-u1 work/core.manifest cranelift-noexc all 1
unset WFLAGS
leg "a gcc -O2 1 job" python3 work/bake/cc_bake.py gcc O2 1 28
leg "a gcc -O0 1 job" python3 work/bake/cc_bake.py gcc O0 1 28
leg "a gcc -O2 4 jobs" python3 work/bake/cc_bake.py gcc O2 4 28
leg "b clang.wasm -O2 1 job" python3 work/bake/cc_bake.py clangwasm O2 1 28
leg "b clang.wasm -O0 1 job" python3 work/bake/cc_bake.py clangwasm O0 1 28
leg "b clang.wasm -O2 4 jobs" python3 work/bake/cc_bake.py clangwasm O2 4 28
leg "S4 wasmtime" python3 work/bake/run_wt.py
leg "S4 native + vs-interp" python3 work/bake/s4.py
leg "S4 endive jit" env EJ_MAIN=vs.spike.bake-endive sh work/ejf.sh bench jit $R/work/bake/b0.wasm,$R/work/bake/s.wasm,$R/work/bake/f.wasm
echo; echo BAKE-ALL-DONE $(date '+%H:%M:%S ET')
