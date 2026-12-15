(ns veil.keymap-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.keymap :as km]))

(deftest key-parsing
  (let [k1 (km/keymap [{:key "a" :run identity}])
        [h1 _] (km/dispatch-key nil {:key "a"} [k1])]
    (is h1 "T-9-01: simple key"))
  (let [k2 (km/keymap [{:key "Mod-z" :run identity}])
        [h2 _] (km/dispatch-key nil {:key "z" :ctrl true} [k2])]
    (is h2 "T-9-02: Mod-z"))
  (let [k3 (km/keymap [{:key "Shift-a" :run identity}])
        [h3 _] (km/dispatch-key nil {:key "a" :shift true} [k3])
        [n3 _] (km/dispatch-key nil {:key "a"} [k3])]
    (is h3 "T-9-03: Shift matches")
    (is (not n3) "T-9-03: plain rejected"))
  (let [k4 (km/keymap [{:key "Mod-Shift-z" :run identity}])
        [h4 _] (km/dispatch-key nil {:key "z" :ctrl true :shift true} [k4])]
    (is h4 "T-9-04: Mod-Shift")))

(deftest dispatch-logic
  (let [c (atom 0)
        km (km/keymap [{:key "x" :run (fn [v] (swap! c inc) v)}])
        [h _] (km/dispatch-key nil {:key "x"} [km])]
    (is h "T-9-05: runs command")
    (is (= 1 @c)))
  (let [km (km/keymap [{:key "Mod-z" :run identity}])
        [h _] (km/dispatch-key nil {:key "a"} [km])]
    (is (not h) "T-9-06: unmatched"))
  (let [km (km/keymap [{:key "Mod-s" :run identity}])
        [h _] (km/dispatch-key nil {:key "S" :ctrl true} [km])]
    (is h "T-9-09: case insensitive"))
  (let [km (km/keymap [])
        [h _] (km/dispatch-key nil {:key "a"} [km])]
    (is (not h) "T-9-12: empty keymap"))
  (let [k1 (km/keymap [{:key "a" :run identity}])
        k2 (km/keymap [{:key "b" :run identity}])
        [h1 _] (km/dispatch-key nil {:key "a"} [k1 k2])
        [h2 _] (km/dispatch-key nil {:key "b"} [k1 k2])]
    (is h1 "T-9-08: multi-keymap a")
    (is h2 "T-9-08: multi-keymap b")))
