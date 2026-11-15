(ns reitit.Trie
  "reitit.Trie — the class reitit-core's `:clj` arm names (reitit/trie.cljc `java-trie-compiler`: `(Trie/dataMatcher
   params data)`, `staticMatcher`, `wildMatcher`, `catchAllMatcher`, `linearMatcher`, `lookup`, then `(.params match)` /
   `(.data match)`), served by reitit's OWN matchers: reitit.trie/clojure-trie-compiler, defined in the same vendored
   file (vs/vendor/cljs/reitit-core/reitit/trie.cljc, unmodified) for every platform and the compiler reitit runs on
   ClojureScript. On the JVM the class is reitit's Java (Trie.java, in the release jar beside the .cljc files); on this
   runtime a .cljc reads :clj (the 2026-10-11 ruling), so the :clj arm's spellings are kept and answered by the
   library's own Clojure implementation of the same matchers — nothing of the trie is reimplemented here.

   `lookup` answers the Match the matcher answers: reitit.trie's own record (->Match params data), whose `(.params m)` and
   `(.data m)` in trie.cljc are field reads of a record of that namespace. A wild matcher's terminator arrives as
   `(Character. end)`, the char itself here, which the Clojure matcher compares with the path's chars.
   Not carried: the Java matcher's toString (trie.cljc's :clj `-pretty` reads it back with `(-> matcher str read-string
   eval)`; reitit.trie/pretty is no router's path — reitit.core and reitit.impl never call it), and the JVM class's tie
   order in an unordered linear matcher: matchers of equal depth and length come in the order reitit's Clojure
   `linear-matcher` gives them — the order reitit's ClojureScript build has — not java.util.Arrays.sort's.
   The require of reitit.trie is the one edge between the two files a launcher follows (trie.cljc's :import of this
   class is THE JAVA PRELUDE's, not a require): every call below runs after both have loaded — a matcher's
   construction, never a top-level form."
  (:require [reitit.trie]))

(defn- compiler [] (reitit.trie/clojure-trie-compiler))

(defn dataMatcher "Trie.dataMatcher(params, data)" [params data]
  (reitit.trie/data-matcher (compiler) params data))

(defn staticMatcher "Trie.staticMatcher(path, matcher)" [path matcher]
  (reitit.trie/static-matcher (compiler) path matcher))

(defn wildMatcher "Trie.wildMatcher(key, end, matcher)" [key end matcher]
  (reitit.trie/wild-matcher (compiler) key end matcher))

(defn catchAllMatcher "Trie.catchAllMatcher(key, params, data)" [key params data]
  (reitit.trie/catch-all-matcher (compiler) key params data))

(defn linearMatcher "Trie.linearMatcher(matchers, inOrder)" [matchers ordered?]
  (reitit.trie/linear-matcher (compiler) matchers ordered?))

(defn lookup "Trie.lookup(matcher, path): the Match of the whole path, or nil" [matcher path]
  (reitit.trie/match matcher 0 (count path) path))
