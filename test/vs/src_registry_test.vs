;; src_registry_test.vs — vs.src-api's registry: the atom {ns -> {:source :file :version :cst …}}, the cache it is,
;; and the two properties the work asks of it.
;;
;;   ROUND TRIP  parse -> edit -> print -> re-parse is stable: every write's file re-parses losslessly (cst-to-string
;;               of its parse is the file, byte for byte), and the def a write formatted is a fixed point of the
;;               formatter (formatting it again is byte-identical).
;;   NO TORN STATE  a reader of the atom never sees an entry whose parts disagree — :source vs :cst (the CST prints
;;               the source), vs :index (the index's defs are the CST's), vs :doc (the rope prints the source), vs its
;;               hash (the file's :sig while the entry is clean, the buffer's :bhash while it is dirty), and
;;               :version never moves back. Compiled programs run one thread (thread.vs: no executable spawn on the
;;               pinned wasmtime), so the readers here are the ones that can run DURING a swap!: the validator (before
;;               the new state is committed), a watch (after), and the swap function itself (reading the atom while it
;;               computes) — every write, load and undo of a session of edits is checked from all three.
(ns src-registry-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cst :as cst]
            [vs.src-api :as api]
            [eve.text :as text]
            [java.io.File :as jf]))

(defn fixture [rel]
  (try (slurp (str "vs/test/src-editing/" rel))
       (catch Exception e (slurp (str "test/src-editing/" rel)))))

(def root "/.vs-src-test/registry")

(defn rm-rf! [p]
  (let [st (api/stat p)]
    (cond (nil? st) nil
          (= 3 (:type st)) (do (doseq [n (or (api/list-dir p) [])] (rm-rf! (str p "/" n))) (jf/-hrmdir p))
          :else (api/delete-file! p))))

(defn fresh! [files]
  (rm-rf! root)
  (api/mkdirs! (str root "/src"))
  (doseq [[name text] files] (api/write-file! (str root "/src/" name) text)))

(def fixtures [["app.vs" (fixture "app.vs")] ["helpers.vs" (fixture "helpers.vs")] ["weird.vs" (fixture "weird.vs")]])

;; ── the registry is an atom of {ns -> entry}, persisted ──────────────────────────────────────────────────────────

