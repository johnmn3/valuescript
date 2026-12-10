(ns veil.app.git
  "Git integration helpers for the Veil editor.

   Parses output from `git status --porcelain`, `git log --oneline`,
   and `git diff` into structured data.

   Phase 29 of the Veil code editor." {:vs/lang true})

;; ── Status parsing ──────────────────────────────────────────────

(defn parse-status-line
  "Parse a single line of `git status --porcelain` output.
   ' M src/main.vs' => {:file 'src/main.vs' :status 'M'}
   '?? new-file.txt' => {:file 'new-file.txt' :status '??'}
   'A  staged.vs'   => {:file 'staged.vs' :status 'A'}
   'D  deleted.vs'  => {:file 'deleted.vs' :status 'D'}"
  [line]
  (when (and line (>= (.-length line) 4))
    (let [xy (.slice line 0 2)
          file (str/trim (.slice line 3))
          ;; Determine the effective status:
          ;; First char = index (staged), second char = working tree
          ;; '??' = untracked, ' M' = modified (unstaged), 'M ' = staged modified
          ;; 'A ' = staged added, 'D ' = staged deleted, ' D' = deleted (unstaged)
          status (cond
                   (= xy "??") "??"
                   (= (.slice xy 1 2) "M") "M"
                   (= (.slice xy 0 1) "M") "M"
                   (= (.slice xy 0 1) "A") "A"
                   (= (.slice xy 1 2) "D") "D"
                   (= (.slice xy 0 1) "D") "D"
                   (= (.slice xy 0 1) "R") "R"
                   :else (str/trim xy))]
      {:file file
       :status status})))

(defn parse-status
  "Parse the full output of `git status --porcelain`.
   Returns a vector of {:file :status} maps."
  [output]
  (if (or (nil? output) (= "" (str/trim output)))
    []
    (let [lines (str/split-lines output)]
      (filterv some? (mapv parse-status-line lines)))))

;; ── Log parsing ─────────────────────────────────────────────────

(defn parse-log-line
  "Parse a single line of `git log --oneline` output.
   'abc1234 Fix bug' => {:hash 'abc1234' :message 'Fix bug'}"
  [line]
  (when (and line (> (.-length line) 0))
    (let [trimmed (str/trim line)
          space-idx (__vs-rt-str-find trimmed " " 0)]
      (if space-idx
        {:hash (.slice trimmed 0 space-idx)
         :message (.slice trimmed (inc space-idx))}
        {:hash trimmed
         :message ""}))))

(defn parse-log
  "Parse the full output of `git log --oneline -N`.
   Returns a vector of {:hash :message} maps."
  [output]
  (if (or (nil? output) (= "" (str/trim output)))
    []
    (let [lines (str/split-lines output)]
      (filterv some? (mapv parse-log-line lines)))))

;; ── Status lookup ───────────────────────────────────────────────

(defn file-status
  "Look up the git status for a given file path.
   Returns the status string ('M', '??', 'A', 'D') or nil."
  [status-list file-path]
  (loop [i 0]
    (if (>= i (count status-list))
      nil
      (let [entry (nth status-list i)]
        (if (= file-path (:file entry))
          (:status entry)
          (recur (inc i)))))))

(defn status-label
  "Convert a git status code to a display label.
   'M' => 'M', '??' => 'U', 'A' => 'A', 'D' => 'D'"
  [status]
  (case status
    "M"  "M"
    "??" "U"
    "A"  "A"
    "D"  "D"
    "R"  "R"
    nil))
