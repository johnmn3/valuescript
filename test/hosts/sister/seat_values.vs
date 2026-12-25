(ns seat-values
  "What crosses between a program and the Java classes its seat serves (vs.cohost.sister, SisterSeat.java): collections,
   arrays and the elements a call writes into one, functions and objects Java calls back, what a callback throws, objects
   that keep their identity. Each claim prints one VALUES line, as seat_route.vs's do; run with the class path holding
   commons-io, so the front builds the seat of the classes named here (vs.main.seat)."
  (:import [org.apache.commons.io FilenameUtils IOUtils]
           [org.apache.commons.io.function IOConsumer]
           [org.apache.commons.io.output StringBuilderWriter]))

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
(println "VALUES done")
