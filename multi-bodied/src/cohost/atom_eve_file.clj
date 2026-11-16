(ns cohost.atom-eve-file
  "Multi-bodied cohost, Phase 0a: the JVM seat's Eve hosting over a
   shared FILE domain — cohost.atom-eve (the heap-domain hosting)
   re-seated on eve.atom/persistent-atom-domain, so every body that
   installs it over the same directory shares the registry atom and
   the program atoms with every other body, across processes.

   Layout under the root directory given to install!:
     <dir>/registry   the startup domain; holds the one registry
                      atom \"cohost.registry/table\"
     <dir>/prog-0001  program shard 1 (255 atom slots, as the heap
     <dir>/prog-0002  hosting), prog-0002 minted when shard 1 fills,
     ...              and so on
   Each path is a persistent-atom-domain base path (its files are
   <path>.root/.rmap/.slabN), not a directory.

   Mint/join is Eve's, unchanged: persistent-atom-domain's exclusive
   create of <path>.root picks the one creating process, every other
   joins; lookup-or-create-mmap-atom! resolves name races the same
   way. An atom's name is the minting body's own mint ordinal
   (cohost.atom/<shard>-<slot>), so the nth atom of a program is
   the same shared atom on every body; lookup-or-create decides
   which body creates it.

   Named terms (STATUS bank 2, mismatches 1-2 of the Phase-0a design
   note): the directory arrives through this file's own install!
   (the factory contract has no config channel); atom names are
   mint-ordered within a shard, so bodies running the same program
   in the same order mint the same shared atoms — a body that mints
   out of order binds names differently, and a restarted body
   rejoins the values already in the domain (that persistence is
   the point of the file domain). Phase 0 accepts both terms.

   The heap hosting never closes its domains; this one can and
   must: close-hosting! releases every domain it opened (worker
   slot, heartbeat, journal checkpoint) — the files stay."
  (:require [cohost.atom :as atom-layer]
            [eve.atom :as eve-atom]
            [eve.deftype-proto.data :as eve-data]))

(defonce ^:private hosting
  (atom {:dir nil            ;; the root directory (string)
         :registry nil       ;; the registry Eve atom
         :registry-domain nil
         :minted 0 :shards []}))       ;; [{:index n :path p :domain d :minted n}]

(def ^:private slots-per-domain 255)

(defn- shard-path [dir index]
  (str dir "/prog-" (format "%04d" index)))

(defn- open-shard! [dir index]
  (let [path (shard-path dir index)
        d (eve-atom/persistent-atom-domain path)]
    {:index index :path path :domain d :minted 0}))

(defn- shard! [index]
  ;; the already-open shard, or open it now; joining is Eve's call —
  ;; the shard may already exist, minted by another body.
  (or (some (fn [s] (when (= index (:index s)) s)) (:shards @hosting))
      (let [s (open-shard! (:dir @hosting) index)]
        (swap! hosting update :shards conj s)
        s)))

(defn- make-eve-atom [slab-init]
  (locking hosting
    ;; The name is this BODY's mint ordinal, never a shared count: the
    ;; nth atom a body mints is cohost.atom/<shard>-<slot> on every
    ;; body, so bodies running the same program in the same order bind
    ;; the same shared atoms, and lookup-or-create resolves who
    ;; creates. (A shared counter gave each body its own name for the
    ;; same mint — measured 2026-11-09, STATUS bank 13.)
    (let [n (:minted @hosting)
          index (inc (quot n slots-per-domain))
          s (shard! index)]
      (swap! hosting (fn [h]
                       (-> h
                           (update :minted inc)
                           (update :shards
                                   (fn [ss] (mapv (fn [x] (if (= index (:index x)) (update x :minted inc) x)) ss))))))
      (eve-atom/lookup-or-create-mmap-atom!
       (:domain s)
       (str "cohost.atom/" index "-" (rem n slots-per-domain))
       slab-init))))

(defn- registry-eve-atom []
  (locking hosting
    (or (:registry @hosting)
        (let [dir (:dir @hosting)
              dom (eve-atom/persistent-atom-domain (str dir "/registry"))
              ra (eve-atom/lookup-or-create-mmap-atom!
                  dom "cohost.registry/table" {})]
          (swap! hosting assoc :registry-domain dom :registry ra)
          ra))))

