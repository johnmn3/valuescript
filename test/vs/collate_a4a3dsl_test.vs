(ns collate-a4a3dsl-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The collation of UP1 A4 (lazy seqs), UP1 A3 (the exception model) and the DSL backend over main, which carries
;; UP1 A1 (a keyword and a char are value classes of their own, never a string). Each deftest pins one interaction the
;; merges carried and the collation bake found: A3 and A4 were written on a base before
;; A1, A1 on one before A3. Operands go through `id` so no compile-time fold sees a constant.

(defn- id [x] x)

(defn- thrown
  "the value f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch :default e e)))

(defn- cls [f] (:vs-type (thrown f)))

(deftest a-runtime-raise-is-a-keyword-keyed-throwable
  ;; program-runtime's $throwable / $exinfo key the map with program keywords: a ':'-led string keys apart from the
  ;; keyword since A1, so (:vs-type e), ex-message, ex-data and a catch by class missed every runtime raise
  (testing "a raise program-runtime makes"
    (is (= "java.io.FileNotFoundException" (cls #(slurp (id "no-such-file-collate.txt")))))
    (is (= "no-such-file-collate.txt (No such file or directory)"
           (ex-message (thrown #(slurp (id "no-such-file-collate.txt"))))))
    (is (= :fnf (try (slurp (id "no-such-file-collate.txt")) (catch java.io.FileNotFoundException e :fnf)))))
  (testing "ex-info and the reader's errors"
    (is (= {:k 1} (ex-data (ex-info (id "m") {:k 1}))))
    (is (= "m" (ex-message (ex-info (id "m") {}))))
    (is (= "clojure.lang.ExceptionInfo" (cls #(read-string (id "(1 2")))))
    (is (= :reader-exception (:type (ex-data (thrown #(read-string (id "(1 2")))))))))

(deftest a1-raises-carry-the-jdk-class
  ;; raises A1 added since A3's base threw strings: no instance a catch by class selects
  (is (= "java.lang.UnsupportedOperationException" (cls #(count (id :k)))))
  (is (= "java.lang.UnsupportedOperationException" (cls #(count (id \a)))))
  (is (= "java.lang.IllegalArgumentException" (cls #(first (id :k)))))
  (is (= "java.lang.ClassCastException" (cls #(subs (id 1) 0))))
  (is (= "java.lang.NullPointerException" (cls #(subs (id nil) 0))))
  (is (= :sioobe (try (subs (id "abc") 2 1) (catch StringIndexOutOfBoundsException e :sioobe))))
  (is (= :ioobe (try (subs (id "abc") 5) (catch IndexOutOfBoundsException e :ioobe))))
  (is (= "java.lang.IllegalArgumentException" (cls #(char (id 1114112)))))
  (is (= "java.lang.NullPointerException" (cls #(keyword (id "ns") (id nil)))))
  (is (= "java.lang.ClassCastException" (cls #(name (id 1)))))
  (is (= [:npe :npe] [(try (name (id nil)) (catch NullPointerException e :npe))
                      (try (namespace (id nil)) (catch NullPointerException e :npe))])))

(deftest a-lazy-realization-raise-is-selected-by-class
  ;; A4 raises where the seq is read; that raise is an IllegalArgumentException a catch by class selects (A3)
  (is (= :iae (try (doall (map inc (id 5))) (catch IllegalArgumentException e :iae))))
  (is (= :iae (try (mapcat identity (id 5)) :no-throw (catch IllegalArgumentException _ :iae))))
  (is (true? (instance? IllegalArgumentException (try (doall (mapcat identity (id 0))) (catch Throwable e e)))))
  (is (= :t (try (vec (filter odd? (id 5))) (catch Throwable _ :t))))
  (is (= "java.lang.ClassCastException" (cls #(doall (repeat (id "x") 1)))))
  ;; A4's repeat raises nil as Clojure's NullPointerException, any other non-number as a ClassCastException (UP1 c4367)
  (is (= :npe (try (repeat (id nil) :a) :no-throw (catch NullPointerException _ :npe)))))

(deftest a-catch-of-js-error-takes-the-cljs-shims-errors
  ;; the CLJS dialect's shims raise js-error boxes, {:vs-type "js.TypeError" …} (vs.cljs `js-error`); A3 reads
  ;; (catch js/Error e) as java.lang.Throwable, and vs.core's table places the JS errors under it (not under Exception)
  (is (= :caught (try (throw (id {:vs-type "js.TypeError" :message "t"})) (catch js/Error e :caught))))
  (is (= :caught (try (throw (id {:vs-type "js.URIError" :message "u"})) (catch js/Error e :caught))))
  (is (= :not-exc (try (throw (id {:vs-type "js.RangeError" :message "r"})) (catch Exception e :exc) (catch :default e :not-exc)))))

(deftest keep-indexed-is-the-lazy-row
  ;; main's eager keep-indexed and A4's lazy row were both in core.vs, and the first defn is the one bound
  (is (= [0 2 4] (vec (take 3 (keep-indexed (fn [i x] (when (even? i) x)) (range))))))
  (is (= [:a :c] (vec (keep-indexed (fn [i x] (when (even? i) x)) (id [:a :b :c]))))))

(deftest a-colon-led-string-is-a-string
  ;; A1: a keyword is never a ':'-led string, so count reads one as text (the A3 merge re-added the refusal)
  (is (= 4 (count (id ":abc"))))
  (is (= 4 (apply count [(id ":abc")]))))

(deftest the-merged-forms-read-whole
  ;; deref, realized? and symbol each lost a closing paren in the A3 merge (main's side one level deeper than the
  ;; closing line A3's side kept): the corpus did not read
  (is (= "java.lang.ClassCastException" (cls #(deref (id 5)))))
  (is (= 1 @(reduced (id 1))))
  (is (= "java.lang.ClassCastException" (cls #(realized? (id 5)))))
  (is (false? (realized? (map inc (id [1 2])))))
  (is (= "java.lang.IllegalArgumentException" (cls #(symbol (id 5)))))
  (is (= 'a/b (symbol (id :a/b)))))

(deftest a-map-seq-entry-keys-by-content
  ;; a map's seq is a kernel LIST whose nodes hold each entry inline, and program-runtime keyed that inline copy by
  ;; where it sat (its +16 self-reference is the original block's): A4's lazy rows read a map through its seq, so a set
  ;; or a map keyed by what they yield lost every entry (UP1 c3349); `(set (seq m))` missed on main already
  (is (= #{[:a 1] [:b 2]} (set (distinct (id {:a 1 :b 2})))))
  (is (contains? (set (seq (id {:a 1}))) [:a 1]))
  (is (contains? (set (take 1 (id {:a 1}))) [:a 1]))
  (is (= :x (get {(first (seq (id {:a 1}))) :x} [:a 1])))
  (is (= :x (get {[:a 1] :x} (first (seq (id {:a 1}))))))
  (is (contains? (set [(vec (seq (id {:a 1})))]) [[:a 1]]))
  (is (= 1 (get (frequencies (seq (id {:a 1}))) [:a 1])))
  (is (= [[:a 1]] (vec (distinct (concat (seq (id {:a 1})) [[:a 1]]))))))

(deftest the-atom-rows-refuse-a-non-atom
  ;; the swap! / reset! / compare-and-set! rows read their operand AS an atom block: `(swap! 1 inc)` read and wrote a
  ;; 256-B "atom" in the slab header (the collation answered 1; main trapped; A3's work raised only because the bytes
  ;; it read were no number — UP1 c5847). program-runtime's atom reads now refuse anything but an atom or a volatile.
  (is (= :cce (try (swap! (id 1) inc) (catch ClassCastException e :cce))))
  (is (= :cce (try (reset! (id 1) 2) (catch ClassCastException e :cce))))
  (is (= :cce (try (compare-and-set! (id 1) 1 2) (catch ClassCastException e :cce))))
  (is (= :npe (try (swap! (id nil) inc) (catch NullPointerException e :npe))))
  (is (= 2 (swap! (atom (id 1)) inc)))
  (is (= 2 (vswap! (volatile! (id 1)) inc)))
  (is (= 3 (force (delay (+ (id 1) 2))))))
