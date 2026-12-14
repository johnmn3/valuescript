;; gaps: TS-U2.13
(ns u2-delta-typed
  "U2 step 4, THE DELTA's refusal (docs/type-system/U2-unboxing.md §2.2 (c) THE LINK; C, ts/mailbox out/u2.md 2026-12-12
   4:52 AM ET): THE DELTA refuses a typed site, exit 84, naming the callee, the signature and the caller. Under `exec`,
   ty-typed-sigs answers none, so THE SESSION's own compiles never emit a typed site: one that reaches THE DELTA came from
   outside the session, and the refusal that names it is the rule for an unmatched typed-call (out/u2.md 3:45 AM ET).

   The record is built here, in the stream format THE LINK reads (vs.toolchain.stream): a fn def vs.user/caller whose body
   calls vs.user/step through the import u.t:ll>l (long,long>long, compact), its name const last. The link is THE LINK's
   delta flavor as THE SESSION's host runs it (src/term/hosts/c/vs-embed.c: `pairlink <builder> program delta <base>
   <first> <stream>`), under wasmtime with the builder's flags (scripts/vs-wasm-leg).

   A HOST DRIVER, not a deftest file: it runs programs (wat2wasm, wasmtime), and neither `vs test` nor `vs run` serves
   vs.host's proc family — MEASURED 2026-12-12 5:19 AM ET (`vs test`: WALLED, \"no host serves op family :proc\") and
   5:22 AM ET (`vs run`: RUN-TRIP, the same). Run it as test/hosts/session/rest_flavor.vs runs:

     bin/vs compile test/xfail/type-system/u2/u2_delta_typed.vs -o <out>/d.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ <out>/d.wasm <pair dir> <work parent>

   <pair dir> an absolute directory holding the builder valuescript.wasm (the shipped pair: <repo>/src/vs/kernel/wasm;
   a probe pair's directory), <work parent> an absolute directory the driver makes its work directory in. Prints `PASS` /
   `FAIL` per check and `U2-DELTA-TYPED: <passed>/<checks>`; exits 0 only when every check passes.
   Red until the pair carries boot.vs THE TYPED CALLS (ts/unit-2 c045f4bcd): the landing, or a probe pair. MEASURED
   2026-12-12 5:28 AM ET on the shipped pair (valuescript.wasm 95a011ef), these bytes by hand: THE DELTA exits 0, prints
   `X 1 0 0 0` (the typed import left an unresolved callee) and writes d0.wasm — the typed site is linked, not refused.
   Green, it moves to test/hosts/ (the default suite cannot run it)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]
            [vs.toolchain.bytes :as b]))

;; the session's address of the callee's name leaf: any address the record's leaf map names (pairlink interns the bytes)
(def leaf-addr 19845680)

(def wat
  (str "(module\n"
       "  (type $e (func (param i32 i32) (result i32)))\n"
       "  (type $t (func (param i64 i64 i32) (result i32 i64)))\n"
       "  (import \"env\" \"memory\" (memory 1 32768 shared))\n"
       "  (import \"u\" \"t:ll>l\" (func $step (type $t)))\n"
       "  (func $entry (type $e) (param i32 i32) (result i32)\n"
       "    i64.const 1 i64.const 2 i32.const " leaf-addr " call $step drop drop i32.const 0)\n"
       "  (export \"$entry\" (func $entry)))\n"))

(defn- stream
  "one record (form 0, kind 1: a fn def) named vs.user/caller, one leaf vs.user/step, its module m0.wasm of `modlen`
   bytes; an empty closure table; the window's end"
  [modlen]
  (b/join-bytes [(b/uleb 1) (b/uleb 0) (b/uleb 1) (b/uleb 14) "vs.user/caller"
                 (b/uleb 1) (b/uleb leaf-addr) (b/uleb 12) "vs.user/step"
                 (b/uleb modlen)
                 (b/uleb 2) (b/uleb 0)
                 (b/uleb 0)]))

(def want
  "X 5 0 0 vs.user/step: cannot link: typed-call long,long>long in vs.user/caller: no typed line of that signature")

(defn- check [label ok detail]
  (println (str (if ok "PASS " "FAIL ") label (if ok "" (str ": " detail))))
  ok)

(let [[pair parent] *command-line-args*
      _ (b/init-bytes!)   ;; put8's one-byte strings: without them every LEB128 byte writes as 0 (MEASURED, 5:29 AM ET)
      work (fs/temp-dir parent "u2-delta-typed")
      _ (fs/write-file (str work "/m0.wat") wat)
      asm (h/proc-run ["wat2wasm" "--enable-threads" (str work "/m0.wat") "-o" (str work "/m0.wasm")]
                      {:out :capture :err :capture :in :null})
      _ (fs/write-file (str work "/d0.rec") (stream (or (fs/size (str work "/m0.wasm")) 0)))
      r (h/proc-run ["wasmtime" "run" "-W" "threads=y" "-W" "shared-memory=y" "-W" "exceptions=y"
                     "-W" "max-wasm-stack=67108864" "--dir" (str work "::/") "--dir" (str pair "::/vs1")
                     (str pair "/valuescript.wasm")
                     "pairlink" "valuescript.wasm" "program" "delta" "0" "0" "d0.rec"]
                    {:out :capture :err :capture :in :null})
      line (some #(when (str/includes? % "cannot link: typed-call") %) (str/split-lines (str (:out r) "\n" (:err r))))
      oks [(check "the record module assembles" (= 0 (:exit asm)) (str (:err asm)))
           (check "THE DELTA exits 84" (= 84 (:exit r)) (str "exit " (:exit r) " · out: " (:out r) " · err: " (:err r)))
           (check "the refusal names the callee, the signature (the records' long form) and the caller" (= want line)
                  (str "got " (pr-str line)))
           (check "no delta module is written" (not (fs/file? (str work "/d0.wasm"))) "d0.wasm exists")]
      p (count (filter true? oks))]
  (fs/rm-rf work)
  (println (str "U2-DELTA-TYPED: " p "/" (count oks)))
  (System/exit (if (= p (count oks)) 0 1)))
