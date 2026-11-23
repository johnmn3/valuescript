# ValueScript Language Benchmarks

Results from the [bddicken/languages](https://github.com/bddicken/languages) benchmark suite.

**Environment:** Linux x86_64, Node v24.14.1

## Fibonacci — fib(37) naive recursive

| Language        | Mean (ms) | Runs/10s | vs ValueScript |
| --------------- | --------: | -------: | -------------: |
| **ValueScript** |   **260** |   **39** |      **1.00x** |
| Ruby 3.3        |     2,153 |        5 |           8.3x |
| Python 3.12     |     2,531 |        4 |           9.7x |
| Babashka        |    12,570 |        1 |          48.3x |

ValueScript is **~10x faster than Python** and **~8x faster than Ruby** on
pure recursive function calls. The `defn` self-recursion fix (Phase 6)
generates a named function expression, eliminating Proxy-based namespace
lookups on every recursive call.

## Loops — 10k x 10k array mutation

| Language        | Mean (ms) | Runs/60s | vs ValueScript |
| --------------- | --------: | -------: | -------------: |
| **ValueScript** |   **262** |  **230** |      **1.00x** |
| Python 3.12     |     5,031 |       12 |          19.2x |
| Ruby 3.3        |     5,586 |       11 |          21.3x |
| Babashka        |     8,328 |        8 |          31.8x |

ValueScript is **~19x faster than Python** and **~32x faster than Babashka**
on tight numeric loops with typed array mutation. The `HeapInt32Array`
escape hatch (Phase 5) bypasses slab Proxy wrapping, enabling V8 to
JIT-compile array access to native machine instructions.

## Levenshtein — 71-word pairwise edit distance

| Language        | Mean (ms) | Runs/30s | vs ValueScript |
| --------------- | --------: | -------: | -------------: |
| **ValueScript** |   **668** |   **45** |      **1.00x** |
| Ruby 3.3        |     5,881 |        6 |           8.8x |
| Python 3.12     |    11,024 |        3 |          16.5x |
| Babashka        |    44,910 |        1 |          67.2x |

ValueScript is **~9x faster than Ruby** and **~67x faster than Babashka**.
The combination of `.charAt` for string access (Phase 7), `HeapInt32Array`
for the DP matrix (Phase 5), and loop codegen optimizations (Phases 1-4)
makes this the most dramatic improvement.

## Hello World — startup time

| Language        | Mean (ms) |
| --------------- | --------: |
| **ValueScript** |  **~580** |

Startup includes Node.js boot + ValueScript reader/compiler initialization.

## Optimization History

| Phase | Change                                          | Impact                 |
| ----- | ----------------------------------------------- | ---------------------- |
| 1     | Recur temp vars (no array alloc)                | 1.5-2x on loops        |
| 2+3   | Statement-mode IIFE elimination + let hoisting  | 2-3x on nested loops   |
| 4     | double-array → Float64Array                     | 1.3x on matmul         |
| 5     | Slab typed arrays return native view (no Proxy) | **250x on loops**      |
| 6     | defn self-recursion fix                         | **20x on fibonacci**   |
| 7     | .charAt for string access                       | **~2x on levenshtein** |

## How to reproduce

```bash
cd valuescript
npm link
git clone https://github.com/bddicken/languages.git /tmp/languages
bash bench/languages/setup.sh /tmp/languages
bash bench/languages/compare.sh /tmp/languages
```
