(ns select-keys-keyseq-test
  "select-keys takes any seqable keyseq, as Clojure's (it walks (seq keyseq)): a vector, a list, a lazy seq and a SET
   select the same keys; nil selects nothing. MEASURED before the fix (W2-C, 2026-11-29): (select-keys {:a 1 :b 2} #{:a})
   answered {} — a set keyseq selected nothing.

   The fix is 6360ca7b32 (src/vs/core.vs and its harvested records records/vs.core/prog-h-coll-select-keys,
   prog--select-keys--2), in integration since batch A (087cff5c24). A compiled program links over the shipped template
   (src/vs/kernel/wasm/valuescript-core.wasm), so this test is green only on a pair linked from those records: 9/0 on
   the W2-C probe relink (58230764d733f3bd), 6/3 on a pre-fix pair (the three set rows). Moved from test-xfail/collections
   (JOB-W2C-1 proves it on the venue)."
  (:require [clojure.test :refer [deftest is testing]]))

(def m {:a 1 :b 2 :c nil})

(deftest keyseq-kinds
  (testing "sequential keyseqs"
    (is (= {:a 1} (select-keys m [:a])))
    (is (= {:a 1 :c nil} (select-keys m '(:a :c :z))))
    (is (= {:b 2} (select-keys m (map identity [:b])))))
  (testing "a set keyseq selects its keys (it answered {} before)"
    (is (= {:a 1} (select-keys m #{:a})))
    (is (= {:a 1 :b 2} (select-keys m #{:a :b :z})))
    (is (= {:c nil} (select-keys m #{:c})))
    (is (= {} (select-keys m #{}))))
  (testing "other seqables: a map's keys via keys, nil"
    (is (= {:a 1 :b 2} (select-keys m (keys {:a 0 :b 0}))))
    (is (= {} (select-keys m nil)))))
