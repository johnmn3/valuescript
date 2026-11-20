#!/usr/bin/env bash
# sxfix.sh [extra sx items...] — load the fix fragments into a fresh dev-image session (core, macros, analyzer), then
# run the given items. Log on stdout.
F=/home/user/build/fix; T=/home/user/wt-collate/vs/src/vs
exec python3 /home/user/build/scripts/sx.py --cap ${SX_CAP:-40} --total ${SX_TOTAL:-240} ${SX_ROWS:+--rows} \
  -e "(in-ns 'vs.core)" sweep:$T/core.vs $F/core_fold.vs \
  -e "(in-ns 'vs.macros)" sweep:$T/macros.vs $F/macros_aggloop.vs def:$T/macros.vs:agg-emit-site \
  -e "(in-ns 'vs.analyzer)" sweep:$T/analyzer.vs $F/analyzer_f6.vs def:$T/analyzer.vs:agg-walk-top \
  "$@"
