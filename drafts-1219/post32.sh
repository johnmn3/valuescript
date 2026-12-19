#!/bin/bash
# landing 32, after the landing: (dev image, unless --no-dev) then every type-system test
cd /tmp/claude-0/s/958067324748/scratchpad/pin-wt || exit 2
T=$(ls test/vs/u[0-9]_*_test.vs test/vs/vs_lib_caps_test.vs test/vs/t1_raw_carry_test.vs test/vs/fin_u5_records_test.vs \
      test/vs/vsm_*_test.vs test/vs/fn_valued_coll_ctors_test.vs test/vs/c2_assoc3_test.vs test/vs/corpus_lists_agree_test.vs \
      test/vs/lang_ns_float_box_unbox_test.vs test/vs/escape_analysis_test.vs test/vs/builder_vec_items_test.vs \
      test/vs/meter_schedule_test.vs test/vs/type_table_limit_test.vs test/vs/inliner_callee_test.vs test/vs/pkt_int_min_literal_test.vs test/vs/pkt_declared_def_test.vs)
{
TZ=America/New_York date "+START32-post $(git log --format=%h -1) %-I:%M %p ET"
git status --short records | head -2
if [ "$1" != "--no-dev" ]; then
  rm -rf /home/user/land-32/dev2
  bin/vs build --dev-image /home/user/land-32/dev2; echo "DEV-RC=$?"
fi
echo "key: $(cat src/vs/kernel/wasm/valuescript-dev.key) records: $(git rev-parse HEAD:records | cut -c1-16)"
TZ=America/New_York date '+DEV-END %-I:%M %p ET'
for t in $T; do echo "== $t"; bin/vs test "$t" 2>&1 | grep -E "VS-TEST:|FAIL|expected|actual|WALL|REFUSED" | head -12; done
for d in u1 u2 u4 u5 u7 u8 un; do
  export VS_TEST_DIR=test/xfail/type-system/$d
  for f in $(ls $VS_TEST_DIR/*_test.vs); do n=$(basename $f .vs); echo "== xfail $d $n"; bin/vs test "$n" 2>&1 | grep -E "VS-TEST:|FAIL|WALL|REFUSED" | head -8; done
done
unset VS_TEST_DIR
TZ=America/New_York date '+TESTS-END %-I:%M %p ET'
} > /home/user/post32.log 2>&1
