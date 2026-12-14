#!/bin/bash
# static gate audit, §11.2 G1-G9, run at the top of a checkout of origin/main
cd "$1" || exit 1
run() { local g=$1; shift; local t0=$(date +%s%N); echo "### $g  \$ $*"; bash -c "$*" 2>&1 | head -12 | cut -c1-220; local rc=${PIPESTATUS[0]}; local t1=$(date +%s%N); echo "--> exit $rc  wall $(( (t1-t0)/1000000 )) ms"; echo; }
echo "tree $(git rev-parse HEAD)  at $(date '+%Y-%m-%d %H:%M %Z')  load1 $(cut -d' ' -f1 /proc/loadavg)"; echo
run G1a "grep -n 'skip-dirs' toolchain/check-caps-drift.vs toolchain/check-build-lock.vs"
run G1b "grep -nE 'release|caps' scripts/check-tier1"
run G1c "grep -nE 'records mode|record-caps|release/verdict|tc-release' toolchain/check-caps-drift.vs"
run G2 "grep -nE '^\(def (host-names|host-prefixes|leaf-modules|dynamic-names)|^\(defn-? (module-caps|direct-caps|reach|verdict)' src/vs/toolchain/release.vs"
run G3a "grep -nE '\"l\"' src/vs/toolchain/build_proof.vs"
run G3b "grep -nE 'classify-import|leaf-modules' src/vs/toolchain/release.vs"
run G4a "sed -n '81,84p' toolchain/vs-lib.vs"
run G4b "ls release/caps/*.caps.edn | wc -l; grep -L ':caps #{}' release/caps/*.caps.edn | wc -l; grep -l 'grandfather' release/caps/*.caps.edn | wc -l"
run G5 "grep -l ':dynamic true' release/caps/*.caps.edn | wc -l; grep -n 'is not :dynamic' src/vs/toolchain/release.vs"
run G6a "grep -nE '^\(defn-? (reverse-closure|delta-touches)|owner-grant' src/vs/toolchain/release.vs | head -6"
run G6b "ls test/fixtures/release/caps/; grep -nE 'redef|foreign|owner' test/vs/release_test.vs | head -8"
run G7a "grep -n 'caps-manifest' docs/image-runner/image_jar.vs"
run G7b "grep -o ':cap-verdict {[^}]*}' release/RELEASE.edn"
run G8a "grep -n 'leaf facts\|LEAF' test/vs/jar_consumer_caps_test.vs | head -3"
run G8b "echo hits=\$(grep -rlE 'vs.toolchain.release' src/vs/toolchain/build_model.vs toolchain/build-lock.vs src/vs/toolchain/vs_install.vs toolchain/vs-install.vs 2>/dev/null | wc -l)"
run G9a "grep -cE 'grant|caps|capabilit' src/term/hosts/c/vs-embed.c src/engine/aot/vs-boot.c src/term/hosts/node/vs-load-node.mjs"
run G9b "grep -n 'check-world!' src/vs/host.vs src/vs/host/roots.vs | head -4"
