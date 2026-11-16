#!/usr/bin/env bash
# pair-build.sh — ONE landed pair from the composed 1BRC impl tree (/home/user/wt-collate), per vs/docs/procedure.md §3.
#
#   pair-build.sh <stage> [<stage> ...]        stages run in the order given; each stops the driver on its first failure
#   pair-build.sh all                          = preflight kernel renc mint commit link land
#   pair-build.sh status                       every stage's stamp, and whether it still verifies
#
# Stages (prices are rows of vs/toolchain/prices.tsv, quoted, never estimated):
#   preflight         tools, tree identity (the 24 composed/overlay files by sha256), installed pair = c0ed/be93 base,
#                     saves the c0ed pair files to $P/compiler (the pinned builder), saves the pristine records to
#                     $P/records.orig, reprices the STAGED tree's link/land rows from BYFORM_LEASH.          no row (seconds)
#   kernel            KERNEL_KEYSTREAM=1 kernel-rebuild in a fresh dir keyed by its inputs, wat2wasm, K1 census
#                     (ks_lowered >= 1), install kernel.wasm, runtime leg (KERNEL_KEYSTREAM=1 kernel-module-build
#                     runtime), runtime census.                                   [price:kernel-rebuild] 1236 s; runtime leg no row
#   renc              the K1 re-encode chain (collate.sh renc(), parameterised by port) for EVERY kernel port whose
#                     records the tree no longer matches: program_runtime.vs (E/A-FIX/C/D + SCAN-RUNG), boot.vs (W2b
#                     defaults), vars.vs (its roster source core_vars.vs changed). Output: $P/renc-out/<ns>.   no row
#   mint              records = records.orig + renc outputs, then mint-records --serial of the six composition-changed
#                     CORPUS files with the pinned c0ed builder; records.py check must read `stale 0 · doubled 0`.
#                     core_vars.vs is NOT minted (not a corpus file: linkstream refuses its records).
#                                                 [price:mint-file] 234.5 s is core.vs alone; [price:mint-universe] 469 s = 13 files
#   commit            local commit (detached HEAD of wt-collate; nothing pushed) of vs/src vs/test vs/scripts, pair and
#                     kernel binaries left out — byform-land reads the corpus sources from it.                 no row
#   link              install records into the tree, assert tree compiler = c0ed + collated kernel, linkstream,
#                     byform-link (KERNEL_KEYSTREAM=1 template leg).             [price:linkstream] 4 s + [price:link] 533 s
#   land              byform-land <link> <commit>; nine files non-empty (core included); banked to $P/pair; installed;
#                     kernel-provenance.json written; check-unresolved-callees.                         [price:land] 435 s
#   tests             vs test over the change's named tests (gates.manifest TEST rows). Not in `all`.         no row
#   restore-compiler  put the saved c0ed pair files back in the tree (needed before re-running renc/mint/link after land)
# Sum rows: [price:landing-kernel] 2208 s (kernel-rebuild + linkstream + link + land); the renc and mint legs come on top.
#
# Stamps: $P/stamps/<stage>.ok = "<input-hash> <output-hash>"; a stage is skipped iff both recompute to the stamp.
# A drifted or un-stamped output is redone, never trusted. Every step logs to $P/logs/<step>.log, teed with a [step]
# prefix (the progress signal); the failing command is printed on a failure.
#
# Env (one variable per number):
#   P=/home/user/build/pair  T=/home/user/wt-collate  BYFORM_LEASH=3000 (link/land guard price = BYFORM_LEASH/2, so the
#   price-guard's 2x stop == BYFORM_LEASH)  LEASH_KERNEL=2472 (2x kernel-rebuild row)  LEASH_MINT=3600  LEASH_CENSUS=3600
#   LEASH_REF_EMIT=1800  LEASH_RUNTIME=1800  LEASH_TEST=1800  CENSUS_CHUNK=16  KERNEL_WINDOW=160  DSL_EMIT_JOBS (dsl-emit's own)
#   MINT_SET="..." (default: the six files below)  RENC_PORTS="program_runtime boot vars"
set -uo pipefail
P=${P:-/home/user/build/pair}
T=${T:-/home/user/wt-collate}
V=$T/vs
K=$V/src/vs/kernel/wasm
BYFORM_LEASH=${BYFORM_LEASH:-3000}
GUARD_PRICE=$((BYFORM_LEASH/2))
LEASH_KERNEL=${LEASH_KERNEL:-2472}
LEASH_MINT=${LEASH_MINT:-3600}
LEASH_CENSUS=${LEASH_CENSUS:-3600}
LEASH_REF_EMIT=${LEASH_REF_EMIT:-1800}
LEASH_RUNTIME=${LEASH_RUNTIME:-1800}
LEASH_TEST=${LEASH_TEST:-1800}
CENSUS_CHUNK=${CENSUS_CHUNK:-16}
KERNEL_WINDOW=${KERNEL_WINDOW:-160}
MIN_FREE_K=6000000
BASE_BUILDER=c0ed2a399106c023d79f0054aa0db2006cbca14c851c45754d7086579fdb1293
BASE_CORE=46690e6e8733ca306dcbc966bfb6262c2f8ae08c3120c2c1e500e7c573515d22
BASE_KERNEL=be933774137c179ecc7adf7e2a246581e8615332fa3fa3b46019da73b3acb318
C_KERNEL=2a4912a5e198658c7ba5dc3a2df46c94aee61d07aad856c3a86e163a54373264   # Landing C's kernel: expected-value NOTE only
# the composition-changed corpus files, in records.py CORPUS_ORDER
MINT_SET=${MINT_SET:-"src/vs/macros.vs src/vs/analyzer.vs src/vs/core.vs src/vs/jit_wasm.vs src/vs/wasm/backend.vs src/vs/wasm/encode.vs"}
RENC_PORTS=${RENC_PORTS:-"program_runtime boot vars"}
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
TESTS=${TESTS:-"split_lines_contract_test bytewin_test bytewin_d_test rung_range_test clojure_string_test fold_par_test file_range_test pscr_agg_test"}
# the prepared tree, file by file (composition by the manifests' own interpreter, every ASSERT green, then the 8-file
# impl-tests overlay installed): preflight refuses any drift from it
TREE_SHA256='
fab2d8d77ef44992766aafe7f694cfa24064e8b37d42bfcd35781ecf194c1858 vs/src/vs/analyzer.vs
c4d01aa73de7f8c21d523a7ce4ab5ebf392f8203567d13241ab521d3ac500647 vs/src/vs/core.vs
13a2abe57b892aed051f5f6862a4344d1cddfb01ef63f2bf97dcbf5ef4c48782 vs/src/vs/core_vars.vs
afc6c29305ffa8105873bc2c37271ed1bd70948a5546e9ab7ec1e2b83b3408d3 vs/src/vs/jit_wasm.vs
267e3e067193322c81a891b56fa8f8fb3a96e394f3907aece3c05608c19dcc08 vs/src/vs/macros.vs
b39b73499a5bb3f5df2e269dc0a2d2b55066a21e4136a83c0b5070bb84a47105 vs/src/vs/wasm/backend.vs
802b05ac2d69aab21298c54b5c8ef38c3ed7f357465562bc26e4c90b889ea714 vs/src/vs/wasm/encode.vs
9d2c690180a7b0049c0c51e55ec0bf948acb5e3b3364f424439593cba193535d vs/src/vs/kernel/wasm/boot.vs
c2e8558a01402c888bc837525b40776d2bbee534da1f7c509f9c65363b968134 vs/src/vs/kernel/wasm/program_runtime.vs
bc1346c35b66ed24fec512e0f9a48d389a0ce6fec2734bfa7b97212f00deb9fc vs/src/vs/kernel/wasm/atom.vs
841b1c60ee39c553008377cd8cae603af692dde7425da5cf8234299de747985a vs/src/vs/kernel/wasm/eve.vs
736c990c652046ef27f625a2d9450d8abb8aa18275f8d74ed2d42db22a1b560d vs/src/vs/kernel/wasm/runtime.vs
2ad66d2a5e093f8e5ea149eed6bcbe68b9b47f8ba60df86e1f3153debe73f2e6 vs/src/vs/kernel/wasm/tally.vs
d5993cf74259f907363f43c21fe68a965d7879d831de6df2382c0ed3308e6070 vs/src/vs/kernel/wasm/thread_word.vs
9a2511db01341bbf2bc51ac42fea766c7a1b937f7b145748cb8cb4f126192927 vs/scripts/vs-wasm-leg
830cb26171ecc8d8550ea516d710d18cdee6c1766e6a223a80acd4b3c1d8f475 vs/test/vs/bytewin_test.vs
be9e6f5d942cea094908653c79a65eadd949f9d002e25176afe77b2615ebde7f vs/test/vs/bytewin_d_test.vs
f015352153aca57ea3eb5bd3c02104b4f9849dfc3df1bcf0afc44f5a0bcd2549 vs/test/vs/clojure_string_test.vs
0531b71336df39c53323057faa8c4b9d10e2b070e47c7de6eaeebee89d511ba4 vs/test/vs/fold_par_test.vs
3dd40d8c9242e2890df545d25fead5b595e8beaa26ad8aa2a3b011acea96d485 vs/test/vs/file_range_test.vs
205ef484cbb41e37c28c2823673f5dce6a42a7d7ba9d7411de6c8fe19e678ab7 vs/test/vs/pscr_agg_test.vs
781e7f5618f1cbef67f899941f2ce2f9a8e3f9d53533c71e827c5990b3c2c4e2 vs/test/vs/rung_range_test.vs
26c6ecb2c2966055f8bf5846dd36740810a8e5804bb4a56bc840a2f7a3453945 vs/test/vs/zz_e_d21a_probe.vs
4dca0fcb0e1ee7151821976e022363ea859416c03b14eab4b81f552069796db8 vs/test/vs/zz_e_d21b_probe.vs
'
export PATH=/usr/local/bin:$PATH
export VS_PROCEDURE_STALE_OK=1   # the specs branch is not main; check-procedure-current would read STALE/UNKNOWN (campaign drivers did the same)
mkdir -p "$P/logs" "$P/stamps" "$P/tmp"
export TMPDIR="$P/tmp"

