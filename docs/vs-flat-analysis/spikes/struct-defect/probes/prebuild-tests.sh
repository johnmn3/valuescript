#!/bin/bash
# THE PRE-BUILD BASELINE of the patch's tests: each run on the SHIPPED pair (kernel and program runtime unchanged) from
# the patched tree, so the rows the kernel change turns green are RED here and every other row is green.
cd "$(dirname "$0")" || exit 1
echo "=== struct_value_test.vs, less the five deftests that trap on the shipped pair (a struct key in get)"
python3 -I cut.py /home/user/vs-kfix/test/vs/struct_value_test.vs pre_struct_value_test.vs \
  an-instance-is-a-key-by-its-fields an-instance-is-a-member-by-its-fields a-key-built-apart-is-the-same-key \
  a-round-trip-through-an-atom-keeps-equality a-sealed-instance-reads-as-before
/home/user/vs-kfix/bin/vs run pre_struct_value_test.vs 2>&1 | grep -v "^V [0-9]" | tail -4
cd /home/user/vs-kfix || exit 1
for t in fixed_layout_struct_test merkle_eq_test fin_u5_records_test deftype_equals_test fixed_layout_deftype_test struct_deftype_readers_test pkt_a6d_types_test type_word_test; do
  echo "=== vs test $t"; bin/vs test $t 2>&1 | grep -v "^V [0-9]" | grep -E "FAIL|WALLED|VS-TEST|passed|failed|expected|actual" | cut -c1-260 | tail -14
done
