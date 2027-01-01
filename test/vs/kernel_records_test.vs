(ns kernel-records-test
  "THE FOLD's records writer (vs.toolchain.records/kernel-records): the port text, plan and bodies it refuses. Each refusal is
   one of the Python tool's it replaced (git show 5febf4addbf:toolchain/kernel-records). MEASURED before (2026-12-25): the
   port had lost three. It wrote a ground row whose symbol holds a `#`, which ends the row where the bake reads it; it
   wrote ground-rows without its guards or its leg names where a def or a key of leg-names is absent; and it read a body of
   an odd number of hex digits, or of digits that are no hex, as some other body. The records committed under it were read
   back against the old tool's: the same."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as records]))

(def minter (apply str (repeat 64 "a")))
(def defns-text ["(wasm/defn f1 [a] a)" "(wasm/defn- f2 {:export \"prog:f2/1\"} [a] a)"])

(def rows "[[\"get\" 2 \"prog:get/2\" \"CUR\" \"why # it is there\"] [\"nth\" 2 \"prog:nth/2\" {:pos [1] :nil [2]}]]")
(def guards "[[\"CUR\" {:pos [1]} \"a cursor\"]]")
(def legs "{:legs {\"d.op1\" \"deref\"} :byname {\"u.f1\" 1} :direct {\"u.d1\" 1}}")

(defn- data-def [nm v] (if (nil? v) "" (str "\n(def " nm "\n  \"doc\"\n  '" v ")\n")))
(defn- port-text [r g l] (str "(ns vs.kernel.wasm.fixture)\n" (str/join "\n" defns-text) "\n"
                              (data-def "ground-rows" r) (data-def "ground-guards" g) (data-def "leg-names" l)))

(defn- write!
  "kernel-records over a fixture port of that text and those bodies -> the context record's text, or what it refused with"
  [text bodies]
  (let [d ".work/kernel-records-test" vs (str d "/vs") port (str vs "/src/fixture.vs") plan (str d "/plan") root (str d "/records")
        spans (map (fn [t] (let [s (str/index-of text t)] (str s " " (+ s (count t))))) defns-text)]
    (records/rm-tree! d)
    (records/mkdirs! (str vs "/src")) (records/mkdirs! plan) (records/mkdirs! root)
    (records/write-bytes! port text)
    (records/write-bytes! (str plan "/defns") (str (str/join "\n" spans) "\n"))
    (records/write-bytes! (str plan "/context") "IMPORTS\n")
    (records/write-bytes! (str d "/bodies") bodies)
    (try
      (do (with-out-str (records/kernel-records vs port "vs.kernel.wasm.fixture" plan (str d "/bodies") minter root root))
          (records/read-bytes (str root "/vs.kernel.wasm.fixture/module-form/record")))
      (catch Exception e (str "REFUSED " (ex-message e))))))

(def bodies "K 0 f1 000b\nK 1 f2 0020000b\n")
(defn- refused? [t why] (and (str/starts-with? t "REFUSED ") (str/includes? t why)))

(deftest a-whole-port-is-written
  (let [t (write! (port-text rows guards legs) bodies)]
    (is (= ["link ground get 2 prog:get/2 CUR  # why # it is there" "link ground nth 2 prog:nth/2 pos=1,nil=2"
            "link guard CUR pos=1  # a cursor" "link leg d.op1 deref" "link leg u.f1 1 byname" "link leg u.d1 1 direct"]
           (vec (filter (fn [l] (or (str/starts-with? l "link ground ") (str/starts-with? l "link guard ") (str/starts-with? l "link leg ")))
                        (str/split t #"\n"))))))
  (testing "a port with no ground-rows has no data lines"
    (is (not (str/includes? (write! (port-text nil nil nil) bodies) "link ground ")))))

(deftest a-token-that-ends-its-line-early-is-refused
  (is (refused? (write! (port-text "[[\"a#b\" 2 \"prog:get/2\"]]" guards legs) bodies) "carries a `#`"))
  (is (refused? (write! (port-text "[[\"\" 2 \"prog:get/2\"]]" guards legs) bodies) "token is empty")))

(deftest a-table-there-in-part-is-refused
  (is (refused? (write! (port-text rows nil legs) bodies) "ground-guards"))
  (is (refused? (write! (port-text rows guards nil) bodies) "leg-names"))
  (is (refused? (write! (port-text rows "[[\"CUR\" {:pos [1]}]]" legs) bodies) "is not 3 values"))
  (doseq [k [":legs" ":byname" ":direct"]]
    (is (refused? (write! (port-text rows guards (str/replace legs k ":gone")) bodies) k))))

(deftest a-body-that-is-no-hex-is-refused
  (is (refused? (write! (port-text nil nil nil) "K 0 f1 000b4\nK 1 f2 0020000b\n") "no hex"))
  (is (refused? (write! (port-text nil nil nil) "K 0 f1 00zb\nK 1 f2 0020000b\n") "no hex")))

(deftest bodies-are-counted-against-defns
  (is (refused? (write! (port-text nil nil nil) "K 0 f1 000b\n") "bodies 1, defns 2"))
  (is (refused? (write! (port-text nil nil nil) "K 0 f1 000b\nK 1 other 000b\n") "does not name other")))
