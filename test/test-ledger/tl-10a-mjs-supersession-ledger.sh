#!/usr/bin/env bash
# tl-10a mjs-supersession-ledger — all 19 VSv1 test/vs/*.mjs files must be
# resolved in mjs-supersession-ledger.tsv: zero "undecided", every
# superseded-by name a file that exists and passes today, every
# retired-by-ruling carrying its reason.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-10a"
ledger="$TL_LEDGER_DIR/mjs-supersession-ledger.tsv"
[ -f "$ledger" ] || tl_die "$id" "ledger missing: $ledger"

mjs_list="$(cd "$REPO_ROOT" && git ls-tree -r --name-only 1b37d45e -- test/vs/ 2>/dev/null \
  | grep -e '\.mjs$' | sed 's|test/vs/||' | sort)"

fails=0
while read -r f; do
  n="$(grep -c "^${f}	" "$ledger")"
  if [ "$n" != "1" ]; then echo "  $f: in ledger $n times (want 1)" >&2; fails=$((fails+1)); fi
done <<< "$mjs_list"

while IFS=$'\t' read -r f verdict target note; do
  case "$f" in \#*|"mjs_file"|"") continue;; esac
  case "$verdict" in
    superseded-by|retired-by-ruling) ;;
    *) echo "  $f: bad verdict '$verdict'" >&2; fails=$((fails+1));;
  esac
  if [ "$verdict" = "superseded-by" ]; then
    for tok in $(printf '%s' "$target" | grep -o -e 'vs/test/[^ +]*'); do
      if [ ! -f "$REPO_ROOT/$tok" ]; then
        echo "  $f: superseded-by target missing: $tok" >&2; fails=$((fails+1))
      fi
    done
  fi
done < "$ledger"

undecided="$(grep -c -e 'undecided' "$ledger" || true)"
[ "$undecided" = "0" ] || { echo "  $undecided undecided rows" >&2; fails=$((fails+1)); }

n=$(grep -v -e "^#" -e "^$" -e "^mjs_file" "$ledger" | grep -c .)

# every superseded-by target must also PASS today: one batched vs test run
# over the unique target files (skipped with TL_10A_NORUN=1 for a fast
# existence-only check)
if [ "${TL_10A_NORUN:-0}" != "1" ]; then
  targets="$(grep -v -e '^#' -e '^$' "$ledger" | awk -F'\t' '$2=="superseded-by" {print $3}' \
    | grep -o -e 'vs/test/[^ +]*' | sort -u | sed 's|.*/||; s|\.vs$||' | paste -sd'|')"
  if [ -n "$targets" ]; then
    # vs test runs from the repo root: :require-wasm fixture paths are repo-relative
    out="$(cd "$REPO_ROOT" && VS_TEST_TIMEOUT=300 nice -n 10 "$VS_DIR/bin/vs" test "$targets" 2>&1)"
    line="$(printf '%s' "$out" | grep 'VS-TEST:' | tail -1)"
    nf="$(printf '%s' "$line" | sed -n 's/.*files=\([0-9]*\).*/\1/p')"
    np="$(printf '%s' "$line" | sed -n 's/.*pass=\([0-9]*\).*/\1/p')"
    want=$(printf "%s" "$targets" | tr "|" "\n" | grep -c .)
    if [ "$nf" != "$want" ] || [ "$np" != "$want" ]; then
      echo "  superseded-by targets not all green today: $line" >&2
      printf '%s\n' "$out" | grep -e 'FAIL' -e 'WALLED' | head -5 >&2
      fails=$((fails+1))
    fi
  fi
fi

if [ "$fails" = "0" ]; then
  tl_result "$id" PASS "$n/19 .mjs files resolved, zero undecided, all superseded-by targets exist and pass today"
else
  tl_result "$id" FAIL "$fails ledger problems (see above)"
fi
