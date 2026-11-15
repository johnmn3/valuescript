;; gaps: none · constraints: L17/C5
;; reitit.Trie (vs/src/reitit/Trie.vs) — the class reitit-core's `:clj` arm names (reitit/trie.cljc `java-trie-compiler`:
;; `(Trie/dataMatcher params data)`, `staticMatcher`, `wildMatcher`, `catchAllMatcher`, `linearMatcher`, `lookup`, then
;; `(.params match)` / `(.data match)`), answered by reitit's own matchers (reitit.trie/clojure-trie-compiler, the vendored
;; file unmodified) — no port of reitit's Trie.java. Driven exactly as trie.cljc drives it, on the trie `reitit.trie/compile`
;; builds for ["/ping" "/api/:id" "/api/:id/posts/:post" "/files/*path" "/a" "/ab"] (written out by hand here, in the
;; tree's own shape: a static matcher per child, a wild matcher ending at \/, the catch-all, the unordered linear matcher
;; over the children). The lookups' expected values were MEASURED on the JVM, on the release jar's own classes (OpenJDK
;; 21.0.12.1, Clojure 1.12.0, metosin/reitit-core 0.11.0's Trie.class; scratch lanes/L15-java/jv/m2.clj) and reitit's
;; Clojure matchers answer every one of them. What the Java class alone answered — its toString, java.util.Arrays.sort's
;; order for equal children, NoSuchElementException from an empty linear matcher's depth — is reitit's ClojureScript
;; answer here instead (real-libs-not-ports report, Unit 3), pinned below as such.
(ns reitit-trie-shim-test
  (:require [clojure.test :refer [deftest is testing]]
            [reitit.trie :as trie]
            [reitit.Trie]))

(def routes
  (reitit.Trie/linearMatcher
    [(reitit.Trie/staticMatcher "/ping" (reitit.Trie/dataMatcher {} :ping))
     (reitit.Trie/staticMatcher "/api/"
       (reitit.Trie/wildMatcher :id \/
         (reitit.Trie/linearMatcher
           [(reitit.Trie/staticMatcher "/posts/" (reitit.Trie/wildMatcher :post \/ (reitit.Trie/dataMatcher {} :post)))
            (reitit.Trie/dataMatcher {} :user)]
           false)))
     (reitit.Trie/staticMatcher "/files/" (reitit.Trie/catchAllMatcher :path {} :files))
     (reitit.Trie/staticMatcher "/a" (reitit.Trie/dataMatcher {} :a))
     (reitit.Trie/staticMatcher "/ab" (reitit.Trie/dataMatcher {} :ab))]
    false))

(defn hit
  "[params data] of the Match of path, or nil — read with `(.params m)` / `(.data m)`, as trie.cljc reads it"
  [path]
  (let [m (reitit.Trie/lookup routes path)]
    (when m [(into {} (.params m)) (.data m)])))

(deftest lookup-matches-the-jvm
  (testing "the router's own routes"
    (is (= [{} :ping] (hit "/ping")))
    (is (= [{:id "42"} :user] (hit "/api/42")))
    (is (= [{:id "1" :post "2"} :post] (hit "/api/1/posts/2")))
    (is (= [{:path "a/b.txt"} :files] (hit "/files/a/b.txt")))
    (is (= [{} :a] (hit "/a")))
    (is (= [{} :ab] (hit "/ab"))))
  (testing "misses are nil (Trie.lookup returns null)"
    (is (nil? (hit "/nope")))
    (is (nil? (hit "/api/")))
    (is (nil? (hit "/pin")))
    (is (nil? (hit "/ping/")))
    (is (nil? (hit "/api//posts/x")))
    (is (nil? (hit "")))
    (is (nil? (hit "/files"))))
  (testing "a catch-all takes the empty rest; a wild parameter needs at least one character"
    (is (= [{:path ""} :files] (hit "/files/"))))
  (testing "percent-decoding only when the parameter holds a %, a + kept as a +"
    (is (= [{:id "4 2" :post "x+y"} :post] (hit "/api/4%202/posts/x+y")))
    (is (= [{:path "x y+z"} :files] (hit "/files/x%20y+z")))
    (is (= [{:path "a+b"} :files] (hit "/files/a+b")))
    (is (= [{:id "A"} :user] (hit "/api/%41")))))

(deftest matcher-depth-and-length
  (testing "reitit's Matcher protocol: depth, length (nil where reitit's Clojure matcher answers none)"
    (is (= 7 (trie/depth routes)))
    (is (nil? (trie/length routes)))
    (is (= 3 (trie/depth (reitit.Trie/staticMatcher "/x" (reitit.Trie/staticMatcher "yz" (reitit.Trie/dataMatcher {} 1))))))
    (is (= 2 (trie/length (reitit.Trie/staticMatcher "/x" (reitit.Trie/dataMatcher {} 1)))))))

(deftest linear-matcher-order
  (let [x (reitit.Trie/staticMatcher "/x" (reitit.Trie/dataMatcher {} 1))
        xy (reitit.Trie/staticMatcher "/xy" (reitit.Trie/dataMatcher {} 2))]
    (testing "in order: as given; not in order: deepest then longest first (as the JVM class orders them)"
      (is (= [["/x" 1] ["/xy" 2]] (trie/view (reitit.Trie/linearMatcher [x xy] true))))
      (is (= [["/xy" 2] ["/x" 1]] (trie/view (reitit.Trie/linearMatcher [x xy] false))))))
  (testing "equal children: reitit's Clojure order (sort-by, then reversed) — the JVM class kept them as given"
    (is (= [[:c [:c1]] :d2 :d1]
           (trie/view (reitit.Trie/linearMatcher [(reitit.Trie/dataMatcher {} :d1) (reitit.Trie/dataMatcher {} :d2)
                                                  (reitit.Trie/catchAllMatcher :c {} :c1)] false)))))
  (testing "no children: no view, depth 1 (reitit's (inc (apply max 0 …)))"
    (is (= [] (trie/view (reitit.Trie/linearMatcher [] true))))
    (is (= 1 (trie/depth (reitit.Trie/linearMatcher [] true))))))

(deftest params-seeded-by-the-data-matcher
  (let [m (reitit.Trie/lookup (reitit.Trie/dataMatcher {:x 1} :d) "")]
    (is (= [{:x 1} :d] [(.params m) (.data m)])))
  (let [m (reitit.Trie/lookup (reitit.Trie/wildMatcher :k \/ (reitit.Trie/dataMatcher {:x 1} :d)) "v")]
    (is (= [{:x 1 :k "v"} :d] [(.params m) (.data m)])))
  (is (nil? (reitit.Trie/lookup (reitit.Trie/dataMatcher {} :d) "x"))))

(deftest bad-escape-is-the-jdks
  (is (= ["java.lang.IllegalArgumentException"
          "URLDecoder: Illegal hex characters in escape (%) pattern - Error at index 0 in: \"zz\""]
         (try (reitit.Trie/lookup (reitit.Trie/wildMatcher :k \/ (reitit.Trie/dataMatcher {} :d)) "%zz")
              (catch Exception e [(.getName (class e)) (ex-message e)])))))
