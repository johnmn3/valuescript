(ns caps-census
  "The records tree's reach under the host-name table (vs.toolchain.caps), against the caps bundle (release/caps):
   every namespace whose records reach a capability its library's caps file does not list, with the first record
   and path that reaches it; every record the table refuses; the dynamic-reach mismatches. One process, read-only.

     bin/vs run <this file>      (from the tree's root: `vs run` preopens the working directory as `/`)"
  (:require [clojure.string :as str]
            [vs.toolchain.records :as records]
            [vs.toolchain.release :as rel]))

(defn- now [] (System/currentTimeMillis))

(defn- tree-entries [root rel]
  (let [dir (str root "/" rel)]
    (reduce (fn [acc nm]
              (let [r (str rel "/" nm) p (str root "/" r)]
                (if (records/dir? p)
                  (merge acc (tree-entries root r))
                  (let [b (records/read-bytes p)] (if (nil? b) acc (assoc acc r b))))))
            {} (or (records/list-dir dir) []))))

(defn- read-bundle [tree]
  (let [dir (str tree "/release/caps")]
    (into {} (keep (fn [nm] (when (str/ends-with? nm ".caps.edn")
                              (let [m (read-string (records/read-bytes (str dir "/" nm)))] [(:library m) m])))
                   (or (records/list-dir dir) [])))))

(let [arg (or (first *command-line-args*) "")
      ;; `vs run` preopens the working directory as `/`: a tree given by its host path is then the guest's root
      tree (if (records/dir? (str arg "/records")) arg "")
      _ (println (str "CAPS-CENSUS tree " (pr-str arg) " read as " (pr-str tree) " · args " (pr-str (vec *command-line-args*))))
      t0 (now)
      ents (tree-entries tree "records")
      recs (rel/image-records ents)
      bundle (read-bundle tree)
      t1 (now)
      refused (atom [])
      direct (atom {})
      ok (into {} (keep (fn [n] (try (let [d (rel/direct-caps n (get recs n))] (swap! direct assoc n d) [n true])
                                     (catch Exception e (swap! refused conj [n (ex-message e)]) nil)))
                        (sort (keys recs))))
      recs-ok (into {} (filter (fn [[n _]] (contains? ok n)) recs))
      t2 (now)
      rs (rel/reach recs-ok (keys recs-ok) direct)
      t3 (now)
      ;; per namespace: each capability outside the library's caps -> [how many records reach it, the first record's path]
      over (reduce (fn [m n]
                     (let [r (get rs n) nsn (rel/record-ns n) lib (rel/library-of bundle nsn) caps (:caps (get bundle lib))]
                       (reduce (fn [m c]
                                 (if (contains? caps c)
                                   m
                                   (update-in m [nsn c] (fn [x] (if x (update x 0 inc) [1 (get-in r [:path c])])))))
                               m (sort (:caps r)))))
                   {} (sort (keys rs)))
      dyn (reduce (fn [m n]
                    (let [r (get rs n) nsn (rel/record-ns n) lib (rel/library-of bundle nsn)]
                      (if (and (:dynamic? r) (not (:dynamic (get bundle lib))))
                        (update m nsn (fn [x] (if x (update x 0 inc) [1 n (:dynamic-name r)])))
                        m)))
                  {} (sort (keys rs)))
      nolib (sort (distinct (keep (fn [n] (when (nil? (rel/library-of bundle (rel/record-ns n))) (rel/record-ns n))) (keys rs))))
      direct-names (reduce (fn [m n] (reduce (fn [m [c via]] (update-in m [via c] (fnil inc 0))) m (:via (get @direct n)))) {} (keys @direct))]
  (println (str "CAPS-CENSUS: " (count ents) " files · " (count recs) " records · " (count bundle) " libraries · refused "
                (count @refused) " · namespaces over their caps " (count over) " · dynamic mismatches " (count dyn)
                " · namespaces owned by no library " (count nolib)
                " · read " (- t1 t0) " ms · direct " (- t2 t1) " ms · reach " (- t3 t2) " ms"))
  (println "REFUSED (a strict-prefix name no table holds):")
  (doseq [[n msg] (sort @refused)] (println " " msg))
  (println "OVER (namespace · capability · records reaching it · first path):")
  (doseq [nsn (sort (keys over)) c (sort (keys (get over nsn)))]
    (let [[k path] (get-in over [nsn c])]
      (println (str "  " nsn " · " c " · " k " · " (str/join " -> " path)))))
  (println "WIDENINGS (library -> the capabilities to add for the tree to verify):")
  (doseq [nsn (sort (keys over))]
    (println (str "  " (rel/library-of bundle nsn) " " (pr-str (vec (sort (keys (get over nsn))))))))
  (println "DYNAMIC (namespace · records · first record · name):")
  (doseq [nsn (sort (keys dyn))] (let [[k n nm] (get dyn nsn)] (println (str "  " nsn " · " k " · " n " · " nm))))
  (println "NO-LIBRARY:" (pr-str nolib))
  (println "DIRECT (host name -> capability -> records naming it):")
  (doseq [via (sort (keys direct-names))]
    (println (str "  " via " " (pr-str (into (sorted-map) (get direct-names via)))))))
