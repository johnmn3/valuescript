#!/bin/bash
# the same test files from the BASE tree (/home/user/valuescript, the shipped pair, no patch): which of the walls and
# failures of prebuild-tests.log are there before the patch
cd /home/user/valuescript || exit 1
git log -1 --format='base tree %h' | cat
for t in merkle_eq_test fin_u5_records_test pkt_a6d_types_test fixed_layout_struct_test deftype_equals_test composite_key_test mm_g1_registry_atoms_test; do
  echo "=== vs test $t (base)"; bin/vs test $t 2>&1 | grep -v "^V [0-9]" | grep -E "FAIL|WALLED|VS-TEST" | cut -c1-230 | tail -4
done
