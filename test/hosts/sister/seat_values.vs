(ns seat-values
  "What crosses between a program and the Java classes its seat serves (vs.cohost.sister, SisterSeat.java): collections,
   arrays and the elements a call writes into one, functions and objects Java calls back, what a callback throws, objects
   that keep their identity, and a library's own collection, map, entry, number and text (seatfix/Shapes.java), each an
   object first. Each claim prints one VALUES line, as seat_route.vs's do; run with the class path holding commons-io and
   seatfix/Shapes.java compiled, so the front builds the seat of the classes named here (vs.main.seat)."
  (:import [org.apache.commons.io FilenameUtils IOUtils]
           [org.apache.commons.io.function IOConsumer]
           [org.apache.commons.io.output StringBuilderWriter]
           [seatfix Shapes Shapes$Mine]))

(defn check [what got want]
  (println (str "VALUES " (if (= got want) "pass " "FAIL ") what " -> " (pr-str got)
                (when (not= got want) (str " (want " (pr-str want) ")")))))

(let [w (StringBuilderWriter.)]
  (check "a method answering its receiver answers the same object" (.append w "ab") w)
  (check "a list argument" (FilenameUtils/isExtension "a/b.txt" ["md" "txt"]) true)
  (check "an array argument" (FilenameUtils/isExtension "a/b.txt" (into-array String ["md" "txt"])) true))

(check "a byte array answered" (vec (IOUtils/toByteArray "abc")) [97 98 99])
(check "a byte array taken" (IOUtils/toString (byte-array [104 105]) "UTF-8") "hi")

(let [seen (atom [])]
  (IOConsumer/forEach (into-array String ["a" "b" "c"]) (fn [x] (swap! seen conj x) nil))
  (check "a function Java calls" @seen ["a" "b" "c"])
  (reset! seen [])
  (IOConsumer/forEach (into-array String ["x"]) (reify IOConsumer (accept [_ x] (swap! seen conj [:reified x]) nil)))
  (check "an object Java calls" @seen [[:reified "x"]]))

(check "a callback that calls Java again"
       (let [out (atom [])]
         (IOConsumer/forEach (into-array String ["p.md" "q.vs"]) (fn [x] (swap! out conj (FilenameUtils/getExtension x)) nil))
         @out)
       ["md" "vs"])

(let [boom (ex-info "boom" {:n 7})]
  (check "what a callback throws comes out the same object"
         (try (IOConsumer/forEach (into-array String ["a"]) (fn [_] (throw boom))) :no-throw
              (catch clojure.lang.ExceptionInfo e [(identical? e boom) (ex-data e)]))
         [true {:n 7}]))

(check "a Java exception caught as its superclass"
       (try (FilenameUtils/getName (str "a" (char 0) "b")) :no-throw
            (catch RuntimeException e (.getName (class e))))
       "java.lang.IllegalArgumentException")
;; a library's own collection, map, entry, number or text is that object, with its class's methods, its JDK type's and its
;; class; Clojure reads it as it reads the JVM's. Before, one of List, Map, Set or Map.Entry came out a VS value: (.mine x)
;; "No matching field found: mine for class clojure.lang.PersistentVector"
(let [l (Shapes/list) m (Shapes/map) s (Shapes/set) i (Shapes/iterable) t (Shapes/text) n (Shapes/number) e (Shapes/entry)]
  (check "each has its own method" (mapv (fn [x] (.mine x)) [l m s i t n e]) ["list" "map" "set" "iterable" "text" "number" "entry"])
  (check "each is given back as itself"
         (mapv (fn [x k] (Shapes/isMine x k)) [l m s i t n e] ["list" "map" "set" "iterable" "text" "number" "entry"])
         (vec (repeat 7 true)))
  (check "each has its own class" (mapv (fn [x] (.getName (class x))) [l m s i t n e])
         ["seatfix.Shapes$L" "seatfix.Shapes$M" "seatfix.Shapes$S" "seatfix.Shapes$I" "seatfix.Shapes$T" "seatfix.Shapes$N"
          "seatfix.Shapes$E"])
  (check "each is an instance of its types"
         [(instance? java.util.List l) (instance? java.util.Map m) (instance? java.util.Set s) (instance? Iterable i)
          (instance? CharSequence t) (instance? Number n) (instance? java.util.Map$Entry e) (instance? Shapes$Mine l)
          (instance? java.util.Map l)]
         [true true true true true true true true false])
  (check "a list's methods" [(.size l) (.get l 1) (.indexOf l "c")] [3 "b" 2])
  (check "a map's methods" [(.size m) (.get m "a") (.containsKey m "z")] [2 1 false])
  (check "a set's methods" [(.size s) (.contains s "x")] [1 true])
  (check "a text's methods" [(.length t) (.charAt t 1) (.toString t) (str t)] [2 \i "hi" "hi"])
  (check "a number's methods" [(.intValue n) (.doubleValue n) (.compareTo ^Comparable n n)] [7 7.5 0])
  (check "an entry's methods" [(.getKey e) (.getValue e)] ["k" 5])
  (check "a list read" [(count l) (first l) (vec l) (map str l) (into [] l) (reduce str l)] [3 "a" ["a" "b" "c"] ["a" "b" "c"] ["a" "b" "c"] "abc"])
  (check "a map read" [(count m) (key (first m)) (val (first m)) (sort (keys m)) (.mine (val (last (seq m))))] [2 "a" 1 ["a" "b"] "list"])
  (check "a set read" [(count s) (set s)] [1 #{"x"}])
  (check "an endless iterable read" [(take 3 i) (first i) (nth (seq i) 40)] [[0 1 2] 0 40]))

(check "the JDK's own map is a value" [(get (Shapes/jdkMap) "a") (count (Shapes/jdkMap))] [1 2])
(let [e (Shapes/jdkEntry)]
  (check "the JDK's own entry is a value" [(key e) (val e) (.getKey e) (.getValue e)] ["k" 5 "k" 5]))
(let [e (Shapes/same (first {:a 1}))]
  (check "the program's entry is one in Java" [(key e) (val e)] [:a 1]))
(println "VALUES done")
