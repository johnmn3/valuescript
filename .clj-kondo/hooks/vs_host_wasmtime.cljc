(ns hooks.vs-host-wasmtime
    (:require [clj-kondo.hooks-api :as api]))

(defn defc
      "Teach clj-kondo vs.host.wasmtime/defc:
     (defc name ret-type & arg-layouts)
   defines a var `name` holding a C function whose arity is the
   count of the arg-layout forms (the return type and layouts are
   FFM layout values, not bindings). Rewrite to
   (def name (fn [_arg0 ...] (throw ...))) so the var registers,
   call sites arity-check, and the return type stays unknown (a
   literal body would poison every caller's type analysis)."
      [{:keys [node]}]
      (let [[_ name-node & signature] (:children node)
            params (mapv (fn [i] (api/token-node (symbol (str "_arg" i))))
                         (range (max 0 (- (count signature) 1))))
            new-node (api/list-node
                      [(api/token-node 'def)
                       name-node
                       (api/list-node
                        [(api/token-node 'fn)
                         (api/vector-node params)
                         (api/list-node [(api/token-node 'throw)
                                         (api/list-node [(api/token-node 'ex-info)
                                                         (api/string-node "")
                                                         (api/map-node [])])])])])]
           {:node new-node}))
