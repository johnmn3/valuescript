#!/usr/bin/env bash
# vs/test/alloc/static-checks.sh — binary/source-level structural assertions for
# the allocator gaps. Each check asserts the FIXED end state. Covers the plan's
# paired structural assertions:
#   P4 alloc_page_for_thread callers, P6 release_page_ownership callers,
#   P5 free_block_off owner read, P3 alloc_block signature / thread-id export,
#   P7 bitmap_alloc_in_page body, M1 rq_push callers + rq_drain export,
#   NF-4 scan_pages_for_free owner filter, NF-5 read_page_owner atomicity.
#
# Probe-mechanics repair (2026-10-16, fix wave D — assertions unchanged):
# the original probes measured the toolchain, not the kernel:
#  - `printf | grep -q` under `set -o pipefail`: grep -q exits on first
#    match, printf dies with SIGPIPE (141), pipefail fails the pipeline
#    -> false "export missing" verdicts on multi-MB output. All probes
#    now grep temp files, never pipes.
#  - Call sites were counted with " call $i$" (end-of-line anchor), but
#    wabt renders call sites as `call 49 <alloc_page_for_thread>` —
#    the anchor never matches, so every function read "zero callers".
#  - Function bodies were extracted with awk ranges ending at the
#    first blank line, which over-ran into later functions. Bodies are
#    now delimited by the `func[N] <name>:` headers themselves.
#  - P5 hardcoded "global 19" for PHV2_OWNER; the linked kernel's
#    global indices shift as modules are added (it is global 23 in the
#    2026-10-16 kernel). The index is now resolved from the binary:
#    the immutable i32 global initialised to 44 that read_page_owner's
#    body loads. free_block_off is a wrapper over
#    free_block_off_dispatch in current sources, so the owner read is
#    accepted in either body.
set -uo pipefail
export PATH="/home/john/.local/bin:$PATH"
HERE="$(cd "$(dirname "$0")" && pwd)"
KERN="$HERE/../../src/vs/kernel/wasm/kernel.wasm"
ALLOC_VS="$HERE/../../src/vs/kernel/wasm/alloc.vs"
WASMDUMP="${WASMDUMP:-wasm-objdump}"
fail=0
ok()   { echo "ok - $*"; }
no()   { echo "not ok - $*"; fail=1; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
DIS="$WORK/dis.txt"; EXP="$WORK/exports.txt"
"$WASMDUMP" -d "$KERN" >"$DIS" 2>/dev/null || { no "disassembly of kernel.wasm failed"; echo "# STATIC: FAIL"; exit 1; }
"$WASMDUMP" -x "$KERN" >"$EXP" 2>/dev/null || { no "section dump of kernel.wasm failed"; echo "# STATIC: FAIL"; exit 1; }

idx_of() { grep -m1 -o "func\[[0-9]*\] <$1>" "$DIS" | grep -o '[0-9]*' || true; }
# body_of <func-index> <outfile>: the function's disassembly lines,
# from its `func[N] <name>:` header to the next function's header.
body_of() {
  awk -v idx="$1" '
    /func\[[0-9]+\] </ && !/\|/ {
      if (inbody) exit
      if ($0 ~ "func\\[" idx "\\] <") inbody=1
    }
    inbody { print }
  ' "$DIS" >"$2"
}
# internal callers of a function (call sites outside its own body)
callers_of() {
  local name="$1" i total self
  i="$(idx_of "$name")"
  [ -n "$i" ] || { echo 0; return; }
  body_of "$i" "$WORK/body.txt"
  total="$(grep -cE " call $i( |\$)" "$DIS")"
  self="$(grep -cE " call $i( |\$)" "$WORK/body.txt")"
  echo $((total - self))
}
expect_callers() { # expect_callers <name> <why>
  local n; n="$(callers_of "$1")"
  if [ "$n" -ge 1 ]; then ok "$1 has $n internal caller(s)";
  else no "$1 has zero internal callers (dead code) — $2"; fi
}
expect_export() { # expect_export <name> <why>
  if grep -q -- "-> \"$1\"" "$EXP"; then ok "export $1 exists";
  else no "export $1 missing — $2"; fi
}

echo "# --- paired API probes ---"
expect_callers alloc_page_for_thread "P4: no live path passes a nonzero owner to page_init"
expect_callers release_page_ownership "P6: worker exit never releases pages"
expect_callers rq_push "M1: return queue unwired, no drain routine"

echo "# --- paired export probes ---"
expect_export rq_drain "M1: pushed return-queue entries are never drained"
expect_export alloc_set_current_thread_id "P3: no thread-id input reaches the allocator"

echo "# --- paired structural probes ---"
# P5: free_block_off must consult PHV2_OWNER before freeing. Resolve
# the owner global's index from the binary (see header): an immutable
# i32 global initialised to 44 (the PHV2_OWNER header offset) that
# read_page_owner's body loads.
rpo_idx="$(idx_of read_page_owner)"
owner_global=""
if [ -n "$rpo_idx" ]; then
  body_of "$rpo_idx" "$WORK/rpo.txt"
  for g in $(grep -oE 'global\.get [0-9]+' "$WORK/rpo.txt" | grep -oE '[0-9]+' | sort -u); do
    if grep -qE "global\[$g\] i32 mutable=0 - init i32=44" "$EXP"; then owner_global="$g"; fi
  done
fi
fbo_idx="$(idx_of free_block_off)"
fbo_disp_idx="$(idx_of free_block_off_dispatch)"
p5_found=0
if [ -n "$owner_global" ]; then
  for i in $fbo_idx $fbo_disp_idx; do
    [ -n "$i" ] || continue
    body_of "$i" "$WORK/fbo.txt"
    if grep -qE "global\.get $owner_global( |\$)" "$WORK/fbo.txt"; then p5_found=1; fi
  done
fi
if [ "$p5_found" -eq 1 ]; then
  ok "free_block_off reads PHV2_OWNER (global $owner_global)"
else
  no "free_block_off never reads PHV2_OWNER — P5: every free pays atomic RMW, owner could clear with a plain store"
fi
# P3: thread identity must reach the alloc path. The design (§4.3 step 1)
# uses a per-instance allocator thread-id global + the
# alloc_set_current_thread_id export (the vec_set_current_thread_id
# pattern) — not a signature change — so probe that alloc_block consults
# it. (The export's existence is probed above.)
awk '/\(wasm\/defn alloc_block \[class_idx\]/,/\(wasm\/defn alloc_page_for_thread/' "$ALLOC_VS" >"$WORK/alloc_body.txt"
if grep -q "alloc_current_thread_id" "$WORK/alloc_body.txt"; then
  ok "alloc_block consults the allocator thread id (thread identity reaches the alloc path)"
else
  no "alloc_block never consults thread identity — P3: no thread-id input reaches the allocator"
fi
# P7/NF-1: bitmap_alloc_in_page must have the promised owner-only
# (no atomics) body — assert the compiled body contains no atomic op
# at all (resolved by name; private callees are unnamed in the dump).
bip_idx="$(idx_of bitmap_alloc_in_page)"
bip_bad=1
if [ -n "$bip_idx" ]; then
  body_of "$bip_idx" "$WORK/bip.txt"
  if ! grep -q "atomic\." "$WORK/bip.txt"; then bip_bad=0; fi
fi
if [ "$bip_bad" -eq 0 ]; then
  ok "bitmap_alloc_in_page is atomic-free (owner-only, no atomics)"
else
  no "bitmap_alloc_in_page still uses atomics — P7/NF-1: the 'owner-only (no atomics)' contract is false"
fi
# ...and at source level it must not delegate to the atomic bitmap_alloc.
awk '/\(wasm\/defn bitmap_alloc_in_page/,/\(wasm\/defn bitmap_free_in_page \[page/' "$ALLOC_VS" >"$WORK/bip_src.txt"
if grep -q "(bitmap_alloc page)" "$WORK/bip_src.txt"; then
  no "bitmap_alloc_in_page is literally (bitmap_alloc page) — P7/NF-1"
else
  ok "bitmap_alloc_in_page has its own owner-only body (does not delegate)"
fi
# NF-4: scan_pages_for_free must filter by owner (source-level: its defn body).
awk '/\(wasm\/defn- scan_pages_for_free/,/\(wasm\/defn alloc_census/' "$ALLOC_VS" >"$WORK/scan_body.txt"
if grep -q "OWNER" "$WORK/scan_body.txt"; then
  ok "scan_pages_for_free filters by page owner"
else
  no "scan_pages_for_free reads no owner field (takes any class-matching page) — NF-4: becomes a correctness bug the moment any nonzero owner exists"
fi
# NF-5: read_page_owner must use an atomic load (its contract is concurrent orphan detection).
if [ -n "$rpo_idx" ] && grep -q "atomic" "$WORK/rpo.txt"; then
  ok "read_page_owner uses an atomic load"
else
  no "read_page_owner is a plain non-atomic i32.load — NF-5: latent data race vs the adoption CAS it documents"
fi

echo "# STATIC: $([ "$fail" -eq 0 ] && echo PASS || echo FAIL)"
exit "$fail"
