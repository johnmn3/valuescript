(ns eve-facade-macros-test
  "The public facades over eve that hold macros (vs.type, vs.compare, vs.deftype, vs.thread; eve.type under the first two)
   and THE SERVED STREAM (src/vs/eve_stream.vs, toolchain/eve-closure.txt). Two holds:
   1. each macro of these files expands in a program that calls it, and the expansion answers what eve's own does;
   2. a facade that holds a macro is one of the stream's sources. One that is not puts every program that reaches it,
      calling the macro or not, on the session's slower compile (vs.main.build/macro-source?): 101 of the suite's 127
      programs over eve took it for these four files' sake (measured 2026-12-25)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.compare :as c]
            [vs.deftype :as d]
            [vs.thread :as t]
            [vs.toolchain.session :as session]
            [vs.type :as ty]))

;; ── 1. the macros ───────────────────────────────────────────────────────────────────────────────────────────────

(defprotocol Area (area [x]) (side-count [x]))

(d/deftype Square [^:int32 side]
  Area
  (area [_] (* side side))
  (side-count [_] 4))

(defprotocol Doubled (doubled [x]))

(d/eve-extend-type Square
  Doubled
  (doubled [s] (* 2 (area s))))

(defprotocol Width (width [x]))

(d/extend-host-vectors Width
  (width [v] (count v)))

(deftest type-and-deftype
  (let [s (->Square 3)]
    (testing "vs.deftype/deftype, eve-extend-type, extend-host-vectors"
      (is (= 9 (area s)))
      (is (= 4 (side-count s)))
      (is (= 18 (doubled s)))
      (is (= 3 (width [1 2 3])))
      (is (= 2 (width (subvec [1 2 3] 1)))))
    (testing "vs.type/token and instance?"
      (is (= :eve-facade-macros-test/Square (ty/token Square)))
      (is (= (ty/token Square) (ty/type-token s)))
      (is (true? (ty/instance? :eve-facade-macros-test/Square s)))
      (is (false? (ty/instance? :eve-facade-macros-test/Square [3])))
      (is (true? (ty/instance-of? (ty/token Square) s))))))

(deftest compare-facade
  (is (neg? (c/compare 1 2)))
  (is (zero? (c/compare [1 "a"] [1 "a"])))
  (is (pos? (c/compare "b" "a"))))

(t/deftask add-tax [n] (+ n 7))
(t/defconveyed *rate* 2)

(deftest thread-macros
  (let [p (t/fixed-pool 2)]
    (try
      (testing "with-pool, future, pvalues"
        (t/with-pool p
          (is (= 42 (t/deref (t/future (* 6 7)))))
          (is (= [3 7] (vec (t/pvalues (+ 1 2) (+ 3 4)))))
          (testing "defconveyed: the binding reaches the task"
            (is (= 2 (t/deref (t/future *rate*))))
            (is (= 5 (binding [*rate* 5] (t/deref (t/future *rate*))))))))
      (testing "deftask: a fn, and registered by its name"
        (is (= 10 (add-tax 3)))
        (is (= 12 (t/deref (t/submit p add-tax [5])))))
      (testing "tfn: runs with the locals it closes over"
        (let [k 100] (is (= 101 (t/deref (t/submit p (t/tfn [] (inc k))))))))
      (testing "=>>: ->> over the pool"
        (is (= (->> (range 50) (map inc) (filter even?) (reduce +))
               (t/=>> (range 50) (map inc) (filter even?) (reduce +)))))
      (finally (t/shutdown! p)))))

;; ── 2. the list ─────────────────────────────────────────────────────────────────────────────────────────────────

;; the tree as this process sees it: relative to the cwd, or preopened as /
(def ^:private root (if (session/dir? "src/vs") "" "/"))
(defn- text-at [rel] (slurp (str root rel)))

(def ^:private closure (vec (remove str/blank? (str/split-lines (text-at "toolchain/eve-closure.txt")))))

(defn- code-lines [text] (map str/triml (remove (fn [l] (str/starts-with? (str/triml l) ";")) (str/split-lines text))))

(defn- facade-with-macro?
  "does the source define a macro over eve: a defmacro at a line's head, and an eve namespace in a require vector?"
  [text]
  (let [ls (code-lines text)]
    (and (boolean (some (fn [l] (str/starts-with? l "(defmacro ")) ls))
         (boolean (some (fn [l] (or (str/includes? l "[eve.") (str/includes? l "(eve."))) ls)))))

;; facades over eve that hold a macro and stay off the stream, each with its reason; an entry no longer true is a failure
(def ^:private not-served
  {"src/vs/alpha.vs" "eve.alpha brings eve.view, eve.tensor, eve.dataset and the network atom's libraries"
   "src/vs/protocol.vs" "no program of the suite reaches it"
   "src/vs/record.vs" "no program of the suite reaches it"
   "src/vs/stm.vs" "eve.stm brings the network atom's libraries"})

(deftest every-macro-facade-is-served
  (let [facades (filter (fn [f] (str/ends-with? f ".vs")) (sort (session/list-dir (str root "src/vs"))))
        with-macro (vec (filter (fn [f] (facade-with-macro? (text-at f))) (map (fn [f] (str "src/vs/" f)) facades)))
        served (set closure)]
    (testing "the check sees the facades it is about"
      (is (every? (set with-macro) ["src/vs/deftype.vs" "src/vs/thread.vs" "src/vs/type.vs"]) (pr-str with-macro)))
    (is (= (sort (keys not-served)) (sort (remove served with-macro)))
        "the facades over eve that hold a macro and are not in toolchain/eve-closure.txt are the ones named above")
    (testing "what they stand on is served too, before them"
      (is (= [] (vec (remove served ["vendor/eve/src/eve/type.cljc" "vendor/eve/src/eve/compare.cljc" "src/vs/compare.vs"]))))
      (let [at (zipmap closure (range))]
        (doseq [[a b] [["vendor/eve/src/eve/type.cljc" "src/vs/type.vs"] ["vendor/eve/src/eve/type.cljc" "vendor/eve/src/eve/compare.cljc"]
                       ["vendor/eve/src/eve/compare.cljc" "src/vs/compare.vs"] ["vendor/eve/src/eve/deftype.cljc" "src/vs/deftype.vs"]
                       ["vendor/eve/src/eve/thread.cljc" "src/vs/thread.vs"]]]
          (is (< (get at a 1000) (get at b -1)) (str a " before " b)))))))
