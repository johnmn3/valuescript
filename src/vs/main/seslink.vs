;; seslink.vs — THE SESSION's dev image linked by the front itself (ns vs.main.seslink): scripts/vs-wasm-leg's
;; macro_image_link — `records.py linkstream` + `BYFORM_LINK_POLICY=redef BYFORM_LINK_PURPOSE=macro-image
;; KERNEL_KEYSTREAM=1 toolchain/byform-link` and the template its toolchain/bake-cut builds — with no bash or Python on
;; the path (operator ruling, 2026-11-24). The steps, tools, arguments and verdicts are byform-link's and bake-cut's, in
;; their order; what was Python or bash is VS here:
;;
;;   records.py linkstream             vs.toolchain.records/linkstream, in-process (byte-identical, stream 5)
;;   the six kernel modules            kernel-assemble.vs k1 records:records/vs.kernel.wasm.<port> — every port, mesh
;;                                     included, from its records (bake-cut's dsl-emit + wat2wasm arm is not taken: a
;;                                     port with no records stops the link, named)
;;   serving-table.py                  vs.toolchain.serving/table, in-process (byte-identical on C4's inputs)
;;   the seals (symtab.vs seal)        vs.toolchain.seal, in-process over the module's own `symtab -` image
;;   the sha256 tool                   the front's file-sha (vs.crypto)
;;   `wasmtime compile` (VALID)        the native build of the image (the object THE SESSION loads anyway)
;;   cp / mv / rm / mkdir              the WASI arms (vs.main.fs)
;;
;; Every other step is the toolchain program the bash runs (wat-port.vs generated, kernel-assemble.vs, bake.vs assemble,
;; dropdel.vs, the template's own pairlink and symtab verbs, unresolved.vs), compiled by the front's vs-tool and run on
;; the native engine. The one host program besides the engine is `ln -sfn ../.. <root>/vs`, the layout the toolchain
;; names its files in (dropdel reads <repo>/vs/.dropdel-declared and the corpus there): the runtime has no symlink arm.
;; The link itself is `link-stream!` (any policy, any work dir): `link!` runs it for THE SESSION's :redef dev image, and
;; `vs build --link` (toolchain/vs-build.vs) runs it for the :direct pair behind the two byform-link steps it keeps
;; around the link (check-procedure-current and price-guard, neither of which changes a byte).
;; The front's compile is reached through `ops`, a map the caller (vs.main.build) builds: this namespace requires none
;; of it.

(ns vs.main.seslink
  "THE SESSION's `:redef` dev image linked in-process from the records tree (macro_image_link, natively)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]
            [vs.toolchain.records :as records]
            [vs.toolchain.seal :as seal]
            [vs.toolchain.serving :as serving]))

(def ports ["boot" "slab-io" "vars" "program-runtime" "closures" "mesh"])

(defn- lines [s] (if (or (nil? s) (= s "")) [] (str/split-lines s)))

(defn bytes-layer-equal?
  "byform-link's preflight: src/vs/toolchain/bytes.vs from its `;; ── bytes ` line to its end equals bake.vs's lines
   from that line up to (not including) the line before its `;; ── wasm modules` line"
  [vsroot]
  (let [bytes-ls (lines (fs/read-text (str vsroot "/src/vs/toolchain/bytes.vs")))
        bake-ls (lines (fs/read-text (str vsroot "/src/vs/toolchain/bake.vs")))
        from (fn [ls] (drop-while (fn [l] (not (str/starts-with? l ";; ── bytes "))) ls))
        a (vec (from bytes-ls))
        b (let [xs (vec (from bake-ls))
                e (loop [i 1] (cond (>= i (count xs)) nil (str/starts-with? (nth xs i) ";; ── wasm modules") i :else (recur (inc i))))]
            (when e (subvec xs 0 (max 0 (dec e)))))]
    (and (seq a) b (= a b))))

(defn link-stream!
  "byform-link's steps over the link stream <stream> into <lw> (byform.wasm, .symtab, .names, .rec, byform-link.log)
   under the link policy `policy` (\"direct\": the probe and landing pair; \"redef\": every call of a stream def through its
   table slot, the dev image): the template built from records (bake-cut), the dropdel → pairlink → seal →
   dropdel --verify rounds, VALID, the unresolved-callees read and THE ARM CHECK. <root> is the link layout
   (<root>/vs the tree: dropdel reads <repo>/vs/.dropdel-declared). `ops` as link!'s, plus :what (the artifact's name in
   a refusal, default \"the macro image\"). nil, or throws {:seslink true} with the reason logged"
  [ops vsroot root lw stream policy]
  (let [log! (:log ops)
        now (or (:now ops) (fn [] 0))
        t0 (now)
        logf (str lw "/byform-link.log")
        say (fn [s] (fs/append-file logf (str s " (+" (quot (- (now) t0) 1000) "s)\n")))
        fail (fn [s] (say (str "FATAL " s)) (log! (str "vs: " (or (:what ops) "the macro image") " did not link: " s " (" logf ")")) (throw (ex-info s {:seslink true})))
        run (fn [opts module args popts] ((:run ops) opts module args popts))
        tool (fn [name src] (or ((:tool ops) name src) (fail (str "compile " src))))
        dirvs ["--dir" (str vsroot "::/")]
        dirall ["--dir" "/::/"]
        seal! (fn [module]
                ;; the module's own `symtab -` verb, run from its directory preopened as `/`, then the seal
                (let [d (fs/dirname module) stem (.slice module 0 (- (.-length module) 5)) img (str stem ".img")
                      r (run ["--dir" (str d "::/")] module ["symtab" "-"] {:cwd d :in :null :out :file :out-file img :err :capture})
                      ib (fs/read-text img) mb (fs/read-text module)]
                  (when-not (and (= 0 (:exit r)) ib mb) (fail (str "the seal of " module ": symtab - rc " (:exit r) " " (:err r))))
                  (when-let [why (seal/image-refusal ib)] (fail (str "the seal of " module ": " why)))
                  (fs/write-file (str stem ".symtab") (seal/seal-bytes (.-length mb) ((:sha ops) module) ib))
                  (say (str "SYMTAB-SEAL: " stem ".symtab (" (.-length ib) " B table of " (fs/basename module) ")"))))]
    (fs/mkdirs lw)
    ;; ── the preflight (the bytes layer; the K1 runtime) ──
    (when-not (bytes-layer-equal? vsroot)
      (fail "vs.toolchain.bytes is not bake.vs's byte layer (copy bake.vs's ';; ── bytes' section through jget into bytes.vs)"))
    (say "preflight: bytes layer EQUAL")
    (when-not (str/includes? (or (fs/read-text (str vsroot "/src/vs/kernel/wasm/runtime.wasm")) "") "ks_lowered")
      (fail "KERNEL_KEYSTREAM=1 over a plaintext runtime.wasm (no ks_lowered export)"))
    (say (str "KERNEL_KEYSTREAM=1 · kernel.wasm sha " (.slice ((:sha ops) (str vsroot "/src/vs/kernel/wasm/kernel.wasm")) 0 16)))
    ;; ── THE TEMPLATE, built from records (bake-cut) ──
    ;; RESUMABLE (John 2026-12-11, every step under 5 minutes): a link run killed past a phase resumes from the work dir's
    ;; phase marks (link! keys the work dir by the image key, so the same records resume the same link); a phase without
    ;; its mark is redone whole. template.built names the template's sha: kept when the file still has it.
    (if (and (:resume ops) (fs/file? (str lw "/template.wasm")) (fs/file? (str lw "/template.symtab"))
             (= (str/trim (or (fs/read-text (str lw "/template.built")) "")) ((:sha ops) (str lw "/template.wasm"))))
      (say (str "TEMPLATE: resumed from this link's work dir — sha " (.slice ((:sha ops) (str lw "/template.wasm")) 0 16)))
    (let [tb (now)
          bc ".work/bake-cut"
          trel (str ".work/byform-link/" (fs/basename (fs/dirname lw)))
          wat-port (tool "wat-port" (str vsroot "/src/vs/kernel/wasm/wat-port.vs"))
          kasm (tool "kernel-assemble" (str vsroot "/toolchain/kernel-assemble.vs"))
          g (run dirvs wat-port ["generated" "src/vs/kernel/wasm/program_runtime.vs"] {:in :null :out :capture :err :capture})]
      (fs/mkdirs (str vsroot "/" bc "/wat"))
      (fs/mkdirs (str vsroot "/" trel))
      (when-not (= 0 (:exit g)) (fail (str "program_runtime.vs's generated NODE section is not current: " (:out g) (:err g))))
      (doseq [p ports]
        (when-not (fs/directory? (str vsroot "/records/vs.kernel.wasm." p))
          (fail (str "the " p " port has no records (records/vs.kernel.wasm." p "): the native link assembles every kernel port from its records")))
        (let [r (run dirvs kasm ["k1" (str "records:records/vs.kernel.wasm." p) (str bc "/wat/" p ".wasm")] {:in :null :out :capture :err :capture})]
          (when-not (= 0 (:exit r)) (fail (str "no " p " module from its records: " (:out r) (:err r))))
          (say (str p ": " (or (last (filter (fn [l] (str/starts-with? l "KERNEL-ASSEMBLE: ")) (lines (:out r)))) "")))))
      (say (str/trimr (with-out-str (serving/table vsroot (str vsroot "/" bc "/serving.tsv")))))
      (let [bake (tool "bake" (str vsroot "/toolchain/bake.vs"))
            r (run dirvs bake ["assemble" (str bc "/wat") (str trel "/template.wasm")] {:in :null :out :capture :err :capture})]
        (when-not (and (= 0 (:exit r)) (fs/file? (str vsroot "/" trel "/template.wasm")))
          (fail (str "the template (bake assemble): " (:out r) (:err r))))
        (when-not (and (fs/rename (str vsroot "/" trel "/template.wasm") (str lw "/template.wasm"))
                       (fs/rename (str vsroot "/" trel "/template.names") (str lw "/template.names")))
          (fail "the template: move"))
        (fs/rm-rf (str vsroot "/" trel)))
      (seal! (str lw "/template.wasm"))
      (fs/write-file (str lw "/template.built") (str ((:sha ops) (str lw "/template.wasm")) "\n"))
      (say (str "TEMPLATE: built from records by this link — " (fs/size (str lw "/template.wasm")) " B sha "
                (.slice ((:sha ops) (str lw "/template.wasm")) 0 16) " in " (quot (- (now) tb) 1000) "s"))))
    ;; ── the rounds: dropdel → pairlink → seal → dropdel --verify ──
    (let [tpl (str lw "/template.wasm")
          dropdel (tool "dropdel" (str vsroot "/toolchain/dropdel.vs"))
          mods (filter (fn [nm] (and (str/starts-with? nm "m") (str/ends-with? nm ".wasm"))) (or (fs/list-names stream) []))]
      (say (str "stream: " (count mods) " modules"))
      (if (and (:resume ops) (fs/file? (str lw "/rounds.done")))
        (say "link rounds: resumed (rounds.done)")
      (do
      (when-not (and (:resume ops) (fs/file? (str lw "/round.1.sealed"))) (fs/unlink (str stream "/dropdel-keep.txt")))
      (loop [round 1]
        (if (and (:resume ops) (fs/file? (str lw "/round." round ".sealed")) (fs/file? (str stream "/all.symtab"))
                 (= (str/trim (or (fs/read-text (str lw "/round." round ".sealed")) "")) ((:sha ops) (str stream "/all.wasm"))))
          (say (str "link round " round ": pairlink + seal resumed"))
        (do
        (doseq [x ["dropdel.txt" "all.wasm" "all.symtab" "all.names"]] (fs/unlink (str stream "/" x)))
        (let [d (run dirall dropdel [tpl stream root] {:in :null :out :capture :err :capture})]
          (fs/append-file logf (str (:out d) (:err d)))
          (when-not (and (= 0 (:exit d)) (fs/file? (str stream "/dropdel.txt"))) (fail (str "dropdel round " round))))
        (let [tp (now)
              p (run ["--dir" (str stream "::/") "--dir" (str lw "::/vs1")] tpl
                     (-> ["pairlink" "template.wasm"] (into (case policy "redef" ["redef"] "byname" ["byname"] [])) (into ["drop" "dropdel.txt" "all.rec"]))
                     {:cwd stream :in :null :out :file :out-file (str stream "/out.txt") :err :file :err-file (str stream "/err.txt")})
              err (or (fs/read-text (str stream "/err.txt")) "")
              lz (filter (fn [l] (re-find #"^(L|D|Z) " l)) (lines err))]
          (say (str "pairlink rc=" (:exit p) " wall=" (quot (- (now) tp) 1000) "s " (str/join " " lz)))
          (when-not (and (= 0 (:exit p)) (fs/size (str stream "/all.wasm")) (pos? (fs/size (str stream "/all.wasm"))))
            (fail (str "pairlink rc=" (:exit p) " round " round " (" stream "/err.txt)")))
          (seal! (str stream "/all.wasm"))
          (fs/write-file (str lw "/round." round ".sealed") (str ((:sha ops) (str stream "/all.wasm")) "\n")))))
        (let [tpl-sha ((:sha ops) tpl)]
          (let [vmark (str lw "/round." round ".verified")
                asha ((:sha ops) (str stream "/all.wasm"))
                ;; RESUMABLE: a verify that passed on THIS all.wasm (the mark holds its sha) is not run again
                held? (and (:resume ops) (fs/file? vmark) (= (str/trim (or (fs/read-text vmark) "")) asha))
                v (if held?
                    {:exit 0 :out "" :err ""}
                    (run dirall dropdel ["--verify" tpl (str stream "/all.wasm") stream ((:sha ops) tpl) asha]
                         {:in :null :out :capture :err :capture}))
                verdict (:exit v)]
            (when (and (not held?) (= verdict 0)) (fs/write-file vmark (str asha "\n")))
            (fs/append-file logf (str (:out v) (:err v)))
            (say (str "link round " round ": pairlink " (or (first (filter (fn [l] (str/starts-with? l "L ")) (lines (or (fs/read-text (str stream "/err.txt")) "")))) "")
                      " · verify rc=" verdict))
            (cond (= verdict 0) (fs/write-file (str lw "/rounds.done") (str tpl-sha "\n"))
                  (and (= verdict 3) (< round 3)) (recur (inc round))
                  :else (fail (str "dropdel verify rc=" verdict " round " round)))))))))
    (doseq [x ["wasm" "symtab" "names" "rec"]]
      (when-not (fs/copy-file (str stream "/all." x) (str lw "/byform." x)) (fail (str "no all." x))))
    ;; ── VALID ──
    (let [bs ((:sha ops) (str lw "/byform.wasm"))]
      (if (and (:resume ops) (= (str/trim (or (fs/read-text (str lw "/valid.done")) "")) bs))
        (say "byform VALID: resumed (valid.done)")
        (do ((:valid ops) (str lw "/byform.wasm"))
            (fs/write-file (str lw "/valid.done") (str bs "\n")))))
    (say (str "byform VALID: " (fs/size (str lw "/byform.wasm")) " B sha " (.slice ((:sha ops) (str lw "/byform.wasm")) 0 16)))
    ;; ── the unresolved-callees read and THE ARM CHECK ──
    (let [un (tool "unresolved" (str vsroot "/toolchain/unresolved.vs"))
          img (str lw "/byform.wasm") nms (str lw "/byform.names")
          u (run dirall un [img nms (str vsroot "/.unresolved-callees")] {:in :null :out :capture :err :capture})
          a (run dirall un ["arms" img nms] {:in :null :out :capture :err :capture})
          tail (fn [r] (or (last (lines (str (:out r) (:err r)))) ""))]
      (fs/write-file (str lw "/byform-unresolved.log") (str (:out u) (:err u)))
      (fs/write-file (str lw "/byform-arms.log") (str (:out a) (:err a)))
      (say (str "unresolved callees rc=" (:exit u) ": " (tail u)))
      (say (str "arm check rc=" (:exit a) ": " (tail a)))
      (when-not (= 0 (:exit a))
        (fail (str "THE ARM CHECK: a name a member serves has no arm: "
                   (str/join " " (filter (fn [l] (re-find #"^ARM-(MISSING|DOUBLE) " l)) (lines (:out a))))))))
    (fs/write-file (str lw "/byform.stream") (str stream "\n"))
    (say "BYFORM-LINK DONE")
    nil))

(defn link!
  "The `:redef` dev image of the records tree at `vsroot` linked into the cache directory `c` (c/byform.wasm,
   .symtab, .names): link-stream! under the policy redef in <vsroot>/.work/dev-image/work.<n>, over the stream the
   records tree's linkstream writes there, the finished image moved into place whole. `ops`: {:run (fn [loader-opts
   module args proc-opts] → {:exit …}) a module on the native engine · :tool (fn [name src] → its compiled path, or nil)
   · :sha (fn [path] → hex) · :valid (fn [module] → true, or ends the front) · :log (fn [line]) a line to stderr · :now
   (fn [] → ms), optional}. The image's path, or nil with the reason on stderr (the link's log kept in its work dir)."
  [ops vsroot c]
  (let [log! (:log ops)
        now (or (:now ops) (fn [] 0))
        t0 (now)
        root (str vsroot "/.work/dev-image")
        ;; keyed by the image key (the cache dir's name: pair sha · records id), so a capped run's rerun resumes the
        ;; same link (link-stream!'s phase marks) instead of starting over
        w (let [k (str root "/work-" (fs/basename c))] (fs/mkdirs k) k)
        stream (str w "/stream")
        lw (str w "/link")
        logf (str lw "/byform-link.log")
        fail (fn [s] (fs/append-file logf (str "FATAL " s "\n")) (log! (str "vs: the macro image did not link: " s " (" logf ")")) (throw (ex-info s {:seslink true})))]
    (try
      (when-not (and (fs/directory? (str vsroot "/records")) (fs/file? (str vsroot "/toolchain/bake.vs")))
        (log! "vs: a user macro needs the macro image (a :redef link of the records tree), and this tree has no records to link it from")
        (throw (ex-info "no records" {:seslink true})))
      (fs/mkdirs lw)
      (let [l (h/proc-run ["ln" "-sfn" "../.." (str root "/vs")] {:in :null :out :null :err :capture})]
        (when-not (= 0 (:exit l)) (fail (str "the link layout " root "/vs: " (:err l)))))
      (log! (str "vs: linking the macro image for this builder, once (a :redef link of the tree's records, in-process): " c))
      ;; ── the stream from the records tree (records.py linkstream) ──
      (if (fs/file? (str w "/stream.done"))
        (fs/append-file logf "stream: resumed (stream.done)\n")
        (let [o (with-out-str (records/linkstream vsroot (str vsroot "/records") stream stream))]
          (fs/write-file (str w "/link.out") o)
          (fs/append-file logf (str (str/trimr o) "\n"))
          (fs/write-file (str w "/stream.done") "1\n")))
      ;; :policy "direct" (build.vs THE DIRECT DEV IMAGE): the same records under the probe pair's policy
      (link-stream! (assoc ops :resume true) vsroot root lw stream (if (= (:policy ops) "direct") "byname" "redef"))
      ;; ── into the cache, whole ──
      (let [tmp (str c "." (fs/unique))]
        (fs/mkdirs (fs/dirname c))
        (fs/mkdirs tmp)
        (when-not (and (fs/copy-file (str lw "/byform.wasm") (str tmp "/byform.wasm"))
                       (fs/copy-file (str lw "/byform.symtab") (str tmp "/byform.symtab"))
                       (or (not (fs/file? (str lw "/byform.names"))) (fs/copy-file (str lw "/byform.names") (str tmp "/byform.names"))))
          (fs/rm-rf tmp)
          (fail (str "cannot place the image in " c)))
        (when-not (fs/rename tmp c) (fs/rm-rf tmp))   ; another compile's link landed first: its image stands
        (log! (str "vs: the macro image linked in " (quot (- (now) t0) 1000) " s: " c))
        (fs/rm-rf w)
        (when (and (fs/file? (str c "/byform.wasm")) (fs/file? (str c "/byform.symtab"))) (str c "/byform.wasm")))
      (catch :default e
        (cond (:seslink (ex-data e)) nil
              ;; a refusal of the records tool (a stale record, a source outside the corpus): records.py's SystemExit
              (:records/exit (ex-data e)) (do (log! (str "vs: the macro image did not link: " (ex-message e))) nil)
              :else (throw e))))))
