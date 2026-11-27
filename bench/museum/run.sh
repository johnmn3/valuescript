#!/usr/bin/env bash
# run.sh — the museum on one builder. Starts itself in the background (nohup) and prints the log path; --fg stays in
# the foreground.
#
#   bench/museum/run.sh <vs-tree> [--sizes "s m"] [--sets base|lanes] [--only ID-REGEX] [--workers "1 4"] [--fg]
#
# <vs-tree>: a ValueScript checkout; its src/vs/kernel/wasm/valuescript.wasm is the builder (first 16 hex of its
# sha256 name the builder in results). Nothing is minted, linked or landed: the tree's own builder compiles each
# probe (`vs run --workers N`, every run naming its count — N > 1 on probes in the par lane, 1 elsewhere; `vs-term
# --bridge` for socket probes, the loopback peer is lib/peer.py).
#
# Switches, set explicitly on every run: VS_ROW unset, VS_F6=0 (vanilla), every lane switch unset in the `base` set.
# `--sets lanes` adds, per probe, each of its lanes' switch at 0 and at 1 (sbv VS_SBV, zh VS_ZH, par VS_PAR; fl has
# no switch), only where the tree's launcher knows the switch (GUEST_SWITCHES); otherwise the set is skipped and
# said so in the log.
#
# Each run appends one row to results.tsv: builder, date ET, probe, size, n, switches, workers, hash ok (against
# refs.tsv, the JVM reference), hash, allocs (load-independent, the first-class number), units, allocs/unit,
# ns/unit, load1, timing valid (load1 < 3), rc. Then render.py rewrites SCOREBOARD.md.
set -uo pipefail
MUSEUM_DIR="$(cd "$(dirname "$0")" && pwd)"
WORK="${MUSEUM_WORK:-/workspace/jobs/vol/1brc/museum-work}"
mkdir -p "$WORK"
if [ "${1:-}" = "" ] || [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then sed -n '2,22p' "$0"; exit 2; fi
case " $* " in
  *" --fg "*) ;;
  *) logf="$WORK/run-$(date +%Y%m%d-%H%M%S).log"
     nohup "$0" "$@" --fg > "$logf" 2>&1 < /dev/null &
     echo "museum run started: pid $! log $logf"; exit 0 ;;
esac

. "$MUSEUM_DIR/lib/harness.sh"
tree="$(cd "$1" && pwd)"; shift
sizes="s m"; sets=base; only=.; workers=1
while [ $# -gt 0 ]; do
  case "$1" in
    --sizes) sizes="$2"; shift 2 ;;
    --sets) sets="$2"; shift 2 ;;
    --only) only="$2"; shift 2 ;;
    --workers) workers="$2"; shift 2 ;;
    --fg) shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
builder="$(sha256sum "$tree/src/vs/kernel/wasm/valuescript.wasm" | cut -c1-16)"
results="$MUSEUM_DIR/results.tsv"
[ -f "$results" ] || printf '# builder\tdate_et\tprobe\tsize\tn\tswitches\tworkers\thash_ok\thash\tallocs\tunits\tallocs_per_unit\tns_per_unit\tload1\ttiming_valid\trc\n' > "$results"
known() { rg -q "GUEST_SWITCHES=.*\\b$1\\b" "$tree/scripts/mesh-fast" "$tree/scripts/vs-wasm-leg" 2>/dev/null; }
lane_switch() { case "$1" in sbv) echo VS_SBV ;; zh) echo VS_ZH ;; par) echo VS_PAR ;; *) echo "" ;; esac; }
log "START builder $builder tree $tree sizes '$sizes' sets $sets only '$only' workers '$workers'"

one() { # ID MODE FILE INPUT SIZE N SWITCHES WORKERS
  local id="$1" mode="$2" file="$3" input="$4" sz="$5" n="$6" sw="$7" w="$8" load1 rc hash allocs units nsec ok ref
  load1="$(cut -d' ' -f1 /proc/loadavg)"
  read -r rc hash allocs units nsec <<< "$(unset VS_ROW VS_PAR VS_ZH VS_SBV; for kv in $sw; do export "${kv?}"; done
                                          exec_probe "vs:$tree" "$id" "$mode" "$file" "$input" "$n" "$w")"
  rc="${rc:-99}"
  ref="$(awk -F'\t' -v id="$id" -v sz="$sz" -v n="$n" '$1 == id && $2 == sz && $3 == n {print $4}' "$MUSEUM_DIR/refs.tsv" 2>/dev/null | tail -1)"
  if [ "$rc" != 0 ]; then ok=fail; elif [ -z "$ref" ]; then ok=noref; elif [ "$ref" = "$hash" ]; then ok=yes; else ok=NO; fi
  local apu npu valid
  apu="$(awk -v a="$allocs" -v u="$units" 'BEGIN{printf (u>0 ? "%.2f" : "-"), (u>0 ? a/u : 0)}')"
  npu="$(awk -v t="$nsec" -v u="$units" 'BEGIN{printf (u>0 ? "%.0f" : "-"), (u>0 ? t/u : 0)}')"
  valid="$(awk -v l="$load1" 'BEGIN{print (l < 3 ? "yes" : "no")}')"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$builder" "$(ts)" "$id" "$sz" "$n" \
    "${sw// /,}" "$w" "$ok" "$hash" "$allocs" "$units" "$apu" "$npu" "$load1" "$valid" "$rc" >> "$results"
  log "$id $sz n=$n [$sw] w=$w: hash $ok ($hash) allocs $allocs ($apu/unit) ns/unit $npu load1 $load1 rc $rc"
}

while IFS=$'\t' read -r id cat file mode input ns nm lanes; do
  for sz in $sizes; do
    n=$ns; [ "$sz" = m ] && n=$nm
    sets_for=("VS_F6=0")
    if [ "$sets" = lanes ]; then
      for lane in ${lanes//,/ }; do
        s="$(lane_switch "$lane")"; [ -n "$s" ] || continue
        if known "$s"; then sets_for+=("VS_F6=0 $s=0" "VS_F6=0 $s=1"); else log "$id: $s not served by this tree, skipped"; fi
      done
    fi
    for sw in "${sets_for[@]}"; do
      for w in $workers; do
        if [ "$w" -gt 1 ]; then case ",$lanes," in *,par,*) ;; *) continue ;; esac; case "$mode" in run | disk) ;; *) continue ;; esac; fi
        one "$id" "$mode" "$file" "$input" "$sz" "$n" "$sw" "$w"
      done
    done
  done
  find "$MUSEUM_DATA" -maxdepth 1 -name "*.txt" -mmin +120 -delete 2>/dev/null
done < <(manifest_rows "$only")
find "$MUSEUM_DATA" -maxdepth 1 -name '*.txt' -delete
python3 "$MUSEUM_DIR/lib/render.py" "$MUSEUM_DIR" && log "SCOREBOARD.md rendered"
# lint-docs (dprint) covers bench/**/*.md: keep the rendered board in the repo's markdown format
command -v dprint > /dev/null && (cd "$MUSEUM_DIR/../.." && dprint fmt bench/museum/SCOREBOARD.md > /dev/null 2>&1)
log "END builder $builder"
