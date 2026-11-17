#!/bin/bash
# u1-after.sh [<vs root>] — the tests race-nk flat lane U1's change names, run AFTER the landing that carries it (the
# pair installed at <vs root>, default /home/user/valuescript; its bin/vs runs everything). One log: flat/u1/after/after.log.
#  (1) the probe in base mode (the pair's own ops over a raw FlatMap M and its HAMT H): every op SAME but as-key (a FlatMap
#      as a key of a kernel map traps in the kernel's key canonicalisation — outside U1), on sem50 / sem3000 / sem5;
#  (2) the flatsem twins — flatsem2 (stats read raw: the analyzer forces no flat def) and flatsem2-forced (stats forced to
#      its HAMT) — byte-equal on each of the three inputs;
#  (3) the language's map tests (vs test <file>, 17 files): each file's VS-TEST line.
# Sequential: one heavy process at a time (four cores shared).
B=${1:-/home/user/valuescript}
H=$(cd "$(dirname "$0")" && pwd)
S=$H/../../r7/sem
O=$H/after; mkdir -p "$O"; L=$O/after.log; : > "$L"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> "$L"; }
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
say "pair: builder $(sha256sum $B/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum $B/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)"
python3 "$H/gen_u1probe.py" base "$B/src/vs" > "$O/u1base.vs" || { say "DIE gen base"; exit 1; }
for n in 50 3000 5; do
  VS_BIN=$B/bin/vs bash "$H/run_u1probe.sh" "$O/u1base.vs" "$S/sem$n.txt" "$O/base-$n.out"
  say "PROBE sem$n: $(grep -c 'SAME true' $O/base-$n.out) of $(grep -c '^OP ' $O/base-$n.out | head -1) SAME; differ: $(grep -B3 'SAME false' $O/base-$n.out | grep '^OP' | cut -d' ' -f3 | tr '\n' ' ')died: $(grep -B1 DIED $O/base-$n.out | grep '^OP' | cut -d' ' -f3 | sort -u | tr '\n' ' ')"
done
for n in 50 3000 5; do
  for p in flatsem2 flatsem2-forced; do
    timeout 900 $B/bin/vs mesh "$H/sem/$p.vs" --workers 1 -- "$S/sem$n.txt" 250000 > "$O/$p-$n.out" 2>&1
  done
  # every line but the last (FLAT?: true where stats was read raw — n > 8 stations — false in the forced twin)
  fa=$(grep -a '^FLAT?' "$O/flatsem2-$n.out"); fb=$(grep -a '^FLAT?' "$O/flatsem2-forced-$n.out")
  if cmp -s <(grep -av '^FLAT?' "$O/flatsem2-$n.out") <(grep -av '^FLAT?' "$O/flatsem2-forced-$n.out"); then
    say "TWINS sem$n: equal but FLAT? ($(wc -l < $O/flatsem2-$n.out) lines, $(grep -c 'SAME true' $O/flatsem2-$n.out) SAME); flatsem2 '$fa' (want true for sem50 / sem3000, false for sem5) · forced '$fb' (want false)"
  else say "TWINS sem$n DIFFER: $(diff <(grep -av '^FLAT?' $O/flatsem2-$n.out) <(grep -av '^FLAT?' $O/flatsem2-forced-$n.out) | head -8 | tr '\n' '|' | cut -c1-700)"; fi
done
cd "$B"
for f in map_equality_test map_key_values_test map_wide_node_test conj_map_test fin_u12_map_entries_test \
         fin_u14_stored_keys_test hash_test fin_u15_hash_test native_reduce_test set_map_distinct_test meta_merge_test \
         gap_coll_c2_find_stored_key_test collseq_test assoc_odd_args_test fin_u9_identity_keys_test \
         lazy_map_filter_test shape_map_test; do
  timeout 600 bin/vs test "test/vs/$f.vs" > "$O/test-$f.out" 2>&1
  say "TEST $f: $(grep -a 'VS-TEST' $O/test-$f.out | tail -1 | cut -c1-200)"
done
say "U1-AFTER DONE"
