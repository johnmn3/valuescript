;; vs-test-timeout: 300
(ns release-test
  "the records-image release model (docs/release-model-PLAN.md §5, §10 steps 1–2b, §11): ZIP64 image jars, the
   delta chain (OK, broken, collision, rebase), refreeze byte-identity and its a.b.(c+1) bump, the manifest rules, and
   THE CAP GATE — a delta reaching an unauthorized capability refused at cut and, forged past the cut, at hydrate
   (negative fixtures test/fixtures/release/caps/{delta-unauth-cap,redef-widens,foreign-redef,caps-moved-silently,
   dynamic-undeclared}, EXPECT-RED: each fixture's EXPECT-RED file holds the verdict lines the release tool must give)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.release :as rel]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as sha]
            [vs.memstat :as mstat]))

(b/init-bytes!)

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

(def fx "test/fixtures/release/caps/")
(def bundle (read-string (slurp-try (str fx "bundle.edn"))))

;; the negative fixtures (docs/release-model-PLAN.md §11.3 Tests): a directory holds the records of the delta (or the
;; caps files) and an EXPECT-RED file whose lines are what the release tool's refusal must say
(defn- fx-ents
  "the delta entries of fixture dir: the record and deps files of each named record under dir[/sub]/records"
  [dir & names]
  (into {} (mapcat (fn [nm] (map (fn [f] [(str "records/" nm "/" f) (slurp-try (str fx dir "/records/" nm "/" f))]) ["record" "deps"])) names)))
(defn- fx-expect [dir] (vec (remove str/blank? (str/split-lines (slurp-try (str fx dir "/EXPECT-RED"))))))
(defn- fx-edn [dir f] (read-string (slurp-try (str fx dir "/" f))))
(defn- says-all? [msg dir] (every? (fn [s] (has-sub msg s)) (fx-expect dir)))

(defn- rec-text [nm leaves] (str "vs-record 1\nname " nm "\n" (str/join (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves))))
(defn- rec-ents [nm leaves deps]
  (let [d (str "records/" nm)]
    {(str d "/record") (rec-text nm leaves) (str d "/deps") (str (str/join "\n" deps) (if (seq deps) "\n" ""))}))

;; the base: fixture.pure/f -> fixture.pure/g (pure); fixture.env/h names System/getenv (its library may)
(def base-ents
  (merge {"META-INF/vs/image.manifest" "records/fixture.pure/f/record fn fixture.pure/f\n"}
         (rec-ents "fixture.pure/f" ["fixture.pure/g"] ["fixture.pure/g"])
         (rec-ents "fixture.pure/g" [] [])
         (rec-ents "fixture.env/h" ["System/getenv"] ["System/getenv"])))
(def base-bytes (rel/image-store base-ents))
(def base-sha (sha/hex base-bytes))

