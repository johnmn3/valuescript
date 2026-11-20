(defn f6-descriptor-u [rf hint]
  ;; HINTS (2026-11-14): the two-var descriptor for a user-combiner site (analyzer.vs
  ;; f6-route-u): f6-identity-wrap checks BOTH vars the emission reads by name — the
  ;; step rf and the combiner the hint names — so a redefinition of either after this
  ;; unit loads runs the site as written, S1's C-9 discipline over both roles.
  {:step rf :combiner hint})
