;; open_session.vs — a compile session begun before all it is to do is known (ns vs.main.open-session). A first launch
;; reads the program's sources for a good while before it knows what the session compiles; that the session installs VS's own
;; core first is known from the start, for every program. So the session is started at once with that one request, and is
;; given the rest when the front has it.
;; What it is given is, byte for byte, the one stream it would have been given whole (vs.toolchain.session run-requests):
;; `finish!` sends what the stream holds past what was sent, and answers nil when what was sent is not its beginning, or
;; the session took none of it. The caller then runs the stream whole, in a session of its own.
;; The process is behind `io`, a map of functions, so the rules here run without one (test/vs/open_session_test.vs):
;;   :open!  [argv out]     a handle; the child's stdin and stderr are pipes, its stdout the file out
;;   :write! [handle text]  written to its stdin in full
;;   :end!   [handle]       its stdin closed and the child waited for: {:exit n :signal n-or-nil}
;;   :kill!  [handle]       the child stopped and waited for
;;   :said   [handle]       what the child wrote to its stderr so far
;;   :text   [path]         a file's text, or nil      :gone! [path] a file removed
;;   :ended? [handle ms]    has the child ended, waiting up to ms for it (true once it has, however often it is asked)
;;   :there? [path]         is there a file with something in it
;; Its stdout is a file and no pipe: a session's rows are not read while the front works, and a full pipe would stop it.
;;
;; `through!` takes a session through its requests a part at a time (vs.toolchain.session part-requests): the front does its
;; own work on a part while the session is at the next. Both must go on: so the session has the requests of the parts after
;; the one it is at, but never more than its stdin holds unread, or the front would stand still in the write, and no more
;; than a few parts, which is all it goes on with when the launch is killed.

(ns vs.main.open-session
  "A compile session begun with its first requests, before the rest are known."
  (:require [clojure.string :as str]))

(defn open!
  "a session begun with the requests `first-part`, its rows kept in out -> the session, or nil when it could not be started or
   given them"
  [io argv out first-part]
  (let [h (try ((:open! io) argv out) (catch :default _ nil))
        s {:io io :h h :out out :sent first-part}]
    (when h
      (if (try ((:write! io) h first-part) true (catch :default _ false))
        s
        (do (try ((:kill! io) h) (catch :default _ nil)) ((:gone! io) out) nil)))))

(defn drop!
  "the session is not needed: stopped, its file removed -> nil"
  [{:keys [io h out]}]
  (try ((:kill! io) h) (catch :default _ nil))
  ((:gone! io) out)
  nil)

(defn- answered? "do the rows t hold an answer to the first request" [t]
  (some (fn [l] (or (str/starts-with? l "I 1 ") (str/starts-with? l "E 1 ") (str/starts-with? l "D 1 "))) (str/split-lines t)))

(defn finish!
  "the session s given all of `stream` it has not been given, and waited for -> {:exit :signal :out :err}; nil when what
   it was given is not the stream's beginning, or it answered nothing (s is dropped)"
  [{:keys [io h out sent] :as s} stream]
  (if-not (str/starts-with? stream sent)
    (drop! s)
    ;; a session that ended early takes no more: its rows say why, or say nothing and the stream is run whole
    (let [_ (try ((:write! io) h (.slice stream (.-length sent) (.-length stream))) (catch :default _ nil))
          end (try ((:end! io) h) (catch :default _ nil))
          rows (or ((:text io) out) "")]
      (if (and end (answered? rows))
        (do ((:gone! io) out) (assoc end :out rows :err ((:said io) h)))
        (drop! s)))))

(defn- room "the bytes of requests that may lie unread in a session's stdin: a pipe holds 65,536" [] 60000)
(defn- ahead "the parts a session may have been given and not answered" [] 4)

(defn- end-of
  "in the rows t, from at on: the place past the row that ends part id, done or refused, or nil while it is not written whole"
  [t id at]
  (let [row (fn [k] (let [d (str k " " id " ")]
                      (if (= d (.slice t at (min (.-length t) (+ at (.-length d))))) at (let [j (.indexOf t (str "\n" d) at)] (if (< j 0) j (inc j))))))
        d (row "D") i (if (< d 0) (row "E") d)
        e (if (< i 0) -1 (.indexOf t "\n" i))]
    (when (>= e 0) (inc e))))

(defn through!
  "the session s taken through parts ([{:text :part …} …], part-requests), the last of which has no :part and ends it: as
   soon as the session has handed a part out, (took part rows) does the caller's work on it, and answers nil to go on or
   what to stop with. file-of: a part's id -> the file the session writes last before it answers it. -> {:stop what took
   answered, :err} or {:exit :signal :err :rest the rows no part took, :missing the part it ended before answering, nil after
   the last}; nil, with took not called, when what s was given before is not the beginning of the first part, or it answered
   nothing"
  [{:keys [io h out sent] :as s} parts file-of took]
  (if-not (str/starts-with? (:text (first parts)) sent)
    (drop! s)
    (let [len (fn [p] (.-length (:text p)))
          give (fn [p from] (try (when (< from (len p)) ((:write! io) h (.slice (:text p) from (len p)))) true (catch :default _ false)))
          rows (fn [] (or ((:text io) out) ""))
          over (fn [read missing]
                 (let [end (try ((:end! io) h) (catch :default _ nil)) t (rows)]
                   (if (and (= read 0) (not (answered? t)))
                     (drop! s)
                     (do ((:gone! io) out) (assoc end :missing missing :rest (.slice t read (.-length t)) :err ((:said io) h))))))]
      ;; todo: parts it was not given; at: the parts it was given and has not answered, held: their bytes; read: the rows' end
      (loop [todo (seq parts) at [] held 0 read 0 alive? true]
        (let [p (first todo) from (if (= (count todo) (count parts)) (.-length sent) 0)]
          (cond
            ;; what it is given first is what it was begun with, and what lies unread is bounded after that
            (and p alive? (or (empty? at) (and (< (count at) (ahead)) (<= (+ held (len p)) (room)))))
            (let [ok (give p from)] (recur (next todo) (conj at p) (+ held (len p)) read ok))
            (and (seq at) (:part (first at)))
            (let [q (first at)
                  ;; the rows are read once its file is there, and every second or so without it: a part refused has none
                  z (loop [k 1]
                      (let [over? ((:ended? io) h (if ((:there? io) (file-of (:part q))) 1 20))
                            t (when (or over? (= 0 (rem k 50)) ((:there? io) (file-of (:part q)))) (rows))
                            e (when t (end-of t (:part q) read))]
                        (cond e [e (.slice t read e)] over? nil :else (recur (inc k)))))]
              (if (nil? z)
                (over read (:part q))
                (let [stop (try (took q (second z)) (catch :default e (drop! s) (throw e)))]
                  (if (some? stop)
                    (let [err ((:said io) h)] (drop! s) {:stop stop :err err})
                    (recur todo (vec (rest at)) (- held (len q)) (first z) alive?)))))
            ;; it has them all, or it took no more
            :else (over read (:part p))))))))
