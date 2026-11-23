(ns analyzer-nonascii-name-test
  "An unresolved name whose first character is not ASCII is refused as Clojure refuses it — `Unable to resolve symbol:
   été in this context` — not by a trip in the class lookup. vs.analyzer-scope/upper-initial? (java-implicit-import's
   first test, on every simple name the analyzer resolves as a class) called char-code-at-0 bare: the emitter answers an
   ASCII lead byte inline and calls the callee by name otherwise, and the bare name was vs.analyzer-scope's, bound by
   nothing. MEASURED before (lane D4, 2026-11-23 ET, pair 9556c54e): `(println été)` and a bare U+0301 stopped
   `X 2 0 1521 vs.analyzer-scope/char-code-at-0`."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer-scope :as sc]))

(deftest upper-initial-of-any-first-character
  (is (true? (sc/upper-initial? "Xyz")))
  (is (false? (sc/upper-initial? "xyz")))
  (is (false? (sc/upper-initial? "été")))
  (is (false? (sc/upper-initial? "École")))
  (is (false? (sc/upper-initial? (str (char 0x301) "x"))))
  (is (false? (sc/upper-initial? ""))))

(deftest a-non-ascii-name-is-no-implicit-import
  (is (nil? (sc/java-implicit-import "été")))
  (is (nil? (sc/java-implicit-import (str (char 0x301)))))
  (is (= "java.lang.String" (sc/java-implicit-import "String"))))
