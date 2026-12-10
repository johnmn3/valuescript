(ns vs.tool.check-go-caps
  "check-go-caps <module.wasm> <label> [--dep <import-path> <src.go>]… <src.go> [<src.go> …] — the Go leg's
   drift gate (IMPL-PLAN §3.6 drift rule; W4-C gate (c)). Tags the target's Go sources through the Layer-1
   tagger (build_tags_go.edn) and proves the built module through build_proof (Layer 2), then requires
   proven ⊆ inferred. Each --dep names an in-graph Go package (the @go generated target the Gazelle-analog
   renders) by import path and one of its sources: it is tagged first and its inferred set joins the target's
   (it is not a table gap); its findings are the target's findings too. PASS prints both sets and the headroom
   (inferred − proven, reported, not an error); FAIL names each proven capability outside the inferred set and
   the import that proved it. Tagger findings (os/exec, table gaps) are printed and FAIL the gate: a finding is
   build-visible. Paths are cwd-relative. Exit 0 on PASS, 1 otherwise."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.build-tags-go :as tg]))

(b/init-bytes!)

(defn- show [s] (str "#{" (str/join " " (sort s)) "}"))

(defn- parse-args
  "[module label & rest] -> {:module :label :deps [[path src] …] :srcs [src …]}"
  [[module label & more]]
  (loop [xs more deps [] srcs []]
    (cond
      (empty? xs) {:module module :label label :deps deps :srcs srcs}
      (= "--dep" (first xs)) (recur (drop 3 xs) (conj deps [(second xs) (nth xs 2)]) srcs)
      :else (recur (rest xs) deps (conj srcs (first xs))))))

(defn run [args]
  (try
    (let [{:keys [module label deps srcs]} (parse-args args)
          _ (when (or (nil? module) (nil? label) (empty? srcs))
              (throw (ex-info "usage: check-go-caps <module.wasm> <label> [--dep <path> <src.go>]… <src.go> …" {})))
          table (tg/load-table)
          leg (:leg table)
          by-path (reduce (fn [m [p f]] (update m p (fnil conj []) {:file f :text (slurp f)})) {} deps)
          dep-tags (into {} (map (fn [[p ss]] [p (tg/tag-target table (str "@go//" p) ss)]) by-path))
          t (tg/tag-target table label (mapv (fn [f] {:file f :text (slurp f)}) srcs)
                           {:deps (into {} (map (fn [[p r]] [p (get-in r [:caps leg])]) dep-tags))})
          findings (vec (concat (mapcat :findings (vals dep-tags)) (:findings t)))
          inferred (get-in t [:caps leg])
          p (proof/prove-module! (slurp-bytes module))
          proven (:proven p)
          over (sort (filter (fn [c] (not (contains? inferred c))) proven))]
      (println (str "check-go-caps: " label " leg " leg " imports " (count (:imports p))
                    " deps " (str/join "," (sort (keys dep-tags)))))
      (println (str "check-go-caps: inferred " (count inferred) " " (show inferred)))
      (println (str "check-go-caps: proven " (count proven) " " (show proven)))
      (println (str "check-go-caps: headroom " (show (filter (fn [c] (not (contains? proven c))) inferred))))
      (doseq [f findings]
        (println (str "check-go-caps: FINDING " (name (:finding f)) " " (:package f) " at "
                      (:file (:site f)) ":" (:line (:site f)))))
      (doseq [c over]
        (println (str "check-go-caps: DRIFT " c " proved by "
                      (str/join ", " (distinct (map (fn [r] (str (:module r) "/" (:name r)))
                                                    (filter (fn [r] (contains? (:caps r) c)) (:imports p))))))))
      (let [ok (and (empty? over) (empty? findings))]
        (println (str "check-go-caps: " (if ok "PASS" "FAIL") " proven ⊆ inferred "
                      (- (count proven) (count over)) "/" (count proven) " · findings " (count findings)))
        (if ok 0 1)))
    (catch Exception e
      (println (str "check-go-caps: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
