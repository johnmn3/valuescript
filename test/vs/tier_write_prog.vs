;; tier_write_prog.vs — the program vs/test/vs/tier_write_xslab.py runs (ExtCID v3 Phase B; B0's ruling of
;; 2026-10-24 5:27 PM ET): vs.tier/write-pages, the VS page writer, as client.wasm's write uses it. One program, its
;; first argument the step:
;;   w0   builds the state v0 and writes all of it  → `page <cid> <text>` … `root <text>` `size <blocks> <bytes> <base64 B>`
;;   w1   (stdin: w0's lines) adopts v0's pages, adds ONE record (and its nullifier) to the adopted state, and writes
;;        only what the receiver does not hold (held: v0's pages) → the same lines for the new pages, and `whole <n>
;;        <bytes>`: what page-text exports for the same write (vs.merkle/block-pages' pages, as client.wasm posts today)
;;   eq0 / eq1   (stdin: the pages and a root) the value the root names, read through a tier over the pages alone, `=`
;;        to v0 / v1 built here from nothing → `equal <true|false> <count of messages>`, and `seal <its root digest> <the
;;        built value's>` (seal equality: equal content seals equal however it was built)
;;   w0 and w1 also print `digest <hex>`: the root digest of the value they write, before writing (the client's)
(ns tier-write-prog
  (:require [vs.base.net.pages :as tier]
            [vs.merkle :as vm]
            [vs.base.bin :as bytes]
            [vs.crypto :as crypto]
            [vs.term.io :as io]))

(defn v0 []
  {:rooms {:public {:messages (vec (map (fn [i] {:id (str "m-" i) :author (if (even? i) "alice" "bob")
                                                 :ts (+ 1700000000000 i) :text (str "message number " i " in the room")})
                                        (range 40)))}}
   :aegis {:spent (into {} (map (fn [i] [(str "nullifier-" i "-abababababababab") true]) (range 40)))
           :ballot-spends {}}})

(defn add-record [v]
  (-> v
      (update-in [:rooms :public :messages] conj {:id "m-40" :author "carol" :ts 1700000000040 :text "the one new record"})
      (assoc-in [:aegis :spent "nullifier-new-cdcdcdcdcdcdcdcd"] true)))

(defn- stdin-lines []
  (let [t (loop [acc []] (let [c (io/read-chunk 65536)] (if (nil? c) (apply bytes acc) (recur (conj acc c)))))   ; text: the core's byte join
        n (.-length t)]
    (loop [from 0 out []]
      (if (>= from n)
        out
        (let [nl (vs.core/rt-str-find t "\n" from) to (if (nil? nl) n nl)]
          (recur (inc to) (if (> to from) (conj out (vs.core/rt-ssub t from to)) out)))))))

(defn- field [line i] (nth (clojure.string/split line #" ") i))

(defn- read-input []
  (reduce (fn [m l]
            (cond (clojure.string/starts-with? l "page ") (assoc-in m [:pages (field l 1)] (field l 2))
                  (clojure.string/starts-with? l "root ") (assoc m :root (field l 1))
                  :else m))
          {:pages {}} (stdin-lines)))

(defn- digest "the hex of the 32-byte image v's reference carries: its root's digest" [v]
  (bytes/hex (bytes/slice (bytes/from-b64 (tier/root-text v)) 32 64)))

(defn- print-written [w]
  (doseq [[cid text] (:pages w)] (println "page" cid text))
  (println "root" (:root w))
  (println "size" (:blocks w) (:bytes w) (reduce + 0 (map (fn [t] (.-length t)) (vals (:pages w))))))

(let [step (first *command-line-args*)]
  (cond
    (= step "w0")
    (let [v (v0)]
      (println "digest" (digest v))
      (print-written (tier/write-pages v #{} (crypto/sha256 "tier_write_prog w0"))))

    (= step "w1")
    (let [{:keys [pages root]} (read-input)
          _ (tier/install! (tier/store-tier pages))
          old (tier/root-value root)
          new (add-record old)
          held (set (keys pages))
          _ (println "digest" (digest new))
          w (tier/write-pages new held (crypto/sha256 "tier_write_prog w1"))
          whole (vm/block-pages new (fn [c] (contains? held c)))]
      (print-written w)
      (println "whole" (count whole) (reduce + 0 (map (fn [c] (.-length (or (tier/page-text c) ""))) whole))))

    (or (= step "eq0") (= step "eq1"))
    (let [{:keys [pages root]} (read-input)
          _ (tier/install! (tier/store-tier pages))
          v (tier/root-value root)
          want (if (= step "eq0") (v0) (add-record (v0)))]
      (println "equal" (= v want) (count (get-in v [:rooms :public :messages])))
      (println "seal" (digest v) (digest want)))

    :else (println "error unknown step" step)))
