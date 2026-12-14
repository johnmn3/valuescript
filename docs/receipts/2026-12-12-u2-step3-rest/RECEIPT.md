# U2 step 3's rest · the Double door and the k-carry (2026-12-12, ET)

84577e2555 THE DOUBLE DOOR ("each carry takes its own typing"): an accumulator whose rung copy types it a Double carries raw
in a third T1 local (f64, numbox+off+2), under -7051 inside the rung copy. The door: a Long feed (the long test) read as its
long and f64.convert_i64_s, a Double feed (w5-emit-dbl-test, new: a FLOAT64 box in the slab that is not LONG-marked) read
at offset 16, anything else the row over the boxed carry and the feed, its answer in the bail local, 0.0 in its place; then
f64.add / f64.sub. Twins: d-dbl-test, d-t1-door-d. Test: test/xfail/type-system/u2/u2_double_door_test.vs (TS-U2.3).

95b4ea108a THE K-CARRY ("w5-t1-plan admits k carries", §3.1 item 4), k at most 2: each accumulator its own three T1 locals
(numbox+off+3j …), the second's slot and Double flag under -7052 / -7053, w5-t1-plan-env picks the first long/Double choice
that types every accumulator at its carry and every other binding as the boxed copy does. A feed reads no other carry
(w5-t1-tail-ok? per slot). The recur leaves on either bail value; the bail block's exit boxes each carry that did not bail.
Two carries only in a frame with no hold imports ("hold k" in VS_RUNG=why): the bail boxes values it does not hold.
Twins: d-t1-door (by carry), d-emit-t1-loop, d-emit-recur. Test: u2_k_carry_test.vs (TS-U2.3).

Every rung frame now declares six T1 locals (was two); §3.1's RECORDS-CHANGED lists the forms. Checks: docs/receipts/2026-12-12-u2-ce3/.
Not in it: feeds other than + / - and the bare (unchecked) long op of §3.1 item 4.
