;; open_session.vs — a compile session begun before all it is to do is known (ns vs.main.open-session). A first launch
;; reads the program's sources for a good while before it knows what the session compiles; that the session installs VS's own
;; core first is known from the start, for every program. So the session is started at once with that one request, and is
;; given the rest when the front has it.
;; What it is given is, byte for byte, the one stream it would have been given whole (vs.toolchain.session run-requests):
;; `finish!` sends what the stream holds past what was sent, and answers nil when what was sent is not its beginning, or
;; the session took none of it. The caller then runs the stream whole, in a session of its own.
;; The process is behind `io`, a map of functions, so the rules here run without one (test/vs/open_session_test.vs):
;;   :open!  [argv out err] a handle; the child's stdin is a pipe, its stdout and stderr the files out and err
;;   :write! [handle text]  written to its stdin in full
;;   :end!   [handle]       its stdin closed and the child waited for: {:exit n :signal n-or-nil}
;;   :kill!  [handle]       the child stopped and waited for
;;   :text   [path]         a file's text, or nil      :gone! [path] a file removed
;; Its stdout is a file and no pipe: a session's rows are not read while the front works, and a full pipe would stop it.

(ns vs.main.open-session
  "A compile session begun with its first requests, before the rest are known."
  (:require [clojure.string :as str]))

(defn open!
  "a session begun with the requests `first-part`, its rows and its stderr kept in out and err -> the session, or nil when
   it could not be started or given them"
  [io argv out err first-part]
  (let [h (try ((:open! io) argv out err) (catch :default _ nil))
        s {:io io :h h :out out :err err :sent first-part}]
    (when h
      (if (try ((:write! io) h first-part) true (catch :default _ false))
        s
        (do (try ((:kill! io) h) (catch :default _ nil)) ((:gone! io) out) ((:gone! io) err) nil)))))

(defn drop!
  "the session is not needed: stopped, its files removed -> nil"
  [{:keys [io h out err]}]
  (try ((:kill! io) h) (catch :default _ nil))
  ((:gone! io) out)
  ((:gone! io) err)
  nil)

(defn- answered? "do the rows t hold an answer to the first request" [t]
  (some (fn [l] (or (str/starts-with? l "I 1 ") (str/starts-with? l "E 1 ") (str/starts-with? l "D 1 "))) (str/split-lines t)))

(defn finish!
  "the session s given all of `stream` it has not been given, and waited for -> {:exit :signal :out :err}; nil when what
   it was given is not the stream's beginning, or it answered nothing (s is dropped)"
  [{:keys [io h out err sent] :as s} stream]
  (if-not (str/starts-with? stream sent)
    (drop! s)
    ;; a session that ended early takes no more: its rows say why, or say nothing and the stream is run whole
    (let [_ (try ((:write! io) h (.slice stream (.-length sent) (.-length stream))) (catch :default _ nil))
          end (try ((:end! io) h) (catch :default _ nil))
          rows (or ((:text io) out) "")]
      (if (and end (answered? rows))
        (let [r (assoc end :out rows :err (or ((:text io) err) ""))]
          ((:gone! io) out)
          ((:gone! io) err)
          r)
        (drop! s)))))
