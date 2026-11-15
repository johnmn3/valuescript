#!/usr/bin/env bash
# tl-06a kernel-whitebox-supersession-audit — the machine-readable audit
# (kernel-whitebox-audit.tsv) must have ZERO entries in the "undecided"
# state: every VSv1 test/kernel_* file (@1b37d45e) is superseded-by (naming
# the .vs test / UP1 row family), retired-by-ruling (with ruling + date), or
# uncovered (naming the follow-up). Every superseded-by target must exist.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-06a"
audit="$TL_LEDGER_DIR/kernel-whitebox-audit.tsv"
[ -f "$audit" ] || tl_die "$id" "audit file missing: $audit"

# the VSv1 file list @1b37d45e (the audited universe)
vs1_list="$(cd "$REPO_ROOT" && git ls-tree -r --name-only 1b37d45e -- test/ 2>/dev/null \
  | grep -e 'test/kernel' | sed 's|test/||' | sort)"

fails=0
# 1. every VSv1 file appears exactly once in the audit
while read -r f; do
  n="$(grep -c "^${f}	" "$audit")"
  if [ "$n" != "1" ]; then echo "  $f: in audit $n times (want 1)" >&2; fails=$((fails+1)); fi
done <<< "$vs1_list"
# 2. no audit row points outside the VSv1 universe; verdicts are from the set
while IFS=$'\t' read -r f verdict target note; do
  case "$f" in \#*|"vs1_file"|"") continue;; esac
  case "$verdict" in
    superseded-by|retired-by-ruling|uncovered) ;;
    *) echo "  $f: bad verdict '$verdict'" >&2; fails=$((fails+1));;
  esac
  if [ "$verdict" = "uncovered" ] && { [ -z "$note" ] || [ "$note" = "—" ]; }; then
    echo "  $f: uncovered without a follow-up note" >&2; fails=$((fails+1))
  fi
  if [ "$verdict" = "retired-by-ruling" ] && ! printf '%s' "$note" | grep -q 'ruling'; then
    echo "  $f: retired-by-ruling without a named ruling" >&2; fails=$((fails+1))
  fi
done < "$audit"
# 3. every superseded-by target names a file/dir that exists and (for .vs
#    tests) is discovered by vs test — spot-checked via glob expansion
while IFS=$'\t' read -r f verdict target note; do
  case "$f" in \#*|"vs1_file"|"") continue;; esac
  [ "$verdict" = "superseded-by" ] || continue
  # every path-like token of the target must resolve under the repo root
  # (trailing * / + wildcards stripped for the existence check)
  for tok in $(printf '%s' "$target" | grep -o -e 'vs/test/[^ )]*' -e 'test/[^ )]*'); do
    base="$(printf '%s' "$tok" | sed 's/[*+].*$//')"
    [ -n "$base" ] || continue
    if ! compgen -G "$REPO_ROOT/$base*" > /dev/null; then
      echo "  $f: superseded-by target missing: $tok" >&2; fails=$((fails+1))
    fi
  done
done < "$audit"

undecided="$(grep -c -e 'undecided' "$audit" || true)"
if [ "$undecided" != "0" ]; then echo "  $undecided undecided rows" >&2; fails=$((fails+1)); fi

n=$(grep -v -e "^#" -e "^$" -e "^vs1_file" "$audit" | grep -c .)
if [ "$fails" = "0" ]; then
  tl_result "$id" PASS "$n/$n VSv1 kernel tests resolved, zero undecided, all superseded-by targets exist"
else
  tl_result "$id" FAIL "$fails audit problems (see above)"
fi
