(ns vs.thread.probe
  "vs.thread.probe — eve.thread.probe's task `who`, registered when this namespace loads: it answers its argument, the
   argument's square, and the runtime and rung that ran it — the receipt a check reads to see WHICH thread runtime ran a
   job (INSPECT-SIMULATOR-PLAN U4). A face: a program submits 'eve.thread.probe/who by name, and requires this
   namespace (never eve.thread.probe) so the task is registered in its heap."
  (:require [eve.thread.probe :as e]))

(def who e/who)
