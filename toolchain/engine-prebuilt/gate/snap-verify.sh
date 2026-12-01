#!/usr/bin/env bash
# Compare snapshot -e vs eval-any (VS_E_SNAP=0) on six forms, and record peak RSS
# of `bin/vs -e '(+ 1 2 6)'` (the form the CoW image was measured on).
# Usage: snap-verify.sh <tree-root> [summary-file]
set -u
tree=$(cd "${1:?usage: snap-verify.sh <tree-root> [summary]}" && pwd)
summary=${2:-}
vs="$tree/bin/vs"
[ -x "$vs" ] || { echo "snap-verify: no $vs" >&2; exit 1; }

# Six forms: snapshot output must match the packed eval-any path (no compile).
forms=(
  '(+ 1 2)'
  '(+ 1 2 6)'
  '(* 6 7)'
  '(str "hello" " " "world")'
  '(count [1 2 3 4 5])'
  '(mapv inc [1 2 3])'
)

fail=0
echo "======== snap-verify: six forms (snap vs eval-any) ========"
i=0
for form in "${forms[@]}"; do
  i=$((i+1))
  snap=$("$vs" -e "$form" 2>/tmp/snap-verify-snap.err)
  sec=$(VS_E_SNAP=0 "$vs" -e "$form" 2>/tmp/snap-verify-nosnap.err)
  if [ "$snap" = "$sec" ]; then
    printf '  PASS  form %d  %s  => %s\n' "$i" "$form" "$(printf '%s' "$snap" | tr '\n' ' ')"
  else
    printf '  FAIL  form %d  %s\n    snap:    %s\n    eval-any:%s\n' "$i" "$form" "$snap" "$sec"
    fail=$((fail+1))
  fi
done

# Peak RSS of the measured form. GNU time: %M in KB. macOS /usr/bin/time -l: "maximum resident set size" in bytes.
rss_kb=
rss_label=
form_rss='(+ 1 2 6)'
if /usr/bin/time -f '%M' -o /tmp/snap-verify-rss.txt -- "$vs" -e "$form_rss" >/tmp/snap-verify-rss.out 2>/tmp/snap-verify-rss.err; then
  rss_kb=$(tr -d ' \n' </tmp/snap-verify-rss.txt)
  rss_label="GNU time %M (kB)"
elif /usr/bin/time -l "$vs" -e "$form_rss" >/tmp/snap-verify-rss.out 2>/tmp/snap-verify-rss.err; then
  # macOS: "X  maximum resident set size" in bytes
  rss_bytes=$(awk '/maximum resident set size/{print $1}' /tmp/snap-verify-rss.err)
  if [ -n "$rss_bytes" ]; then
    rss_kb=$(awk -v b="$rss_bytes" 'BEGIN{printf "%.1f", b/1024}')
    rss_label="time -l max RSS (kB; macOS bytes/1024)"
  fi
fi
# wall time of a second snap run (warm)
t0=$(python3 -c 'import time; print(time.time())')
"$vs" -e "$form_rss" >/tmp/snap-verify-warm.out 2>/tmp/snap-verify-warm.err
t1=$(python3 -c 'import time; print(time.time())')
warm_ms=$(python3 -c "print(round(($t1-$t0)*1000, 2))")
echo "RSS  bin/vs -e '$form_rss': ${rss_kb:-unknown} kB ($rss_label)  warm wall ${warm_ms} ms"
echo "host $(uname -s) $(uname -m)"

if [ -n "$summary" ]; then
  {
    echo "snap-verify  fail=$fail  rss_kb=${rss_kb:-}  rss_label=$rss_label  warm_ms=$warm_ms  form=$form_rss  host=$(uname -s)-$(uname -m)"
  } > "$summary"
fi

if [ "$fail" -ne 0 ]; then
  echo "snap-verify: FAILED ($fail forms differed)" >&2
  exit 1
fi
echo "snap-verify: all six forms matched"
exit 0