(deftest registry-shape
  (fresh! fixtures)
  (let [reg (api/make-registry {:cache (str root "/cache") :cwd root})
        k (api/load-file! reg (str root "/src/app.vs"))
        e (get @(api/registry-atom reg) k)]
    (is (= "test.app" k))
    (is (= (str root "/src/app.vs") (:file e)))
    (is (= 0 (:version e)))
    (is (= (fixture "app.vs") (:source e)))
    (is (= (fixture "app.vs") (cst/cst-to-string (:cst e))))
    (is (= ["config" "create-user" "validate-user" "process-users" "summarize" "secret-key" "multi-arity"
            "with-conditions" "data" "deeply-nested"]
           (api/list-defs reg k)))
    (testing "every entry of a project, keyed by its ns"
      (api/load-file! reg (str root "/src/helpers.vs"))
      (api/load-file! reg (str root "/src/weird.vs"))
      (is (= #{"test.app" "test.helpers" "test.weird"} (set (keys @(api/registry-atom reg)))))))
  (rm-rf! root))

(deftest the-cache
  (fresh! fixtures)
  (let [cache (str root "/cache")
        r1 (api/make-registry {:cache cache :cwd root})]
    (doseq [[n _] fixtures] (api/load-file! r1 (str root "/src/" n)))
    (is (= (+ (count (fixture "app.vs")) (count (fixture "helpers.vs")) (count (fixture "weird.vs")))
           @(:parsed r1)))
    (testing "a second process's registry loads an unchanged file from the cache: nothing parsed"
      (let [r2 (api/make-registry {:cache cache :cwd root})
            k (api/load-file! r2 (str root "/src/app.vs"))]
        (is (= 0 @(:parsed r2)))
        (is (= 0 (:version (api/entry r2 k))))
        (is (nil? (:cst (api/entry r2 k))))
        (is (= (api/list-defs r1 "test.app") (api/list-defs r2 k)))
        (is (= "[name email]" (api/read-at r2 k "create-user" [3])))))
    (testing "a file changed outside the registry is a new version when next loaded"
      (api/write-file! (str root "/src/app.vs") (str (fixture "app.vs") "\n(def added 1)\n"))
      (let [r3 (api/make-registry {:cache cache :cwd root})
            k (api/load-file! r3 (str root "/src/app.vs"))
            e (api/entry r3 k)]
        (is (= 1 (:version e)))
        (is (= "external change" (:cause e)))
        (is (= "added" (last (api/list-defs r3 k))))))
    (testing "a file touched but unchanged is not"
      (let [t (slurp (str root "/src/helpers.vs"))]
        (api/write-file! (str root "/src/helpers.vs") t)
        (let [r4 (api/make-registry {:cache cache :cwd root})]
          (is (= 0 (:version (api/entry r4 (api/load-file! r4 (str root "/src/helpers.vs"))))))))))
  (rm-rf! root))

(deftest bytes-under-a-matching-signature
  (testing "bytes that are not the entry's under its size and mtime are re-read as a new version (never looped on)"
    (fresh! fixtures)
    (let [reg (api/make-registry {:cwd root})
          k (api/load-file! reg (str root "/src/app.vs"))]
      ;; the entry as an edit that kept the file's size and mtime would leave it: its hash is not the file's
      (swap! (api/registry-atom reg) update k
             (fn [e] (assoc e :source nil :sig [(nth (:sig e) 0) (nth (:sig e) 1) "0000000000000000"])))
      (is (= (fixture "app.vs") (api/entry-source reg k)))
      (is (= [1 "external change"] [(:version (api/entry reg k)) (:cause (api/entry reg k))]))
      (is (= (api/content-hash (fixture "app.vs")) (nth (:sig (api/entry reg k)) 2)))))
  (rm-rf! root))

;; ── round trip ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn round-trip-ok?
  "the file at p re-parses losslessly, and def nm in it is a fixed point of the formatter"
  [reg k nm]
  (let [src (api/entry-source reg k)
        text (api/def-text reg k nm)]
    (and (= src (cst/cst-to-string (cst/parse src)))
         (= text (api/format-form text)))))

(deftest round-trip
  (doseq [[name text] fixtures]
    (fresh! [[name text]])
    (let [reg (api/make-registry {:cwd root})
          p (str root "/src/" name)
          k (api/load-file! reg p)
          defs (api/list-defs reg k)]
      (testing (str name ": every def replaced by itself (the edit formats it)")
        (doseq [nm defs]
          (api/write-at! reg k nm [] (api/def-text reg k nm) "rt")
          (is (round-trip-ok? reg k nm) nm)))
      (testing (str name ": every def's head replaced at a path (form 0: the edit re-formats the def)")
        (doseq [nm defs]
          (let [head (api/read-at reg k nm [0])]
            (api/write-at! reg k nm [0] head "rt")
            (is (round-trip-ok? reg k nm) nm))))
      (testing (str name ": the whole file, after every edit, is the formatter's fixed point def by def")
        (let [src (api/entry-source reg k)]
          (api/save! reg k false)
          (is (= src (slurp p)))
          (doseq [nm defs] (is (= (api/def-text reg k nm) (api/format-form (api/def-text reg k nm))) nm))))))
  (testing "a removal and an insertion re-parse losslessly"
    (fresh! fixtures)
    (let [reg (api/make-registry {:cwd root})
          k (api/load-file! reg (str root "/src/app.vs"))]
      (api/write-at! reg k "with-conditions" [3 1] nil "rt")
      (api/write-at! reg k "config" [2 ":debug"] nil "rt")
      (api/insert-at! reg k "create-user" "body-start" "(println   \"x\")" "rt")
      (api/insert-at! reg k "data" "before" "(def   before-data   1)" "rt")
      (let [src (api/entry-source reg k)]
        (is (= src (cst/cst-to-string (cst/parse src))))
        (api/save! reg k false)
        (is (= src (slurp (str root "/src/app.vs"))))
        ;; the defs these edits formatted (the others keep the fixture's own layout, not always the formatter's)
        (doseq [nm ["with-conditions" "config" "create-user" "before-data"]] (is (round-trip-ok? reg k nm) nm)))))
  (rm-rf! root))

(deftest insert-at-a-path
         ;; insert! at a path: a new member inside ONE big def — a wasm-DSL module's quoted module-form, whose members are
         ;; elements of its list. `after` follows the node; `before` goes above the comment lines sitting directly over it;
         ;; the new lines take the node's indentation where the formatter keeps the list's layout (a comment first: boot.vs's)
         (fresh! [["mod.vs"
                   (str "(ns test.mod {:vs/lang true})\n\n(def module-form\n  '(wasm/module\n"
                        "     ;; f's note\n     (wasm/defn- f [x]\n       (wasm/+ x 1))\n"
                        "     ;; h's note\n     (wasm/defn h []\n       0)))\n")]])
         (let [reg (api/make-registry {:cwd root})
               k (api/load-file! reg (str root "/src/mod.vs"))]
           (api/insert-in! reg k "module-form" [2 0 1] "after"
                           ";; g's note\n(wasm/defn- g [y] (wasm/* y 2))" "t")
           (api/insert-in! reg k "module-form" [2 0 3] "before"
                           "(wasm/import kernel/k [:i32])" "t")
           (let [src (api/entry-source reg k)
                 at (fn [s] (str/index-of src s))]
             (testing
               "the members, in order: f with its comment, g with its comment after f, the import above h's comment"
               (is (< (at ";; f's note") (at "wasm/defn- f") (at ";; g's note")
                      (at "wasm/defn- g") (at "wasm/import kernel/k")
                      (at ";; h's note") (at "wasm/defn h"))))
             (testing
               "every new line at its siblings' indentation"
               (is (str/includes? src
                                  "\n     ;; g's note\n     (wasm/defn- g [y]"))
               (is (str/includes? src
                                  "\n     (wasm/import kernel/k [:i32])\n     ;; h's note\n     (wasm/defn h []")))
             (testing
               "a path segment counts forms, so the module's list is [wasm/module f g import h]"
               (is (str/starts-with? (api/read-at reg k "module-form" [2 0 2])
                                     "(wasm/defn- g [y]"))
               (is (= "(wasm/import kernel/k [:i32])"
                      (api/read-at reg k "module-form" [2 0 3]))))
             (testing
               "the file re-parses losslessly and the edited def is the formatter's fixed point"
               (is (= src (cst/cst-to-string (cst/parse src))))
               (is (round-trip-ok? reg k "module-form")))
             (testing
               "a path that does not resolve, and a position a path cannot take, are refused by name"
               (is (= :refused
                      (try
                        (api/insert-in! reg k "module-form" [2 0 9] "after"
                                        "(x)" "t")
                        (catch :default e :refused))))
               (is (= :refused
                      (try
                        (api/insert-in! reg k "module-form" [2 0 1] "body-end"
                                        "(x)" "t")
                        (catch :default e :refused)))))))
         (rm-rf! root))

(deftest replace-at-a-path-keeps-the-indentation
         ;; a path replace inside a quoted list the formatter leaves as it stands (a comment first, as boot.vs's module-form):
         ;; the new node's continuation lines take the old node's indentation, not the column-0 layout they were written in
         (fresh! [["mod.vs"
                   (str "(ns test.mod {:vs/lang true})\n\n(def module-form\n  '(wasm/module\n"
                        "     ;; f's note\n     (wasm/defn- f [x]\n       (wasm/+ x 1))\n"
                        "     (wasm/defn h []\n       0)))\n")]])
         (let [reg (api/make-registry {:cwd root})
               k (api/load-file! reg (str root "/src/mod.vs"))]
           (api/write-at! reg k "module-form" [2 0 1]
                          "(wasm/defn- f [x]\n  (wasm/let [y 2]\n    (wasm/+ x y)))"
                          "t")
           (let [src (api/entry-source reg k)]
             (is (str/includes? src
                                "\n     ;; f's note\n     (wasm/defn- f [x]\n       (wasm/let [y 2]\n         (wasm/+ x y)))\n"))
             (is (str/includes? src "\n     (wasm/defn h []"))
             (is (= src (cst/cst-to-string (cst/parse src))))
             (is (round-trip-ok? reg k "module-form"))))
         (rm-rf! root))

(deftest replace-at-a-path-with-its-comments
         ;; a path replace whose new source has comment lines above its form: they replace the comment lines directly
         ;; over the node — whole-line comments (a comment after a form on its line is that form's). A new source
         ;; without comments leaves the lines over the node as they are; insert! before goes above the same run
         (fresh! [["mod.vs"
                   (str "(ns test.mod {:vs/lang true})\n\n(def module-form\n  '(wasm/module\n"
                        "     ;; the module\n     (wasm/defn a []\n       1)\n\n"
                        "     ;; the section\n     (wasm/defn h []\n       0)  ;; h's tail\n"
                        "     ;; f's note,\n     ;; two lines\n     (wasm/defn- f [x]\n       (wasm/+ x 1))))\n")]])
         (let [reg (api/make-registry {:cwd root})
               k (api/load-file! reg (str root "/src/mod.vs"))]
           (api/write-at! reg k "module-form" [2 0 3]
                          ";; f's new note\n(wasm/defn- f [x]\n  (wasm/+ x 2))"
                          "t")
           (let [src (api/entry-source reg k)]
             (testing
               "the new source's comment replaced the two lines over f, at f's indentation; h's tail stays on h's line"
               (is (str/includes? src
                                  (str "       0)  ;; h's tail\n     ;; f's new note\n"
                                       "     (wasm/defn- f [x]\n       (wasm/+ x 2))")))
               (is (not (str/includes? src "two lines")))
               (is (round-trip-ok? reg k "module-form"))))
           (api/write-at! reg k "module-form" [2 0 3]
                          "(wasm/defn- f [x]\n  (wasm/+ x 3))" "t")
           (api/insert-in! reg k "module-form" [2 0 2] "before"
                           "(wasm/import kernel/k [:i32])" "t")
           (let [src (api/entry-source reg k)]
             (testing
               "no comment in the new source: the note over f stays; insert! before h goes above h's comment, below a"
               (is (str/includes? src
                                  "     ;; f's new note\n     (wasm/defn- f [x]\n       (wasm/+ x 3))"))
               (is (str/includes? src
                                  "       1)\n\n     (wasm/import kernel/k [:i32])\n     ;; the section\n     (wasm/defn h []"))
               (is (round-trip-ok? reg k "module-form")))))
         (rm-rf! root))

;; ── no torn state ────────────────────────────────────────────────────────────────────────────────────────────────

(defn torn
  "what is torn in a registry state (nil when nothing is): every entry's :source against its :cst, :index, its rope
   (:doc, the buffer) and its hash — the file's (:sig) when the entry is clean, the buffer's (:bhash) when dirty"
  [m]
  (some (fn [[k e]]
          (let [src (:source e)]
            (cond
              (and (some? src) (some? (:cst e)) (not (= src (cst/cst-to-string (:cst e)))))
              [k :cst-is-not-the-source]
              (and (some? (:cst e)) (some? (:index e))
                   (not (= (vec (cst/list-defs (:cst e)))
                           (let [out (atom [])]
                             (api/each-row (:index e) "F" (fn [f] (if (= (api/-field f 2) "1")
                                                                    (swap! out conj (api/-unesc (api/-field f 1)))
                                                                    nil)))
                             @out))))
              [k :index-is-not-the-cst]
              (and (some? src) (some? (:sig e)) (not (:dirty e)) (not (= (nth (:sig e) 2) (api/content-hash src))))
              [k :sig-is-not-the-source]
              (and (some? src) (:dirty e) (not (= (:bhash e) (api/content-hash src))))
              [k :bhash-is-not-the-source]
              (and (some? src) (some? (:doc e)) (not (= src (text/text->string (:doc e) (or (:eol e) "\n")))))
              [k :rope-is-not-the-source]
              :else nil)))
        m))

(deftest no-torn-state
  (fresh! fixtures)
  (let [reg (api/make-registry {:cache (str root "/cache") :cwd root})
        a (api/registry-atom reg)
        seen (atom {:checks 0 :torn []})
        check! (fn [where m]
                 (swap! seen update :checks inc)
                 (let [t (torn m)] (if (nil? t) nil (swap! seen update :torn conj [where t]))))]
    ;; a reader before the commit (the validator sees the state about to be committed, and reads the atom — the
    ;; state a concurrent reader would see), and after it (a watch)
    (set-validator! a (fn [m] (check! :validator-new m) (check! :validator-current @a) true))
    (add-watch a ::reader (fn [_ _ old new]
                            (check! :watch-old old)
                            (check! :watch-new new)
                            (doseq [[k e] new]
                              (let [o (get old k)]
                                (if (and (some? o) (= (:file o) (:file e)) (< (:version e) (:version o)))
                                  (swap! seen update :torn conj [:version-went-back k])
                                  nil)))))
    (let [k (api/load-file! reg (str root "/src/app.vs"))
          h (api/load-file! reg (str root "/src/helpers.vs"))]
      (api/write-at! reg k "create-user" [3] "[name contact]" "t")
      (api/write-at! reg k "config" [2 ":host"] "\"example.com\"" "t")
      (api/write-at! reg k "multi-arity" [] nil "t")
      (api/insert-at! reg k "data" "after" "(def more 1)" "t")
      (api/rename-in! reg [k h] "test.app/summarize" "summarise")
      (api/undo! reg k)
      (api/undo! reg k)
      ;; an external change under an unsaved buffer: the buffer is kept
      (api/write-file! (str root "/src/app.vs") (str (api/entry-source reg k) "\n(def ext 0)\n"))
      (api/load-file! reg (str root "/src/app.vs"))
      (api/save! reg k true)
      (api/save! reg h false)
      ;; an external change to a saved file: a new version
      (api/write-file! (str root "/src/app.vs") (str (api/entry-source reg k) "\n(def ext 1)\n"))
      (api/load-file! reg (str root "/src/app.vs"))
      (api/entry-cst reg h)
      (testing "the swap function reads the atom too: its state is whole"
        (swap! a (fn [m] (check! :swap-fn m) (check! :swap-fn-deref @a) m))))
    (is (> (:checks @seen) 40))
    (is (= [] (:torn @seen))))
  (rm-rf! root))
