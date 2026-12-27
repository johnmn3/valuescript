(ns worker-constants
  "A worker reads the program's own constants: its def names, its strings, its keywords. A link sets them in `_start`'s
   relocation chunks (`_start.r<k>`, boot.vs $lk_rchunk) and a worker copies them from the main thread's globals. The copy
   is chosen in two places, so run this both ways: this suite's row takes toolchain/wasm-threads/transform.py's
   image_globals; `bin/vs run toolchain/wasm-threads/tests/progs/worker_constants.vs` takes the linker's $lk_mesh_image.
   Both print `constants= true`. `vs test` runs one thread and cannot see this.")
(def st [10 20 30])
(def named (mapv (fn [i] (str "S" i)) (range 4)))
(defn pick [i] (nth named i))
(defn label [i] (str "worker constant " i))
(defn tally [rows] (reduce (fn [m [k v]] (assoc m k (+ v (get m k 0)))) {} rows))
(println "constants="
         (and (= [10 20] (vec (pmap (fn [i] (nth st i)) [0 1])))
              (= ["S1" "S2"] (vec (pmap pick [1 2])))
              (= ["worker constant 1" "worker constant 2"] (vec (pmap label [1 2])))
              (= [:worker-constants/a "b"] (deref (future [:worker-constants/a "b"])))
              (= [{"a" 3} {"b" 7}] (vec (pmap tally [[["a" 1] ["a" 2]] [["b" 3] ["b" 4]]])))))
