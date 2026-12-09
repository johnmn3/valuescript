#!/usr/bin/env bash
# check-pin.sh [<rev>]       every host pinned in <rev>'s pin.h has a pack of <rev>'s sources (default HEAD)
# check-pin.sh --key [<rev>]  print <rev>'s source key and exit
# check-pin.sh --install-hook write this clone's pre-push hook: a push to main runs the pushed commit's own check-pin.sh
#                             on the pushed commit, and goes only when it passes (a commit from before the check has
#                             none and is not checked). Once per clone; the hook lives in the repository's hooks
#                             directory, which every worktree shares.
#
# THE SOURCE KEY of a commit: its tracked files outside docs/, bench/, specs/, spike/, src/engine/, release/ (spike/chicory-selfhost/
# until the 2026-12-04 cleanup moved it; both stay listed so an older commit keeps its key), toolchain/engine-prebuilt/ and the
# top level's *.md, hashed (git ls-tree -r <rev> | sha256, 16 hex). build-and-pack.sh keys its tool memo by it and
# writes it into PIN-<host>.txt, and pin.h carries it per host as ENGINE_PREBUILT_SOURCE_KEY: the sources that host's
# pack was built from.
# .githooks/pre-push IS OUT OF THE KEY (John, 2026-12-08: "Put the fix in main"): the tracked hook that runs this check on a
# push to main is no input of the engine, the front or a packed tool, and no commit before it tracks one, so every older key
# is unchanged.
#
# WHY (John, 2026-12-02: "If there's no new artifacts for a new pin, it shouldn't try to move the compiler to the new
# pin. And bots shouldn't put pins that don't have artifacts."; 2026-12-03: "We have artifacts before anyone sees a new
# pin, right?"): main 0e7e50b8003 (the T5 (1) landing) moved the shipped pair to 0332e11c97bb with pin.h still on the
# packs of ee70017e020, so bin/vs on a pull of main fetched those and compiled the new kernel itself (John's Mac, 123 of
# 1011 C files). The pre-push hook (--install-hook) runs it on every push to main. It is installed from here and not
# from scripts/install-git-hooks because scripts/ is inside the source key: an edit there needs packs of its own.
#
# release/ (RELEASE.edn and the caps files) IS OUT OF THE KEY (John, 2026-12-07 12:30 AM ET: "Take release/ out of the
# key"): it is data the pinned release tool reads at run time, never an input of the engine, the front or a packed tool,
# so a delta cut or a refreeze (each rewrites RELEASE.edn) needs no packs. Before, base 0.9.5's commit moved the key
# 0c04ddf21880304f -> 218196289dec9741 with no engine change, and its fresh clone ran on the old packs, no compile.
# build-and-pack.sh takes its key from this function (--key): one definition.
# A pinned host is one whose block has a PIN_COMMIT. Exit 0: every pinned host's SOURCE_KEY is <rev>'s key. Exit 1:
# a pinned host's pack is of other sources (or names none); the message names the host and both keys. Exit 2: usage.
#
# records/ AND EVERY RECORD'S SOURCE ARE OUT OF THE KEY (John 2026-12-09: "Finish that" — a records release's delta needs
# no packs): a definition in a record's `source` file reaches a user as a delta of the records release (`vs release cut`),
# which the session loads over the pair (vs-boot --manifest, with the delta's own natives) and the -e and REPL evaluators
# take as source before their snap points (vs.repl.session/install-deltas!). No packed artifact is built from those files
# but through the pair (src/vs/kernel/wasm/, in the key: a landing moves it) — the core variants are the pair's, and the
# packed programs link the pair's core — and none is a front source (src/vs/main/front.sources: 0 of 165, 2026-12-09).
# test/ AND scripts/ ARE OUT OF THE KEY (John 2026-12-09: "The whole point of this was to stop these 'whole repack's."):
# no packed artifact is built from them — build-and-pack.sh and pack.sh read neither, and the packed programs name them
# only as paths they run at runtime (vs test, the gate) — so a test or a script edit needs no pack.
set -euo pipefail
sha16() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -c1-16; }
src_key() {
  { echo; git grep -h '^source ' "$1" -- records/ 2>/dev/null | sed 's/^source //' | sort -u || true; } > "${TMPDIR:-/tmp}/check-pin-src.$$"
  git ls-tree -r "$1" | grep -Ev $'\t(docs|bench|specs|spike|src/engine|toolchain/engine-prebuilt|release|records|test|scripts)/|\t[^/]*\\.md$|\t\\.githooks/pre-push$' |
    awk -F'\t' 'NR==FNR{s[$0]=1;next} !($2 in s)' "${TMPDIR:-/tmp}/check-pin-src.$$" - | sha16
  rm -f "${TMPDIR:-/tmp}/check-pin-src.$$"
}

