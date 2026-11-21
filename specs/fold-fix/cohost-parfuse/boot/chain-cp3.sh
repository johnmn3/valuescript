#!/bin/bash
# chain-cp3.sh — after CP3 lands: install it in the main tree, its gate (probes/nsmeta.vs), the boot program rebuilt on it,
# then record-emit.repl (stock core.clj recorded + vanilla through cohost's eval-str + the emitter). ONE log on stdout.
set -uo pipefail
S=/tmp/claude-0/-home-user/80335d8d-c012-516c-8279-624e398d1037/scratchpad; V=/home/user/valuescript; D=$V/specs/fold-fix/cohost-parfuse/boot
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
until grep -q 'CP3-VERDICT' $S/cp3/logs/driver.log 2>/dev/null; do sleep 10; done
grep -q 'CP3-VERDICT: LANDED' $S/cp3/logs/driver.log || { say "DIE CP3 did not land: $(grep CP3-VERDICT $S/cp3/logs/driver.log)"; exit 1; }
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a $S/cp3/pair/$f $V/src/vs/kernel/wasm/$f; done
say "CP3 installed: builder $(sha256sum $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)"
mkdir -p /home/user/w/cp/nsmeta3 && cp $V/specs/fold-fix/cohost-parfuse/probes/nsmeta.vs /home/user/w/cp/nsmeta3/ && cd /home/user/w/cp/nsmeta3
timeout 600 $V/bin/vs run nsmeta.vs > out 2>&1; say "GATE nsmeta rc=$? $(tr '\n' '|' < out | cut -c1-300)"
grep -q 'CAUGHT caught' out && grep -q 'READ 1' out || { say "DIE nsmeta gate"; exit 1; }
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH
bash $D/boot.sh build $V /home/user/wt/cohost-main/src /home/user/w/cp/boot3.wasm || { say "DIE boot build on CP3"; exit 1; }
sed 's#/w/cp/cohost_vanilla.vs#/w/cp/cohost_vanilla3.vs#; s#/w/cp/vanilla-events.edn#/w/cp/vanilla-events3.edn#' $D/record-emit.repl > /home/user/w/cp/record-emit3.repl
timeout 2400 bash $D/boot.sh run /home/user/w/cp/boot3.wasm /home/user/w/cp/record-emit3.repl
say "CHAIN-END"
