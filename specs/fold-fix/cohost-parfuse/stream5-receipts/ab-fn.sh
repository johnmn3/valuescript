inst() {  # <name> <served-stream dir> <records> <tree root>
  local n=$1 tool=$2 rec=$3 root=$4 d=$O/$1
  mkdir -p $d/r0
  python3 $tool/served-stream records $rec $d/s $root > $d/stream.log 2>&1 || { echo "AB $n: served-stream failed: $(tail -2 $d/stream.log)"; return; }
  cp $d/s/eve.vsrb $d/r0/
  local t0=$(date +%s)
  { printf 'inst 6 8\neve.vsrb'; printf 'quit 4 0\n'; } | timeout 900 $VS/term/hosts/c/vs-embed --exec-load abi --dir $d/r0::/ "$IMG" \
    session lazy macros x.vs > $d/rows 2> $d/err
  echo "AB $n: rc $? · $(( $(date +%s)-t0 )) s · rows $(wc -l < $d/rows) · E $(grep -c '^E ' $d/rows)"
  grep '^E ' $d/rows | head -3 | cut -c1-300
}
