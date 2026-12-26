(ns toolchain-over-test
  "vs.toolchain.over — THE DEFINITIONS ALONE (vs compile --over): the module a program's own definitions become, held on
   modules written here by hand. The whole route on a fresh install is aot/test/define-e.c's."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.over :as over]
            [vs.toolchain.wasm :as wasm]))

(defn- sec [id & parts] (let [p (b/join-bytes parts)] (b/join-bytes [(b/byte-str id) (b/uleb (count p)) p])))
(defn- nm [s] (b/join-bytes [(b/uleb (count s)) s]))
(defn- const [v] (b/join-bytes ["A" (b/sleb v)]))

(defn- delta
  "a module as the delta writes one: it imports c.f<fi> and c.g0, and its one function is `body`"
  [fi body]
  (let [code (b/join-bytes [(b/byte-str 0) body (b/byte-str 11)])]
    (b/join-bytes
     ["\u0000asm\u0001\u0000\u0000\u0000"
      (sec 1 (b/uleb 1) "`" (b/byte-str 0) (b/uleb 1) "\u007f")
      (sec 2 (b/uleb 2) (nm "c") (nm (str "f" fi)) (b/byte-str 0) (b/uleb 0) (nm "c") (nm "g0") (b/byte-str 3) "\u007f" (b/byte-str 1))
      (sec 3 (b/uleb 1) (b/uleb 0))
      (sec 10 (b/uleb 1) (b/uleb (count code)) code)])))

(defn- stream "one record's part of a stream, its leaves [[address text] …], then the run's end" [leaves]
  (b/join-bytes (concat [(b/uleb 1) (b/uleb 0) (b/uleb 0) (nm "f/0") (b/uleb (count leaves))]
                        (mapcat (fn [[a t]] [(b/uleb a) (nm t)]) leaves)
                        [(b/uleb 9) (b/uleb 0)])))

(deftest a-stream-s-leaves
  (is (= {70000 "user/f" 70016 ""} (over/stream-leaves (stream [[70000 "user/f"] [70016 ""]]))))
  (is (= {} (over/stream-leaves (stream []))))
  (is (thrown? :default (over/stream-leaves (b/join-bytes [(b/uleb 9)]))) "a tag it does not read is refused"))

(deftest a-leaf-is-a-global-by-its-order-of-use
  (let [body (b/join-bytes [(const 70016) (b/byte-str 26) (const 70000) (b/byte-str 26) (const 70016) (b/byte-str 26) (const 7)])
        {:keys [module texts funcs]} (over/relocate (delta 5226 body) {70000 "a" 70016 "b\u0000c" 70032 "unused"})
        m (wasm/parse module)
        [x e] (rest (wasm/body m 1))]
    (is (= ["b\u0000c" "a"] texts))
    (is (= [5226] funcs) "the base's functions it calls")
    (testing "the leaves follow the delta's own imports, so its functions and globals keep their numbers"
      (is (= ["f5226" "g0" "0" "1"] (mapv (fn [i] (let [[a z] (:name i)] (subs module a z))) (:imports m)))))
    (testing "each use reads its global (the delta's own is 0), and a constant that is no leaf stays"
      (is (= (b/join-bytes ["#" (b/uleb 1) (b/byte-str 26) "#" (b/uleb 2) (b/byte-str 26) "#" (b/uleb 1) (b/byte-str 26) (const 7) (b/byte-str 11)])
             (subs module (inc x) e))))))

(deftest a-definition-with-no-leaf
  (let [d (delta 3 (const 70000))]
    (is (= {:module d :texts [] :funcs [3]} (over/relocate d {})))))

(deftest the-leaves-file
  (is (= "vs-defs-v1 5226 5227 2\n1\na\n3\nb\u0000c\n" (over/leaves-file 5226 5227 ["a" "b\u0000c"])))
  (is (= "vs-defs-v1 1 2 0\n" (over/leaves-file 1 2 []))))
