;; vs-test-host: native
(ns cc-big-library-test
  "A LIBRARY OVER 128 MB, joined by the C compiler an install brings (toolchain/cc-wasm/cc-wasm-boot.c of that name). wasmtime
   refuses one read or write of more than 128 MB unless it is told otherwise, and an older wasmtime ends on the option that
   tells it: so the option is given to a linker, by a wasmtime that knows it, and to nothing else."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def boot "src/engine/aot/out/cc-wasm-boot")
(def here "the working directory's own name: the test sees that directory alone, as /"
  (delay (str/trim (:out (h/proc-run ["pwd"] {:in :null :out :capture})))))
(defn- cc [env & args] (h/proc-run (vec (cons (str @here "/" boot) args)) {:in :null :out :capture :err :capture :env env}))
(defn- ready? [] (and (fs/file? boot) (= 0 (:exit (cc {"VS_CC_WASM_NO_FETCH" "1"} "--ready")))))
(defn- scratch [n]
  (h/proc-run ["mkdir" "-p" ".work"] {})
  (or (fs/temp-dir ".work" n) (throw (ex-info "no scratch directory under .work" {}))))

(deftest one-library-over-128-mb
  (if-not (ready?)
    (is true "no C compiler stands in this tree: nothing to run")
    (let [d (scratch "vs-cc-big") at (str @here "/" d "/")]
      (try
        (fs/write-file (str d "/big.c") "const char big[136314880] = {7};\n")
        (is (= 0 (:exit (cc {} "-c" (str at "big.c") "-o" (str at "big.o")))) "one object of 130 MB")
        (let [r (cc {} "-shared" "-nostdlib" (str at "big.o") "-o" (str at "big.so"))]
          (is (= [0 ""] [(:exit r) (str (:err r))]))
          (is (< 136314880 (or (fs/size (str d "/big.so")) 0)) "all of it is written"))
        (finally (fs/rm-rf d))))))

(deftest many-objects-in-one-library
  ;; A program over eve is 8,207 objects, whose names together are longer than 1 MB. The line clang prints for the linker was read
  ;; into a buffer of that size: the name in which it ended was cut in two, and the linker found no such file (2027-01-01).
  (if-not (ready?)
    (is true "no C compiler stands in this tree: nothing to run")
    (let [d (scratch "vs-cc-many") long-name (apply str (repeat 150 "o")) at (str @here "/" d "/")]
      (try
        (fs/write-file (str d "/e.c") "\n")
        (is (= 0 (:exit (cc {} "-c" (str at "e.c") "-o" (str at long-name ".o")))))
        (fs/write-file (str d "/names") (apply str (repeat 8207 (str "\"" at long-name ".o\"\n"))))
        (is (< 1048576 (or (fs/size (str d "/names")) 0)))
        (let [r (cc {} "-shared" "-nostdlib" (str "@" at "names") "-o" (str at "many.so"))]
          (is (= [0 ""] [(:exit r) (str (:err r))])))
        (finally (fs/rm-rf d))))))

;; In wasmtime's place: it answers `run -S help` with the option or without, and says how it was called for anything else.
(def stand-in "#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int n, char **a) {
  if (n == 4 && !strcmp(a[3], \"help\")) { printf(\"  -S  cli=y\\n%s\", getenv(\"KNOWS\") ? \"  -S  hostcall-fuel=N -- Fuel\\n\" : \"\"); return 0; }
  for (int i = 1; i < n; i++) if (!strcmp(a[i], \"-###\")) { fprintf(stderr, \" \\\"/x/ld.lld\\\" \\\"-o\\\" \\\"y\\\"\\n\"); return 0; }
  for (int i = 1; i < n; i++) printf(\"%s \", a[i]);
  return 0;
}
")

(deftest only-a-wasmtime-that-knows-the-option-is-given-it
  (if-not (ready?)
    (is true "no C compiler stands in this tree: nothing to run")
    (let [d (scratch "vs-cc-old") at (str @here "/" d "/")
          env {"WASMTIME_BIN" (str at "wasmtime") "VS_CC_WASM" (str at "w.c") "VS_CC_WASM_PRECOMPILED" "0" "VS_CC_WASM_NO_FETCH" "1"}
          called (fn [env & args] (str (:out (apply cc env args))))]
      (try
        (fs/write-file (str d "/w.c") stand-in)
        (is (= 0 (:exit (cc {} (str at "w.c") "-o" (str at "wasmtime")))))
        (testing "a link"
          (let [old (called env "-shared" (str at "w.o") "-o" (str at "w.so"))
                new (called (assoc env "KNOWS" "1") "-shared" (str at "w.o") "-o" (str at "w.so"))]
            (is (str/includes? old "--argv0 ld.lld ") old)
            (is (not (str/includes? old "hostcall-fuel")) old)
            (is (str/includes? new "-S hostcall-fuel=4294967296 ") new)))
        (testing "a compile does not ask"
          (let [c (called (assoc env "KNOWS" "1") "-c" (str at "w.c") "-o" (str at "w.o"))]
            (is (str/includes? c "--argv0 clang ") c)
            (is (not (str/includes? c "hostcall-fuel")) c)))
        (finally (fs/rm-rf d))))))
