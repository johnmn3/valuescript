# Statements of a `(do …)` block missing from the records, 2026-12-23

Defect: `src/vs/toolchain/records.vs` named every unit without a name `__form<j>`, j the number of the request. A
request of several forms (a reader conditional's `(do …)`) wrote its last statement's record over the others', so a
program on the served stream never ran them. In 42 requests of eve's mint by pair cfceda763b7e7369, 106 forms' records
were overwritten.

Fix: `request-units` gives each statement of a request its own number and ranks the request's units across its forms.
Pinned by `test/vs/records_va_walk_test.vs`.

## The reproduction

Run as `bin/vs test test/vs/eve_block_statements_test.vs`. It is kept here and not in the suite: it composes eve and the
default core, 646 s on a cold cache here.

```clojure
(ns test.eve-block-statements
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [eve.flat.chunk]
            [eve.map]))

(deftest a-block's-printers-are-registered
  (let [ks (set (map str (keys (methods print-method))))]
    (is (some (fn [k] (str/includes? k "FlatList")) ks))
    (is (some (fn [k] (str/includes? k "MetaVal")) ks))))

(deftest a-block's-defns-are-their-vars-values
  (doseq [s '[eve.map/hash-map eve.map/empty-hash-map eve.map/hash-map-from-header eve.map/into-hash-map]]
    (is (fn? (deref (resolve s))) (str s))))
```

Records written by the old rule:

```
  FAIL    vs/eve_block_statements_test.vs  (1 passed, 5 failed)
VS-TEST: files=1 pass=0 fail=1 walled=0
rc=1
```

Records written by the new rule, from the same session dumps:

```
VS-TEST: files=1 pass=1 fail=0 walled=0
rc=0 646s
```

## The records after

```
RECORDS-CHECK: definitions 31955 · stale 0 · doubled 0 · layout value 25800 collection 3135 none 2211 · untagged 0 · unpriced 0 · minter cfceda763b7e7369 28011 · diverged cfceda763b7e7369/d7b48382e02f9223
```

31,755 definitions before, 31,955 after. The 20 records eve's write reported as diverged are 20 of the multi-statement
forms: each has a second statement beside it now.
