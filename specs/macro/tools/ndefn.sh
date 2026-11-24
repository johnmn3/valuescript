#!/usr/bin/env bash
# ndefn.sh <port-module> <ns> (<defn>... [--control <defn>]... [--nocontrol <defn>]... | --all) — onedefn.sh for several defns of one kernel port in one
# pass, a NEW defn among them allowed when it is appended after the port's last defn (no function index before it moves).
# Each named defn is re-encoded K1 by the installed pair's kernel-encode against the port's NEW context. THE CONTROL, per
# edited defn: its HEAD text re-encoded against the same new context must equal the tree's k1.body — which also shows the
# index space did not move under it; `--control <defn>` does the same for a defn that was not edited (pick a few, the `--nocontrol <defn>`: an edited defn whose base text no longer encodes (a callee's parameters changed) — encoded, no control; NDEFN_BASE=<commit> reads the base from a commit other than HEAD.
# port's last among them). Then the port's records are written into a scratch root (every other defn's body taken from
# the tree) and the records that differ beyond their `minter` line are listed: expect the named defns, `module-form`,
# and ONLY-ONE-SIDE for a new defn. Copy those directories into records/<ns>/, then `records.py check` must read
# stale 0 · doubled 0. VS is the repository (the encoder preopens it as /, so the work files live in it: .work/kc/).
set -euo pipefail
mod=$1 ns=$2; shift 2
VS=${VS:-/home/user/valuescript}; K=$VS/.work/kc/$mod; mkdir -p "$K"; cd "$VS"
HERE=$VS/specs/macro/tools
port=src/vs/kernel/wasm/$mod.vs; rel=.work/kc/$mod
run() { wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$VS::/" "$@"; }
tool() { local c; c=$(bash "$VS/scripts/vs-wasm-leg" --tool "$1" 2> "$K/tool-$1.log" | tail -1); [ -s "$c" ] || { echo "tool $1 did not compile ($K/tool-$1.log)" >&2; exit 1; }; echo "$c"; }
ENC=$(tool kernel-encode)
# wat-port is a kernel-tree tool (src/vs/kernel/wasm/wat-port.vs), compiled as toolchain/bake-cut compiles it; a link's
# bake-cut on this box leaves one at .work/bake-cut/
WP=$VS/.work/kc/wat-port.wasm
if [ ! -s "$WP" ] || [ "$WP" -ot src/vs/kernel/wasm/wat-port.vs ]; then
  if [ -s .work/bake-cut/wat-port.wasm ] && [ ! .work/bake-cut/wat-port.wasm -ot src/vs/kernel/wasm/wat-port.vs ]; then cp .work/bake-cut/wat-port.wasm "$WP"
  else "$VS/bin/vs" compile src/vs/kernel/wasm/wat-port.vs -o "$WP" > "$K/compile-wat-port.log" 2>&1 || { cat "$K/compile-wat-port.log" >&2; exit 1; }; fi
fi
run "$WP" plan "$port" 65536 --context "$rel/context" --defns "$rel/defns" > "$K/plan" 2> "$K/plan.err"
python3 -I "$HERE/ndefn.py" texts "$VS" "$K" "$port" "$@"
enc1() {   # <i> <name> <mode>: one defn a process
  local i=$1 dn=$2 mode=$3
  # NDEFN_RESUME=1: a defn whose encode already wrote its K line is kept (a restarted --all run, more jobs)
  if [ -n "${NDEFN_RESUME:-}" ] && grep -q "^K $i " "$K/enc-$i.out" 2>/dev/null; then return 0; fi
  run "$ENC" "$rel/context" "$rel/t-$i-new.vs" "$i" k1 > "$K/enc-$i.out" 2> "$K/enc-$i.err" || { echo "encode of $dn failed: $(tail -c 600 "$K/enc-$i.err")" >&2; return 1; }
  if [ "$mode" = edit ]; then run "$ENC" "$rel/context" "$rel/t-$i-old.vs" "$i" k1 > "$K/enc-$i-old.out" 2> "$K/enc-$i-old.err" || { echo "control encode of $dn failed: $(tail -c 600 "$K/enc-$i-old.err")" >&2; return 1; }; fi
}
if grep -q ' all$' "$K/jobs"; then   # --all: every defn of the port, four at a time
  [ -n "${NDEFN_RESUME:-}" ] || rm -f "$K"/enc-*.out "$K"/enc-*.err
  export -f enc1 run; export VS K ENC rel
  xargs -P "${NDEFN_JOBS:-4}" -L 1 bash -c 'enc1 "$@"' _ < "$K/jobs" || { echo "an encode failed" >&2; exit 1; }
else
  while read -r i dn mode; do enc1 "$i" "$dn" "$mode" || exit 1; done < "$K/jobs"
fi
python3 -I "$HERE/ndefn.py" bodies "$VS" "$K" "$ns"
minter=$(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
rm -rf "$K/root"; mkdir -p "$K/root"
python3 toolchain/kernel-records "$port" "$ns" "$K" "$K/bodies" "$minter" "$K/root" | tail -1
python3 -I "$HERE/ndefn.py" diff "$VS" "$K" "$ns"
echo "changed record dirs: $(tr '\n' ' ' < "$K/changed")· copy with: python3 -I $HERE/ndefn.py install $VS $K $ns"
