;; vs-test-timeout: 300
(ns u4-constraints-test
  "Unit 4, step 2 (docs/type-system/U4-capabilities.md §2.4, §2.8) — the ceiling algebra of vs.cap: a ceiling's normal
   form, the meet (`narrow`), `within?`, the ceiling a grant gives, and the path guard. Pure functions over data.

   Moved here from test/xfail/type-system/u4/u4_constraints_test.vs in the commit that turned these deftests green;
   that file keeps TS-U4.9's compile-side half and TS-U4.10 (red until steps 4 and 8). The skeleton's two deftests are
   kept as written; what is added pins what they did not reach: every grant field in both carrier families (the
   skeleton tried three grants, and `grant->ceiling` repeats vs.host.roots/roots-from-grant's rule, so the two are
   held equal here), the meet's laws on refinements, and the path guard's normal form."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- refusal [f] (let [e (thrown f)] (when e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

;; read at load, before any deftest binds or sets either Var
(def roots-at-load cap/*roots*)
(def ceiling-at-load cap/*ceiling*)

(deftest nothing-is-in-force-until-the-host-says-so
  (testing "*ceiling* is nil until the startup check sets it: no ceiling is not the widest ceiling"
    (is (nil? ceiling-at-load)))
  (testing "*roots* is nil until the host layer binds it (its def gave it a docstring and no value, so its root was
            the docstring: a non-nil `no grant`, which vs.host/startup! read as Roots)"
    (is (nil? roots-at-load))))

;; ── the algebra ──────────────────────────────────────────────────────────────────────────────────────────────────────

(deftest narrow-only-narrows
  (let [a (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp"]} "wasi:cli/stdout" true})
        b (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp/u4" "/home"]} "wasi:cli/environment" true})]
    (testing "the meet keeps the keys in both, and the prefixes of one that lie under a prefix of the other"
      (is (= {"wasi:filesystem/types" {:under ["/tmp/u4"]}} (cap/narrow a b)))
      (is (= (cap/narrow a b) (cap/narrow b a))))
    (testing "top is the identity, and narrowing twice is narrowing once"
      (is (= a (cap/narrow a cap/top)))
      (is (= (cap/narrow a b) (cap/narrow (cap/narrow a b) b))))
    (testing "a constraint survives every meet"
      (is (true? (:vs/no-alloc (cap/narrow (cap/ceiling {:vs/no-alloc true "wasi:cli/stdout" true}) cap/top)))))
    (testing "within?: a row's labels against a ceiling"
      (is (cap/within? {:caps #{"wasi:cli/stdout"} :cons #{}} a))
      (is (not (cap/within? {:caps #{"wasi:cli/environment"} :cons #{}} a)))
      (is (not (cap/within? {:caps #{} :cons #{:alloc}} (cap/ceiling {:vs/no-alloc true}))))))
  (testing "a set is shorthand; an unknown name is refused, never ignored"
    (is (= {"wasi:cli/stdout" true} (cap/ceiling #{"wasi:cli/stdout"})))
    (is (has-sub (refusal #(cap/ceiling #{"wasi:nope/nope"})) "wasi:nope/nope"))))

(deftest grant-ceiling-matches-the-minted-roots
  (doseq [g [{:clock :system :random :system :stdio true}
             {:env :inherit}
             {:clock :system}]]
    (is (= (roots/granted-caps (roots/roots-from-grant g :wasi)) (set (keys (cap/grant->ceiling g)))) (pr-str g)))
  (testing "a grant's :dirs become the filesystem's :under, at the guest paths the program sees (roots.vs dirs-from-grant)"
    (is (= {:under ["/data"]} (get (cap/grant->ceiling {:dirs {"/srv/x" {:guest "/data"}}}) "wasi:filesystem/types")))))

;; ── what the skeleton did not reach ──────────────────────────────────────────────────────────────────────────────────

(deftest every-grant-field-gives-what-its-roots-hold
  (testing "each field alone, all together and none, in both carrier families"
    (doseq [family [:wasi :frame]
            g [{} {:env {"A" "1"}} {:clock {:frozen 5}} {:random {:seed 7}} {:stdio true} {:net true}
               {:http {:outgoing true}} {:dirs {"/srv/x" {:guest "/data"} "/work" {}}}
               {:env :inherit :clock :system :random :system :stdio true :net true :http {:outgoing true}
                :dirs {"/srv/x" {:guest "/data"}}}
               {:net false :http {:incoming true}}]]
      (is (= (roots/granted-caps (roots/roots-from-grant g family)) (set (keys (cap/grant->ceiling g family))))
          (str family " " (pr-str g)))))
  (testing "a grant map's own :family is read, as vs.host.roots/as-roots reads it"
    (is (= (cap/grant->ceiling {:env :inherit :stdio true} :frame) (cap/grant->ceiling {:env :inherit :stdio true :family :frame}))))
  (testing "every key of a grant's ceiling is a registry name, and no grant gives the extensions"
    (let [c (cap/grant->ceiling {:env :inherit :clock :system :random :system :stdio true :net true :http {:outgoing true} :dirs {"/d" {}}})]
      (is (every? (fn [k] (contains? cap/capabilities k)) (keys c)))
      (is (not (contains? c "vsx:eval")))
      (is (= c (cap/ceiling c)) "a grant's ceiling is already in normal form")))
  (testing "a host directory with no :guest is seen at its own path; prefixes are normal, minimal and sorted"
    (is (= {:under ["/data" "/work"]}
           (get (cap/grant->ceiling {:dirs {"/work/" {} "/srv/x" {:guest "/data"} "/srv/y" {:guest "/data/sub"}}}) "wasi:filesystem/types")))))

(deftest the-ceiling-normal-form
  (testing "top holds every registry name and nothing else"
    (is (= (set (keys cap/capabilities)) (set (keys cap/top))))
    (is (every? true? (vals cap/top))))
  (testing "a refinement is normalised: paths resolved, none under another, sorted"
    (is (= {"wasi:filesystem/types" {:under ["/a" "/tmp"]}}
           (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp/x/.." "/tmp/y" "/a/./"]}}))))
  (testing "a constraint key that is not set is absent; a value that is no refinement, or a key that is neither, is refused by name"
    (is (= {} (cap/ceiling {:vs/no-alloc false})))
    (is (has-sub (refusal #(cap/ceiling {"wasi:cli/stdout" 1})) "wasi:cli/stdout"))
    (is (has-sub (refusal #(cap/ceiling {"wasi:filesystem/types" {:over ["/"]}})) "wasi:filesystem/types"))
    (is (has-sub (refusal #(cap/ceiling {:vs/no-such true})) ":vs/no-such"))
    (is (has-sub (refusal #(cap/ceiling ["wasi:cli/stdout"])) "not a set or a map"))))

(deftest the-meet-on-refinements
  (let [fs (fn [& ps] (cap/ceiling {"wasi:filesystem/types" {:under (vec ps)}}))
        http (fn [& hs] (cap/ceiling {"wasi:http/outgoing-handler" {:hosts (set hs)}}))]
    (testing "a sibling that only shares the string prefix is not under it"
      (is (= (fs) (cap/narrow (fs "/tmp/u4") (fs "/tmp/u4x")))))
    (testing "disjoint prefixes meet in no path: the key stays and admits nothing"
      (is (= {"wasi:filesystem/types" {:under []}} (cap/narrow (fs "/a") (fs "/b"))))
      (is (not (cap/path-admitted? (cap/narrow (fs "/a") (fs "/b")) "/a/x"))))
    (testing "the root prefix is every path"
      (is (= (fs "/tmp") (cap/narrow (fs "/") (fs "/tmp")))))
    (testing ":hosts is the intersection; an unrefined side keeps the other's refinement"
      (is (= (http "b.example") (cap/narrow (http "a.example" "b.example") (http "b.example" "c.example"))))
      (is (= (http "a.example") (cap/narrow (http "a.example") cap/top))))
    (testing "the meet is associative and never widens"
      (let [a (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp" "/var/x"]} "wasi:cli/stdout" true :vs/no-alloc true})
            b (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp/a" "/var"]} "wasi:cli/stdout" true "wasi:cli/exit" true})
            c (cap/ceiling {"wasi:filesystem/types" true "wasi:cli/exit" true})]
        (is (= (cap/narrow (cap/narrow a b) c) (cap/narrow a (cap/narrow b c))))
        (is (= {"wasi:filesystem/types" {:under ["/tmp/a" "/var/x"]} :vs/no-alloc true} (cap/narrow (cap/narrow a b) c)))
        (is (every? (fn [k] (contains? a k)) (filter string? (keys (cap/narrow a b)))))))
    (testing "no ceiling in force is not a ceiling: the meet refuses, and nothing is within it"
      (is (has-sub (refusal #(cap/narrow nil cap/top)) "no ceiling in force"))
      (is (has-sub (refusal #(cap/narrow cap/top nil)) "no ceiling in force"))
      (is (not (cap/within? {:caps #{} :cons #{}} nil))))))

(deftest the-path-guard
  (let [c (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp/u4"]} "wasi:filesystem/preopens" true})]
    (testing "inside, at the prefix itself, and back inside after `..`"
      (is (cap/path-admitted? c "/tmp/u4/a.txt"))
      (is (cap/path-admitted? c "/tmp/u4"))
      (is (cap/path-admitted? c "/tmp/u4/x/../no-such-file.txt")))
    (testing "outside: another tree, `..` out of the prefix, a sibling sharing the string prefix"
      (is (not (cap/path-admitted? c "/etc/passwd")))
      (is (not (cap/path-admitted? c "/tmp/u4/../secret")))
      (is (not (cap/path-admitted? c "/tmp/u4/../../etc/passwd")))
      (is (not (cap/path-admitted? c "/tmp/u4x/a.txt")))
      (is (not (cap/path-admitted? c "/tmp")) "the prefix's parent"))
    (testing "an unrefined filesystem admits every path; a ceiling without the filesystem admits none"
      (is (cap/path-admitted? cap/top "/etc/passwd"))
      (is (not (cap/path-admitted? (cap/ceiling #{"wasi:cli/stdout"}) "/tmp/u4/a.txt"))))
    (testing "admit-path! reads the ceiling in force: with none it refuses; under a refined one it answers the path or refuses by name"
      (binding [cap/*ceiling* nil]
        (is (has-sub (refusal #(cap/admit-path! "/tmp/u4/a.txt" :read)) "no ceiling in force")))
      (binding [cap/*ceiling* c]
        (is (= "/tmp/u4/a.txt" (cap/admit-path! "/tmp/u4/a.txt" :read)))
        (let [e (thrown #(cap/admit-path! "/etc/passwd" :read "wasi/path-read"))]
          (is (= "CONSTRAINT REFUSED: wasi/path-read of \"/etc/passwd\" is outside :under [\"/tmp/u4\"]" (ex-message e)))
          (is (= :constraint (:vs/refused (ex-data e))))))
      (binding [cap/*ceiling* cap/top]
        (is (= "/etc/passwd" (cap/admit-path! "/etc/passwd" :read))))
      (binding [cap/*ceiling* (cap/ceiling #{"wasi:cli/stdout"})]
        (is (has-sub (refusal #(cap/admit-path! "/tmp/x" :read "slurp")) "CAP REFUSED: slurp of \"/tmp/x\" reaches wasi:filesystem/types"))))
    (testing "a narrowing frame only narrows: inside it the outer prefix no longer admits"
      (binding [cap/*ceiling* (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp"]}})]
        (is (= "/tmp/other" (cap/admit-path! "/tmp/other" :read)))
        (binding [cap/*ceiling* (cap/narrow cap/*ceiling* c)]
          (is (= "/tmp/u4/a" (cap/admit-path! "/tmp/u4/a" :read)))
          (is (has-sub (refusal #(cap/admit-path! "/tmp/other" :read)) "CONSTRAINT REFUSED")))))))

;; ── the startup check's pure half (step 7's roots.vs half, U4-capabilities.md §2.9) ─────────────────────────────────
;; test/xfail/type-system/u4/u4_static_test.vs start-refuses-before-the-first-form holds the same assertions and one
;; more, that a program's emitted prelude ran; it stays red until the compile emits the prelude (step 7's analyzer half).

(deftest the-startup-check-holds-the-row-to-the-grant
  (testing "the grant's ceiling, or the refusal in check-world!'s shape"
    (is (= (cap/grant->ceiling {:clock :system :stdio true})
           (roots/check-start #{"wasi:clocks/wall-clock"} {:clock :system :stdio true} #{})))
    (let [e (thrown #(roots/check-start #{"wasi:http/outgoing-handler"} {:clock :system :stdio true} #{}))]
      (is (has-sub (ex-message e) "program requires"))
      (is (= "missing-grant" (:code (ex-data e))))
      (is (= "wasi:http/outgoing-handler" (:capability (ex-data e))))))
  (testing "a host that announced its ops must serve every family the row needs"
    (is (= "missing-family" (:code (ex-data (thrown #(roots/check-start #{"wasi:keyvalue/store"} nil #{:timer}))))))
    (is (= cap/top (roots/check-start #{"wasi:keyvalue/store"} nil #{:kv}))))
  (testing "no grant and no announcement: the ceiling is the whole registry"
    (is (= cap/top (roots/check-start #{"wasi:cli/environment"} nil #{}))))
  (testing "start! refuses before it sets the root ceiling, and sets it when the row is within"
    (let [before cap/*ceiling*]
      (is (thrown #(roots/start! #{"wasi:http/outgoing-handler"} {:clock :system})))
      (is (= before cap/*ceiling*))
      (is (= (cap/grant->ceiling {:clock :system}) (roots/start! #{"wasi:clocks/wall-clock"} {:clock :system})))
      (is (= (cap/grant->ceiling {:clock :system}) cap/*ceiling*))
      (alter-var-root (var cap/*ceiling*) (fn [_] before))
      (is (= before cap/*ceiling*)))))