;; The tier handles are the heap hosting's, verbatim in shape: a
;; :disk atom already lives in its own file domain; :net is Eve's
;; network atom adapted to the IDeref/IAtom shape the layer calls.

(defn- disk-handle [m init]
  (let [d (eve-atom/persistent-atom-domain (:eve/path m))]
    (eve-atom/lookup-or-create-mmap-atom! d (:eve/name m) init)))

(defn- net-handle [m init]
  (let [na-remote (requiring-resolve 'eve.net.atom/remote-atom)
        na-deref (requiring-resolve 'eve.net.atom/deref)
        na-swap (requiring-resolve 'eve.net.atom/swap!)
        atom-id (requiring-resolve 'eve.net.gateway/atom-id)
        cfg (cond-> {:endpoint (:eve/endpoint m)
                     :domain-id (:eve/domain-id m)
                     :atom-id (atom-id (:eve/name m))
                     :api-key (:eve/api-key m)}
              (:eve/gak m) (assoc :gak (:eve/gak m)))
        ra (if-let [p (:eve/platform m)] (na-remote cfg p) (na-remote cfg))
        sw (fn [f] (na-swap ra f))]
    (let [cur (na-deref ra)]
      (when (and (nil? cur) (some? init))
        (sw (fn [c] (if (nil? c) init c)))))
    (reify
      clojure.lang.IDeref
      (deref [_] (na-deref ra))
      clojure.lang.IAtom
      (swap [_ f] (sw f))
      (swap [_ f x] (sw #(f % x)))
      (swap [_ f x y] (sw #(f % x y)))
      (swap [_ f x y more] (sw #(apply f % x y more)))
      (reset [_ v] (sw (constantly v)))
      (compareAndSet [_ o n]
        (let [hit (volatile! false)]
          (sw (fn [c] (if (= c o) (do (vreset! hit true) n) (do (vreset! hit false) c))))
          @hit)))))

(defn- make-tier-atom [kind m init]
  (case kind
    :disk (disk-handle m init)
    :net (net-handle m init)))

(defn install!
  "Register this seat's file-domain Eve factory with the portable
   layer. Takes the root directory: (install! {:dir \"/path/base\"}).
   Returns true."
  [{:keys [dir]}]
  (assert (string? dir) "cohost.atom-eve-file/install! needs {:dir <string>}")
  (swap! hosting assoc :dir dir)
  (atom-layer/install-factory! {:make-atom make-eve-atom
                                :make-tier-atom make-tier-atom
                                :frame-atom (fn [h] (eve-atom/meta-atom h {}))
                                :registry-atom registry-eve-atom
                                :eve-value? (fn [v]
                                              (satisfies? eve-data/IEveRoot v))})
  true)

(defn close-hosting!
  "Release every domain this hosting opened in this process (the
   registry domain and all program shards). Files stay; this
   process's atoms are invalid afterwards."
  []
  (locking hosting
    (let [s @hosting]
      (doseq [sh (:shards s)]
        (eve-atom/close-atom-domain! (:domain sh)))
      (when-let [d (:registry-domain s)]
        (eve-atom/close-atom-domain! d))
      (reset! hosting {:dir (:dir s) :registry nil :registry-domain nil :minted 0 :shards []})
      true)))

(defn root-digests
  "The two digests of a layer atom's current Eve root, as in
   cohost.atom-eve: :seal (Eve's stored version) and :sha256
   (SHA-256 over the root's canonical codec bytes, 8 i32 words)."
  [a]
  (let [h (atom-layer/eve-handle a)
        compute (requiring-resolve 'eve.digest/compute-digest)]
    {:seal (eve-atom/seal h)
     :sha256 (@compute @h)}))

(defn hosting-state
  "Domain counts for probes and the report."
  []
  (let [s @hosting]
    {:dir (:dir s)
     :registry? (some? (:registry s))
     :shards (mapv (fn [sh] {:index (:index sh)
                             :path (:path sh)
                             :atoms (:minted sh)})
                   (:shards s))}))
