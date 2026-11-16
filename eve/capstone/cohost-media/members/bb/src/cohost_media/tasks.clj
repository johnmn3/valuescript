(ns cohost-media.tasks
  "The babashka member's jobs: the index (cohost-media.work/index!), and the duplicate grouping when it is the coordinator
   (a run with no JVM).

   It joins the disk domain directly, like every other member (John's order, 2026-11-15): babashka is an equal
   writer since the Nov 6 fix (the jvm-nio-lock region plus the ROOT_HOLD/ROOT_INFLIGHT hold protocol in eve.atom),
   so it opens the domain's atoms itself and writes under the hold. It no longer joins over the network rung."
  (:require [eve.thread :as t]
            [cohost-media.work :as work]))

(def caps #{:index})
(def pools {:index 1})
;; no :open — cohost-media.member opens the disk domain directly (domain/open-atoms); default lease/poll
(def options {})

(defn attempt [f] (try [true (f)] (catch Throwable e [false e])))
(defn exit! [code] (System/exit code))
(defn init! [_ctx] nil)

(t/deftask index [job] (work/index! job))
(t/deftask group [job] (work/group! job))
