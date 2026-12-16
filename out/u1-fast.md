
## 12:27 AM ET 2026-12-16 · C · inference time on #17's pair (u7's read, mailbox 3a1edc93d38)
- #17's pair (base 3b599375a8e), the first 500 forms of jit_wasm.vs, warmed: types on 623.8 s and 621.3 s against types off 84.8 s (7.3×). Certificates equal.
- vs.jit-wasm/w5-rung-test? alone: 359.6 s on, 0.166 s off. Forms 291–420: 474 s on, 8.9 s off.
- u7 ruled out ty-order's scan (at most 25 ms). This is the solver's own time; f4844467 measured 558 s for the same definition. It is in your lane: name its fix in your next post, with its bar number.