say()   { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$P/logs/driver.log"; }
die()   { say "FAIL $*"; exit 1; }
sha()   { sha256sum < "$1" 2>/dev/null | cut -d' ' -f1; }
hcat()  { printf '%s\n' "$@" | sha256sum | cut -d' ' -f1; }                  # hash of strings
recagg(){ ( cd "$1" 2>/dev/null && find . -type f -print0 | sort -z | xargs -0 sha256sum 2>/dev/null | sha256sum | cut -d' ' -f1 ); }
# step <name> <leash-s> <cmd...>: run under timeout, log teed with a [name] prefix, stop on failure with the command printed
step() { local name=$1 leash=$2; shift 2
  local log="$P/logs/$name.log" s rc; s=$(date +%s)
  say "STEP $name (leash ${leash}s): $*"
  { echo "+ $*"; } > "$log"
  timeout --signal=TERM "$leash" "$@" 2>&1 | tee -a "$log" | sed -u "s/^/[$name] /"; rc=${PIPESTATUS[0]}
  say "STEP $name rc=$rc wall=$(( $(date +%s) - s ))s (log $log)"
  [ "$rc" = 0 ] || { say "FAILED COMMAND: $*"; [ "$rc" = 124 ] && say "(leash ${leash}s reached: a diagnosis to make, not a re-run)"; exit 1; }
}
stamp()     { printf '%s %s\n' "$2" "$3" > "$P/stamps/$1.ok"; }
stamp_ok()  { [ -f "$P/stamps/$1.ok" ] && [ "$(cat "$P/stamps/$1.ok")" = "$2 $3" ]; }
builder_now(){ sha "$K/valuescript.wasm"; }
need_c0ed() { [ "$(builder_now)" = "$BASE_BUILDER" ] || die "the tree's installed builder is $(builder_now | cut -c1-16), not c0ed: this stage needs c0ed installed (run: $0 restore-compiler)"; }

# ── input/output hashes per stage ─────────────────────────────────────────────────────────────────────────────────────
KPORTS='boot.vs|closures.vs|program_runtime.vs|slab_io.vs|vars.vs'
kernel_in() { ( cd "$V" && { find src/vs/kernel/wasm -maxdepth 1 -name '*.vs' | grep -v -E "/($KPORTS)\$"; ls src/vs/wasm/*.vs; } | sort | xargs sha256sum | sha256sum | cut -d' ' -f1 ) | { read -r h; hcat "$h" "$BASE_BUILDER" "KS=1" "W=$KERNEL_WINDOW"; }; }
kernel_out(){ hcat "$(sha "$K/kernel.wasm")" "$(sha "$K/runtime.wasm")"; }
port_ns()   { case "$1" in program_runtime) echo vs.kernel.wasm.program-runtime;; boot) echo vs.kernel.wasm.boot;; vars) echo vs.kernel.wasm.vars;;
              closures) echo vs.kernel.wasm.closures;; slab_io) echo vs.kernel.wasm.slab-io;; *) die "unknown port $1";; esac; }
renc_in()   { hcat "$(sha "$K/$1.vs")" "$BASE_BUILDER" "$(sha "$V/src/vs/wasm/encode.vs")" "$(sha "$V/toolchain/kernel-encode.vs")" \
                   "$(sha "$V/src/vs/core_vars.vs")" "$(sha "$V/src/vs/intern.vs")" "chunk=$CENSUS_CHUNK"; }
mint_in()   { local h="" f; for f in $MINT_SET; do h="$h $(sha "$V/$f")"; done; hcat "$h" "$BASE_BUILDER" "$(recagg "$P/records.orig")" "$(cat "$P"/stamps/renc-*.ok 2>/dev/null)"; }

# ── stages ────────────────────────────────────────────────────────────────────────────────────────────────────────────
st_preflight() {
  say "PREFLIGHT T=$T P=$P load1=$(cut -d' ' -f1 /proc/loadavg)"
  local t; for t in wasmtime wat2wasm wasm-objdump python3 node git patch timeout sha256sum; do command -v $t > /dev/null || die "tool missing: $t"; done
  say "tools: $(wasmtime --version) · wat2wasm $(wat2wasm --version) · $(python3 --version 2>&1) · node $(node --version)"
  local free_k; free_k=$(df -k "$P" | tail -1 | awk '{print $4}'); [ "${free_k:-0}" -ge $MIN_FREE_K ] || die "disk: ${free_k}K free < ${MIN_FREE_K}K"
  local bad=0 h f
  while read -r h f; do [ -z "$h" ] && continue; [ "$(sha "$T/$f")" = "$h" ] || { say "TREE-DRIFT $f want ${h:0:16} got $(sha "$T/$f" | cut -c1-16)"; bad=1; }; done <<< "$TREE_SHA256"
  [ $bad = 0 ] || die "the tree is not the prepared impl tree (see TREE-DRIFT lines)"
  say "tree: 24 prepared files match"
  if [ ! -d "$P/compiler" ]; then
    [ "$(builder_now)" = "$BASE_BUILDER" ] && [ "$(sha "$K/valuescript-core.wasm")" = "$BASE_CORE" ] || die "installed pair is not c0ed/4669 — cannot pin the compiler"
    mkdir -p "$P/compiler.tmp"; for f in $PAIR_FILES kernel.wasm runtime.wasm; do cp -a "$K/$f" "$P/compiler.tmp/" || die "save $f"; done
    mv "$P/compiler.tmp" "$P/compiler"; say "pinned compiler saved: $P/compiler (builder c0ed, core 4669, kernel be93)"
  fi
  [ "$(sha "$P/compiler/valuescript.wasm")" = "$BASE_BUILDER" ] || die "$P/compiler is not the c0ed pair"
  if [ ! -d "$P/records.orig" ]; then
    git -C "$T" diff --quiet HEAD -- vs/records && [ -z "$(git -C "$T" status --porcelain -- vs/records)" ] || die "tree vs/records differs from HEAD; refusing to save it as records.orig"
    cp -a "$V/records" "$P/records.orig.tmp" && mv "$P/records.orig.tmp" "$P/records.orig" || die "save records.orig"
    say "pristine records saved: $P/records.orig"
  fi
  grep -q -P "^link\t" "$V/toolchain/prices.tsv" && grep -q -P "^land\t" "$V/toolchain/prices.tsv" || die "prices.tsv lacks link/land rows"
  awk -F'\t' -v p="$GUARD_PRICE" 'BEGIN{OFS="\t"} $1=="link"{$2=p} $1=="land"{$2=p} {print}' "$V/toolchain/prices.tsv" > "$P/prices.tsv.new" && mv "$P/prices.tsv.new" "$V/toolchain/prices.tsv"
  grep -q -P "^link\t${GUARD_PRICE}\t" "$V/toolchain/prices.tsv" && grep -q -P "^land\t${GUARD_PRICE}\t" "$V/toolchain/prices.tsv" || die "reprice did not land"
  say "staged prices.tsv: link/land = ${GUARD_PRICE} s (guard stop = BYFORM_LEASH = ${BYFORM_LEASH} s; ledger rows 533/435 on another box) — staged tree only, never committed"
  say "PREFLIGHT green"
}

st_kernel() {
  local in; in=$(kernel_in)
  need_c0ed   # kernel-rebuild's ARTIFACT is the installed builder (its default), exactly as the campaign's step 0 ran it
  if stamp_ok kernel "$in" "$(kernel_out)"; then say "kernel: stamp verifies — skipped (kernel $(sha "$K/kernel.wasm" | cut -c1-16))"; return 0; fi
  local d="$P/krb-${in:0:12}"   # fresh rebuild dir per input set (never mixed flag settings; a re-run on the same inputs resumes)
  step kernel-rebuild "$LEASH_KERNEL" env KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR="$d" bash "$V/scripts/kernel-rebuild" "$P/kernel.wat" "$KERNEL_WINDOW"
  step kernel-assemble 300 wat2wasm --enable-threads --enable-exceptions --enable-multi-memory "$P/kernel.wat" -o "$P/kernel.wasm"
  local c; c=$(wasm-objdump -x "$P/kernel.wasm" 2>/dev/null | grep -c ks_lowered)
  say "K1 CENSUS kernel.wasm: ks_lowered mentions $c · sha $(sha "$P/kernel.wasm")"
  [ "$c" -ge 1 ] || die "rebuilt kernel is PLAINTEXT (ks_lowered 0) — does not proceed to a link"
  [ "$(sha "$P/kernel.wasm")" = "$C_KERNEL" ] && say "NOTE kernel MATCHES Landing C's 2a4912a5" || say "NOTE kernel differs from Landing C's 2a4912a5 (expected-value note, not fatal: built with c0ed as ARTIFACT, C used the A builder)"
  cp "$P/kernel.wasm" "$K/kernel.wasm"
  step runtime-leg "$LEASH_RUNTIME" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build runtime' _ "$V"
  c=$(wasm-objdump -x "$K/runtime.wasm" 2>/dev/null | grep -c ks_lowered)
  say "K1 CENSUS runtime.wasm: ks_lowered mentions $c · sha $(sha "$K/runtime.wasm")"
  [ "$c" -ge 1 ] || die "runtime.wasm is not K1"
  printf 'kernel %s\nruntime %s\nkernelLeg KERNEL_KEYSTREAM=1 dir=%s window=%s artifact=%s\ncensus kernel ks_lowered=%s\n' \
    "$(sha "$K/kernel.wasm")" "$(sha "$K/runtime.wasm")" "$d" "$KERNEL_WINDOW" "$BASE_BUILDER" "$c" > "$P/kernel-leg.txt"
  stamp kernel "$in" "$(kernel_out)"
}

renc_one() { # port stem
  local port=$1 ns; ns=$(port_ns "$port")
  local in; in=$(renc_in "$port"); local out="$P/renc-out/$ns"
  if stamp_ok "renc-$port" "$in" "$(recagg "$out")"; then say "renc $port: stamp verifies — skipped"; return 0; fi
  local w=".work/pair-$port"                          # inside vs/: kernel-census preopens vs/ as / (paths must live there)
  rm -rf "$V/$w"; mkdir -p "$V/$w"
  [ -s "$P/kernel-encode.wasm" ] && [ "$(cat "$P/kernel-encode.key" 2>/dev/null)" = "$(hcat "$BASE_BUILDER" "$(sha "$V/toolchain/kernel-encode.vs")" "$(sha "$V/src/vs/wasm/encode.vs")")" ] || {
    step renc-compile-encode 900 bash -c 'cd "$1" && vs/bin/vs compile vs/toolchain/kernel-encode.vs -o "$2"' _ "$T" "$P/kernel-encode.wasm"
    hcat "$BASE_BUILDER" "$(sha "$V/toolchain/kernel-encode.vs")" "$(sha "$V/src/vs/wasm/encode.vs")" > "$P/kernel-encode.key"; }
  cp "$P/kernel-encode.wasm" "$V/$w/kernel-encode.wasm"
  step "renc-census-$port" "$LEASH_CENSUS" bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=$2 bash toolchain/kernel-census "src/vs/kernel/wasm/$3.vs" k1 "$4/kernel-encode.wasm" "$4/plan"' _ "$V" "$CENSUS_CHUNK" "$port" "$w"
  grep -a -q "refused 0 · failed 0" "$P/logs/renc-census-$port.log" || die "renc-census-$port did not read 'refused 0 · failed 0': $(tail -1 "$P/logs/renc-census-$port.log")"
  step "renc-ref-emit-$port" "$LEASH_REF_EMIT" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/$3.vs" "$2/ref.wat" "$2/emitw"' _ "$V" "$w" "$port"
  step "renc-ref-wasm-$port" 300 bash -c 'cd "$1" && wat2wasm --enable-threads --enable-exceptions --enable-multi-memory "$2/ref.wat" -o "$2/ref.wasm"' _ "$V" "$w"
  step "renc-parity-$port" 600 bash -c 'cd "$1" && python3 -I toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$V" "$w"
  rm -rf "$P/renc-tmp-$port"
  step "renc-records-$port" 600 python3 "$V/toolchain/kernel-records" "$K/$port.vs" "$ns" "$V/$w/plan" "$V/$w/plan/encode.out" "$BASE_BUILDER" "$P/renc-tmp-$port"
  [ -d "$P/renc-tmp-$port/$ns" ] || die "renc-records-$port wrote no $ns records"
  mkdir -p "$P/renc-out"; rm -rf "$out"; mv "$P/renc-tmp-$port/$ns" "$out"; rm -rf "$P/renc-tmp-$port"
  [ "$port" = vars ] && { grep -q "roster-source src/vs/core_vars.vs sha256:$(sha "$V/src/vs/core_vars.vs")" "$out/module-form/record" || die "vars roster-source does not name the composed core_vars.vs"; }
  stamp "renc-$port" "$in" "$(recagg "$out")"
}
st_renc() { need_c0ed; local p; for p in $RENC_PORTS; do renc_one "$p"; done; }

st_mint() {
  need_c0ed
  local p; for p in $RENC_PORTS; do [ -f "$P/stamps/renc-$p.ok" ] && stamp_ok "renc-$p" "$(renc_in "$p")" "$(recagg "$P/renc-out/$(port_ns "$p")")" || die "renc $p not done/verified — run: $0 renc"; done
  local in; in=$(mint_in)
  if stamp_ok mint "$in" "$(recagg "$P/records")"; then say "mint: stamp verifies — skipped (records $P/records)"; return 0; fi
  rm -rf "$P/records.tmp"; cp -a "${MINT_SEED:-$P/records.orig}" "$P/records.tmp" || die "copy the mint seed ${MINT_SEED:-$P/records.orig}"   # MINT_SEED: a records tree an earlier mint of this driver wrote (the lineage builder: mint only the changed files over it)
  for p in $RENC_PORTS; do local ns; ns=$(port_ns "$p"); rm -rf "$P/records.tmp/$ns"; cp -a "$P/renc-out/$ns" "$P/records.tmp/$ns"; done
  local specs="" f; for f in $MINT_SET; do specs="$specs $f=$f"; done
  mkdir -p "$P/mint-work"
  # shellcheck disable=SC2086
  step mint "$LEASH_MINT" bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial '"$specs" _ "$V" "$P/mint-work" "$P/records.tmp"
  step records-check 300 python3 "$V/toolchain/records.py" check "$P/records.tmp"
  grep -a -q "stale 0 · doubled 0" "$P/logs/records-check.log" || die "records check did not read 'stale 0 · doubled 0': $(grep -a 'RECORDS-CHECK:' "$P/logs/records-check.log" | cut -c1-200)"
  rm -rf "$P/records"; mv "$P/records.tmp" "$P/records"
  stamp mint "$in" "$(recagg "$P/records")"
}

st_portmerge() {  # install a re-encoded port's records into the minted tree after a mint that ran beside the re-encode
  local p ns; for p in $RENC_PORTS; do ns=$(port_ns "$p")
    stamp_ok "renc-$p" "$(renc_in "$p")" "$(recagg "$P/renc-out/$ns")" || die "renc $p stamp does not verify against this tree"
    rm -rf "$P/records/$ns"; cp -a "$P/renc-out/$ns" "$P/records/$ns" || die "install $ns records"; done
  step records-check2 300 python3 "$V/toolchain/records.py" check "$P/records"
  grep -a -q "stale 0 · doubled 0" "$P/logs/records-check2.log" || die "records check after the port merge: $(grep -a 'RECORDS-CHECK:' "$P/logs/records-check2.log" | cut -c1-200)"
  stamp mint "$(mint_in)" "$(recagg "$P/records")"; say "portmerge: $RENC_PORTS installed, records check stale 0, mint re-stamped"
}
st_commit() {
  cd "$T" || die "cd $T"
  if [ -f "$P/stamps/commit.ok" ] && git diff --quiet "$(cut -d' ' -f2 "$P/stamps/commit.ok")" -- vs/src vs/test vs/scripts \
     && [ -z "$(git status --porcelain --untracked-files=all -- vs/src vs/test vs/scripts | grep -v -E "kernel/wasm/($(echo $PAIR_FILES | tr ' ' '|')|kernel.wasm|runtime.wasm)\$")" ]; then
    say "commit: $(cut -d' ' -f2 "$P/stamps/commit.ok") still equals the working sources — skipped"; return 0; fi
  git add -A -- vs/src vs/test vs/scripts
  local f; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "vs/src/vs/kernel/wasm/$f" 2>/dev/null; done
  git diff --cached --quiet && die "nothing to commit (sources already at HEAD?)"
  git -c user.name=pair-build -c user.email=pair-build@local commit -q -m "pair-build: composed 1BRC impl tree (A+AFIX+B+C+D+E+F + impl-tests overlay) — local, not pushed" || die "git commit failed"
  local c; c=$(git rev-parse HEAD); say "commit: source commit $c (detached HEAD in $T; nothing pushed)"
  stamp commit "sources" "$c"
}
commit_id() { cut -d' ' -f2 "$P/stamps/commit.ok" 2>/dev/null; }

st_link() {
  need_c0ed
  [ -f "$P/stamps/mint.ok" ] && stamp_ok mint "$(mint_in)" "$(recagg "$P/records")" || die "mint not done/verified — run: $0 mint"
  [ -f "$P/stamps/kernel.ok" ] && stamp_ok kernel "$(kernel_in)" "$(kernel_out)" || die "kernel leg not done/verified — run: $0 kernel"
  local c; c=$(commit_id); [ -n "$c" ] || die "no source commit — run: $0 commit"
  local in; in=$(hcat "$(recagg "$P/records")" "$(kernel_out)" "$BASE_BUILDER" "$c" "KS=1")
  if stamp_ok link "$in" "$(sha "$P/link/byform.wasm")"; then say "link: stamp verifies — skipped (byform.wasm $(sha "$P/link/byform.wasm" | cut -c1-16))"; return 0; fi
  # the records the link and its template read are the tree's own
  rm -rf "$V/records"; cp -a "$P/records" "$V/records" || die "install records"
  say "link compiler: builder $(builder_now | cut -c1-16) (must be c0ed) · kernel $(sha "$K/kernel.wasm" | cut -c1-16) (the collated one) · runtime $(sha "$K/runtime.wasm" | cut -c1-16)"
  rm -rf "$P/stream" "$P/link"
  step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$P/stream"
  step byform-link "$BYFORM_LEASH" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$P/link" "$P/stream"
  [ -s "$P/link/byform.wasm" ] || die "byform-link wrote no byform.wasm"
  stamp link "$in" "$(sha "$P/link/byform.wasm")"
}

st_land() {
  local c; c=$(commit_id); [ -n "$c" ] || die "no source commit"
  [ -f "$P/stamps/link.ok" ] && [ "$(cut -d' ' -f2 "$P/stamps/link.ok")" = "$(sha "$P/link/byform.wasm")" ] || die "link not done/verified — run: $0 link"
  local in; in=$(hcat "$(sha "$P/link/byform.wasm")" "$c")
  if stamp_ok land "$in" "$(hcat "$(sha "$P/pair/valuescript.wasm")" "$(sha "$P/pair/valuescript-core.wasm")")"; then
    say "land: stamp verifies — skipped (pair $P/pair)"; else
    local lrc=0
    ( step byform-land "$BYFORM_LEASH" bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$P/link" "$c" ) || lrc=$?
    grep -aE 'SPEED-GATE: ' "$P/logs/byform-land.log" | tail -1 > "$P/land-speed-gate.txt"
    if [ $lrc != 0 ]; then
      # collate.sh's rule for a staged measurement pair: a land stopped by its speed gate ALONE wrote all nine files
      grep -aq "THE SPEED GATE rc=" "$P/logs/byform-land.log" || die "byform-land failed before its speed gate (rc=$lrc)"
      say "LAND STOPPED AT ITS SPEED GATE — recorded, pair taken for measurement in the staged tree: $(cat "$P/land-speed-gate.txt")"
    fi
    local L="$P/link/land" f
    for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed file missing or EMPTY: $L/$f (half-pair signature)"; done
    rm -rf "$P/pair.tmp"; mkdir -p "$P/pair.tmp"; for f in $PAIR_FILES; do cp -a "$L/$f" "$P/pair.tmp/"; done
    cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$P/pair.tmp/"; rm -rf "$P/pair"; mv "$P/pair.tmp" "$P/pair"
    stamp land "$in" "$(hcat "$(sha "$P/pair/valuescript.wasm")" "$(sha "$P/pair/valuescript-core.wasm")")"
  fi
  local f; for f in $PAIR_FILES; do cp -a "$P/pair/$f" "$K/"; done
  python3 - "$K/kernel-provenance.json" "$P/kernel-leg.txt" <<'PY' || die "kernel-provenance.json"
import json, sys
kv = dict(l.rstrip('\n').split(' ', 1) for l in open(sys.argv[2]) if ' ' in l)
json.dump({"kernelLeg": {"KERNEL_KEYSTREAM": 1, "evidence": kv.get("kernelLeg", "")},
           "templateLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "byform-link run with KERNEL_KEYSTREAM=1 (pair-build.sh link)"},
           "census": {"ks_lowered": True, "mode": "K1", "evidence": kv.get("census", "")},
           "runtimeLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "kernel-module-build runtime, KERNEL_KEYSTREAM=1 · runtime " + kv.get("runtime", "")},
           "kernel": {"sha256": kv.get("kernel", "")}}, open(sys.argv[1], "w"))
PY
  say "PAIR LANDED: builder $(sha "$P/pair/valuescript.wasm") · core $(sha "$P/pair/valuescript-core.wasm") · kernel $(sha "$P/pair/kernel.wasm") (banked $P/pair, installed in $K)"
  ( cd "$T" && bash vs/scripts/check-unresolved-callees ) > "$P/logs/check-unresolved.log" 2>&1; local rc=$?
  say "check-unresolved-callees rc=$rc: $(grep -a 'UNRESOLVED-CALLEES' "$P/logs/check-unresolved.log" | tail -1 | cut -c1-200)"
  [ $rc = 0 ] || { say "CHECK RED (pair is banked; settle vs/.unresolved-callees per procedure §3 — log $P/logs/check-unresolved.log)"; exit 3; }
}

st_tests() {
  [ "$(builder_now)" = "$(sha "$P/pair/valuescript.wasm" 2>/dev/null)" ] || die "the landed pair is not installed — run: $0 land"
  local t rc=0; for t in $TESTS; do
    ( cd "$T" && VS_TEST_TIMEOUT=900 timeout "$LEASH_TEST" vs/bin/vs test "$t" ) > "$P/logs/test-$t.log" 2>&1 || rc=1
    say "test $t rc=$? :: $(tail -1 "$P/logs/test-$t.log" | cut -c1-160)"; done
  return $rc
}

st_restore_compiler() {
  local f; for f in $PAIR_FILES; do cp -a "$P/compiler/$f" "$K/" || die "restore $f"; done
  say "restored c0ed pair files into $K (kernel.wasm/runtime.wasm left as they are: $(sha "$K/kernel.wasm" | cut -c1-16))"
}

st_status() {
  local s; for s in "$P"/stamps/*.ok; do [ -f "$s" ] && echo "$(basename "$s" .ok): $(cut -c1-16 "$s" | head -1) … $(cut -d' ' -f2 "$s" | cut -c1-16)"; done
  echo "installed builder $(builder_now | cut -c1-16) · kernel $(sha "$K/kernel.wasm" | cut -c1-16) · runtime $(sha "$K/runtime.wasm" | cut -c1-16)"
}

[ $# -ge 1 ] || { sed -n '2,40p' "$0"; exit 2; }
for s in "$@"; do
  case "$s" in
    all) st_preflight; st_kernel; st_renc; st_mint; st_commit; st_link; st_land ;;
    preflight) st_preflight ;; kernel) st_preflight; st_kernel ;; renc) st_preflight; st_renc ;; mint) st_preflight; st_mint ;;
    commit) st_commit ;; link) st_preflight; st_link ;; land) st_land ;; tests) st_tests ;;
    portmerge) st_portmerge ;;
    restore-compiler) st_restore_compiler ;; status) st_status ;;
    *) echo "unknown stage: $s"; exit 2 ;;
  esac
done
say "DONE: $*"
