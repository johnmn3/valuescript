;; The String methods with an ASCII arm against the same methods over a vector of UTF-16 units, the reference: every
;; answer and every exception the same, on ASCII texts, on others and on both together.
(ns string-ascii-arms-test
  (:require [clojure.test :refer [deftest is]]))

(def texts ["" " " "a" "ab" "abcabc" "aaaa" "  ab c  " "\t\n x\r" "ABC" "aBc" "z" "~\u007f" "\u0000a"
            "é" "ß" "aéb" "éa" "ab\u00e9ab" "ÀÉ" "straße" "a😀b" "😀" "😀a😀" "\u2003ab\u2003" "ı" "İ" "\u0080" "ab😀ab"])

(defn units [s] (mapv int (.toCharArray s)))
(defn text [us] (String. (char-array (map char us))))
(defn at? [h n k] (and (>= k 0) (<= (+ k (count n)) (count h)) (= n (subvec h k (+ k (count n))))))
(defn answer [f] (try (f) (catch Exception e [(str (class e)) (.getMessage e)])))
(defn sioobe [m] ["class java.lang.StringIndexOutOfBoundsException" m])

(defn index-of [h n from]
  (let [from (max 0 from)]
    (cond (> from (count h)) (if (empty? n) (count h) -1)
          :else (or (first (filter #(at? h n %) (range from (inc (count h))))) -1))))
(defn last-index-of [h n from]
  (or (first (filter #(at? h n %) (range (min from (- (count h) (count n))) -1 -1))) -1))
(defn hash-of [us] (reduce (fn [h u] (unchecked-int (+ (* 31 h) u))) 0 us))
(defn compare-of [a b fold]
  (or (first (keep (fn [[x y]] (let [x (fold x) y (fold y)] (if (= x y) nil (- x y)))) (map vector a b))) (- (count a) (count b))))
(defn fold [u] (int (Character/toLowerCase (Character/toUpperCase (char u)))))

(deftest one-text
  (doseq [s texts]
    (let [u (units s) n (count u)]
      (is (= n (.length s)) s)
      (is (= (hash-of u) (.hashCode s)) s)
      (doseq [k (range -1 (+ n 2))]
        (is (= (if (< -1 k n) (char (nth u k)) (sioobe (str "Index " k " out of bounds for length " n)))
               (answer #(.charAt s k))) [s k])
        (is (= (if (<= 0 k n) (text (subvec u k)) (sioobe (str "begin " k ", end " n ", length " n)))
               (answer #(.substring s k))) [s k])
        (doseq [e (range -1 (+ n 2))]
          (is (= (if (<= 0 k e n) (text (subvec u k e)) (sioobe (str "begin " k ", end " e ", length " n)))
                 (answer #(.substring s k e))) [s k e])))
      (let [in (fn [drop? us] (vec (drop-while drop? us))) back (fn [f us] (vec (reverse (f (vec (reverse us))))))
            ws #(Character/isWhitespace (char %))]
        (is (= (text (back #(in (fn [c] (<= c 32)) %) (in (fn [c] (<= c 32)) u))) (.trim s)) s)
        (is (= (text (back #(in ws %) (in ws u))) (.strip s)) s)
        (is (= (text (in ws u)) (.stripLeading s)) s)
        (is (= (every? ws u) (.isBlank s)) s)
        (is (= (text (back #(in ws %) u)) (.stripTrailing s)) s)))))

(deftest two-texts
  (doseq [s texts x texts]
    (let [u (units s) n (units x) m (count u)]
      (is (= (index-of u n 0) (.indexOf s x)) [s x])
      (is (= (last-index-of u n m) (.lastIndexOf s x)) [s x])
      (doseq [from [-1 0 1 2 m (+ m 1)]]
        (is (= (index-of u n from) (.indexOf s x from)) [s x from])
        (is (= (last-index-of u n from) (.lastIndexOf s x from)) [s x from])
        (is (= (at? u n from) (.startsWith s x from)) [s x from]))
      (is (= (at? u n 0) (.startsWith s x)) [s x])
      (is (= (at? u n (- m (count n))) (.endsWith s x)) [s x])
      (is (= (>= (index-of u n 0) 0) (.contains s x)) [s x])
      (is (= (compare-of u n identity) (.compareTo s x)) [s x])
      ;; the JDK folds a surrogate pair as one character; these methods fold each unit, before the ASCII arms and after
      (when-not (some #(<= 55296 % 57343) (concat u n))
        (is (= (compare-of u n fold) (.compareToIgnoreCase s x)) [s x]))
      (is (= (and (= m (count n)) (zero? (compare-of u n fold))) (.equalsIgnoreCase s x)) [s x]))))

(deftest a-character-number
  (doseq [s texts c [0 32 97 98 122 127 128 233 128512]]
    (let [u (units s) n (units (String. (Character/toChars c)))]
      (is (= (index-of u n 0) (.indexOf s (int c))) [s c])
      (is (= (index-of u n 1) (.indexOf s (int c) 1)) [s c])
      (is (= (last-index-of u n (count u)) (.lastIndexOf s (int c))) [s c]))))

(deftest cases
  (is (= ["" "A" "ABCABC" "É" "SS" "AÉB" "STRASSE" "A😀B" "ÀÉ"] (map #(.toUpperCase %) ["" "a" "abcABC" "é" "ß" "aéb" "straße" "a😀b" "ÀÉ"])))
  (is (= ["" "a" "abcabc" "é" "aéb" "a😀b" "àé"] (map #(.toLowerCase %) ["" "A" "abcABC" "É" "AÉB" "A😀B" "ÀÉ"]))))
