;; vs-test-timeout: 120
;; gaps: TS-U3.3 TS-U3.6
(ns ts-u3-ownership-test
  "Unit 3 (docs/type-system/U3-effects-ownership.md §2.2, §2.3): each parameter is borrowed, consumed or shared, each
   result fresh, a reuse or an alias of a parameter, a scalar or shared — inferred per definition and solved to a fixed
   point over a recursive group; each let / loop binding is classed :local, :read-sink or :shared from those summaries
   (ESC's three classes, analyzer.vs:6378-6398, made interprocedural). The negatives are the plan's: captured by a
   closure, stored in an atom, passed to an unseen callee — each :shared. Red until landing #19 (pair a0388bd686e1352b; moved here from test/xfail 2026-12-16): the shipped pair was linked
   before the U3 section of analyzer.vs existed, so `vs test` resolves none of eo-infer-source, eo-summary,
   eo-binding-classes, own-of and param-use; every deftest here passes with the section loaded into the dev-image
   session (docs/receipts/2026-12-11-type-system-u3 §10). ESC still classes a let only by walking its own form and
   inlining unit defns to depth 4: its reading the classes is step 8."
  (:require [vs.analyzer :as an]
            [clojure.test :refer [deftest is testing]]))

(def src
  (str "(ns u3.own)\n"
       "(defn size2 [v] (+ (count v) (count v)))\n"
       "(defn add [v x] (conj v x))\n"
       "(defn wrap [x] {:v x})\n"
       "(defn ident [x] x)\n"
       "(defn head [v] (first v))\n"
       "(defn rd [a] @a)\n"
       "(def reg (atom nil))\n"
       "(defn stash [x] (reset! reg x) nil)\n"
       "(defn later-fn [f] (fn [] (f)))\n"
       "(defn put-all [m ks] (if (seq ks) (put-all (assoc m (first ks) 1) (rest ks)) m))\n"
       "(defn helper-read [m] (count m))\n"
       "(defn q-local [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))\n"
       "(defn q-sink [n] (let [p [n (inc n)]] (+ (nth p 0) (nth p 1))))\n"
       "(defn q-borrowed [n] (let [m {:a n}] (helper-read m)))\n"
       "(defn r-captured [n] (let [v (volatile! 0) g (fn [] @v)] (dotimes [i n] (vswap! v + i)) (g)))\n"
       "(defn r-stored [n] (let [v (volatile! n)] (reset! reg v) @v))\n"
       "(declare unseen)\n"
       "(defn r-unseen [n] (let [m {:a n}] (unseen m)))\n"
       "(defn unseen [m] (count m))\n"
       "(defn r-returned [n] (let [m {:a n}] m))\n"
       "(defn r-future [n] (let [v (volatile! 0)] @(future (vswap! v inc)) @v))\n"
       "(def ^:dynamic *sink* count)\n"
       "(defn r-dynamic [n] (let [m {:a n}] (*sink* m)))\n"))

(def sums (an/eo-infer-source src))
(defn- own [nm] (:own (an/eo-summary sums (str "u3.own/" nm))))
(defn- classes [nm] (an/eo-binding-classes src (str "u3.own/" nm)))

;; params of unknown type (none of these is typed a scalar by unit 1), so no mode below is :scalar's trivial borrow
(deftest param-modes-and-results
  (is (= {:params [:borrowed] :result :scalar} (own "size2")) "count only reads v; + answers a number")
  (is (= {:params [:consumed :consumed] :result [:reuse 0]} (own "add")) "v updated into the result, x stored in it")
  (is (= {:params [:consumed] :result :fresh} (own "wrap")) "x stored in a map the callee builds and returns")
  (is (= {:params [:consumed] :result [:alias 0 []]} (own "ident")))
  (is (= {:params [:borrowed] :result [:alias 0 ["*"]]} (own "head")) "an element escapes, v's own block does not")
  (is (= {:params [:borrowed] :result [:alias 0 ["@"]]} (own "rd")))
  (is (= [:shared] (:params (own "stash"))) "stored in an atom")
  (is (= [:shared] (:params (own "later-fn"))) "captured by a closure"))

(deftest a-recursive-group-reaches-a-fixed-point
  ;; put-all calls itself with (assoc m …): m is updated into the result on one path and returned unchanged on the
  ;; other ([:alias 0 []] joins [:reuse 0] to [:reuse 0]); ks is only read, its rest passed back to a borrowed param
  (is (= {:params [:consumed :borrowed] :result [:reuse 0]} (own "put-all"))))

(deftest binding-classes
  (is (= :local (get (classes "q-local") "v")) "a cell only its frame's statements touch")
  (is (= :read-sink (get (classes "q-sink") "p")) "a literal only read")
  (is (= :read-sink (get (classes "q-borrowed") "m")) "passed to a user callee whose summary borrows it")
  ;; NEGATIVE: the plan's three, and the rest of ESC's (c)
  (is (= :shared (get (classes "r-captured") "v")) "captured by a closure")
  (is (= :shared (get (classes "r-stored") "v")) "stored in an atom")
  (is (= :shared (get (classes "r-unseen") "m")) "passed to a callee with no summary when the caller is analyzed")
  (is (= :shared (get (classes "r-returned") "m")) "returned: the frame does not own it past its exit")
  (is (= :shared (get (classes "r-future") "v")) "handed to another thread")
  (is (= :shared (get (classes "r-dynamic") "m")) "passed to a ^:dynamic var's fn")
  ;; past the eight entries an array map holds: the classes map is written by the kernel's map assoc (the section as
  ;; compiler member code traps on an assoc onto a hash map; the coordinator, 2026-12-12 6:39 AM ET)
  (is (= 10 (count (an/eo-binding-classes
                     (str "(ns u3.wide)\n"
                          "(defn w [n] (let [a n b n c n d n e n f n g n h n i n j n] (+ a b c d e f g h i j)))\n")
                     "u3.wide/w")))
      "ten bindings, ten classes"))