if [ "${1:-}" = --key ]; then
  src_key "${2:-HEAD}"
  exit 0
fi
if [ "${1:-}" = --install-hook ]; then
  hooks=$(git rev-parse --path-format=absolute --git-path hooks)
  mkdir -p "$hooks"
  if [ -e "$hooks/pre-push" ] && ! grep -q 'check-pin.sh --install-hook' "$hooks/pre-push"; then
    echo "check-pin: $hooks/pre-push exists and is not this hook; not overwriting it" >&2
    exit 1
  fi
  cat > "$hooks/pre-push" <<'EOF'
#!/usr/bin/env bash
# Written by toolchain/engine-prebuilt/check-pin.sh --install-hook. Re-run that to update.
set -eu
z=0000000000000000000000000000000000000000
while read -r lref lsha rref rsha; do
  [ "$rref" = refs/heads/main ] && [ "$lsha" != "$z" ] || continue
  t=$(mktemp)
  if git show "$lsha:toolchain/engine-prebuilt/check-pin.sh" > "$t" 2>/dev/null; then
    bash "$t" "$lsha" < /dev/null || { rm -f "$t"; exit 1; }
  fi
  rm -f "$t"
done
EOF
  chmod +x "$hooks/pre-push"
  echo "check-pin: installed $hooks/pre-push (check-pin on a push to main)"
  exit 0
fi
case "${1:-}" in -*) echo "usage: check-pin.sh [<rev>] | --key [<rev>]" >&2; exit 2 ;; esac
rev=${1:-HEAD}
git rev-parse -q --verify "$rev^{commit}" >/dev/null || { echo "check-pin: $rev is not a commit here" >&2; exit 2; }
pin=toolchain/engine-prebuilt/pin.h
# git ls-tree -r and git show take paths from the repository's top level; vs/ is that top level.
pinh=$(git show "$rev:$pin" 2>/dev/null) || { echo "check-pin: $rev has no $pin; nothing pinned"; exit 0; }
key=$(src_key "$rev")

bad=0 n=0 host="" commit="" skey=""
end_block() {
  if [ -n "$commit" ]; then
    n=$((n + 1))
    if [ "$skey" != "$key" ]; then
      echo "check-pin: ${host:-?} is pinned to a pack of other sources (pack ${skey:-names none}, $rev ${key}): build and publish its pack of $rev, then pin it" >&2
      bad=1
    fi
  fi
  host="" commit="" skey=""
}
while read -r x y z _; do
  case "$x" in
    "#if"|"#ifdef"|"#ifndef"|"#elif"|"#else"|"#endif") end_block ;;
    "#define")
      z=${z#\"}; z=${z%\"}
      case "$y" in
        ENGINE_PREBUILT_HOST) host=$z ;;
        ENGINE_PREBUILT_PIN_COMMIT) commit=$z ;;
        ENGINE_PREBUILT_SOURCE_KEY) skey=$z ;;
      esac ;;
  esac
done <<< "$pinh"
end_block
# THE FRONT SEED IS CURRENT (John, 2026-12-08, after main 0bb9c5dbd42 changed main/test.vs and toolchain/records.vs and
# not the seed, and his Mac's `vs upgrade` rebuilt the front: "We don't force users to rebuild sources in this way,
# after an upgrade."): each row of src/vs/main/front.sources hashes equal to that file of <rev>, as vs.c's
# manifest_current reads it; a stale row is a front every user rebuilds. Re-mint: `VS_UPGRADE=1 bin/vs --version`.
fs=$(git show "$rev:src/vs/main/front.sources" 2>/dev/null || true)
while read -r h p; do
  [ -n "${p:-}" ] || continue
  g=$(git show "$rev:$p" 2>/dev/null | if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1)
  [ "$g" = "$h" ] || { echo "check-pin: the front seed is stale for $rev: $p changed since it was minted (every user would rebuild the front): re-mint it, then build the packs" >&2; bad=1; }
done <<< "$fs"
if [ "$bad" = 0 ]; then echo "check-pin: $n pinned hosts, every pack of $rev's sources ($key), front seed current -> OK"; fi
exit "$bad"
