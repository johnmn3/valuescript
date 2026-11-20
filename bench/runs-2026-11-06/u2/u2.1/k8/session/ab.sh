#!/bin/bash
# ab.sh [<dev-image.wasm>] [<work-dir>] — K8 (a)'s A/B in THE SESSION (u2/tools/ses.sh over the dev image): BEFORE runs prog.req and
# lap.req on the image as it is; AFTER first loads the K8 forms of the CURRENT vs/src/vs/jit_wasm.vs and vs/src/vs/wasm/backend.vs
# (w5-rung-boxed-op? w5-rung-boxed? w5-emit-box-rung w5-emit-rung-boxed w5-emit-typed-node · d-box-rung d-rung-boxed d-emit-typed-node,
# each extracted by tools/forms.py, their image siblings declared, the backend's jw/cu aliases set — session setup only), then the same
# two request files. The image's callers reach the redefined walk through its Var (the :redef dev image; fast-loop's
# lazy-image-reach). Prints both sessions' ANSWER lines; the modules each request wrote stay in <work-dir>/{before,after}*/ses.
# No build, no mint: the after a probe pair must reproduce. THE UNI frame here is the DSL backend (VS_UNI_FRAME unset).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; VS="$(cd "$HERE/../../../../../.." && pwd)"
IMG="${1:-$VS/.work/dev/dev-image.wasm}"; W="${2:-$VS/.work/k8-ab}"; mkdir -p "$W"
SES="$VS/bench/runs-2026-11-06/u2/tools/ses.sh"; T="$HERE/../tools"; J="$VS/src/vs/jit_wasm.vs"; B="$VS/src/vs/wasm/backend.vs"
python3 -I "$T/forms.py" "$J" w5-emit-typed-node > "$W/typed-node.vs"
python3 -I "$T/forms.py" "$B" d-emit-typed-node > "$W/d-typed-node.vs"
{ echo "(in-ns 'vs.jit-wasm)"; echo
  echo "(declare w5-rung-frame? w5-rung-op w5-rung-type? w5-rung-mt wasm-intern-str emit-gap wh-fi-box-f64 w5-emit-dcall wu-fi-d1 w5-rung-s w5-emit-box-local w5-emit-rung w6-mt-host call-arg)"
  python3 -I "$T/forms.py" "$J" w5-rung-boxed-op? w5-rung-boxed? w5-emit-box-rung w5-emit-rung-boxed
  echo "(str [(w5-rung-boxed-op? 1) (w5-rung-boxed-op? 30) (w5-rung-boxed-op? 32) (w5-rung-boxed-op? 40) (w5-rung-boxed-op? 66) (w5-rung-boxed-op? 67)])"; echo
  echo "(declare $(python3 -I "$T/refs.py" "$J" "$W/typed-node.vs" w5-emit-typed-node | tr ' ' '\n' | grep -v -e '^w5-rung-boxed?$' -e '^w5-emit-rung-boxed$' | tr '\n' ' '))"
  cat "$W/typed-node.vs"; echo '(str "typed-node-ok")'; echo
  echo "(in-ns 'vs.wasm.backend)"; echo
  echo "(alias 'jw 'vs.jit-wasm)"; echo "(alias 'cu 'vs.compiler-utils)"; echo '(str "aliased")'; echo
  echo "(declare call-fi d-box-local d-emit-rung dcall-form gap! host-type rung-s)"
  python3 -I "$T/forms.py" "$B" d-box-rung d-rung-boxed; echo '(str "backend-new-ok")'; echo
  echo "(declare canon-box-form cx-mb d-emit-call-ah d-emit-do-value d-emit-field d-emit-if-value d-emit-let-value d-emit-literal d-emit-loop-value d-emit-map d-emit-mkclo d-emit-set d-emit-set-bang d-emit-symref d-emit-vector d-interned d-mmap-load d-mmap-store d-w6-emit-interop d-w6-emit-new lsym)"
  cat "$W/d-typed-node.vs"; echo '(str "backend-typed-node-ok")'; echo
} > "$W/emitter.req"
for r in prog lap; do
  echo "== BEFORE $r"; bash "$SES" "$IMG" "$HERE/$r.req" "$W/before-$r" | grep ANSWER
  cat "$W/emitter.req" "$HERE/$r.req" > "$W/after-$r.req"
  echo "== AFTER $r"; bash "$SES" "$IMG" "$W/after-$r.req" "$W/after-$r" | grep ANSWER
done