(defn- cut [parent prior library ents rows & [grants]]
  (rel/cut-delta {:base base-sha :parent parent :library library :owner-grants (or grants #{}) :base-ents base-ents
                  :prior prior :bundle bundle :ents ents :rows rows}))

(defn- row [nm basis] [(str "records/" nm "/record") "fn" nm basis])

(deftest image-store-roundtrip
  (testing "a ZIP64 image jar reads back entry for entry and is byte-reproducible"
    (is (= base-ents (rel/entries base-bytes)))
    (is (= base-sha (sha/hex (rel/image-store base-ents)))))
  (testing "a classic jar (build-jar's writer) reads back too"
    (is (= {"a" "1" "b/c" "22"} (rel/entries (jar/zip-store [{:name "b/c" :bytes "22"} {:name "a" :bytes "1"}]))))))

(def d1 (cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" [] []) [(row "fixture.pure/g" "base")]))
(def d1m (rel/load-delta d1))
(def d2 (cut (:sha d1m) [d1m] "fixture/pure" (rec-ents "fixture.pure/f" [] []) [(row "fixture.pure/f" "base")]))
(def d2m (rel/load-delta d2))

(deftest chain-rules
  (testing "an in-order chain checks OK; the stack's versions are the deltas' sha16s"
    (is (= {"fixture.pure/g" (rel/sha16 (:sha d1m)) "fixture.pure/f" (rel/sha16 (:sha d2m))} (rel/check-chain base-sha [d1m d2m]))))
  (testing "a broken parent link is refused"
    (is (has-sub (ex-message (thrown #(rel/check-chain base-sha [d2m]))) "BROKEN CHAIN at delta 0")))
  (testing "two parallel deltas touching one record from base: the second is a COLLISION"
    (let [p (rel/load-delta (cut (:sha d2m) [d1m d2m] "fixture/pure" (rec-ents "fixture.pure/g" [] []) [(row "fixture.pure/g" "base")]))]
      (is (has-sub (ex-message (thrown #(rel/check-chain base-sha [d1m d2m p]))) "COLLISION at delta 2: record fixture.pure/g"))))
  (testing "a rebase (edited from the earlier delta's version) is allowed"
    (let [p (rel/load-delta (cut (:sha d2m) [d1m d2m] "fixture/pure" (rec-ents "fixture.pure/g" [] []) [(row "fixture.pure/g" (rel/sha16 (:sha d1m)))]))]
      (is (map? (rel/check-chain base-sha [d1m d2m p]))))))

(deftest refreeze-identity
  (let [r1 (rel/refreeze base-ents base-sha [d1m d2m] bundle)
        r2 (rel/refreeze base-ents base-sha [d1m d2m] bundle)]
    (testing "the refrozen jar holds exactly base + chain (every non-caps entry byte-identical to the fold)"
      (is (rel/same-image? (rel/entries (:bytes r1)) (rel/fold base-ents [d1m d2m]))))
    (testing "same-image? compares entry for entry: a changed, a missing or an extra entry is not the same image"
      (let [f (rel/fold base-ents [d1m d2m]) k (first (remove (fn [k] (= k rel/meta-caps)) (keys f)))]
        (is (not (rel/same-image? (assoc f k "changed") f)))
        (is (not (rel/same-image? (dissoc f k) f)))
        (is (not (rel/same-image? (assoc f "records/x/y/record" "extra") f)))
        (is (rel/same-image? (assoc f rel/meta-caps "other caps") f))))
    (testing "two refreezes are byte-identical"
      (is (= (sha/hex (:bytes r1)) (sha/hex (:bytes r2)))))
    (testing "the refrozen jar records its cap verdict over every record"
      (is (= 3 (get-in (rel/jar-image (rel/entries (:bytes r1))) [:cap-verdict :checked]))))
    (testing "a refreeze bumps a.b.c to a.b.(c+1)"
      (is (= "0.9.5" (rel/next-refreeze-version "0.9.4"))))))

;; ── the cap gate ─────────────────────────────────────────────────────────────────────────────────────────────────────

(def unauth-ents
  {"records/fixture.pure/f/record" (slurp-try (str fx "delta-unauth-cap/records/fixture.pure/f/record"))
   "records/fixture.pure/f/deps" (slurp-try (str fx "delta-unauth-cap/records/fixture.pure/f/deps"))})

(deftest cap-refused-at-cut
  (testing "NEGATIVE FIXTURE delta-unauth-cap: fixture/pure's f naming System/getenv is refused at cut"
    (let [m (ex-message (thrown #(cut base-sha [] "fixture/pure" unauth-ents [(row "fixture.pure/f" "base")])))]
      (is (has-sub m "CAP REFUSED: record fixture.pure/f (library fixture/pure) reaches wasi:cli/environment"))
      (is (has-sub m "path fixture.pure/f -> System/getenv"))))
  (testing "NEGATIVE FIXTURE redef-widens: g redefined to name wasi/path-read widens its caller f: refused, naming the caller's path"
    (let [e (thrown #(cut base-sha [] "fixture/pure" (fx-ents "redef-widens" "fixture.pure/g") [(row "fixture.pure/g" "base")]))]
      (is (says-all? (ex-message e) "redef-widens"))
      (is (= "fixture.pure/f" (:record (ex-data e))))))
  (testing "NEGATIVE FIXTURE foreign-redef: a delta redefining another library's Var with no owner grant is refused"
    (let [ents (fx-ents "foreign-redef" "fixture.env/h")
          rows [(row "fixture.env/h" "base")]]
      (is (says-all? (ex-message (thrown #(cut base-sha [] "fixture/pure" ents rows))) "foreign-redef"))
      (testing "with the owner grant, and within caps, it is accepted"
        (is (string? (cut base-sha [] "fixture/pure" ents rows (set (remove str/blank? (str/split-lines (slurp-try (str fx "foreign-redef/owner-grants")))))))))))
  (testing "NEGATIVE FIXTURE dynamic-undeclared: a record naming resolve in a library that is not :dynamic is refused"
    (is (says-all? (ex-message (thrown #(cut base-sha [] "fixture/pure" (fx-ents "dynamic-undeclared" "fixture.pure/g") [(row "fixture.pure/g" "base")])))
                   "dynamic-undeclared"))
    (testing "the same record in a :dynamic library is accepted"
      (let [b2 (merge bundle (fx-edn "dynamic-undeclared" "dynamic-lib.edn"))]
        (is (string? (rel/cut-delta {:base base-sha :parent base-sha :library "fixture/dyn" :owner-grants #{} :base-ents base-ents
                                     :prior [] :bundle b2 :ents (fx-ents "dynamic-undeclared" "fixture.dyn/g")
                                     :rows [(row "fixture.dyn/g" "base")]}))))))
  (testing "an unmapped host-bound name is refused, never passed"
    (is (has-sub (ex-message (thrown #(cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" ["System/loadLibrary"] []) [(row "fixture.pure/g" "base")])))
                 "does not map (unknown = refused)")))
  (testing "a js/ arm: Date reaches the wall clock (refused for fixture/pure); a pure arm passes"
    (is (has-sub (ex-message (thrown #(cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" ["js/Date.now"] []) [(row "fixture.pure/g" "base")])))
                 "reaches wasi:clocks/wall-clock"))
    (is (string? (cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" ["js/Array.isArray"] []) [(row "fixture.pure/g" "base")]))))
  (testing "the names the hand table missed (type-system unit 4, step 1; vs.toolchain.caps): each is a reach, refused for fixture/pure"
    ;; MEASURED before (main 118cc688a50): release.vs's host-names had none of these and its strict prefixes were
    ;; System/ and wasi/ only, so each of these deltas was CUT, its record's reach #{}
    (doseq [[leaf capn] [["slurp" "wasi:filesystem/preopens"] ["spit" "wasi:filesystem/preopens"]
                         ["Thread/sleep" "wasi:clocks/monotonic-clock"] ["sleep" "wasi:clocks/monotonic-clock"]
                         ["wasi/pread!" "wasi:filesystem/types"] ["wasi/fd-ready?" "wasi:clocks/monotonic-clock"]
                         ["vs.core/rt-write" "wasi:cli/stderr"] ["*command-line-args*" "wasi:cli/environment"]
                         ["vs.cap/get-environment" "wasi:cli/environment"]]]
      (let [m (ex-message (thrown #(cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" [leaf] []) [(row "fixture.pure/g" "base")])))]
        (is (has-sub m (str "reaches " capn " outside its caps")) leaf)
        (is (has-sub m (str "fixture.pure/f -> fixture.pure/g -> " leaf)) leaf))))
  (testing "a name under Thread/ or mmap/, or a wasi/ name the kernel does not export, is unknown: refused, never passed"
    (doseq [leaf ["Thread/interrupt" "mmap/unmap!" "wasi/fd-write" "wasi/ensure-dir"]]
      (is (has-sub (ex-message (thrown #(cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" [leaf] []) [(row "fixture.pure/g" "base")])))
                   (str "names host-bound " leaf ", which the host-name table does not map (unknown = refused)"))
          leaf)))
  (testing "an mmap/ row the kernel exports is raw memory: a constraint label, no registry capability, so it is cut; so is a declared-pure row"
    (is (string? (cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" ["mmap/i32"] []) [(row "fixture.pure/g" "base")])))
    (is (string? (cut base-sha [] "fixture/pure" (rec-ents "fixture.pure/g" ["wasi/close"] []) [(row "fixture.pure/g" "base")]))))
  (testing "a delta within its caps is accepted and carries its verdict"
    (is (= {:ok true :checked 2 :against (rel/bundle-sha bundle)} (get-in d1m [:im :cap-verdict])))))

(defn- widen
  "bundle with lib's budget widened by cap, its review reason given (a budget without a reason is refused)"
  [b lib cap]
  (-> b (update-in [lib :caps] conj cap) (assoc-in [lib :review cap] "fixture: widened by the test")))

(defn- manifest [ds]
  {:version (if (seq ds) (str "0.9.4." (count ds)) "0.9.4")
   :base {:version "0.9.4" :sha256 base-sha}
   :chain (vec (map-indexed (fn [i d] {:d (inc i) :sha256 (:sha d) :parent (if (zero? i) base-sha (:sha (nth ds (dec i))))
                                       :cap-verdict (get-in d [:im :cap-verdict])}) ds))
   :caps {:bundle (rel/bundle-sha bundle) :libs (rel/lib-shas bundle)}
   :cap-changes []})

(defn- forged
  "the unauthorized delta written PAST the cut: its caps.edn claims an ok verdict nothing proved"
  []
  (let [caps (jar/caps-bytes (assoc (jar/caps-manifest "image:delta" "vs.image" {:vs #{}})
                                    :image {:delta true :base base-sha :parent base-sha :library "fixture/pure" :owner-grants #{}
                                            :touches {"fixture.pure/f" "base"} :cap-verdict {:ok true :checked 1 :against (rel/bundle-sha bundle)}}))]
    (jar/zip-store (map (fn [[n b]] {:name n :bytes b})
                        (assoc unauth-ents "META-INF/vs/caps.edn" caps "META-INF/vs/delta.manifest" "records/fixture.pure/f/record fn fixture.pure/f base\n")))))

(deftest hydrate-reverifies
  (testing "a good release verifies; its image is base + chain"
    (let [r (rel/verify-release {:manifest (manifest [d1m d2m]) :base-bytes base-bytes :delta-bytes [d1 d2] :bundle bundle})]
      (is (= "0.9.4.2" (:version r)))
      (is (= (rel/fold base-ents [d1m d2m]) (:image r)))))
  (testing "NEGATIVE FIXTURE delta-unauth-cap, forged past the cut: refused at hydrate"
    (let [f (forged) fm (rel/load-delta f)
          m (ex-message (thrown #(rel/verify-release {:manifest (manifest [fm]) :base-bytes base-bytes :delta-bytes [f] :bundle bundle})))]
      (is (has-sub m "RELEASE REFUSED 0.9.4.1: delta 1: CAP REFUSED: record fixture.pure/f"))
      (is (has-sub m "wasi:cli/environment"))))
  (testing "a delta jar whose bytes are not the pinned sha is refused"
    (is (has-sub (ex-message (thrown #(rel/verify-release {:manifest (manifest [d1m]) :base-bytes base-bytes :delta-bytes [d2] :bundle bundle})))
                 "is not the pinned")))
  (testing "NEGATIVE FIXTURE caps-moved-silently, hydrate: a caps bundle that differs from the manifest's is refused"
    (let [b2 (fx-edn "caps-moved-silently" "bundle-moved.edn")]
      (is (has-sub (ex-message (thrown #(rel/verify-release {:manifest (manifest []) :base-bytes base-bytes :delta-bytes [] :bundle b2})))
                   "caps bundle sha"))))
  (testing "NEGATIVE FIXTURE caps-moved-silently, upgrade: a library's caps moved with no :cap-changes row is refused; with the row it is accepted"
    (let [b2 (fx-edn "caps-moved-silently" "bundle-moved.edn")
          old (manifest [])
          new (assoc (manifest []) :caps {:bundle (rel/bundle-sha b2) :libs (rel/lib-shas b2)})
          chg (assoc (fx-edn "caps-moved-silently" "cap-change-row.edn")
                     :from (get (rel/lib-shas bundle) "fixture/pure") :to (get (rel/lib-shas b2) "fixture/pure"))]
      (is (says-all? (ex-message (thrown #(rel/verify-release {:manifest new :installed old :base-bytes base-bytes :delta-bytes [] :bundle b2})))
                     "caps-moved-silently"))
      (is (map? (rel/verify-release {:manifest (assoc new :cap-changes [chg]) :installed old :base-bytes base-bytes :delta-bytes [] :bundle b2})))))
  (testing "a chain of no deltas (a fresh refreeze) recomputes nothing: the base is never parsed (2026-12-14: 27 s of 29)"
    (let [r (rel/verify-release {:manifest (manifest []) :base-bytes (byte-array 3) :delta-bytes [] :bundle bundle
                                 :fetched? true :image? false})]
      (is (= 0 (:checked r)))
      (is (nil? (:image r))))))

;; A CAPS CHANGE (type-system unit 4, step 1): the reviewed edit (rel/edit-bundle), its rows (rel/cap-change-rows) and the
;; manifest they move (rel/with-cap-changes). Before: cap-change-refusals checked for a row and nothing wrote one.
(deftest a-caps-change-is-an-edit-and-its-rows
  (let [env "wasi:cli/environment" clock "wasi:clocks/wall-clock"
        b2 (rel/edit-bundle bundle {"fixture/pure" {:add {env "fixture.pure/f names System/getenv"}}})
        old (manifest [])
        new (rel/with-cap-changes old bundle b2 "reviewer" "fixture.pure/f may read the environment")]
    (testing "the edit moves the named library only, and the manifest moves with one row saying what, who and why"
      (is (= #{env} (get-in b2 ["fixture/pure" :caps])))
      (is (= {env "fixture.pure/f names System/getenv"} (get-in b2 ["fixture/pure" :review])) "its :review keeps the reason")
      (is (= (dissoc bundle "fixture/pure") (dissoc b2 "fixture/pure")))
      (is (= {:bundle (rel/bundle-sha b2) :libs (rel/lib-shas b2)} (:caps new)))
      (is (= [{:at "0.9.4" :library "fixture/pure" :from (get (rel/lib-shas bundle) "fixture/pure") :to (get (rel/lib-shas b2) "fixture/pure")
               :added #{env} :removed #{} :by "reviewer" :why "fixture.pure/f may read the environment"}]
             (:cap-changes new)))
      (is (map? (rel/check-manifest new))))
    (testing "the moved release hydrates over the installed one, and the widened library's delta is now cut"
      (is (map? (rel/verify-release {:manifest new :installed old :base-bytes base-bytes :delta-bytes [] :bundle b2})))
      (is (string? (rel/cut-delta {:base base-sha :parent base-sha :library "fixture/pure" :owner-grants #{} :base-ents base-ents :prior []
                                   :bundle b2 :ents unauth-ents :rows [(row "fixture.pure/f" "base")]}))))
    (testing "a second move appends; a machine two moves behind is led through both rows, and not through one alone"
      (let [b3 (rel/edit-bundle b2 {"fixture/pure" {:add {clock "fixture.pure/f reads the clock"}}})
            m3 (rel/with-cap-changes new b2 b3 "reviewer" "fixture.pure/f may read the clock")]
        (is (= 2 (count (:cap-changes m3))))
        (is (= (:cap-changes new) (vec (take 1 (:cap-changes m3)))) "append-only")
        (is (= [] (rel/cap-change-refusals old m3)))
        (is (= [] (rel/cap-change-refusals new m3)))
        (is (= ["fixture/pure"] (rel/cap-change-refusals old (update m3 :cap-changes (fn [rs] (vec (drop 1 rs)))))))
        (is (map? (rel/verify-release {:manifest m3 :installed old :base-bytes base-bytes :delta-bytes [] :bundle b3})))))
    (testing "narrowing is an edit too: a removed capability is in its row"
      (let [b1 (rel/edit-bundle b2 {"fixture/pure" {:remove #{env}}})]
        (is (= bundle b1))
        (is (= [#{} #{env}] ((juxt :added :removed) (first (rel/cap-change-rows b2 b1 "0.9.4" "reviewer" "no longer read"))))))))
  (testing "a library the bundle does not hold is created by an edit naming its namespaces; its row's :from is nil"
    (let [out "wasi:cli/stdout"
          b2 (rel/edit-bundle bundle {"fixture/new" {:namespaces #{"fixture.new"} :add {out "fixture.new/main prints"}}
                                      "fixture/bare" {:namespaces #{"fixture.bare"}}})
          old (manifest [])
          m2 (rel/with-cap-changes old bundle b2 "reviewer" "fixture.new had no caps file")]
      (is (= {:library "fixture/new" :namespaces #{"fixture.new"} :caps #{out} :review {out "fixture.new/main prints"} :dynamic false}
             (get b2 "fixture/new")))
      (is (= {:library "fixture/bare" :namespaces #{"fixture.bare"} :caps #{} :review {} :dynamic false} (get b2 "fixture/bare")))
      (is (= bundle (dissoc b2 "fixture/new" "fixture/bare")))
      (is (= ["fixture/new" "fixture/bare"] [(rel/library-of b2 "fixture.new") (rel/library-of b2 "fixture.bare")]))
      (is (= [["fixture/bare" nil #{}] ["fixture/new" nil #{out}]] (mapv (juxt :library :from :added) (:cap-changes m2))))
      (is (= [] (rel/cap-change-refusals old m2)))
      (is (map? (rel/verify-release {:manifest m2 :installed old :base-bytes base-bytes :delta-bytes [] :bundle b2})))))
  (testing "an edit row that does nothing is a stale row: refused by name"
    (doseq [[e sub] [[{"fixture/none" {:add {"wasi:cli/exit" "r"}}} "caps edit fixture/none: no such library"]
                     [{"fixture/x" {:namespaces #{"fixture.pure"}}} "caps edit fixture/x: fixture.pure is already a namespace of library fixture/pure"]
                     [{"fixture/x" {:namespaces #{}}} "caps edit fixture/x: :namespaces #{} is not a non-empty set"]
                     [{"fixture/x" {:namespaces ["fixture.x"]}} "is not a non-empty set of namespace names"]
                     [{"fixture/x" {:namespaces #{"fixture.x"} :remove #{"wasi:cli/exit"}}} "a new library has no capability to :remove"]
                     [{"fixture/pure" {:namespaces #{"fixture.more"}}} "caps edit fixture/pure: an existing library's :namespaces do not move"]
                     [{"fixture/env" {:add {"wasi:cli/environment" "r"}}} "caps edit fixture/env: already has wasi:cli/environment"]
                     [{"fixture/pure" {:remove #{"wasi:cli/exit"}}} "caps edit fixture/pure: does not have wasi:cli/exit"]
                     [{"fixture/pure" {:add {"wasi:nope/nope" "r"}}} "wasi:nope/nope is not a registry capability"]
                     [{"fixture/pure" {:add #{"wasi:cli/exit"}}} "caps edit fixture/pure: :add #{\"wasi:cli/exit\"} is not a map of capability to its reason"]
                     [{"fixture/pure" {:add {"wasi:cli/exit" " "}}} "is not a map of capability to its reason"]
                     [{"fixture/pure" {:dynamic false}} ":dynamic is already false"]
                     [{"fixture/pure" {}} "is not a map of :add, :remove, :dynamic"]
                     [{"fixture/pure" {:caps #{"wasi:cli/exit"}}} "is not a map of :add, :remove, :dynamic"]]]
      (is (has-sub (ex-message (thrown #(rel/edit-bundle bundle e))) sub) (pr-str e))))
  (testing "a caps change is refused without its reviewer and reason, from a bundle the manifest does not pin, and when nothing moved"
    (let [b2 (rel/edit-bundle bundle {"fixture/pure" {:add {"wasi:cli/exit" "fixture.pure/f exits"}}})]
      (is (has-sub (ex-message (thrown #(rel/with-cap-changes (manifest []) bundle b2 "" "why"))) ":by and :why are blank"))
      (is (has-sub (ex-message (thrown #(rel/with-cap-changes (manifest []) bundle b2 "who" " "))) ":by and :why are blank"))
      (is (has-sub (ex-message (thrown #(rel/with-cap-changes (manifest []) b2 bundle "who" "why"))) "is not the one RELEASE.edn pins"))
      (is (has-sub (ex-message (thrown #(rel/with-cap-changes (manifest []) bundle bundle "who" "why"))) "no library's caps entry moved"))
      (is (has-sub (ex-message (thrown #(rel/cap-change-rows bundle (dissoc b2 "vs/core") "0.9.4" "who" "why"))) "library vs/core is gone")))))

(deftest manifest-rules
  (testing "a :version that the base and chain do not spell is refused"
    (is (has-sub (ex-message (thrown #(rel/check-manifest (assoc (manifest [d1m]) :version "0.9.4.7")))) "is not 0.9.4.1")))
  (testing "a chain row with no ok cap verdict is refused"
    (is (has-sub (ex-message (thrown #(rel/check-manifest (assoc-in (manifest [d1m]) [:chain 0 :cap-verdict] nil)))) "no ok :cap-verdict"))))

;; THE BOOT MANIFEST (rel/boot-rows, base-manifest, fold): a fresh boot of a release loads each changed definition once,
;; its new body, named with the arm and publication name its record carries (docs/dynamic-link-abi.md §4.5)
(defn- mod-rec [nm source order mods]
  (str "vs-record 1\nname " nm "\nsource " source "\n" (if order (str "order " order "\n") "")
       (str/join (map (fn [m] (str "module " m "\n")) mods)) "layout value\n"))
(def boot-base
  {"META-INF/vs/image.manifest" "records/fixture.pure/f/record fn fixture.pure/f\n"
   "records/bx.core/b/record" (mod-rec "bx.core/b" "src/vs/core.vs" nil ["fn fn.wasm sha256:00 4 kind=1"])
   "records/bx.core/b/fn.wasm" "old1"
   "records/bx.core/a/record" (mod-rec "bx.core/a" "src/vs/core.vs" 7 ["fn fn.wasm sha256:00 4 kind=1" "value value.wasm sha256:00 4 kind=2"])
   "records/bx.core/a/fn.wasm" "old2"
   "records/bx.core/a/value.wasm" "old3"
   "records/bx.other/c/record" (mod-rec "bx.other/c" "src/vs/other.vs" nil ["fn fn.wasm sha256:00 4 kind=1"])
   "records/bx.other/c/fn.wasm" "old4"})

(deftest boot-manifest
  (testing "a record's rows: one per .wasm module, fn with its arm (arity, | 65536 for rest=1) and fname, form without"
    (is (= ["records/x/y/fn.wasm fn x/y 66 x%2fz" "records/x/y/value.wasm form x/y" "records/x/y/fn.1.wasm fn x/y 65601"]
           (rel/record-boot-rows "records/x/y" (mod-rec "x/y" "s" nil ["fn fn.wasm sha256:00 4 kind=1 arity=66 fname=x%2fz"
                                                                       "value value.wasm sha256:00 4 kind=2 arity=66"
                                                                       "fn.1 fn.1.wasm sha256:00 4 kind=3 arity=65 rest=1"
                                                                       "k1 k1.body sha256:00 4 kind=1"])))))
  (testing "a fn module with no arity= is loaded unnamed: no arm column"
    (is (= ["records/x/y/fn.wasm fn x/y"] (rel/record-boot-rows "records/x/y" (mod-rec "x/y" "s" nil ["fn fn.wasm sha256:00 4 kind=1"])))))
  (testing "a base's manifest lists core.vs's records only, by `order` (absent last), then name"
    (is (= (str "records/bx.core/a/fn.wasm fn bx.core/a\nrecords/bx.core/a/value.wasm form bx.core/a\n"
                "records/bx.core/b/fn.wasm fn bx.core/b\n")
           (rel/base-manifest boot-base))))
  (let [base (assoc boot-base "META-INF/vs/image.manifest"
                    (str "records/fixture.pure/f/record fn fixture.pure/f\n" (rel/base-manifest boot-base)))
        d1 {:ents {"records/bx.core/a/record" (mod-rec "bx.core/a" "src/vs/core.vs" 7 ["fn fn.wasm sha256:01 4 kind=1 arity=65"])
                   "records/bx.core/a/fn.wasm" "new2"
                   "META-INF/vs/delta.manifest" "records/bx.core/a/value.wasm del bx.core/a base\n"}}
        d2 {:ents {"records/bx.other/c/record" (mod-rec "bx.other/c" "src/vs/other.vs" nil ["fn fn.wasm sha256:01 4 kind=1 arity=66"])
                   "records/bx.other/c/fn.wasm" "new4"}}
        f (rel/fold base [d1 d2])]
    (testing "fold: a superseded row is dropped, the delta's records' rows appended with their arms; a non-module row is dropped"
      (is (= (str "records/bx.core/b/fn.wasm fn bx.core/b\n"
                  "records/bx.core/a/fn.wasm fn bx.core/a 65\n"
                  "records/bx.other/c/fn.wasm fn bx.other/c 66\n")
             (get f rel/meta-manifest))))
    (testing "fold: the delta's bytes are the image's, its del rows remove their entries"
      (is (= "new2" (get f "records/bx.core/a/fn.wasm")))
      (is (nil? (get f "records/bx.core/a/value.wasm"))))
    (testing "fold of a later delta rewriting a record an earlier delta wrote keeps one row for it, the later arm"
      (let [d3 {:ents {"records/bx.core/a/record" (mod-rec "bx.core/a" "src/vs/core.vs" 7 ["fn fn.wasm sha256:02 4 kind=1 arity=66"])
                       "records/bx.core/a/fn.wasm" "new2b"}}]
        (is (= (str "records/bx.core/b/fn.wasm fn bx.core/b\n"
                    "records/bx.other/c/fn.wasm fn bx.other/c 66\n"
                    "records/bx.core/a/fn.wasm fn bx.core/a 66\n")
               (get (rel/fold base [d1 d2 d3]) rel/meta-manifest)))))
    (testing "fold of no deltas is the base"
      (is (= base (rel/fold base []))))))

;; ── G1 (docs/release-model-PLAN.md §11.2): the record proof the tree gates run in records mode ─────────────────────────

(defn- imports-module
  "a minimal wasm module whose import section holds one func import per [module name] (names under 100 bytes, at most
   eight imports: the lengths are one byte)"
  [imps]
  (let [ent (fn [[m n]] (b/join-bytes [(b/byte-str (count m)) m (b/byte-str (count n)) n (b/byte-str 0) (b/byte-str 0)]))
        content (b/join-bytes (vec (cons (b/byte-str (count imps)) (map ent imps))))]
    (b/join-bytes [(b/byte-str 0) "asm" (b/byte-str 1) (b/byte-str 0) (b/byte-str 0) (b/byte-str 0)
                   (b/byte-str 2) (b/byte-str (count content)) content])))

(defn- with-module [ents nm imps] (assoc ents (str "records/" nm "/fn.wasm") (imports-module imps)))

(def abi-imports [["l" "aget"] ["u" "d0"] ["h" "c0"] ["r" "bi"] ["k" "vc"] ["env" "memory"]])

(deftest records-mode-green
  (testing "the base image's records, every one within its library's caps, no finding"
    (is (= {:checked 3 :red []} (rel/records-findings bundle (dissoc base-ents "META-INF/vs/image.manifest")))))
  (testing "a record module importing only the record ABI's modules (l u h r k env) is classified, not refused"
    (is (= {:checked 3 :red []} (rel/records-findings bundle (with-module (dissoc base-ents "META-INF/vs/image.manifest")
                                                                          "fixture.pure/g" abi-imports))))))

(deftest records-mode-red
  (let [ents (-> (dissoc base-ents "META-INF/vs/image.manifest")
                 (merge (rec-ents "fixture.pure/g" ["System/getenv"] ["System/getenv"])   ; pure -> environment, and f calls g
                        (rec-ents "fixture.pure/x" ["System/loadLibrary"] [])             ; a host name no table maps
                        (rec-ents "fixture.pure/y" ["resolve"] ["resolve"])               ; dynamic, in a library that is not
                        (rec-ents "elsewhere.ns/z" [] [])                                 ; owned by no library
                        (rec-ents "fixture.pure/m" [] []))
                 (with-module "fixture.pure/m" [["l" "aget"] ["zz" "y"]]))              ; a module import no table names
        f (rel/records-findings bundle ents)
        all (str/join "\n" (:red f))]
    (testing "every finding is listed, not the first: 6 records read, 6 findings"
      (is (= 7 (:checked f)))
      (is (= 6 (count (:red f)))))
    (testing "an unknown module import is refused, naming the record and the import"
      (is (has-sub all "CAP REFUSED: record fixture.pure/m")) (is (has-sub all "imports zz/y")))
    (testing "an unmapped host-bound name is refused, never passed"
      (is (has-sub all "record fixture.pure/x names host-bound System/loadLibrary")))
    (testing "a reach outside the library's caps names the record, library, capability and path"
      (is (has-sub all "record fixture.pure/g (library fixture/pure) reaches wasi:cli/environment outside its caps; path fixture.pure/g -> System/getenv"))
      (is (has-sub all "record fixture.pure/f (library fixture/pure) reaches wasi:cli/environment outside its caps; path fixture.pure/f -> fixture.pure/g -> System/getenv")))
    (testing "a dynamic Var reach in a library that is not :dynamic, and a namespace no library owns"
      (is (has-sub all "record fixture.pure/y (library fixture/pure) names resolve, a dynamic Var reach"))
      (is (has-sub all "record elsewhere.ns/z: its namespace elsewhere.ns is owned by no library")))
    (testing "verdict, which refuses at the first finding, still refuses with the first of them"
      (is (has-sub (ex-message (thrown #(rel/verdict bundle (rel/image-records ents) ["fixture.pure/f" "fixture.pure/g"])))
                   "CAP REFUSED: record fixture.pure/f (library fixture/pure) reaches wasi:cli/environment")))))

;; ── the record proof's cache (release check --caps): keyed by definition + records content + caps bundle ────────────────

(deftest records-proof-cache
  (let [store (atom {})
        runs (atom 0)
        get-k (fn [k] (get @store k))
        put! (fn [k v] (swap! runs inc) (swap! store assoc k v))
        ents (dissoc base-ents "META-INF/vs/image.manifest")
        run (fn [def-d b e] (rel/records-findings-cached get-k put! def-d b e))]
    (testing "a cold tree is proven and its clean verdict stored"
      (let [f (run "def-1" bundle ents)]
        (is (= false (:hit f))) (is (= [] (:red f))) (is (= 3 (:checked f))) (is (= 1 @runs))))
    (testing "an unchanged tree hits the cache: not re-proven"
      (let [f (run "def-1" bundle ents)]
        (is (= true (:hit f))) (is (= 3 (:checked f))) (is (= 1 @runs))))
    (testing "a changed record forces a re-proof (a new key)"
      (let [e2 (assoc ents "records/fixture.pure/g/deps" "fixture.pure/f\n")
            f (run "def-1" bundle e2)]
        (is (= false (:hit f))) (is (= 2 @runs))
        (is (not= (rel/caps-verdict-key "def-1" ents bundle) (rel/caps-verdict-key "def-1" e2 bundle)))))
    (testing "a changed caps file forces a re-proof"
      (let [b2 (assoc-in bundle ["fixture/pure" :caps] #{"wasi:cli/stdout"})
            f (run "def-1" b2 ents)]
        (is (= false (:hit f))) (is (= 3 @runs))))
    (testing "a changed proof definition forces a re-proof"
      (is (= false (:hit (run "def-2" bundle ents)))) (is (= 4 @runs)))
    (testing "a red tree is never stored: it is re-proven every time"
      (let [red (merge ents (rec-ents "fixture.pure/g" ["System/getenv"] ["System/getenv"]))]
        (is (seq (:red (run "def-1" bundle red))))
        (is (= false (:hit (run "def-1" bundle red))))
        (is (= 4 @runs))))))

(deftest caps-restamp-at-cut
  (let [m (manifest [])
        lib {:library "fixture/new" :namespaces #{"fixture.new"} :caps #{"wasi:cli/environment"} :dynamic false
             :by "a reviewer" :why "records of fixture.new landed with no caps file"}
        b2 (assoc bundle "fixture/new" lib)]
    (testing "unmoved caps: the manifest as it was"
      (is (= m (rel/restamp-caps m bundle "0.9.4.1"))))
    (testing "a new library: :caps re-stamped and one :cap-changes row naming it, :from nil, :added its caps"
      (let [m2 (rel/restamp-caps m b2 "0.9.4.1")]
        (is (= (rel/bundle-sha b2) (get-in m2 [:caps :bundle])))
        (is (= (rel/lib-shas b2) (get-in m2 [:caps :libs])))
        (is (= [{:at "0.9.4.1" :library "fixture/new" :from nil :to (get (rel/lib-shas b2) "fixture/new")
                 :by "a reviewer" :why "records of fixture.new landed with no caps file" :added #{"wasi:cli/environment"}}]
               (:cap-changes m2)))
        (testing "and hydrate's silent-move rule accepts it"
          (is (= [] (rel/cap-change-refusals m m2))))))
    (testing "a moved library with the row: accepted by the silent-move rule; without the row: refused"
      (let [b3 (assoc bundle "fixture/pure" (assoc (get bundle "fixture/pure") :caps #{"wasi:cli/stdout"} :by "r" :why "w"))
            m3 (rel/restamp-caps m b3 "0.9.4.1")]
        (is (= [] (rel/cap-change-refusals m m3)))
        (is (= ["fixture/pure"] (rel/cap-change-refusals m (assoc m3 :cap-changes []))))))
    (testing "a caps move with no :by / :why is refused (a reviewed edit)"
      (is (has-sub (ex-message (thrown #(rel/restamp-caps m (assoc bundle "fixture/new" (dissoc lib :why)) "0.9.4.1")))
                   "names no :by and :why")))
    (testing "a library dropped from the bundle is refused"
      (is (has-sub (ex-message (thrown #(rel/restamp-caps m (dissoc bundle "fixture/env") "0.9.4.1")))
                   "dropped fixture/env")))))

(deftest caps-change-verb
  (let [m (manifest [])
        lib {:library "fixture/new" :namespaces #{"fixture.new"} :caps #{"wasi:cli/environment"} :dynamic false
             :by "a reviewer" :why "records of fixture.new landed with no caps file"}
        b2 (assoc bundle "fixture/new" lib)]
    (testing "a new caps file: one :cap-changes row at the manifest's own version, :caps re-stamped"
      (let [{m2 :manifest rows :rows} (rel/caps-change m b2)]
        (is (= 1 (count rows)))
        (is (= {:at (:version m) :library "fixture/new" :from nil :to (get (rel/lib-shas b2) "fixture/new")
                :by "a reviewer" :why "records of fixture.new landed with no caps file" :added #{"wasi:cli/environment"}}
               (first rows)))
        (is (= rows (:cap-changes m2)))
        (is (= (rel/bundle-sha b2) (get-in m2 [:caps :bundle])))
        (is (= [] (rel/cap-change-refusals m m2)))
        (testing "rows append after the manifest's earlier rows; a second run with nothing moved is refused"
          (is (has-sub (ex-message (thrown #(rel/caps-change m2 b2))) "no caps change"))
          (let [b3 (assoc b2 "fixture/pure" (assoc (get b2 "fixture/pure") :caps #{"wasi:cli/stdout"} :by "r" :why "w"))
                {m3 :manifest rows3 :rows} (rel/caps-change m2 b3)]
            (is (= ["fixture/pure"] (map :library rows3)))
            (is (= (into (:cap-changes m2) rows3) (:cap-changes m3)))))))
    (testing "a moved caps file with no :by, or no :why, is refused and writes nothing"
      (is (has-sub (ex-message (thrown #(rel/caps-change m (assoc bundle "fixture/new" (dissoc lib :by))))) "names no :by and :why"))
      (is (has-sub (ex-message (thrown #(rel/caps-change m (assoc bundle "fixture/new" (dissoc lib :why))))) "names no :by and :why"))
      (is (has-sub (ex-message (thrown #(rel/caps-change m (assoc bundle "fixture/new" (assoc lib :why ""))))) "names no :by and :why")))
    (testing "unmoved caps: refused, nothing to record"
      (is (has-sub (ex-message (thrown #(rel/caps-change m bundle))) "no caps change")))))

(deftest built-stamp-renamed-forward
  (let [k "records/eve.coll/seq-reduce/built/vs.macros%2fexpand-by-name@b1d3ed352921"
        older "records/eve.coll/seq-reduce/built/vs.macros%2fexpand-by-name@0a0a0a0a0a0a"
        newer "records/eve.coll/seq-reduce/built/vs.macros%2fexpand-by-name@71043b2e8a94"
        seen #{k older "records/eve.coll/seq-reduce/record"}]
    (testing "the tree re-stamped the dependency under a name base + chain never had: renamed forward"
      (is (= true (rel/stamp-renamed? k ["records/eve.coll/seq-reduce/record" newer] seen))))
    (testing "the tree holds the older name base + chain had: behind, not renamed"
      (is (= false (rel/stamp-renamed? k ["records/eve.coll/seq-reduce/record" older] seen))))
    (testing "no stamp of that dependency at all: not renamed"
      (is (= false (rel/stamp-renamed? k ["records/eve.coll/seq-reduce/record"] seen))))
    (testing "another definition's or dependency's new stamp does not count"
      (is (= false (rel/stamp-renamed? k ["records/eve.coll/other/built/vs.macros%2fexpand-by-name@71043b2e8a94"
                                          "records/eve.coll/seq-reduce/built/vs.macros%2fdefn-core@2dc7e9be7bd0"] seen))))
    (testing "a non-stamp entry is never a rename"
      (is (= false (rel/stamp-renamed? "records/eve.coll/seq-reduce/fn.wasm" [newer] seen))))))


;; ── the cut in one process per delta (toolchain/release.vs THE CUT IN ONE PROCESS PER DELTA) ────────────────────────
;; bin/vs release cut --each runs cut-plan, then one cut-group process per library: each process cuts one group over
;; the chain as it stands. Modeled here: a "process" is rel/cut-chain over [that group] with the chain's earlier deltas
;; loaded from their jar bytes (what cut-group reads from the store), and its allocation (vs.memstat laps, bytes
;; allocated over the sixteen classes; a compiled program frees only what an atom's write replaces, so what a process
;; allocates is what its slab must hold) is the peak's proxy.

(def big-n 150)
(defn- big-name [i] (str "fixture.pure/r" i))
(def big-base-ents
  (apply merge {"META-INF/vs/image.manifest" (apply str (map (fn [i] (str "records/" (big-name i) "/record fn " (big-name i) "\n")) (range big-n)))}
         (map (fn [i] (rec-ents (big-name i) [] [])) (range big-n))))
(def big-base-sha (sha/hex (rel/image-store big-base-ents)))

(defn- big-groups [n]
  (mapv (fn [i] (let [nm (big-name (inc i))]
                  ["fixture/pure" (rec-ents nm ["fixture.pure/r0"] ["fixture.pure/r0"]) [[(str "records/" nm "/record") "fn" nm "base"]]]))
        (range n)))

(defn- cut-in-one [groups]
  (let [out (atom [])]
    (rel/cut-chain {:base big-base-sha :base-ents big-base-ents :prior [] :bundle bundle :groups groups
                    :emit! (fn [_ bs] (swap! out conj bs) (sha/hex bs))})
    @out))

(defn- cut-per-process
  "{:jars [...] :allocs [...]}: each group cut alone over the jars before it, its allocation lapped"
  [groups]
  (reduce (fn [{:keys [jars allocs]} g]
            (mstat/lap!)
            (let [out (atom nil)
                  prior (mapv rel/load-delta jars)]
              (rel/cut-chain {:base big-base-sha :base-ents big-base-ents :prior prior :bundle bundle :groups [g]
                              :emit! (fn [_ bs] (reset! out bs) (sha/hex bs))})
              (let [[a _] (mstat/lap-bytes (mstat/lap!))]
                {:jars (conj jars @out) :allocs (conj allocs a)})))
          {:jars [] :allocs []} groups))

(deftest cut-one-process-per-delta
  (mstat/lap!)
  (let [g2 (big-groups 2) g8 (big-groups 8)
        p2 (cut-per-process g2)
        p8 (cut-per-process g8)
        _ (mstat/lap!)
        one8 (cut-in-one g8)
        [whole8 _] (mstat/lap-bytes (mstat/lap!))
        max2 (apply max (:allocs p2))
        max8 (apply max (:allocs p8))]
    (println (str "  cut-per-process: per-process peak proxy N=2 " max2 " B · N=8 " max8 " B · one process N=8 " whole8 " B"))
    (testing "the per-process deltas are the one-process cut's, byte for byte, and chain in order"
      (is (= 8 (count (:jars p8))))
      (is (= (mapv sha/hex one8) (mapv sha/hex (:jars p8))))
      (is (= (mapv sha/hex (:jars p2)) (mapv sha/hex (take 2 (:jars p8)))))
      (is (map? (rel/check-chain big-base-sha (mapv rel/load-delta (:jars p8))))))
    (testing "a process's allocation does not grow with the number of deltas: N=8's largest within 1.5x of N=2's"
      (is (pos? max2))
      (is (<= (* 2 max8) (* 3 max2))))
    (testing "the one-process cut of 8 allocates more than any one of the 8 processes (the proxy sees the sum)"
      (is (> whole8 max8)))))


;; ── the record proof's memory (release check --caps; src/vs/toolchain/release.vs entries-by-dir) ─────────────────────
;; The proof's live set peaked ~95 KB a record (1.92 GB at 19,441 records, the 2 GiB slab out at 22,436): image-records'
;; grouping as a reduce of update over one growing map. Its allocation per record must not grow with the record count
;; (vs.memstat laps: the bytes allocated over the sixteen classes, the proxy a test can read; a run's slab high-water
;; only rises, so it cannot be lapped).

(defn- synth-ents
  "n records in fixture.pure, each calling the one before it (a chain: reach walks every record)"
  [n]
  (apply merge (map (fn [i] (let [nm (str "fixture.pure/s" i)]
                              (rec-ents nm (if (pos? i) [(str "fixture.pure/s" (dec i))] [])
                                        (if (pos? i) [(str "fixture.pure/s" (dec i))] []))))
                    (range n))))

(defn- proof-alloc [ents]
  (mstat/lap!)
  (let [f (rel/records-findings bundle ents)
        [a _] (mstat/lap-bytes (mstat/lap!))]
    [a f]))

(deftest record-proof-allocation-flat
  (let [[a1 f1] (proof-alloc (synth-ents 400))
        [a4 f4] (proof-alloc (synth-ents 1600))]
    (println (str "  record-proof: allocated per record " (quot a1 400) " B at 400 records, " (quot a4 1600) " B at 1600"))
    (testing "the proof is the same proof: every record checked, none red"
      (is (= {:checked 400 :red []} f1))
      (is (= {:checked 1600 :red []} f4)))
    (testing "allocation per record at 4x the records is within 1.25x of the smaller run's"
      (is (pos? a1))
      (is (<= (* 4 a4) (* 5 (* 4 a1)))))
    (testing "image-records groups a tree's files by directory, the same map as one record at a time"
      (let [ents (synth-ents 50)
            recs (rel/image-records ents)]
        (is (= 50 (count recs)))
        (is (= (rel/image-records (select-keys ents ["records/fixture.pure/s7/record" "records/fixture.pure/s7/deps"])) (select-keys recs ["fixture.pure/s7"])))
        (is (= ["fixture.pure/s6"] (:deps (get recs "fixture.pure/s7"))))))))


;; The proof's peak is the slab's HIGH-WATER (a compiled program frees only what an atom's write replaces; the slab is
;; 2 GiB and only rises). That is pinned in test/vs/record_proof_slab_test.vs, a file of its own so its process starts
;; with a fresh high-water (here other tests have raised it, and bytes allocated, vs.memstat laps, is the wrong proxy:
;; MEASURED, laps ranked the groupings opposite to the slab). What is pinned here is what any regrouping must keep: the
;; same records as the reference reduce-of-update grouping.

(defn- old-image-records
  "image-records as it was: entries grouped by a reduce of update over one growing map"
  [ents]
  (let [by-dir (reduce (fn [m [k v]]
                         (let [i (str/last-index-of k "/")]
                           (if (and i (not (str/starts-with? k "META-INF/")))
                             (update m (subs k 0 i) (fn [x] (assoc (or x {}) (subs k (inc i)) v)))
                             m)))
                       {} ents)]
    (into {} (keep (fn [[d files]]
                     (when-let [text (get files "record")]
                       [(or (rel/record-name text) d)
                        {:dir d :record text :deps (vec (remove (fn [l] (= l "")) (str/split-lines (or (get files "deps") ""))))
                         :modules (into {} (keep (fn [[f v]] (when (str/ends-with? f ".wasm") [(str d "/" f) v])) files))}]))
                   by-dir))))

(deftest record-proof-grouping-same-records
  (let [ents (apply merge (map (fn [i] (let [nm (str "fixture.pure/g" i)]
                                         (assoc (rec-ents nm [] [])
                                                (str "records/" nm "/fn.wasm") (str "wasm-" i)
                                                (str "records/" nm "/built/dep@" i) "")))
                               (range 300)))
        ;; a directory whose files sort in two runs (a/x, a/x/y, a/x0): the grouping must merge them, losing no file
        ents (assoc ents "META-INF/MANIFEST" "x" "stray" "y"
                    "records/fixture.pure/g7/a.wasm" "1" "records/fixture.pure/g7/s/z" "2" "records/fixture.pure/g7/s0.wasm" "3")
        r-new (rel/image-records ents)]
    (is (= 300 (count r-new)))
    (is (= (old-image-records ents) r-new))
    (is (= #{"records/fixture.pure/g7/a.wasm" "records/fixture.pure/g7/fn.wasm" "records/fixture.pure/g7/s0.wasm"}
           (set (keys (:modules (get r-new "fixture.pure/g7"))))))))


;; REACH DOES NOT FOLLOW A FUNCTION-VALUE DISPATCHER, NOR THE REALIZATION OF A LAZY VALUE (2026-12-13; dispatch-callees and
;; dispatch-edges in vs.toolchain.release). The two paths that put 1,215 CAP REFUSED rows on land-next's 22,436 records
;; (and the cons -> materialise-text! reach on G4): a swap! callback (swap! -> notify-w -> hof-apply -> cons -> seq ->
;; lzitems -> materialise-text! -> wasi/path-read) and cons -> seq -> lzitems -> materialise-text!. Each is checked
;; with the real reach still reported: through a function value the caller names, and through a creator of a deferred
;; text that names the file.

(def fs-cap
  (first (:caps (rel/direct-caps "x" {:record "" :deps ["wasi/path-read"] :modules {}}))))

(defn- r [deps] {:record "" :deps deps :modules {}})

(def dispatch-image
  {"app/swap-user"      (r ["vs.core/swap!"])
   "app/cons-user"      (r ["vs.core/prog--cons"])
   "app/calls-hof"      (r ["vs.core/prog-h-hof-apply" "vs.core/reader-fn"])
   "app/calls-reader"   (r ["vs.core/materialise-text!"])
   "app/calls-creator"  (r ["vs.core/prog--cons" "vs.core/file-range"])
   "vs.core/swap!"                   (r ["vs.core/prog-h-state-notify-w"])
   "vs.core/prog-h-state-notify-w"   (r ["vs.core/prog-h-hof-apply"])
   "vs.core/prog-h-hof-apply"        (r ["vs.core/prog--cons"])
   "vs.core/prog--cons"              (r ["vs.core/prog--seq"])
   "vs.core/prog--seq"               (r ["vs.core/prog-h-lzitems"])
   "vs.core/prog-h-lzitems"          (r ["vs.core/materialise-text!"])
   "vs.core/materialise-text!"       (r ["vs.core/fr-materialise-text"])
   "vs.core/fr-materialise-text"     (r ["wasi/path-read"])
   "vs.core/reader-fn"               (r ["wasi/path-read"])
   "vs.core/file-range"              (r ["vs.core/fr-materialise-text"])})

(defn- caps-of [nm] (:caps (get (rel/reach dispatch-image [nm]) nm)))

(deftest reach-stops-at-the-swap-callback-dispatch
  (is (some? fs-cap))
  (testing "a swap! caller does not reach the file read through notify-w -> hof-apply -> cons -> seq -> materialise-text!"
    (is (not (contains? (caps-of "app/swap-user") fs-cap)))
    (is (not (contains? (caps-of "vs.core/swap!") fs-cap)))
    (is (not (contains? (caps-of "vs.core/prog-h-hof-apply") fs-cap))))
  (testing "a function value the caller names still reaches its caps through hof-apply"
    (is (contains? (caps-of "app/calls-hof") fs-cap))))

(deftest reach-stops-at-cons-to-materialise-text
  (testing "cons -> seq -> lzitems -> materialise-text! is not a file read of every cons caller"
    (is (not (contains? (caps-of "app/cons-user") fs-cap)))
    (is (not (contains? (caps-of "vs.core/prog--seq") fs-cap)))
    (is (not (contains? (caps-of "vs.core/prog-h-lzitems") fs-cap))))
  (testing "a record that names materialise-text! or the creator of the deferred text still reaches it"
    (is (contains? (caps-of "app/calls-reader") fs-cap))
    (is (contains? (caps-of "app/calls-creator") fs-cap))
    (is (contains? (caps-of "vs.core/materialise-text!") fs-cap))))

(deftest reach-keeps-a-dispatchers-own-direct-caps
  (let [img (assoc dispatch-image "vs.core/prog-h-hof-apply" (r ["vs.core/prog--cons" "wasi/path-read"]))]
    (is (contains? (:caps (get (rel/reach img ["vs.core/prog-h-hof-apply"]) "vs.core/prog-h-hof-apply")) fs-cap))
    (testing "and a caller of the dispatcher reaches the dispatcher's direct caps only when it names them"
      (is (not (contains? (:caps (get (rel/reach img ["app/swap-user"]) "app/swap-user")) fs-cap))))))

;; REACH DOES NOT FOLLOW AN EXPANDER A RECORD WAS COMPILED WITH (2026-12-16; expander-namespaces in vs.toolchain.release).
;; A record's deps are its compile's Y rows, so they name the vs.macros expanders its macros ran through. The coordinator's
;; path (b) under the one host-name table: eve.deftype-proto.alloc/ctx-domain-bytes -> vs.macros/expand-by-name -> … ->
;; vs.macros/-m08-missing-var?, whose leaves spell "sleep" (a name it compares at compile time), so every record compiled
;; with when-var-exists reached the monotonic clock and wasi:io/poll. A record that calls the expander, or inlines it, keeps
;; the reach; an edge into any other namespace is followed as before.

(defn- rt
  "a record whose text carries `leaf fn` rows for leaves and `inline` rows for inl"
  [deps leaves inl]
  {:record (str (apply str (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves))
                (apply str (map (fn [x] (str "inline " x "\n")) inl)))
   :deps deps :modules {}})

(def expander-image
  {"app/compiled-with"   (rt ["vs.macros/expand-by-name" "vs.core/num-add"] ["vs.core/num-add"] [])
   "app/calls-expander"  (rt ["vs.macros/expand-by-name"] ["vs.macros/expand-by-name"] [])
   "app/inlines-it"      (rt ["vs.macros/expand-by-name"] [] ["vs.macros/expand-by-name"])
   "app/other-ns"        (rt ["eve.x/helper"] [] [])
   "eve.x/helper"        (r ["wasi/path-read"])
   "vs.core/num-add"     (r [])
   "vs.macros/expand-by-name"    (rt ["vs.macros/-m08-missing-var?"] ["vs.macros/-m08-missing-var?"] [])
   "vs.macros/-m08-missing-var?" (r ["wasi/path-read"])})

(defn- ecaps [nm] (:caps (get (rel/reach expander-image [nm]) nm)))

(deftest reach-does-not-follow-an-expander-a-record-was-compiled-with
  (testing "a record compiled with expand-by-name does not reach what the expander reaches"
    (is (not (contains? (ecaps "app/compiled-with") fs-cap))))
  (testing "a record that names the expander in a leaf, or inlines it, still reaches it"
    (is (contains? (ecaps "app/calls-expander") fs-cap))
    (is (contains? (ecaps "app/inlines-it") fs-cap))
    (is (contains? (ecaps "vs.macros/expand-by-name") fs-cap)))
  (testing "a deps edge outside the expander namespaces is followed as before"
    (is (contains? (ecaps "app/other-ns") fs-cap))))

;; A LEAF PUSHED AS DATA IS NOT A NAME (2026-12-16; leaf-name-uses and record-names in vs.toolchain.release). A string
;; constant and a call's name are the same leaf (an i32 global l.<text>, one `leaf fn` line); the code tells them apart,
;; since a call-direct import takes its name last. The modules below are the two shapes the records showed:
;; vs.macros/-m08-missing-var? pushes "sleep" as an argument of vs.macros/-strict-eq (u.d2), task-loop! pushes
;; Thread/sleep as the name of u.d1. A module the reading cannot place exactly keeps every leaf a name.

(defn- wname [s] (into [(count s)] (map (fn [i] (.charCodeAt s i)) (range (count s)))))
(defn- wsec [id body] (into [id (count body)] body))

(defn- wmodule
  "a module importing u.d1, u.d2 (or `other` in u.d2's place) and the leaves `leaves` (globals 0 …), with one function
   whose body is `code`"
  [leaves code other]
  (let [t1 [0x60 2 0x7f 0x7f 1 0x7f] t2 [0x60 3 0x7f 0x7f 0x7f 1 0x7f] t0 [0x60 0 1 0x7f]
        fimp (fn [mo nm t] (-> [] (into (wname mo)) (into (wname nm)) (into [0 t])))
        gimp (fn [nm] (-> [] (into (wname "l")) (into (wname nm)) (into [3 0x7f 0])))
        imps (reduce into [(+ 2 (count leaves))]
                     (concat [(fimp "u" "d1" 0) (fimp (first other) (second other) 1)] (map gimp leaves)))
        body (into [0] (conj code 0x0b))]
    (b/bytes-of-ints
     (-> [0 0x61 0x73 0x6d 1 0 0 0]
         (into (wsec 1 (-> [3] (into t1) (into t2) (into t0))))
         (into (wsec 2 imps))
         (into (wsec 3 [1 2]))
         (into (wsec 10 (into [1 (count body)] body)))))))

(def leaf-data-module   ;; i32.const 7 · global.get 0 ("sleep") · global.get 1 (-strict-eq) · call u.d2
  (wmodule ["sleep" "vs.macros/-strict-eq"] [0x41 7 0x23 0 0x23 1 0x10 1] ["u" "d2"]))
(def leaf-name-module   ;; i32.const 5 · global.get 0 (Thread/sleep) · call u.d1
  (wmodule ["Thread/sleep"] [0x41 5 0x23 0 0x10 0] ["u" "d2"]))
(def leaf-host-module   ;; the data shape, but its u.d2 slot is a host leg (h.c1): an import the reading does not read
  (wmodule ["sleep" "vs.macros/-strict-eq"] [0x41 7 0x23 0 0x23 1 0x10 1] ["h" "c1"]))
(def leaf-local-module  ;; a call-direct whose name is not a leaf's global.get
  (wmodule ["Thread/sleep"] [0x41 5 0x41 9 0x10 0] ["u" "d2"]))

(defn- leaf-record [leaves mods]
  {:record (apply str (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves)) :deps [] :modules mods})

(def sleep-caps (:caps (rel/direct-caps "x" {:record "" :deps ["Thread/sleep"] :modules {}})))
(def bare-sleep-caps (:caps (rel/direct-caps "x" {:record "" :deps ["sleep"] :modules {}})))

(deftest a-leaf-pushed-as-data-is-not-a-name
  (is (seq sleep-caps))
  (is (seq bare-sleep-caps))
  (testing "the code's name slots"
    (is (= #{"vs.macros/-strict-eq"} (rel/leaf-name-uses leaf-data-module)))
    (is (= #{"Thread/sleep"} (rel/leaf-name-uses leaf-name-module))))
  (testing "a module the reading cannot place keeps every leaf a name"
    (is (nil? (rel/leaf-name-uses leaf-host-module)))
    (is (nil? (rel/leaf-name-uses leaf-local-module)))
    (is (nil? (rel/leaf-name-uses (b/bytes-of-ints [1 2 3])))))
  (testing "a record that compares the text \"sleep\" reaches no clock; one that calls Thread/sleep does"
    (is (empty? (:caps (rel/direct-caps "m08" (leaf-record ["sleep" "vs.macros/-strict-eq"] {"m08/fn.wasm" leaf-data-module})))))
    (is (= sleep-caps (:caps (rel/direct-caps "tl" (leaf-record ["Thread/sleep"] {"tl/fn.wasm" leaf-name-module})))))
    (is (= bare-sleep-caps (:caps (rel/direct-caps "h" (leaf-record ["sleep" "vs.macros/-strict-eq"] {"h/fn.wasm" leaf-host-module})))))
    (is (= bare-sleep-caps (:caps (rel/direct-caps "nomod" (leaf-record ["sleep"] {}))))))
  (testing "the verdict: under a library with no caps, \"sleep\" as an argument passes and a call of Thread/sleep is refused"
    (let [bundle {"app/x" {:library "app/x" :namespaces #{"app"} :caps #{} :dynamic false}}
          recs {"app/compares" (leaf-record ["sleep" "vs.macros/-strict-eq"] {"app/compares/fn.wasm" leaf-data-module})
                "app/sleeps"   (leaf-record ["Thread/sleep"] {"app/sleeps/fn.wasm" leaf-name-module})}]
      (is (:ok (rel/verdict bundle recs ["app/compares"])))
      (let [e (thrown (fn [] (rel/verdict bundle recs ["app/sleeps"])))]
        (is (some? e))
        (is (= :release/cap-refused (:type (ex-data e))))
        (is (has-sub (ex-message e) "app/sleeps"))))))


;; THE G4 PATHS (cohost-release, release/g4-caps), the same defect: eve.array/EveArray-type-id and eve.bin/->bytes reached
;; the file read, stdin and the clock only through prog-h-def-var! -> prog-h-var-notify -> prog-h-hof-apply. Shaped as the
;; chains the findings print; the cut at hof-apply and at lzitems -> materialise-text! stops all three caps for both,
;; while the same chains started at a record that names the reader (or a real read through map) keep them.

(def stdin-cap (first (:caps (rel/direct-caps "x" {:record "" :deps ["wasi/fd-read"] :modules {}}))))
(def clock-cap (first (:caps (rel/direct-caps "x" {:record "" :deps ["System/currentTimeMillis"] :modules {}}))))

(def g4-image
  {"eve.array/EveArray-type-id" (r ["vs.core/prog-h-def-meta!"])
   "eve.encoding/arraycopy"     (r ["vs.core/prog-h-def-meta!"])
   "eve.bin/copy-run"           (r ["eve.encoding/arraycopy"])
   "eve.bin/->bytes"            (r ["eve.bin/copy-run"])
   "app/maps-a-reader"          (r ["vs.core/prog--map" "vs.core/reader-fn"])
   "app/reads-a-line"           (r ["vs.core/prog-h-read-line"])
   "vs.core/prog--map"                (r ["vs.core/prog-h-hof-apply"])
   "vs.core/prog-h-def-meta!"         (r ["vs.core/prog-h-def-var!"])
   "vs.core/prog-h-def-var!"          (r ["vs.core/prog-h-var-notify"])
   "vs.core/prog-h-var-notify"        (r ["vs.core/prog-h-hof-apply"])
   "vs.core/prog-h-hof-apply"         (r ["vs.core/prog-h-hof-apply-eager" "vs.core/prog--cons"])
   "vs.core/prog-h-hof-apply-eager"   (r ["vs.core/prog-h-hof-applycoll"])
   "vs.core/prog-h-hof-applycoll"     (r ["vs.core/prog-h-pcalls-of"])
   "vs.core/prog-h-pcalls-of"         (r ["vs.core/prog-h-pool-join"])
   "vs.core/prog-h-pool-join"         (r ["vs.core/prog-h-future-deref"])
   "vs.core/prog-h-future-deref"      (r ["vs.core/prog-h-vfuture-force"])
   "vs.core/prog-h-vfuture-force"     (r ["vs.core/task-loop!"])
   "vs.core/task-loop!"               (r ["System/currentTimeMillis"])
   "vs.core/prog--cons"               (r ["vs.core/prog--seq"])
   "vs.core/prog--seq"                (r ["vs.core/prog-h-lzitems"])
   "vs.core/prog-h-lzitems"           (r ["vs.core/materialise-text!"])
   "vs.core/materialise-text!"        (r ["vs.core/fr-materialise-text" "vs.core/deferred-text-range"])
   "vs.core/fr-materialise-text"      (r ["wasi/path-read"])
   "vs.core/deferred-text-range"      (r ["vs.core/prog-h-read-line"])
   "vs.core/prog-h-read-line"         (r ["wasi/fd-read"])
   "vs.core/reader-fn"                (r ["wasi/path-read"])})

(defn- g4-caps [nm] (:caps (get (rel/reach g4-image [nm]) nm)))

(deftest reach-g4-eve-records-reach-no-file-stdin-or-clock
  (doseq [nm ["eve.array/EveArray-type-id" "eve.bin/->bytes"]]
    (testing nm
      (is (not (contains? (g4-caps nm) fs-cap)))
      (is (not (contains? (g4-caps nm) stdin-cap)))
      (is (not (contains? (g4-caps nm) clock-cap))))))

(deftest reach-g4-real-reads-are-still-reported
  (testing "a real file read through a higher-order function (map over a reader the caller names)"
    (is (contains? (g4-caps "app/maps-a-reader") fs-cap)))
  (testing "a record that names the stdin read"
    (is (contains? (g4-caps "app/reads-a-line") stdin-cap)))
  (testing "the readers themselves"
    (is (contains? (g4-caps "vs.core/prog-h-read-line") stdin-cap))
    (is (contains? (g4-caps "vs.core/task-loop!") clock-cap))))
;; ── G4 / G5 (release/g4-caps, 2026-12-13): the reviewed budget, the layout, dynamic reach, the silent-move rule ─────────

(defn- bundle-with [lib m] (assoc bundle lib (merge {:library lib :dynamic false :review {}} m)))

(deftest reviewed-budget-is-checked
  (testing "the fixture bundle is a reviewed bundle"
    (is (= bundle (rel/check-bundle! bundle))))
  (testing "a census-grandfathered entry (:bootstrapped) is not a budget"
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/g" {:namespaces #{"fixture.g"} :caps #{} :bootstrapped "census at base 0.9.4"}))))
                 "census-grandfathered")))
  (testing "a capability with no reason is refused; so is a reason for a capability the budget lacks"
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/g" {:namespaces #{"fixture.g"} :caps #{"wasi:cli/environment"}}))))
                 ":review does not give a reason"))
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/g" {:namespaces #{"fixture.g"} :caps #{} :review {"wasi:random/random" "why"}}))))
                 ":review does not give a reason"))
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/g" {:namespaces #{"fixture.g"} :caps #{"wasi:cli/environment"} :review {"wasi:cli/environment" ""}}))))
                 ":review does not give a reason")))
  (testing "a library name must be <group>/<lib> and its own :library"
    (is (has-sub (ex-message (thrown #(rel/check-bundle! {"flat" {:library "flat" :namespaces #{"flat"} :caps #{} :dynamic false :review {}}})))
                 "<group>/<lib>")))
  (testing "a namespace owned by two libraries is refused"
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/dup" {:namespaces #{"fixture.pure"} :caps #{}}))))
                 "is owned by"))))

(deftest dynamic-reach-is-reviewed
  (testing ":dynamic true needs a reason and the records it covers"
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/d" {:namespaces #{"fixture.d"} :caps #{} :dynamic true :dynamic-records :all}))))
                 "no :dynamic-why"))
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/d" {:namespaces #{"fixture.d"} :caps #{} :dynamic true :dynamic-why "r"}))))
                 ":dynamic-records"))
    (is (has-sub (ex-message (thrown #(rel/check-bundle! (bundle-with "fixture/d" {:namespaces #{"fixture.d"} :caps #{} :dynamic-records :all}))))
                 "not :dynamic")))
  (let [b (bundle-with "fixture/d" {:namespaces #{"fixture.d"} :caps #{} :dynamic true :dynamic-why "resolves a caller's symbol"
                                    :dynamic-records {"fixture.d/go" "(resolve sym), sym the caller's"}})
        recs {"fixture.d/go" {:record (rec-text "fixture.d/go" ["resolve"]) :deps ["resolve"] :modules {}}
              "fixture.d/other" {:record (rec-text "fixture.d/other" ["resolve"]) :deps ["resolve"] :modules {}}}]
    (testing "a dynamic library's listed record may name resolve"
      (is (:ok (rel/verdict b recs ["fixture.d/go"]))))
    (testing "a record of a dynamic library that is NOT listed is refused"
      (is (has-sub (ex-message (thrown #(rel/verdict b recs ["fixture.d/other"]))) "is not one of fixture/d's :dynamic-records")))
    (testing "the same record in a library with no :dynamic and no :static-reach is refused"
      (is (has-sub (ex-message (thrown #(rel/verdict (bundle-with "fixture/s" {:namespaces #{"fixture.d"} :caps #{}}) recs ["fixture.d/go"])))
                   "a dynamic Var reach"))))
  (testing ":static-reach lets a non-dynamic library keep a constant resolve, only for the names it lists, and holds its targets to the budget"
    (let [recs {"fixture.s/go" {:record (rec-text "fixture.s/go" ["resolve"]) :deps ["resolve"] :modules {}}
                "fixture.s/two" {:record (rec-text "fixture.s/two" ["resolve" "eval"]) :deps ["resolve" "eval"] :modules {}}
                "fixture.s/t" {:record (rec-text "fixture.s/t" ["System/getenv"]) :deps ["System/getenv"] :modules {}}}
          mk (fn [targets caps review] (bundle-with "fixture/s" {:namespaces #{"fixture.s"} :caps caps :review review
                                                                  :static-reach {"fixture.s/go" {:names #{"resolve"} :targets targets :why "(resolve 'fixture.s/t), a constant"}
                                                                                 "fixture.s/two" {:names #{"resolve"} :targets #{} :why "w"}}}))]
      (is (rel/check-bundle! (mk #{} #{} {})))
      (is (:ok (rel/verdict (mk #{} #{} {}) recs ["fixture.s/go"])))
      (is (has-sub (ex-message (thrown #(rel/verdict (mk #{} #{} {}) recs ["fixture.s/two"]))) "names eval"))
      (is (has-sub (ex-message (thrown #(rel/verdict (mk #{"fixture.s/t"} #{} {}) recs ["fixture.s/go"]))) "reaches wasi:cli/environment"))
      (is (:ok (rel/verdict (mk #{"fixture.s/t"} #{"wasi:cli/environment"} {"wasi:cli/environment" "the target reads the environment"}) recs ["fixture.s/go"]))))))

(deftest caps-moves-are-never-silent
  (let [old (manifest [])
        add (bundle-with "fixture/new" {:namespaces #{"fixture.new"} :caps #{}})
        nm (fn [b rows] (assoc (manifest []) :caps {:bundle (rel/bundle-sha b) :libs (rel/lib-shas b)} :cap-changes rows))]
    (testing "a library ADDED since the installed release needs a row (:from nil)"
      (is (= ["fixture/new"] (rel/cap-change-refusals old (nm add []))))
      (is (= [] (rel/cap-change-refusals old (nm add [{:library "fixture/new" :from nil :to (get (rel/lib-shas add) "fixture/new")}])))))
    (testing "a library REMOVED needs a row (:to nil): a rename is a removal and an addition"
      (let [gone (dissoc bundle "fixture/env")]
        (is (= ["fixture/env"] (rel/cap-change-refusals old (nm gone []))))
        (is (= [] (rel/cap-change-refusals old (nm gone [{:library "fixture/env" :from (get (rel/lib-shas bundle) "fixture/env") :to nil}]))))))
    (testing "a first install (no libraries known) is not a move"
      (is (= [] (rel/cap-change-refusals {:caps {:libs {}}} (nm bundle []))))))
  (testing "rows are followed through a chain: caps that moved twice inside one release (2026-12-14, John's Mac)"
    (let [o {:caps {:libs {"l/kept" "k0" "l/old" "o0"}}}
          n (fn [rows] {:caps {:libs {"l/kept" "k2" "l/new" "n2"}} :cap-changes rows})
          full [{:library "l/kept" :from "k0" :to "k1"} {:library "l/kept" :from "k1" :to "k2"}
                {:library "l/new" :from nil :to "n1"} {:library "l/new" :from "n1" :to "n2"}
                {:library "l/old" :from "o0" :to "o1"} {:library "l/old" :from "o1" :to nil}]]
      (is (= [] (rel/cap-change-refusals o (n full))))
      (testing "a missing link still refuses each library it breaks"
        (is (= ["l/kept"] (rel/cap-change-refusals o (n (remove #(= "k1" (:from %)) full)))))
        (is (= ["l/new"] (rel/cap-change-refusals o (n (remove #(and (nil? (:from %)) (= "l/new" (:library %))) full)))))
        (is (= ["l/old"] (rel/cap-change-refusals o (n (remove #(nil? (:to %)) full))))))
      (testing "a cycle of rows ends the walk"
        (is (= ["l/kept"] (rel/cap-change-refusals {:caps {:libs {"l/kept" "k0"}}}
                                                    {:caps {:libs {"l/kept" "k9"}}
                                                     :cap-changes [{:library "l/kept" :from "k0" :to "k1"}
                                                                   {:library "l/kept" :from "k1" :to "k0"}]})))))))
