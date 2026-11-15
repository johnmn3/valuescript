# Scope atoms — superseded

**Superseded on 2026-10-20 by [`atom-domains.md`](atom-domains.md)**, which is written against the atom-domain spike's
results (`vs/spike/atom-domain/`). This page's first sketch copied a scope's result out at its end and copied foreign
values in at every store between atoms (its "P3"). The operator's design of the same afternoon puts the whole runtime in
ONE atom domain whose atoms share references with no copy, and makes promotion an adoption of the reference. So the
copy primitive is withdrawn, except across domains, where a value is refused rather than copied. The rest of the
earlier mapping, strategy by strategy and failure by failure, is carried, re-measured, into `atom-domains.md` §§1–3.
The text that stood here is in git history, at commit `00d57d8a`.
