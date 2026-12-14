# U2 step 5 · the typed call site; the protocol-call arm read and dropped (2026-12-12, ET)

Ruling: out/u2.md 12:15 AM ET: write §2.2 (d)'s protocol-call arm behind its red test; if it doesn't hold, drop it in
a commit with its receipt.

Written (unbuilt): jit_wasm.vs w5-typed-arg-name, w5-typed-sig (§2.2 (d)'s name): [k sig] when a direct call's callee
has typed instances (w5-typed-sigs, step 4) and every argument matches instance k, else nil.

Not written:
- w5-emit-typed-call: it calls u.t<k>, and neither THE LINK's u.t<k> member nor the instance frames exist (step 4's
  receipt). No site may call one until they do.
- THE PROTOCOL-CALL ARM, dropped. §2.2 (d) marked it NOT VERIFIED ("how a deftype's inline method is compiled, as a
  named defn per method or not. Step 5 reads it first"). Read: macros.vs expand-extend-type-leg* (2554-2595), which
  vs-deftype's inline impls go through (expand-deftype-leg-k*, :vs-inline): each method is an anonymous (fn ...) put in
  the protocol's map (swap! P ...) and its method table (vs.core/prog-h-ptab-put! P "m" k i). There is no named defn per
  method, so there is no impl to call directly or to give a typed entry. The arm needs a named def per inline method
  first (a macros.vs change, outside unit 2's change list); C's call.

Red test: test/xfail/type-system/u2/u2_protocol_call_test.vs (TS-U2.11): the answers a statically bound impl must keep
(own impl, two structs with one method, an extend-type after the deftype, a redefined deftype's newest impl). The dev
image run: see docs/receipts/2026-12-12-u2-ce/.
