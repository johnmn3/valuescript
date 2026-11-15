# vs-term demo transcript

Recorded by `python3 vs/term/test/pty_test.py --transcript` (2026-10-03): the demo (vs/term/demo/repl.vs) under the
wasmtime host (vs/term/hosts/wasmtime/vs-term) on a real pty, 18 x 72. Each block is the screen the VT100
model shows after the keys; `█` marks the cursor.

**start**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> █
```

**type `(map inc [1 2 3])`**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map inc [1 2 3])█
```

**C-a, M-f M-f (two words right), M-Backspace (kill `inc`), type `#(* % 10)`**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10)█[1 2 3])
```

**C-e, Enter — accepted (the demo echoes the input)**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> █
```

**type `(defn sq [x]` then Enter — the form is open, so Enter inserts a newline**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  .. █
```

**type `  (* x x))` then Enter — complete, accepted**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> █
```

**type `(redu` then Tab — completion extends to the common prefix**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc█
```

**Tab Tab — the candidates are listed**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduc█
```

**type `e + [1 2])` — then C-c: the line is cancelled, the session continues**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> █
```

**Up — history recall (the cancelled line is not in it)**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> (defn sq [x]
  ..   (* x x))█
```

**Up — inside a multi-line input, Up moves between its lines first**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> (defn sq [█]
  ..   (* x x))
```

**C-p — always the history: the older entry**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> (map #(* % 10) [1 2 3])█
```

**C-e, C-u (kill the line), type `:size`, Enter**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> :size
18 rows x 72 columns
vs=> █
```

**the terminal is resized to 30 x 100 (SIGWINCH -> ESC [ 8 ; 30 ; 100 t in-band), `:size`**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> :size
18 rows x 72 columns
vs=> :size
30 rows x 100 columns
vs=> █
```

**C-d on the empty line — end of input**

```
VS terminal layer demo — :help for keys, C-d to leave
vs=> (map #(* % 10) [1 2 3])
echo: "(map #(* % 10) [1 2 3])"
vs=> (defn sq [x]
  ..   (* x x))
echo: "(defn sq [x]\n  (* x x))"
vs=> (reduc
reduce      reductions
vs=> (reduce + [1 2])^C
vs=> :size
18 rows x 72 columns
vs=> :size
30 rows x 100 columns
vs=>
bye
█
```

exit code: 0