(deftest a-returned-binding-makes-a-fresh-result
  (is (= :fresh (:result (own "r-returned")))))

;; unit 5's contracts (U5-fused-pipelines.md §2.1), over forms read from the source above
(deftest own-of-and-param-use
  (let [rd (fn [s] (vs.reader/read-string s nil))]
    (is (= :borrowed-read (an/param-use (rd "(fn [e] (+ (key e) (val e)))") 0)))
    (is (= :escapes (an/param-use (rd "(fn [e] (reset! u3.own/reg e))") 0)))
    (is (= :escapes (an/param-use (rd "(fn [e] (fn [] e))") 0)))
    ;; u5's report (11:05 PM ET): a destructured name is a part of the argument, so returning it borrows; the
    ;; pattern's own :as name is the argument itself and a vector pattern's rest a view that holds it, so either escapes
    (is (= :borrowed-read (an/param-use (rd "(fn [[k x]] x)") 0)))
    (is (= :borrowed-read (an/param-use (rd "(fn [{:keys [a]}] a)") 0)))
    (is (= :escapes (an/param-use (rd "(fn [[k x :as all]] all)") 0)))
    (is (= :escapes (an/param-use (rd "(fn [{:keys [a] :as m}] m)") 0)))
    (is (= :escapes (an/param-use (rd "(fn [[k & r]] r)") 0)))
    (is (= :owned (an/own-of (rd "[1 2 3]") {:locals [] :ns nil :classes {}})) "a literal is fresh")
    (is (= :shared (an/own-of (rd "m") {:locals ["m"] :ns nil :classes {"m" :shared}}))
        "a read of a shared binding")))

;; the classification changes nothing a program answers
(defn- local-fns []
  {:q-local (fn [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))
   :r-captured (fn [n] (let [v (volatile! 0) g (fn [] @v)] (dotimes [i n] (vswap! v + i)) (g)))})
(def reg (atom nil))
(defn r-stored [n] (let [v (volatile! n)] (reset! reg v) @v))
(defn put-all [m ks] (if (seq ks) (put-all (assoc m (first ks) 1) (rest ks)) m))

(deftest every-fn-answers-clojures
  (let [fs (local-fns)]
    (is (= 4950 ((:q-local fs) 100)))
    (is (= 4950 ((:r-captured fs) 100))))
  (is (= 7 (r-stored 7)))
  (is (volatile? @reg) "the cell itself was stored")
  (let [m0 {:z 0}]
    (is (= {:z 0 :a 1 :b 1} (put-all m0 [:a :b])))
    (is (= {:z 0} m0) "a consumed argument the caller still names is not updated in place")))

;; ── step 6: L21 as a client. An argument at a :borrowed position of a callee's summary is a READ (lu-use-call reads
;; eo-borrowed-at? beside lu-noret?), and a callee whose every arity answers :fresh is fresh (lu-fresh-callee?)
(deftest l21-reads-the-summaries
  (let [saved @an/eo-table]
    (reset! an/eo-table nil)
    (an/eo-source-run! src)
    (is (an/eo-borrowed-at? "u3.own/size2" 1 0) "count only reads v")
    (is (an/eo-borrowed-at? "u3.own/head" 1 0) "an element escapes, v's own block does not")
    (is (an/eo-fresh-result? "u3.own/wrap") "a map the callee builds and returns")
    ;; NEGATIVE
    (is (not (an/eo-borrowed-at? "u3.own/add" 2 0)) "v is updated into the result")
    (is (not (an/eo-borrowed-at? "u3.own/stash" 1 0)) "stored in an atom")
    (is (not (an/eo-borrowed-at? "u3.own/ident" 1 0)) "returned")
    (is (not (an/eo-borrowed-at? "u3.own/size2" 2 0)) "no arity of two")
    (is (not (an/eo-borrowed-at? "u3.own/no-such" 1 0)) "no summary")
    (is (not (an/eo-fresh-result? "u3.own/ident")) "an alias of its parameter")
    (is (not (an/eo-fresh-result? "u3.own/add")) "[:reuse 0] is not fresh")
    (is (not (an/eo-fresh-result? "u3.own/reg")) "a cell, not a fn")
    (reset! an/eo-table saved)))
