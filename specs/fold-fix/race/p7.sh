#!/usr/bin/env bash
# p7.sh batch | scan <vs-root> | pins — pair 7's source batch on this box (ride order of pair7-delta-mac.sh)
set -u -o pipefail
S7=/home/user/atom.broker/specs/fold-fix/pair7; T=/home/user/wt-collate; V=$T/vs; W=/home/user/build/p7; DRV=/home/user/build/scripts/pair-build7.sh
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
sh16(){ sha256sum "$1" | cut -c1-16; }
ap(){ local n=$1; shift; python3 "$@" > $W/logs/apply-$n.log 2>&1; local rc=$?; echo "$(ts) APPLY $n rc=$rc :: $(tail -1 $W/logs/apply-$n.log | cut -c1-150)"; return $rc; }
pins(){ python3 - "$DRV" <<'PY'
import hashlib,re,sys
p=sys.argv[1]; s=open(p).read(); n=0
def rep(m):
    global n
    h=hashlib.sha256(open('/home/user/wt-collate/'+m.group(2),'rb').read()).hexdigest()
    if h!=m.group(1): n+=1
    return h+' '+m.group(2)
s=re.sub(r'^([0-9a-f]{64}) (vs/\S+)$', rep, s, flags=re.M); open(p,'w').write(s); print('pins updated:',n)
PY
}
case ${1:-} in
batch)
  [ -d /home/user/vs-p6/vs ] || { mkdir -p /home/user/vs-p6 && cp -a $V /home/user/vs-p6/ && echo "$(ts) pair-6 tree kept at /home/user/vs-p6 ($(sh16 /home/user/vs-p6/vs/src/vs/kernel/wasm/valuescript.wasm))"; }
  mkdir -p $W/orig-tests; for t in fold_par_test agg_splice_barrier_test pscr_agg_test bytewin_d_test; do [ -f $W/orig-tests/$t.vs ] || cp $V/test/vs/$t.vs $W/orig-tests/ 2>/dev/null; done
  ap row $S7/fragments/row/apply_row.py $V || exit 1
  ap hints $S7/fragments/hints/apply_hints.py $V || exit 1
  ap slurp-anchors $S7/fragments/slurp/check_slurp_anchors.py $V || exit 1
  ap slurp $S7/fragments/slurp/apply_slurp_fix.py $V || exit 1
  ap literal $S7/fragments/slurp/apply_slurp_fix.py $V --literal || exit 1
  ap loopcall $S7/fragments/loopcall/apply_loopcall.py $V || exit 1
  ap ctime $S7/fragments/ctime/apply_fix.py $V || exit 1
  ap defects $S7/fragments/defects/apply_defects.py $T || echo "  (test rewrite: not a build input)"
  ap d2semi $S7/fragments/d2semi/apply_d2semi_fix.py $V/test/vs/bytewin_d_test.vs || echo "  (test rewrite: not a build input)"
  ap pscrfix $S7/fragments/pscrfix/apply_pscr_rewrite.py $T || echo "  (test rewrite: not a build input)"
  echo "$(ts) SHAS analyzer $(sh16 $V/src/vs/analyzer.vs) (Mac: fab2d8d77ef44992) macros $(sh16 $V/src/vs/macros.vs) (267e3e067193322c) jit $(sh16 $V/src/vs/jit_wasm.vs) (afc6c29305ffa810) backend $(sh16 $V/src/vs/wasm/backend.vs) (b39b73499a5bb3f5)"
  pins ;;
scan)
  R=$2; python3 $S7/fragments/scan/apply_scan_fix.py $R/src/vs/kernel/wasm/program_runtime.vs > $W/logs/apply-scan-$(basename $(dirname $R)).log 2>&1; rc=$?
  echo "$(ts) APPLY scan ($R) rc=$rc sha $(sh16 $R/src/vs/kernel/wasm/program_runtime.vs) staged $(sh16 $S7/fragments/scan/program_runtime-staged.vs)"; exit $rc ;;
pins) pins ;;
esac
