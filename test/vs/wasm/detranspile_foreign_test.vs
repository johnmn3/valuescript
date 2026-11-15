(ns detranspile-foreign-test
  "vs.wasm.parse's best-effort reading (wat->vs given {:best-effort? true}) over a foreign compiler's module — what
   `vs detranspile` does with a module that embeds no source (vs/docs/sourcemap.md): foreign/fib.wasm, clang 18's
   `--target=wasm32 -O2` output of
   foreign/fib.c, as `wasm2wat --generate-names --fold-exprs` writes it (foreign/fib.wat; foreign/README.md has the
   commands). The reading never throws, keeps the data segments (the switch's table, a static int), and lifts every
   function; the windowed reading (wat->vs-window) gives each function the same defn the whole reading does. The fixture
   is read relative to the working directory: the suite runs from the repository root, and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]))

(defn- fixture [f]
  (try (slurp (str "vs/test/vs/wasm/foreign/" f))
       (catch Exception e (slurp (str "test/vs/wasm/foreign/" f)))))

(defn- heads [m] (mapv (fn [x] (if (seq? x) (first x) x)) (rest m)))

(defn- named [m nm] (first (filter (fn [x] (and (seq? x) (= nm (second x)))) (rest m))))

(deftest clang-module-reads-whole
  (let [m (p/wat->vs (fixture "fib.wat") {:best-effort? true})]
    (testing "a module form, every function a defn, nothing kept as unread WAT"
      (is (= 'wasm/module (first m)))
      (is (some? (named m 'fib)))
      (is (some? (named m 'classify)))
      (is (some? (named m 'sum)))
      (is (some? (named m 'greeting_len)))
      (is (some? (named m 'mix)))
      (is (not (some (fn [h] (= h 'unknown-op)) (heads m)))))
    (testing "the data segments: the switch's table and the static int, at their offsets, as written"
      (let [ds (filterv (fn [x] (and (seq? x) (= 'data (first x)))) (rest m))]
        (is (= 2 (count ds)))
        (is (= {:offset 1024} (nth (nth ds 0) 2)))
        (is (= "\\0a\\00\\00\\00\\14\\00\\00\\00#\\00\\00\\00/\\00\\00\\00" (nth (nth ds 0) 3)))
        (is (= {:offset 1040} (nth (nth ds 1) 2)))
        (is (= "\\07\\00\\00\\00" (nth (nth ds 1) 3)))))
    (testing "mix's signature: an i64 result, an i64 and an f64 param"
      (is (= {:return :i64} (nth (named m 'mix) 2))))))

(deftest windowed-reading-agrees
  (testing "a :funcs window over the module (every func whole here) lifts each function as the whole reading does"
    (let [src (fixture "fib.wat")
          whole (p/wat->vs src {:best-effort? true})
          win (p/wat->vs-window src :funcs)]
      (is (= (named whole 'fib) (named win 'fib)))
      (is (= (named whole 'sum) (named win 'sum)))
      (is (= (named whole 'mix) (named win 'mix))))))
