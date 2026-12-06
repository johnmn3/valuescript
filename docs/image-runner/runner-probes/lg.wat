(module (tag $t (param i32)) (func (export "_start") (block (try_table (catch_all 0) (throw $t (i32.const 1))))))
