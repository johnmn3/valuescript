(ns veil.app
  "Veil editor application — renders from shared atom state using Replicant.

   This is the main editor application, following the same pattern as
   valuescript.inspector.app. All view functions return hiccup. Nexus handles
   action dispatch and effects. The vs runtime compiles this and serves
   it to the browser via PeerServer."
  (:require [vs.replicant :as r]
            [vs.nexus :as nx]
            [veil.app.tabs :as tabs]
            [veil.app.highlight :as highlight]
            [veil.app.theme :as theme]
            [veil.app.bracket :as bracket]
            [veil.app.indent :as indent]
            [veil.app.palette :as palette]
            [veil.app.search :as fsearch]
            [veil.app.intelligence :as intel]
            [veil.app.markdown :as md]
            [veil.app.diff :as diff]
            [veil.app.ansi :as ansi]))

;; the defs the effects and the root view name before they are defined (Clojure refuses an unbound symbol at its form),
;; and get-cst-line-tokens, the host lookup a booting page binds in this namespace (src/veil/app/page.vs)
(declare nexus-config status-bar-view* tab-bar-view* editor-content-view* get-cst-line-tokens)

;; ── Nexus Actions (pure: state → effects) ──────────────────────

(def actions
  {"action/toggle-sidebar"
   (fn [state _]
     [["effect/swap-in" [":sidebar-open"] (not (get state ":sidebar-open"))]])

   "action/toggle-dir"
   (fn [state path]
     (let [expanded (or (get state ":sidebar-expanded") {})
           new-exp (assoc expanded path (not (get expanded path)))]
       [["effect/swap-in" [":sidebar-expanded"] new-exp]]))

   "action/open-file"
   (fn [state path]
     [["effect/open-file" path]])

   "action/cursor-move"
   (fn [state new-pos]
     [["effect/swap-in" [":cursor"] new-pos]])

   "action/insert-text"
   (fn [state {:keys [from to text]}]
     ;; ONE effect (one swap!, one render): three swap-ins here used to
     ;; re-render the whole app three times per keystroke.
     (let [doc (or (get state ":doc") "")
           new-doc (str (vs.core/byte-subs doc 0 from) text (vs.core/byte-subs doc to))
           new-cursor (+ from (vs.core/byte-count text))
           dirty (not= new-doc (get state ":original-doc"))]
       [["effect/merge-in" {":doc" new-doc ":cursor" new-cursor ":dirty" dirty}]]))

   "action/save"
   (fn [state _]
     [["effect/save-file"]])

   "action/set-activity-view"
   (fn [state view]
     ;; Extra refresh for SCM so the user sees fresh status without
     ;; having to click "refresh". Cheap — single GET to /api/git/*.
     (if (= view "scm")
       [["effect/swap-in" [":activity-view"] view]
        ["effect/refresh-git"]]
       [["effect/swap-in" [":activity-view"] view]]))

   "action/refresh-git"
   (fn [state _]
     [["effect/refresh-git"]
      ["effect/refresh-git-diff"]])

   "action/refresh-git-diff"
   (fn [state _]
     [["effect/refresh-git-diff"]])

   "action/toggle-panel"
   (fn [state _]
     [["effect/swap-in" [":panel-open"] (not (get state ":panel-open"))]])

   "action/set-panel-tab"
   (fn [state tab]
     [["effect/swap-in" [":panel-tab"] tab]])

   "action/switch-tab"
   (fn [state index]
     [["effect/switch-tab" index]])

   "action/close-tab"
   (fn [state index]
     [["effect/close-tab" index]])

   "action/next-tab"
   (fn [state _]
     [["effect/next-tab"]])

   "action/prev-tab"
   (fn [state _]
     [["effect/prev-tab"]])

   ;; ── Palette (Ctrl+Shift+P / Ctrl+P / Ctrl+G) ───────────────────
   "action/palette-open"
   (fn [state mode]
     ;; mode is one of :commands, :files, :goto (keyword-tagged string)
     [["effect/palette-open" mode]])

   "action/palette-close"
   (fn [state _]
     [["effect/swap-in" [":palette"] nil]])

   "action/palette-query"
   (fn [state query]
     [["effect/palette-query" query]])

   "action/palette-next"
   (fn [state _]
     [["effect/palette-step" 1]])

   "action/palette-prev"
   (fn [state _]
     [["effect/palette-step" -1]])

   "action/palette-accept"
   (fn [state _]
     [["effect/palette-accept"]])

   "action/palette-pick"
   (fn [state idx]
     [["effect/palette-pick" idx]])

   ;; no-op swallows the click on the palette box so the backdrop
   ;; :click handler (which closes the overlay) doesn't fire.
   "noop"
   (fn [state _] [])

   ;; ── Search (Ctrl+F) ─────────────────────────────────────────
   "action/search-open"
   (fn [state _]
     [["effect/search-open"]])
   "action/search-close"
   (fn [state _]
     [["effect/swap-in" [":search"] nil]])
   "action/search-query"
   (fn [state query]
     [["effect/search-query" query]])
   "action/search-next"
   (fn [state _]
     [["effect/search-step" 1]])
   "action/search-prev"
   (fn [state _]
     [["effect/search-step" -1]])
   "action/search-toggle-case"
   (fn [state _]
     [["effect/search-toggle" "case-sensitive"]])
   "action/search-toggle-regex"
   (fn [state _]
     [["effect/search-toggle" "regex"]])
   "action/search-toggle-word"
   (fn [state _]
     [["effect/search-toggle" "whole-word"]])
   "action/search-replace-input"
   (fn [state repl]
     [["effect/swap-in" [":search" :replace] repl]])
   "action/search-replace-one"
   (fn [state _]
     [["effect/search-replace-one"]])
   "action/search-replace-all"
   (fn [state _]
     [["effect/search-replace-all"]])

   ;; ── Code intelligence (Phase 27) ────────────────────────────
   "action/hover-show"
   (fn [state args]
     ;; args is [symbol x y] from JS
     (let [sym (nth args 0)
           x   (nth args 1)
           y   (nth args 2)]
       [["effect/swap-in" [":hover"]
         (if (nil? sym) nil
           {:symbol sym :doc (intel/lookup-symbol sym) :x x :y y})]]))

   "action/hover-hide"
   (fn [state _]
     [["effect/swap-in" [":hover"] nil]])

   "action/goto-definition"
   (fn [state symbol]
     [["effect/goto-definition" symbol]])

   "action/peek"
   (fn [state sym]
     [["effect/peek" sym]])

   "action/peek-close"
   (fn [state _]
     [["effect/swap-in" [":peek"] nil]])

   ;; ── Multi-cursor (Phase 34.2) ──────────────────────────────
   "action/cursor-add"
   (fn [state pos]
     ;; Add a secondary cursor at `pos` (doc offset). Dedups against
     ;; the primary and existing extras.
     [["effect/cursor-add" pos]])

   "action/cursor-clear"
   (fn [state _]
     [["effect/swap-in" [":cursors"] []]])

   ;; ── Rename (Phase 33.6) ────────────────────────────────────
   "action/rename-start"
   (fn [state old-name]
     (if (or (nil? old-name) (= "" old-name))
       []
       [["effect/swap-in" [":rename-prompt"]
         {:from old-name :input old-name}]]))

   "action/rename-input"
   (fn [state val]
     [["effect/swap-in" [":rename-prompt" :input] val]])

   "action/rename-cancel"
   (fn [state _]
     [["effect/swap-in" [":rename-prompt"] nil]])

   "action/rename-submit"
   (fn [state _]
     [["effect/rename-submit"]])

   ;; ── SCM (Phase 29) ──────────────────────────────────────────
   "action/scm-msg"
   (fn [state msg]
     [["effect/swap-in" [":git-commit-msg"] msg]])

   "action/scm-stage"
   (fn [state file]
     [["effect/scm-stage" file]])

   "action/scm-discard"
   (fn [state file]
     [["effect/scm-discard" file]])

   "action/scm-commit"
   (fn [state _]
     [["effect/scm-commit"]])

   "action/scm-diff"
   (fn [state file]
     [["effect/scm-diff" file]])

   "action/scm-diff-close"
   (fn [state _]
     [["effect/swap-in" [":diff-viewer"] nil]])

   ;; ── Branch ops (Phase 34.5) ────────────────────────────────
   "action/branches-open"
   (fn [state _]
     [["effect/branches-open"]])

   "action/checkout-branch"
   (fn [state name]
     [["effect/checkout-branch" name]])

   "action/git-pull"
   (fn [state _]
     [["effect/git-pull"]])

   "action/git-push"
   (fn [state _]
     [["effect/git-push"]])

   ;; ── Bottom panel (Phase 23) ─────────────────────────────────
   "action/panel-filter"
   (fn [state q]
     [["effect/swap-in" [":panel-filter"] q]])

   "action/panel-clear-output"
   (fn [state _]
     [["effect/swap-in" [":output"] []]])

   "action/problem-goto"
   (fn [state args]
     ;; args is [file line-number]
     (let [file (nth args 0)
           line (nth args 1)]
       (if (or (nil? file) (= "" file))
         []
         [["effect/open-file" file]
          ["effect/goto-line" line]])))

   "action/goto-line"
   (fn [state line]
     ;; line is nil when the minimap's delegated click lands on the container rather than a row.
     (when line
       [["effect/goto-line" line]]))

   "action/problems-focus"
   (fn [state _]
     ;; Open panel on the Problems tab.
     [["effect/swap-in" [":panel-open"] true]
      ["effect/swap-in" [":panel-tab"] "problems"]])

   ;; ── Terminal (Phase 28) ─────────────────────────────────────
   "action/terminal-open"
   (fn [state _]
     [["effect/swap-in" [":panel-open"] true]
      ["effect/swap-in" [":panel-tab"] "terminal"]
      ["effect/terminal-ensure"]])

   "action/terminal-signal"
   (fn [state ch]
     [["effect/terminal-signal" ch]])

   "action/terminal-toggle-raw"
   (fn [state _]
     [["effect/swap-in" [":terminal-raw"]
       (not (get state ":terminal-raw"))]])

   "action/terminal-send-raw"
   (fn [state bytes]
     [["effect/terminal-signal" bytes]])

   "action/terminal-resize"
   (fn [state dims]
     [["effect/terminal-resize" dims]])

   "action/terminal-input"
   (fn [state cmd]
     [["effect/swap-in" [":terminal-cmd"] cmd]])

   "action/terminal-run"
   (fn [state _]
     [["effect/terminal-run"]])

   "action/terminal-clear"
   (fn [state _]
     [["effect/swap-in" [":terminal-output"] ""]])

   "action/terminal-append"
   (fn [state text]
     ;; Called from boot.js EventSource handler; state-side only
     ;; because pure vs actions are easier to reason about than
     ;; directly swapping the atom from JS.
     [["effect/terminal-append" text]])

   "action/terminal-history"
   (fn [state dir]
     [["effect/terminal-history" dir]])

   "action/symbols-open"
   (fn [state _]
     [["effect/palette-open" "symbols"]])

   "action/toggle-preview"
   (fn [state _]
     [["effect/swap-in" [":preview-mode"]
       (not (get state ":preview-mode"))]])

   "action/toggle-outline"
   (fn [state _]
     [["effect/swap-in" [":outline-collapsed"]
       (not (get state ":outline-collapsed"))]])

   "action/toggle-timeline"
   (fn [state _]
     (let [was-collapsed (get state ":timeline-collapsed")]
       (if was-collapsed
         ;; Opening — refresh while we're at it.
         [["effect/swap-in" [":timeline-collapsed"] false]
          ["effect/timeline-refresh"]]
         [["effect/swap-in" [":timeline-collapsed"] true]])))

   "action/timeline-show"
   (fn [state hash]
     [["effect/timeline-show" hash]])

   "action/timeline-refresh"
   (fn [state _]
     [["effect/timeline-refresh"]])

   "action/timeline-load-more"
   (fn [state _]
     [["effect/timeline-load-more"]])

   ;; ── Breadcrumb segment dropdowns (Phase 34.7) ──────────────
   "action/bc-click"
   (fn [state args]
     ;; args = [kind prefix idx testid]
     (let [kind (nth args 0)
           prefix (nth args 1)]
       [["effect/bc-click" kind prefix]]))

   "action/bc-close"
   (fn [state _]
     [["effect/swap-in" [":bc-dropdown"] nil]])

   ;; ── Nav history (Phase 33.1) ───────────────────────────────
   "action/nav-back"
   (fn [state _]
     [["effect/nav-walk" -1]])
   "action/nav-forward"
   (fn [state _]
     [["effect/nav-walk" 1]])

   ;; ── File-tree context menu (Phase 33.3) ────────────────────
   "action/ft-context"
   (fn [state args]
     ;; args = [path x y]
     (let [path (nth args 0)
           x (nth args 1)
           y (nth args 2)]
       [["effect/swap-in" [":ft-menu"] {:path path :x x :y y}]]))

   "action/ft-context-close"
   (fn [state _]
     [["effect/swap-in" [":ft-menu"] nil]])

   "action/ft-new-file"
   (fn [state parent]
     [["effect/swap-in" [":ft-menu"] nil]
      ["effect/swap-in" [":ft-prompt"]
       {:kind "new-file" :parent parent :input ""}]])

   "action/ft-new-dir"
   (fn [state parent]
     [["effect/swap-in" [":ft-menu"] nil]
      ["effect/swap-in" [":ft-prompt"]
       {:kind "new-dir" :parent parent :input ""}]])

   "action/ft-rename-start"
   (fn [state path]
     [["effect/swap-in" [":ft-menu"] nil]
      ["effect/swap-in" [":ft-prompt"]
       {:kind "rename" :from path :input path}]])

   "action/ft-delete"
   (fn [state path]
     [["effect/swap-in" [":ft-menu"] nil]
      ["effect/ft-delete" path]])

   "action/ft-prompt-input"
   (fn [state val]
     [["effect/swap-in" [":ft-prompt" :input] val]])

   "action/ft-prompt-cancel"
   (fn [state _]
     [["effect/swap-in" [":ft-prompt"] nil]])

   "action/ft-prompt-submit"
   (fn [state _]
     [["effect/ft-prompt-submit"]])})

;; ── Command palette entries ────────────────────────────────────
;; An "item" has a :name (display), optional :keybinding / :category,
;; and an :action + :arg pair that the accept effect dispatches.

(def command-palette-items
  [{:id "toggle-sidebar" :name "View: Toggle Sidebar"
    :keybinding "Ctrl+B" :category "View"
    :action "action/toggle-sidebar" :arg nil}
   {:id "save-file" :name "File: Save"
    :keybinding "Ctrl+S" :category "File"
    :action "action/save" :arg nil}
   {:id "next-tab" :name "View: Next Tab"
    :keybinding "Ctrl+Tab" :category "View"
    :action "action/next-tab" :arg nil}
   {:id "prev-tab" :name "View: Previous Tab"
    :keybinding "Ctrl+Shift+Tab" :category "View"
    :action "action/prev-tab" :arg nil}
   {:id "close-tab" :name "File: Close Tab"
    :keybinding "Ctrl+W" :category "File"
    :action "action/close-tab" :arg 0}
   {:id "toggle-panel" :name "View: Toggle Bottom Panel"
    :keybinding nil :category "View"
    :action "action/toggle-panel" :arg nil}
   {:id "quick-open" :name "Go: Quick Open File"
    :keybinding "Ctrl+P" :category "Go"
    :action "action/palette-open" :arg "files"}
   {:id "git-checkout" :name "Git: Checkout Branch…"
    :keybinding nil :category "Git"
    :action "action/branches-open" :arg nil}
   {:id "git-pull" :name "Git: Pull"
    :keybinding nil :category "Git"
    :action "action/git-pull" :arg nil}
   {:id "git-push" :name "Git: Push"
    :keybinding nil :category "Git"
    :action "action/git-push" :arg nil}])

(defn- walk-file-tree
  "Flatten a file tree into a seq of {:file :name} entries suitable for
   the quick-open palette. Only files (not dirs) are returned."
  [tree]
  (loop [stack (vec tree) out []]
    (if (empty? stack)
      out
      (let [item (peek stack)
            rest (pop stack)]
        (if (= "dir" (:type item))
          (recur (into rest (or (:children item) [])) out)
          (recur rest
                 (conj out {:id (:path item)
                            :name (:path item)
                            :keybinding nil
                            :category "File"
                            :action "action/open-file"
                            :arg (:path item)})))))))

(defn file-palette-items [state]
  (walk-file-tree (or (get state ":file-tree") [])))

(def ^:private symbol-palette-cache (atom {}))

(defn symbol-palette-items
  "Scan the current :doc for (defn NAME … and (def NAME … forms and
   produce palette items that jump to their line on accept. Purely
   regex-based — good enough for Clojure/vs; JS files would need
   the JS tokenizer and are ignored for now.
   Memoized: scanning 15k lines on every render locks up the worker."
  [state]
  (let [doc (or (get state ":doc") "")
        dlen (vs.core/byte-count doc)
        ;; Cheap cache key: length + first/last 100 chars.
        cache-key (when (pos? dlen)
                    [dlen (vs.core/byte-subs doc 0 (min 100 dlen))
                     (vs.core/byte-subs doc (max 0 (- dlen 100)) dlen)])
        cached (when cache-key (get @symbol-palette-cache cache-key))]
    (if cached
      cached
      (let [lines (.split doc "\n")
            n (.-length lines)
            result (loop [i 0 out []]
                     (if (>= i n)
                       out
                       (let [ln (aget lines i)
                             trimmed (.trim ln)
                             defn? (.startsWith trimmed "(defn ")
                             def? (and (.startsWith trimmed "(def ") (not defn?))
                             kind (cond defn? "defn" def? "def" :else nil)]
                         (if (not kind)
                           (recur (inc i) out)
                           (let [prefix (vs.core/byte-count (str "(" kind " "))
                                 rest (vs.core/byte-subs trimmed prefix)
                                 sp (or (vs.core/byte-index-of rest " ") -1)
                                 name (if (< sp 0) rest (vs.core/byte-subs rest 0 sp))
                                 name (.trim name)]
                             (if (= "" name)
                               (recur (inc i) out)
                               (recur (inc i)
                                      (conj out {:id (str kind ":" name ":" i)
                                                 :name name
                                                 :keybinding (str "L" (inc i))
                                                 :category (if defn? "fn" "def")
                                                 :action "action/goto-line"
                                                 :arg (inc i)}))))))))]
        ;; Cache the result (bounded).
        (when cache-key
          (when (> (count @symbol-palette-cache) 5)
            (reset! symbol-palette-cache {}))
          (swap! symbol-palette-cache assoc cache-key result))
        result))))

;; ── Nexus Effects (impure: interact with peer, fetch, DOM) ─────

(def effects
  {"effect/swap-in"
   (fn [ctx store path value]
     (store (fn [s] (assoc-in s path value))))

   "effect/merge-in"
   (fn [ctx store kvs]
     ;; several top-level keys in ONE swap! (one render): action/insert-text
     ;; merges :doc/:cursor/:dirty this way instead of three swap-ins.
     (store (fn [s] (merge s kvs))))

   "effect/open-file"
   (fn [ctx store path]
     ;; Fetch file content from server, add as tab, switch to it
     (-> (js/fetch "/api/open"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body (js/JSON.stringify (clj->js {:path path}))}))
         (.then (fn [resp] (.json resp)))
         (.then (fn [result]
                  (when (.-ok result)
                    (store (fn [s]
                      (let [text (.-text result)
                            fpath (.-path result)
                            ;; Save current tab state before switching
                            cur-tabs (or (get s ":tabs") [])
                            cur-active (or (get s ":active-tab") 0)
                            cur-ts {:tabs cur-tabs :active cur-active}
                            ;; Save current doc/cursor/scroll into active tab
                            saved-ts (if (and (pos? (count cur-tabs))
                                              (get s ":file"))
                                       (tabs/update-active-tab cur-ts
                                         {:doc (get s ":doc")
                                          :cursor (or (get s ":cursor") 0)
                                          :scroll (or (get s ":scroll") 0)
                                          :dirty (get s ":dirty")
                                          :original-doc (get s ":original-doc")})
                                       cur-ts)
                            ;; Add new tab
                            new-ts (tabs/add-tab saved-ts fpath text)
                            new-tab (tabs/active-tab new-ts)
                            ;; Push previous (file,cursor) onto nav history
                            hist (or (get s ":history") [])
                            hist-idx (or (get s ":history-idx") (count hist))
                            truncated (subvec hist 0 (min hist-idx (count hist)))
                            prev-file (get s ":file")
                            new-hist (if prev-file
                                       (conj truncated
                                         {:file prev-file
                                          :cursor (or (get s ":cursor") 0)})
                                       truncated)]
                        (-> s
                            (assoc ":doc" (:doc new-tab))
                            (assoc ":original-doc" (:original-doc new-tab))
                            (assoc ":file" (:file new-tab))
                            (assoc ":cursor" (or (get s ":pending-nav-cursor")
                                                 (:cursor new-tab)))
                            (assoc ":scroll" (:scroll new-tab))
                            (assoc ":dirty" (:dirty new-tab))
                            (assoc ":tabs" (:tabs new-ts))
                            (assoc ":active-tab" (:active new-ts))
                            (assoc ":git-line-status" {})
                            ;; Preserve pre-open history when a
                            ;; nav-walk triggered this open (user
                            ;; already set :history-idx to the
                            ;; target slot); otherwise push a new
                            ;; history entry.
                            (assoc ":history"
                              (if (get s ":pending-nav-cursor")
                                hist new-hist))
                            (assoc ":history-idx"
                              (if (get s ":pending-nav-cursor")
                                (get s ":history-idx")
                                (count new-hist)))
                            (assoc ":pending-nav-cursor" nil))))))))
         (.then (fn [_]
                  (nx/dispatch nexus-config store nil
                               [["action/refresh-git-diff"]])))
         ;; Also refresh timeline if the section is currently open.
         (.then (fn [_]
                  (when (not (get (store) ":timeline-collapsed"))
                    (nx/dispatch nexus-config store nil
                                 [["action/timeline-refresh"]]))))))

   "effect/save-file"
   (fn [ctx store]
     (let [state (store)]  ;; deref
       (-> (js/fetch "/api/save"
             (clj->js {:method "POST"
                       :headers {"Content-Type" "application/json"}
                       :body (js/JSON.stringify
                               (clj->js {:path (get state ":file")
                                         :text (get state ":doc")}))}))
           (.then (fn [resp] (.json resp)))
           (.then (fn [result]
                    (when (.-ok result)
                      (store (fn [s]
                        (let [ts {:tabs (or (get s ":tabs") [])
                                  :active (or (get s ":active-tab") 0)}
                              new-ts (tabs/update-active-tab ts
                                       {:dirty false
                                        :original-doc (get s ":doc")
                                        :doc (get s ":doc")})]
                          (assoc s ":dirty" false
                                   ":original-doc" (get s ":doc")
                                   ":tabs" (:tabs new-ts)))))))))))

   "effect/switch-tab"
   (fn [ctx store index]
     (store (fn [s]
       (let [;; Save current tab state
             cur-tabs (or (get s ":tabs") [])
             cur-active (or (get s ":active-tab") 0)
             cur-ts {:tabs cur-tabs :active cur-active}
             saved-ts (if (and (pos? (count cur-tabs))
                               (get s ":file"))
                        (tabs/update-active-tab cur-ts
                          {:doc (get s ":doc")
                           :cursor (or (get s ":cursor") 0)
                           :scroll (or (get s ":scroll") 0)
                           :dirty (get s ":dirty")
                           :original-doc (get s ":original-doc")})
                        cur-ts)
             ;; Switch tab
             new-ts (tabs/switch-tab saved-ts index)
             new-tab (tabs/active-tab new-ts)]
         (if new-tab
           (assoc s
             ":doc" (:doc new-tab)
             ":original-doc" (:original-doc new-tab)
             ":file" (:file new-tab)
             ":cursor" (:cursor new-tab)
             ":scroll" (:scroll new-tab)
             ":dirty" (:dirty new-tab)
             ":tabs" (:tabs new-ts)
             ":active-tab" (:active new-ts))
           s)))))

   "effect/close-tab"
   (fn [ctx store index]
     (store (fn [s]
       (let [;; Save current tab state before closing
             cur-tabs (or (get s ":tabs") [])
             cur-active (or (get s ":active-tab") 0)
             cur-ts {:tabs cur-tabs :active cur-active}
             saved-ts (if (and (pos? (count cur-tabs))
                               (get s ":file"))
                        (tabs/update-active-tab cur-ts
                          {:doc (get s ":doc")
                           :cursor (or (get s ":cursor") 0)
                           :scroll (or (get s ":scroll") 0)
                           :dirty (get s ":dirty")
                           :original-doc (get s ":original-doc")})
                        cur-ts)
             ;; Close the tab
             new-ts (tabs/close-tab saved-ts index)
             new-tab (tabs/active-tab new-ts)]
         (if new-tab
           (assoc s
             ":doc" (:doc new-tab)
             ":original-doc" (:original-doc new-tab)
             ":file" (:file new-tab)
             ":cursor" (:cursor new-tab)
             ":scroll" (:scroll new-tab)
             ":dirty" (:dirty new-tab)
             ":tabs" (:tabs new-ts)
             ":active-tab" (:active new-ts))
           ;; No tabs left — clear editor state
           (assoc s
             ":doc" ""
             ":original-doc" ""
             ":file" nil
             ":cursor" 0
             ":scroll" 0
             ":dirty" false
             ":tabs" []
             ":active-tab" 0))))))

   "effect/next-tab"
   (fn [ctx store]
     (store (fn [s]
       (let [cur-tabs (or (get s ":tabs") [])
             cur-active (or (get s ":active-tab") 0)
             cur-ts {:tabs cur-tabs :active cur-active}
             saved-ts (if (and (pos? (count cur-tabs))
                               (get s ":file"))
                        (tabs/update-active-tab cur-ts
                          {:doc (get s ":doc")
                           :cursor (or (get s ":cursor") 0)
                           :scroll (or (get s ":scroll") 0)
                           :dirty (get s ":dirty")
                           :original-doc (get s ":original-doc")})
                        cur-ts)
             new-ts (tabs/next-tab saved-ts)
             new-tab (tabs/active-tab new-ts)]
         (if new-tab
           (assoc s
             ":doc" (:doc new-tab)
             ":original-doc" (:original-doc new-tab)
             ":file" (:file new-tab)
             ":cursor" (:cursor new-tab)
             ":scroll" (:scroll new-tab)
             ":dirty" (:dirty new-tab)
             ":tabs" (:tabs new-ts)
             ":active-tab" (:active new-ts))
           s)))))

   "effect/prev-tab"
   (fn [ctx store]
     (store (fn [s]
       (let [cur-tabs (or (get s ":tabs") [])
             cur-active (or (get s ":active-tab") 0)
             cur-ts {:tabs cur-tabs :active cur-active}
             saved-ts (if (and (pos? (count cur-tabs))
                               (get s ":file"))
                        (tabs/update-active-tab cur-ts
                          {:doc (get s ":doc")
                           :cursor (or (get s ":cursor") 0)
                           :scroll (or (get s ":scroll") 0)
                           :dirty (get s ":dirty")
                           :original-doc (get s ":original-doc")})
                        cur-ts)
             new-ts (tabs/prev-tab saved-ts)
             new-tab (tabs/active-tab new-ts)]
         (if new-tab
           (assoc s
             ":doc" (:doc new-tab)
             ":original-doc" (:original-doc new-tab)
             ":file" (:file new-tab)
             ":cursor" (:cursor new-tab)
             ":scroll" (:scroll new-tab)
             ":dirty" (:dirty new-tab)
             ":tabs" (:tabs new-ts)
             ":active-tab" (:active new-ts))
           s)))))

   ;; ── Palette effects ────────────────────────────────────────────
   ;; A command palette entry is {:id :name :keybinding :category :action :arg}
   ;; (:action / :arg let us dispatch a normal Nexus action when the user
   ;; picks an item.)
   "effect/palette-open"
   (fn [ctx store mode]
     (let [mode-kw (cond
                     (= mode "files")   :files
                     (= mode "goto")    :goto
                     (= mode "symbols") :symbols
                     :else              :commands)
           items (cond
                   (= mode-kw :commands) command-palette-items
                   (= mode-kw :files)    (file-palette-items (store))
                   (= mode-kw :symbols)  (symbol-palette-items (store))
                   :else [])]
       (store (fn [s]
                (assoc s ":palette"
                  {:open true :mode mode-kw :query "" :selected 0 :items items})))))

   "effect/palette-query"
   (fn [ctx store query]
     (store (fn [s]
              (let [p (get s ":palette")]
                (if (not p) s
                  (let [source (cond
                                 (= :files (:mode p))    (file-palette-items s)
                                 (= :symbols (:mode p))  (symbol-palette-items s)
                                 (= :branches (:mode p)) (or (get s ":branches-cache") [])
                                 (= :commands (:mode p)) command-palette-items
                                 :else [])
                        filtered (vec (palette/filter-commands source query))]
                    (assoc s ":palette"
                      (assoc p :query query :items filtered :selected 0))))))))

   "effect/palette-step"
   (fn [ctx store dir]
     (store (fn [s]
              (let [p (get s ":palette")]
                (if (not p) s
                  (let [items (:items p)
                        n (count items)]
                    (if (<= n 0) s
                      (let [cur (or (:selected p) 0)
                            nxt (mod (+ cur dir n) n)]
                        (assoc s ":palette" (assoc p :selected nxt)))))))))) ; selected wrap

   "effect/palette-accept"
   (fn [ctx store _]
     (let [s (store)
           p (get s ":palette")]
       (when p
         (let [items (:items p)
               idx (or (:selected p) 0)
               item (when (and (>= idx 0) (< idx (count items))) (nth items idx))]
           ;; Close palette first
           (store (fn [s] (assoc s ":palette" nil)))
           (when item
             (let [action (:action item)
                   arg (:arg item)]
               (when (and action js/window.__VS_DISPATCH)
                 (js/setTimeout
                   (fn [] (js/window.__VS_DISPATCH action arg))
                   0))))))))

   "effect/palette-pick"
   (fn [ctx store idx]
     (let [s (store)
           p (get s ":palette")]
       (when p
         (let [items (:items p)
               item (when (and (>= idx 0) (< idx (count items))) (nth items idx))]
           (store (fn [s] (assoc s ":palette" nil)))
           (when item
             (let [action (:action item)
                   arg (:arg item)]
               (when (and action js/window.__VS_DISPATCH)
                 (js/setTimeout
                   (fn [] (js/window.__VS_DISPATCH action arg))
                   0))))))))

   ;; ── Search effects ──────────────────────────────────────────
   "effect/search-open"
   (fn [ctx store _]
     (store (fn [s]
              (let [doc (or (get s ":doc") "")
                    cursor (or (get s ":cursor") 0)
                    existing (get s ":search")
                    query (or (:query existing) "")
                    opts {:case-sensitive (or (:case-sensitive existing) false)
                          :whole-word     (or (:whole-word existing) false)
                          :regex          (or (:regex existing) false)}
                    matches (vec (fsearch/find-matches doc query opts))
                    idx (if (empty? matches)
                          nil
                          (fsearch/match-nearest matches cursor))]
                (assoc s ":search"
                  {:open true
                   :query query
                   :replace (or (:replace existing) "")
                   :matches matches
                   :index idx
                   :case-sensitive (:case-sensitive opts)
                   :whole-word     (:whole-word opts)
                   :regex          (:regex opts)
                   :replace-mode (or (:replace-mode existing) false)})))))

   "effect/search-query"
   (fn [ctx store query]
     (store (fn [s]
              (let [p (get s ":search")]
                (if (not p) s
                  (let [doc (or (get s ":doc") "")
                        opts {:case-sensitive (or (:case-sensitive p) false)
                              :whole-word     (or (:whole-word p) false)
                              :regex          (or (:regex p) false)}
                        matches (vec (fsearch/find-matches doc query opts))
                        cursor (or (get s ":cursor") 0)
                        idx (if (empty? matches) nil
                                (fsearch/match-nearest matches cursor))
                        new-s (assoc s ":search"
                                (assoc p :query query :matches matches :index idx))]
                    ;; Move caret to the first match so the user sees it
                    (if idx
                      (assoc new-s ":cursor" (:from (nth matches idx)))
                      new-s)))))))

   "effect/search-step"
   (fn [ctx store dir]
     (store (fn [s]
              (let [p (get s ":search")]
                (if (not p) s
                  (let [matches (:matches p)
                        idx (fsearch/next-index matches (:index p) dir)]
                    (if (< idx 0) s
                      (let [m (nth matches idx)]
                        (-> s
                            (assoc ":search" (assoc p :index idx))
                            (assoc ":cursor" (:from m)))))))))))

   "effect/search-toggle"
   (fn [ctx store flag]
     (store (fn [s]
              (let [p (get s ":search")]
                (if (not p) s
                  (let [fk (cond
                             (= flag "case-sensitive") :case-sensitive
                             (= flag "whole-word")     :whole-word
                             (= flag "regex")          :regex
                             :else nil)]
                    (if (not fk) s
                      (let [new-flag (not (get p fk))
                            doc (or (get s ":doc") "")
                            new-p (assoc p fk new-flag)
                            opts {:case-sensitive (:case-sensitive new-p)
                                  :whole-word     (:whole-word new-p)
                                  :regex          (:regex new-p)}
                            matches (vec (fsearch/find-matches doc (:query new-p) opts))
                            idx (if (empty? matches) nil
                                    (fsearch/match-nearest matches
                                      (or (get s ":cursor") 0)))]
                        (assoc s ":search"
                          (assoc new-p :matches matches :index idx))))))))))

   "effect/search-replace-one"
   (fn [ctx store _]
     (store (fn [s]
              (let [p (get s ":search")]
                (if (or (not p) (nil? (:index p))) s
                  (let [doc (or (get s ":doc") "")
                        opts {:case-sensitive (or (:case-sensitive p) false)
                              :whole-word     (or (:whole-word p) false)
                              :regex          (or (:regex p) false)}
                        r (fsearch/replace-one doc (:matches p) (:index p)
                                               (or (:replace p) "")
                                               (:query p) opts)
                        new-matches (:matches r)
                        new-idx (if (empty? new-matches) nil
                                    (min (:index p) (dec (count new-matches))))]
                    (-> s
                        (assoc ":doc" (:doc r))
                        (assoc ":cursor" (:cursor r))
                        (assoc ":dirty" (not= (:doc r) (get s ":original-doc")))
                        (assoc ":search" (assoc p :matches new-matches :index new-idx)))))))))

   ;; ── File-tree operations (Phase 33.3) ──────────────────────
   "effect/ft-delete"
   (fn [ctx store path]
     (-> (js/fetch "/api/file/delete"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body (js/JSON.stringify (clj->js {:path path}))}))
         (.then (fn [r] (.json r)))
         (.then (fn [result]
                  (when (.-ok result)
                    (let [tree (js->clj (.-tree result))]
                      (store (fn [s] (assoc s ":file-tree" tree)))))))
         (.catch (fn [_] nil))))

   "effect/ft-prompt-submit"
   (fn [ctx store _]
     (let [s (store)
           p (get s ":ft-prompt")]
       (when p
         (let [kind (:kind p)
               input (.trim (or (:input p) ""))]
           (when (not= "" input)
             (cond
               (= kind "new-file")
               (let [path (if (and (:parent p) (not= "" (:parent p)))
                            (str (:parent p) "/" input)
                            input)]
                 (-> (js/fetch "/api/file/create"
                       (clj->js {:method "POST"
                                 :headers {"Content-Type" "application/json"}
                                 :body (js/JSON.stringify
                                         (clj->js {:path path :kind "file"}))}))
                     (.then (fn [r] (.json r)))
                     (.then (fn [result]
                              (when (.-ok result)
                                (let [tree (js->clj (.-tree result))]
                                  (store (fn [s] (-> s
                                                     (assoc ":file-tree" tree)
                                                     (assoc ":ft-prompt" nil))))
                                  (nx/dispatch nexus-config store nil
                                               [["action/open-file" path]])))))
                     (.catch (fn [_] nil))))

               (= kind "new-dir")
               (let [path (if (and (:parent p) (not= "" (:parent p)))
                            (str (:parent p) "/" input)
                            input)]
                 (-> (js/fetch "/api/file/create"
                       (clj->js {:method "POST"
                                 :headers {"Content-Type" "application/json"}
                                 :body (js/JSON.stringify
                                         (clj->js {:path path :kind "dir"}))}))
                     (.then (fn [r] (.json r)))
                     (.then (fn [result]
                              (when (.-ok result)
                                (let [tree (js->clj (.-tree result))]
                                  (store (fn [s] (-> s
                                                     (assoc ":file-tree" tree)
                                                     (assoc ":ft-prompt" nil))))))))
                     (.catch (fn [_] nil))))

               (= kind "rename")
               (-> (js/fetch "/api/file/rename"
                     (clj->js {:method "POST"
                               :headers {"Content-Type" "application/json"}
                               :body (js/JSON.stringify
                                       (clj->js {:from (:from p) :to input}))}))
                   (.then (fn [r] (.json r)))
                   (.then (fn [result]
                            (when (.-ok result)
                              (let [tree (js->clj (.-tree result))]
                                (store (fn [s]
                                         (let [new-file (if (= (get s ":file") (:from p))
                                                          input
                                                          (get s ":file"))]
                                           (-> s
                                               (assoc ":file-tree" tree)
                                               (assoc ":file" new-file)
                                               (assoc ":ft-prompt" nil)))))))))
                   (.catch (fn [_] nil)))))))))

   ;; ── Rename (Phase 33.6) ────────────────────────────────────
   ;; Whole-word replacement within the current file. This is a
   ;; pragmatic first cut — true language-aware rename would need the
   ;; CLI path (vs src! rename!). Good enough for the 80% case.
   "effect/rename-submit"
   (fn [ctx store _]
     (store (fn [s]
              (let [p (get s ":rename-prompt")]
                (if (not p) s
                  (let [from (:from p)
                        to (.trim (or (:input p) ""))]
                    (if (or (= "" to) (= from to))
                      (assoc s ":rename-prompt" nil)
                      (let [doc (or (get s ":doc") "")
                            ;; Use veil.app.search with :whole-word to
                            ;; find every occurrence, then replace-all.
                            matches (vec (fsearch/find-matches
                                           doc from
                                           {:case-sensitive true
                                            :whole-word true
                                            :regex false}))
                            r (fsearch/replace-all doc matches to from
                                                   {:case-sensitive true
                                                    :whole-word true
                                                    :regex false})
                            orig (or (get s ":original-doc") "")]
                        (-> s
                            (assoc ":doc" (:doc r))
                            (assoc ":cursor" (or (:cursor r) 0))
                            (assoc ":selection-anchor" nil)
                            (assoc ":dirty" (not= (:doc r) orig))
                            (assoc ":rename-prompt" nil))))))))))

   ;; ── Nav history (Phase 33.1) ────────────────────────────────
   ;; State: :history [{file cursor} ...]   :history-idx int|nil
   ;; Any cursor-moving jump (open-file / goto-line / goto-definition)
   ;; calls history-push on the current state BEFORE moving. nav-walk
   ;; steps the pointer and applies the snapshot.
   "effect/nav-walk"
   (fn [ctx store dir]
     (let [s (store)
           hist (or (get s ":history") [])
           n (count hist)
           cur-file (get s ":file")
           cur (or (get s ":history-idx") n)
           step (if (neg? dir) -1 1)
           ;; The NEXT index in the given direction, wrapping at
           ;; bounds. Returns nil when already at edge.
           target (let [t (+ cur step)]
                    (cond
                      (< t 0) nil
                      (> t n) nil
                      :else t))]
       (when (and (pos? n) target (not= target cur))
         (if (= target n)
           ;; Stepping back to HEAD — no snapshot to restore.
           (store (fn [s] (assoc s ":history-idx" target)))
           (let [snap (nth hist target)
                 snap-file (:file snap)
                 snap-cursor (:cursor snap)]
             (if (and snap-file (not= snap-file cur-file))
               ;; Cross-file restore (Phase 34.6): open the target
               ;; file, then apply the cursor once it's loaded.
               ;; effect/open-file itself pushes history, so skip
               ;; that by pre-seeding :history-idx to avoid
               ;; double-push; the open will treat the prev state
               ;; as the new HEAD, but the :pending-nav-cursor hook
               ;; below positions the caret correctly.
               (do
                 (store (fn [s]
                          (-> s
                              (assoc ":history-idx" target)
                              (assoc ":pending-nav-cursor" snap-cursor))))
                 (nx/dispatch nexus-config store nil
                              [["action/open-file" snap-file]]))
               ;; Same-file restore.
               (if snap-cursor
                 (store (fn [s]
                          (-> s
                              (assoc ":history-idx" target)
                              (assoc ":cursor" snap-cursor)
                              (assoc ":selection-anchor" nil))))
                 (store (fn [s] (assoc s ":history-idx" target))))))))))

   ;; ── Go to a 1-based line number (used by panel/problems and Ctrl+G)
   "effect/goto-line"
   (fn [ctx store line]
     (store (fn [s]
              (let [doc (or (get s ":doc") "")
                    n (vs.core/byte-count doc)
                    target (max 1 line)
                    offsets (loop [i 0 out [0]]
                              (if (>= i n)
                                out
                                (if (= "\n" (vs.core/byte-subs doc i (inc i)))
                                  (recur (inc i) (conj out (inc i)))
                                  (recur (inc i) out))))
                    idx (dec target)
                    offset (if (< idx (count offsets))
                             (nth offsets idx)
                             n)
                    ;; Push current (file, cursor) onto history before
                    ;; moving. Truncate any forward history.
                    hist (or (get s ":history") [])
                    hist-idx (or (get s ":history-idx") (count hist))
                    truncated (subvec hist 0 (min hist-idx (count hist)))
                    snapshot {:file (get s ":file") :cursor (or (get s ":cursor") 0)}
                    new-hist (conj truncated snapshot)]
                (-> s
                    (assoc ":cursor" offset)
                    (assoc ":selection-anchor" nil)
                    (assoc ":history" new-hist)
                    (assoc ":history-idx" (count new-hist)))))))

   ;; ── Go-to-definition (Phase 27) ────────────────────────────
   ;; Find (defn NAME or (def NAME in the current document and move
   ;; the cursor to that line's first column. No cross-file jump yet.
   ;; ── Multi-cursor (Phase 34.2) ──────────────────────────────
   "effect/cursor-add"
   (fn [ctx store pos]
     (store (fn [s]
              (let [primary (or (get s ":cursor") 0)
                    cursors (or (get s ":cursors") [])]
                (if (= pos primary)
                  s
                  (if (some (fn [c] (= c pos)) cursors)
                    s
                    (assoc s ":cursors" (conj (vec cursors) pos))))))))

   ;; ── Peek (Phase 34.3) ──────────────────────────────────────
   "effect/peek"
   (fn [ctx store sym]
     (store (fn [s]
              (let [doc (or (get s ":doc") "")
                    line (intel/find-definition doc sym)
                    src (when line (intel/slurp-def doc line))]
                (if (or (nil? line) (nil? src))
                  s
                  (assoc s ":peek" {:symbol sym :line line :source src}))))))

   "effect/goto-definition"
   (fn [ctx store sym]
     (store (fn [s]
              (let [doc (or (get s ":doc") "")
                    line (intel/find-definition doc sym)]
                (if (nil? line) s
                  (let [;; Convert 1-based line → doc offset at line start
                        offsets (loop [i 0 pos 0 out [0]]
                                  (if (>= i (vs.core/byte-count doc))
                                    out
                                    (if (= "\n" (vs.core/byte-subs doc i (inc i)))
                                      (recur (inc i) (inc i) (conj out (inc i)))
                                      (recur (inc i) pos out))))
                        idx (dec line)
                        offset (if (< idx (count offsets))
                                 (nth offsets idx)
                                 0)
                        hist (or (get s ":history") [])
                        hist-idx (or (get s ":history-idx") (count hist))
                        truncated (subvec hist 0 (min hist-idx (count hist)))
                        snapshot {:file (get s ":file") :cursor (or (get s ":cursor") 0)}
                        new-hist (conj truncated snapshot)]
                    (-> s
                        (assoc ":cursor" offset)
                        (assoc ":selection-anchor" nil)
                        (assoc ":history" new-hist)
                        (assoc ":history-idx" (count new-hist)))))))))

   ;; ── Terminal effects (Phase 34.1 — real PTY) ───────────────
   ;; The server spawns `script -q -f -c "bash -i" /dev/null` per
   ;; session — a real PTY-wrapped interactive bash. Client opens an
   ;; SSE stream for stdout; POST /input for stdin. `cd` persists.
   "effect/terminal-ensure"
   (fn [ctx store _]
     (let [s (store)
           id (get s ":terminal-id")]
       (when (nil? id)
         (-> (js/fetch "/api/term/new"
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body "{}"}))
             (.then (fn [r] (.json r)))
             (.then (fn [result]
                      (when (.-ok result)
                        (let [new-id (.-id result)]
                          (store (fn [s]
                                   (assoc s ":terminal-id" new-id)))
                          ;; Stream attachment happens in boot.js —
                          ;; it listens for :terminal-id changes and
                          ;; opens an EventSource.
                          (when js/window.__veilTermAttach
                            (js/window.__veilTermAttach new-id))))))
             (.catch (fn [_] nil))))))

   "effect/terminal-run"
   (fn [ctx store _]
     (let [s (store)
           cmd (or (get s ":terminal-cmd") "")
           id (get s ":terminal-id")]
       (when (and id (not= "" (.trim cmd)))
         (store (fn [s]
                  (let [hist (or (get s ":terminal-hist") [])]
                    (-> s
                        (assoc ":terminal-hist" (conj (vec hist) cmd))
                        (assoc ":terminal-hist-idx" nil)
                        (assoc ":terminal-cmd" "")))))
         (-> (js/fetch (str "/api/term/" id "/input")
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify
                                 (clj->js {:text (str cmd "\n")}))}))
             (.catch (fn [_] nil))))))

   "effect/terminal-signal"
   (fn [ctx store ch]
     ;; Send a raw byte (or arbitrary text) to the PTY. Used for
     ;; Ctrl+C / Ctrl+D AND for per-keystroke raw-mode input.
     (let [s (store)
           id (get s ":terminal-id")]
       (when id
         (-> (js/fetch (str "/api/term/" id "/input")
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify (clj->js {:text ch}))}))
             (.catch (fn [_] nil))))))

   "effect/terminal-resize"
   (fn [ctx store dims]
     (let [s (store)
           id (get s ":terminal-id")
           cols (nth dims 0)
           rows (nth dims 1)]
       (when id
         (-> (js/fetch (str "/api/term/" id "/resize")
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify
                                 (clj->js {:cols cols :rows rows}))}))
             (.catch (fn [_] nil))))))

   "effect/terminal-append"
   (fn [ctx store text]
     (store (fn [s]
              (let [cur (or (get s ":terminal-output") "")
                    joined (str cur text)
                    ;; Cap aggregate at 256KB — the PTY can dump a lot
                    ;; (e.g., `npm test`). Trim from the head so the
                    ;; most recent output is always visible.
                    cap (* 256 1024)
                    clipped (if (> (vs.core/byte-count joined) cap)
                              (vs.core/byte-subs joined (- (vs.core/byte-count joined) cap))
                              joined)]
                (assoc s ":terminal-output" clipped)))))

   "effect/terminal-history"
   (fn [ctx store dir]
     (store (fn [s]
              (let [hist (or (get s ":terminal-hist") [])
                    n (count hist)]
                (if (zero? n)
                  s
                  (let [cur (get s ":terminal-hist-idx")
                        idx (cond
                              ;; going up from "fresh"
                              (and (= dir -1) (nil? cur)) (dec n)
                              (= dir -1) (max 0 (dec cur))
                              (= dir 1)  (if (or (nil? cur) (>= (inc cur) n))
                                            nil
                                            (inc cur))
                              :else cur)
                        text (if (nil? idx) "" (nth hist idx))]
                    (-> s
                        (assoc ":terminal-hist-idx" idx)
                        (assoc ":terminal-cmd" text))))))))

   ;; ── SCM effects (Phase 29) ────────────────────────────────
   "effect/scm-stage"
   (fn [ctx store file]
     (-> (js/fetch "/api/git/stage"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body (js/JSON.stringify (clj->js {:file file}))}))
         (.then (fn [r] (.json r)))
         (.then (fn [_]
                  ;; Refresh status so the just-staged file disappears
                  (nx/dispatch nexus-config store nil [["action/refresh-git"]])))
         (.catch (fn [_] nil))))

   "effect/scm-discard"
   (fn [ctx store file]
     (-> (js/fetch "/api/git/discard"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body (js/JSON.stringify (clj->js {:file file}))}))
         (.then (fn [r] (.json r)))
         (.then (fn [_]
                  (nx/dispatch nexus-config store nil [["action/refresh-git"]])))
         (.catch (fn [_] nil))))

   ;; Phase 33.7 — fetch the unified diff for the current file and
   ;; derive {new-line → :added/:modified/:deleted-before} so the
   ;; gutter can paint bars.
   "effect/refresh-git-diff"
   (fn [ctx store _]
     (let [s (store)
           file (get s ":file")]
       (when (and file (not= "" file))
         (-> (js/fetch "/api/git/diff"
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify (clj->js {:file file}))}))
             (.then (fn [r] (.json r)))
             (.then (fn [result]
                      (let [text (or (.-diff result) "")
                            hunks (vec (diff/parse text))
                            ls (diff/line-status hunks)]
                        (store (fn [s] (assoc s ":git-line-status" ls))))))
             (.catch (fn [_] nil))))))

   ;; ── Branch ops (Phase 34.5) ────────────────────────────────
   ;; ── Breadcrumb dropdowns (Phase 34.7) ──────────────────────
   ;; For a folder segment we walk :file-tree to find siblings of
   ;; the target. For a file segment we reuse symbol-palette-items
   ;; — same list that powers Ctrl+Shift+O.
   "effect/bc-click"
   (fn [ctx store args]
     (let [kind (first args)
           prefix (nth args 1)]
       (store (fn [s]
                (let [cur (get s ":bc-dropdown")]
                  ;; Second click on the same segment toggles closed.
                  (if (and cur (= prefix (:prefix cur)))
                    (assoc s ":bc-dropdown" nil)
                    (let [items (cond
                                  (= kind "file")
                                  (vec (symbol-palette-items s))

                                  (= kind "folder")
                                  (let [tree (or (get s ":file-tree") [])
                                        walk (fn walk [tr path]
                                               (loop [i 0 acc nil]
                                                 (if (or acc (>= i (count tr)))
                                                   acc
                                                   (let [it (nth tr i)]
                                                     (if (= path (:path it))
                                                       (or (:children it) [])
                                                       (recur (inc i)
                                                              (if (and (= "dir" (:type it))
                                                                       (:children it))
                                                                (walk (:children it) path)
                                                                nil)))))))
                                        children (or (walk tree prefix) [])]
                                    (vec (map (fn [c]
                                                {:id (:path c)
                                                 :name (:name c)
                                                 :action (if (= "file" (:type c))
                                                           "action/open-file"
                                                           "action/bc-close")
                                                 :arg (:path c)})
                                              children)))
                                  :else [])]
                      (assoc s ":bc-dropdown"
                             {:kind (keyword kind)
                              :prefix prefix
                              :items items
                              ;; Rough positioning — :x/:y filled in
                              ;; by the host element's CSS because
                              ;; the event target info isn't plumbed
                              ;; through the vs side. For a first
                              ;; cut we place under the breadcrumbs
                              ;; row.
                              :x 0 :y 0}))))))))

   ;; ── Timeline (Phase 34.4 + load-more) ──────────────────────
   "effect/timeline-refresh"
   (fn [ctx store _]
     (let [s (store)
           file (get s ":file")]
       (when (and file (not= "" file))
         (-> (js/fetch "/api/git/file-log"
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify
                                 (clj->js {:file file :skip 0 :limit 20}))}))
             (.then (fn [r] (.json r)))
             (.then (fn [result]
                      (when (.-ok result)
                        (let [commits (js->clj (.-commits result))
                              has-more (.-hasMore result)]
                          (store (fn [s]
                                   (-> s
                                       (assoc ":timeline" (vec commits))
                                       (assoc ":timeline-has-more" has-more))))))))
             (.catch (fn [_] nil))))))

   "effect/timeline-load-more"
   (fn [ctx store _]
     (let [s (store)
           file (get s ":file")
           existing (or (get s ":timeline") [])]
       (when (and file (not= "" file))
         (-> (js/fetch "/api/git/file-log"
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify
                                 (clj->js {:file file
                                           :skip (count existing)
                                           :limit 40}))}))
             (.then (fn [r] (.json r)))
             (.then (fn [result]
                      (when (.-ok result)
                        (let [commits (js->clj (.-commits result))
                              has-more (.-hasMore result)]
                          (store (fn [s]
                                   (-> s
                                       (assoc ":timeline"
                                              (vec (concat (or (get s ":timeline") [])
                                                           commits)))
                                       (assoc ":timeline-has-more" has-more))))))))
             (.catch (fn [_] nil))))))

   "effect/timeline-show"
   (fn [ctx store hash]
     (let [s (store)
           file (get s ":file")]
       (when (and file hash)
         (-> (js/fetch "/api/git/show"
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify
                                 (clj->js {:hash hash :file file}))}))
             (.then (fn [r] (.json r)))
             (.then (fn [result]
                      (let [text (or (.-diff result) "")
                            hunks (vec (diff/parse text))]
                        (store (fn [s]
                                 (assoc s ":diff-viewer"
                                   {:file (str file " @ " hash)
                                    :hunks hunks
                                    :raw text})))))))
             (.catch (fn [_] nil)))))

   "effect/branches-open"
   (fn [ctx store _]
     (-> (js/fetch "/api/git/branches")
         (.then (fn [r] (.json r)))
         (.then (fn [result]
                  (when (.-ok result)
                    (let [all (js->clj (.-all result))
                          items (vec
                                  (map (fn [b]
                                         {:id (str "branch:" (:name b))
                                          :name (:name b)
                                          :keybinding (when (:remote b) "remote")
                                          :category "Branch"
                                          :action "action/checkout-branch"
                                          :arg (:name b)})
                                       all))]
                      (store (fn [s]
                               (-> s
                                   (assoc ":branches-cache" items)
                                   (assoc ":palette"
                                     {:open true :mode :branches
                                      :query "" :selected 0
                                      :items items}))))))))
         (.catch (fn [_] nil))))

   "effect/checkout-branch"
   (fn [ctx store name]
     (-> (js/fetch "/api/git/checkout"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body (js/JSON.stringify (clj->js {:branch name}))}))
         (.then (fn [r] (.json r)))
         (.then (fn [result]
                  (store (fn [s]
                           (assoc s ":git-commit-result"
                             {:ok (.-ok result)
                              :message (if (.-ok result)
                                         (str "Checked out " name)
                                         (or (.-error result) "Checkout failed"))})))
                  (nx/dispatch nexus-config store nil [["action/refresh-git"]])))
         (.catch (fn [_] nil))))

   "effect/git-pull"
   (fn [ctx store _]
     (-> (js/fetch "/api/git/pull"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body "{}"}))
         (.then (fn [r] (.json r)))
         (.then (fn [result]
                  (store (fn [s]
                           (assoc s ":git-commit-result"
                             {:ok (.-ok result)
                              :message (if (.-ok result)
                                         (or (.-output result) "Pulled.")
                                         (or (.-error result) "Pull failed"))})))
                  (nx/dispatch nexus-config store nil [["action/refresh-git"]])))
         (.catch (fn [_] nil))))

   "effect/git-push"
   (fn [ctx store _]
     (-> (js/fetch "/api/git/push"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body "{}"}))
         (.then (fn [r] (.json r)))
         (.then (fn [result]
                  (store (fn [s]
                           (assoc s ":git-commit-result"
                             {:ok (.-ok result)
                              :message (if (.-ok result)
                                         (or (.-output result) "Pushed.")
                                         (or (.-error result) "Push failed"))})))))
         (.catch (fn [_] nil))))

   "effect/scm-diff"
   (fn [ctx store file]
     (-> (js/fetch "/api/git/diff"
           (clj->js {:method "POST"
                     :headers {"Content-Type" "application/json"}
                     :body (js/JSON.stringify (clj->js {:file file}))}))
         (.then (fn [r] (.json r)))
         (.then (fn [result]
                  (let [text (or (.-diff result) "")
                        hunks (vec (diff/parse text))]
                    (store (fn [s]
                             (assoc s ":diff-viewer"
                               {:file file :hunks hunks :raw text}))))))
         (.catch (fn [_] nil))))

   "effect/scm-commit"
   (fn [ctx store _]
     (let [msg (or (get (store) ":git-commit-msg") "")]
       (if (= "" (.trim msg))
         (store (fn [s] (assoc s ":git-commit-result"
                               {:ok false :message "Commit message is empty"})))
         (-> (js/fetch "/api/git/commit"
               (clj->js {:method "POST"
                         :headers {"Content-Type" "application/json"}
                         :body (js/JSON.stringify (clj->js {:message msg}))}))
             (.then (fn [r] (.json r)))
             (.then (fn [result]
                      (let [ok (.-ok result)]
                        (store (fn [s]
                                 (-> s
                                     (assoc ":git-commit-result"
                                            {:ok ok
                                             :message (if ok "Committed."
                                                        (or (.-error result) "Commit failed"))})
                                     (assoc ":git-commit-msg"
                                            (if ok "" (or (get s ":git-commit-msg") ""))))))
                        (nx/dispatch nexus-config store nil [["action/refresh-git"]]))))
             (.catch (fn [e]
                       (store (fn [s] (assoc s ":git-commit-result"
                                             {:ok false :message "Network error"})))))))))

   ;; ── Git status refresh ─────────────────────────────────────
   ;; Fetches /api/git/status + /api/git/branch and drops the result
   ;; into :git-status / :git-branch on the atom. Fire-and-forget.
   "effect/refresh-git"
   (fn [ctx store _]
     (-> (js/Promise.all
           (js/Array.of
             (-> (js/fetch "/api/git/status"
                   (clj->js {:method "POST"
                             :headers {"Content-Type" "application/json"}
                             :body "{}"}))
                 (.then (fn [r] (.json r))))
             (-> (js/fetch "/api/git/branch")
                 (.then (fn [r] (.json r))))))
         (.then (fn [results]
                  (let [status-res (aget results 0)
                        branch-res (aget results 1)
                        files (if (.-ok status-res)
                                (js->clj (.-files status-res))
                                [])
                        branch (if (.-ok branch-res)
                                 (or (.-branch branch-res) "")
                                 "")]
                    (store (fn [s]
                             (-> s
                                 (assoc ":git-status" files)
                                 (assoc ":git-branch" branch)))))))
         (.catch (fn [_] nil))))

   "effect/search-replace-all"
   (fn [ctx store _]
     (store (fn [s]
              (let [p (get s ":search")]
                (if (not p) s
                  (let [doc (or (get s ":doc") "")
                        opts {:case-sensitive (or (:case-sensitive p) false)
                              :whole-word     (or (:whole-word p) false)
                              :regex          (or (:regex p) false)}
                        r (fsearch/replace-all doc (:matches p)
                                               (or (:replace p) "")
                                               (:query p) opts)]
                    (-> s
                        (assoc ":doc" (:doc r))
                        (assoc ":cursor" 0)
                        (assoc ":dirty" (not= (:doc r) (get s ":original-doc")))
                        (assoc ":search"
                          (assoc p :matches (:matches r)
                                   :index (if (empty? (:matches r)) nil 0))))))))))})

(def nexus-config
  {"nexus/system->state" (fn [sys] (sys))
   "nexus/actions" actions
   "nexus/effects" effects})

;; ── File icon helper ───────────────────────────────────────────

(defn file-icon [ext]
  (case ext
    "vs"  "🟣"  "clj"  "🟢"  "cljs" "🔵"  "cljc" "🟡"
    "js"   "🟨"  "ts"   "🔷"  "json" "📋"  "md"   "📝"
    "html" "🌐"  "css"  "🎨"  "edn"  "📦"  "toml" "⚙️"
    "yml"  "⚙️"  "yaml" "⚙️"  "sh"   "🖥️"  "sql"  "🗄️"
    "📄"))

;; ── File tree view ─────────────────────────────────────────────

(defn file-tree-item [item expanded depth]
  (let [indent (+ 12 (* depth 16))
        pad (str "padding-left:" indent "px")]
    (if (= "dir" (:type item))
      [:div {:class "ft-dir"
             :style pad
             :data-testid (str "dir-" (:path item))
             :on {:click ["action/toggle-dir" (:path item)]}}
        [:span {:class "ft-arrow"} (if (get expanded (:path item)) "▼" "▶")]
        " "
        [:span {:class "ft-dirname"} (:name item)]]
      [:div {:class (str "ft-file" (when (:active item) " ft-active"))
             :style pad
             :data-testid (str "file-" (:path item))
             :on {:click ["action/open-file" (:path item)]}}
        [:span {:class "ft-icon"} (file-icon (last (.split (:name item) ".")))]
        " "
        (:name item)])))

;; Memoized file tree: the tree has ~3.5k files and rebuilding it on
;; every keystroke OOMs the worker. Cache by tree identity + expanded +
;; current-file; the tree only changes on file create/delete.

;; §4.1: editor content cache. Key: [file-path doc-length cursor scroll].
;; If the file hasn't changed and viewport is same, reuse the identical
;; hiccup value → Replicant's unchanged? hits the O(1) identity fast path.

;; §4.1: tab-bar cache. Key: [file-names dirty-flags active-idx].
;; Tab bar only shows names/dirty, not doc content.

;; §4.1: status-bar cache. Key: [file-path doc-length cursor-pos].
;; Status bar splits doc to find cursor line — memoize to avoid per-render split.

(defn status-bar-view
  "Direct (no cache — the cache atom leaked via failed retire scans)."
  [state]
  (status-bar-view* state))

(defn tab-bar-view
  "Direct (no cache — the cache atom leaked via failed retire scans)."
  [state]
  (tab-bar-view* state))

(defn editor-content-view
  "Direct (no cache — the cache atom leaked via failed retire scans)."
  [state]
  (editor-content-view* state))

(defn file-tree-view [tree expanded current-file depth]
  (if (not= depth 0)
    ;; Recursive calls bypass the cache (only top-level is memoized).
    (mapv (fn [item]
            [:div {:replicant/key (:path item)}
              (file-tree-item (if (and (= "file" (:type item))
                                       (= (:path item) current-file))
                                (assoc item :active true)
                                item)
                              expanded depth)
              (when (and (= "dir" (:type item))
                         (get expanded (:path item))
                         (:children item))
                (file-tree-view (:children item) expanded current-file (inc depth)))])
          tree)
    ;; Top-level: render directly (no cache — the cache atom leaked).
    (let [result (mapv (fn [item]
                             [:div {:replicant/key (:path item)}
                               (file-tree-item item expanded depth)
                               (when (and (= "dir" (:type item))
                                          (get expanded (:path item))
                                          (:children item))
                                 (file-tree-view (:children item) expanded current-file (inc depth)))])
                           tree)]
          result)))

;; ── Activity bar view ──────────────────────────────────────────

(defn- ab-icon [state view-id label testid title glyph]
  (let [active-view (or (get state ":activity-view") "explorer")
        badges (or (get state ":badges") {})
        badge-count (get badges view-id)]
    [:div {:class (str "veil-ab-icon" (when (= active-view view-id) " veil-ab-active"))
           :data-testid testid
           :title title
           :on {:click ["action/set-activity-view" view-id]}}
      glyph
      (when (and badge-count (pos? badge-count))
        [:span {:class "veil-ab-badge"
                :data-testid (str testid "-badge")}
          (str (if (> badge-count 99) "99+" badge-count))])]))

(defn activity-bar-view [state]
  [:div {:class "veil-activitybar" :data-testid "activitybar"}
    (ab-icon state "explorer"   "Explorer"   "ab-explorer"    "Explorer (Ctrl+Shift+E)"      "\ud83d\udcc1")
    (ab-icon state "search"     "Search"     "ab-search"      "Search (Ctrl+Shift+F)"        "\ud83d\udd0d")
    (ab-icon state "scm"        "SCM"        "ab-scm"         "Source Control (Ctrl+Shift+G)" "\ud83c\udf3f")
    (ab-icon state "extensions" "Extensions" "ab-extensions"  "Extensions (Ctrl+Shift+X)"    "\ud83e\udde9")
    [:div {:class "veil-ab-spacer"}]
    (ab-icon state "settings"   "Settings"   "ab-settings"    "Settings"                     "\u2699\ufe0f")])

;; ── Search sidebar view ───────────────────────────────────────

(defn search-sidebar-view [state]
  [:div {:class "veil-sidebar" :data-testid "sidebar"}
    [:div {:class "veil-sidebar-header"} "SEARCH"]
    [:div {:class "veil-search-panel" :data-testid "search-panel"}
      [:input {:class "veil-search-input"
               :data-testid "sidebar-search-input"
               :type "text"
               :placeholder "Search files..."}]
      [:div {:class "veil-search-results" :data-testid "search-results"}]]])

;; ── SCM sidebar (Ctrl+Shift+G) ─────────────────────────────────

(defn- git-status-label [status]
  (cond
    (= status "??") "U"
    (= status "M")  "M"
    (= status "A")  "A"
    (= status "D")  "D"
    (= status "R")  "R"
    :else (or status "")))

(defn scm-sidebar-view [state]
  (let [git-status (or (get state ":git-status") [])
        branch (or (get state ":git-branch") "")
        commit-msg (or (get state ":git-commit-msg") "")
        commit-result (get state ":git-commit-result")]
    [:div {:class "veil-sidebar" :data-testid "sidebar"}
      [:div {:class "veil-sidebar-header"} "SOURCE CONTROL"]
      (when (not= "" branch)
        [:div {:class "veil-scm-branch" :data-testid "scm-branch"}
          [:span {:class "veil-scm-branch-icon"} "\u2387"]
          [:span branch]
          [:button {:class "veil-scm-refresh"
                    :title "Refresh"
                    :data-testid "scm-refresh"
                    :on {:click ["action/refresh-git"]}}
            "\u21bb"]])
      ;; Commit box
      [:div {:class "veil-scm-commit" :data-testid "scm-commit"}
        [:input {:class "veil-scm-msg"
                 :data-testid "scm-msg"
                 :type "text"
                 :placeholder "Message (Ctrl+Enter to commit)"
                 :value commit-msg
                 :on {:input ["action/scm-msg" :event/target.value]}}]
        [:button {:class "veil-scm-commit-btn"
                  :data-testid "scm-commit-btn"
                  :on {:click ["action/scm-commit"]}}
          "Commit"]]
      (when commit-result
        [:div {:class (str "veil-scm-result "
                           (if (:ok commit-result)
                             "veil-scm-result-ok"
                             "veil-scm-result-err"))
               :data-testid "scm-result"}
          (or (:message commit-result) "")])
      [:div {:class "veil-scm-changes" :data-testid "scm-changes"}
        (if (zero? (count git-status))
          [:div {:class "veil-scm-empty"} "No changes"]
          (mapv (fn [i]
            (let [entry (nth git-status i)
                  file (get entry ":file")
                  status (get entry ":status")
                  label (git-status-label status)]
              [:div {:class (str "veil-scm-item veil-scm-" label)
                     :replicant/key file
                     :data-testid (str "scm-file-" file)}
                [:span {:class "veil-scm-status"} label]
                [:span {:class "veil-scm-filename"
                        :on {:click ["action/open-file" file]}}
                  file]
                [:span {:class "veil-scm-actions"}
                  [:button {:class "veil-scm-act"
                            :title "Open diff"
                            :data-testid (str "scm-diff-" file)
                            :on {:click ["action/scm-diff" file]}}
                    "\u25dc"]
                  [:button {:class "veil-scm-act"
                            :title "Stage"
                            :data-testid (str "scm-stage-" file)
                            :on {:click ["action/scm-stage" file]}}
                    "+"]
                  [:button {:class "veil-scm-act"
                            :title "Discard"
                            :data-testid (str "scm-discard-" file)
                            :on {:click ["action/scm-discard" file]}}
                    "\u2715"]]])) (range (count git-status))))]]))

;; ── Extensions sidebar (Ctrl+Shift+X) — placeholder ────────────

(defn extensions-sidebar-view [_state]
  [:div {:class "veil-sidebar" :data-testid "sidebar"}
    [:div {:class "veil-sidebar-header"} "EXTENSIONS"]
    [:div {:class "veil-placeholder"
           :data-testid "extensions-placeholder"}
      [:div "Extensions are not yet available."]
      [:div {:class "veil-placeholder-hint"}
        "The vs extension system will land in a future phase."]]])

;; ── Settings sidebar — placeholder ─────────────────────────────

(defn settings-sidebar-view [_state]
  [:div {:class "veil-sidebar" :data-testid "sidebar"}
    [:div {:class "veil-sidebar-header"} "SETTINGS"]
    [:div {:class "veil-placeholder"
           :data-testid "settings-placeholder"}
      [:div "Settings UI is not yet available."]
      [:div {:class "veil-placeholder-hint"}
        "Use keyboard shortcuts via Ctrl+Shift+P."]]])

;; ── Outline section (Phase 31) ────────────────────────────────

(defn- outline-item-view [item]
  [:div {:class "veil-outline-item"
         :replicant/key (:id item)
         :data-testid (str "outline-item-" (:name item))
         :title (str (:category item) " · line " (:arg item))
         :on {:click ["action/goto-line" (:arg item)]}}
    [:span {:class (str "veil-outline-kind veil-outline-kind-" (:category item))}
      (cond
        (= "fn" (:category item)) "\u0192"  ; ƒ
        (= "def" (:category item)) "="
        :else "\u25ca")]  ; ◊
    [:span {:class "veil-outline-name"} (:name item)]
    [:span {:class "veil-outline-line"} (str "L" (:arg item))]])

(defn- outline-view [state]
  ;; Only scan the doc for symbols when the outline is expanded. Scanning
  ;; 15k lines on every file open (just to show the count in a collapsed
  ;; header) locks up the worker.
  (let [collapsed (get state ":outline-collapsed")
        file (get state ":file")
        items (when (and file (not collapsed)) (symbol-palette-items state))]
    (when file
      [:div {:class "veil-outline" :data-testid "outline"}
        [:div {:class "veil-outline-header"
               :data-testid "outline-header"
               :on {:click ["action/toggle-outline"]}}
          [:span (if collapsed "\u25b6" "\u25bc")]  ; ▶/▼
          [:span "OUTLINE"]
          (when (not collapsed)
            [:span {:class "veil-outline-count"} (str " (" (count (or items [])) ")")])]
        (when (and (not collapsed) (pos? (count (or items []))))
          [:div {:class "veil-outline-list"}
            (mapv (fn [it] (outline-item-view it)) items)])])))

;; ── Sidebar view ───────────────────────────────────────────────

(defn- timeline-view [state]
  (let [file (get state ":file")
        commits (or (get state ":timeline") [])
        collapsed (get state ":timeline-collapsed")
        has-more (get state ":timeline-has-more")]
    (when file
      [:div {:class "veil-timeline" :data-testid "timeline"}
        [:div {:class "veil-outline-header"
               :data-testid "timeline-header"
               :on {:click ["action/toggle-timeline"]}}
          [:span (if collapsed "\u25b6" "\u25bc")]
          [:span "TIMELINE"]
          [:span {:class "veil-outline-count"}
            (when (pos? (count commits)) (str " (" (count commits) ")"))]]
        (when (not collapsed)
          (if (zero? (count commits))
            [:div {:class "veil-panel-empty"} "No commits for this file."]
            [:div {:class "veil-outline-list"}
              (mapv (fn [i]
                (let [c (nth commits i)]
                  [:div {:class "veil-timeline-item"
                         :replicant/key (:hash c)
                         :data-testid (str "timeline-" (:hash c))
                         :on {:click ["action/timeline-show" (:hash c)]}}
                    [:div {:class "veil-timeline-row1"}
                      [:span {:class "veil-timeline-hash"} (:hash c)]
                      [:span {:class "veil-timeline-when"} (:when c)]]
                    [:div {:class "veil-timeline-subject"} (:subject c)]
                    [:div {:class "veil-timeline-author"} (:author c)]])) (range (count commits)))
              (when has-more
                [:div {:class "veil-timeline-more"
                       :data-testid "timeline-load-more"
                       :on {:click ["action/timeline-load-more"]}}
                  "Load more…"])]))])))

(defn sidebar-view [state]
  (let [tree (or (get state ":file-tree") [])
        expanded (or (get state ":sidebar-expanded") {})
        current-file (get state ":file")]
    [:div {:class "veil-sidebar" :data-testid "sidebar"}
      [:div {:class "veil-sidebar-header"} "FILES"]
      [:div {:class "veil-file-tree" :data-testid "file-tree"}
        (file-tree-view tree expanded current-file 0)]
      (outline-view state)
      (timeline-view state)]))

;; ── Editor content view ────────────────────────────────────────

(defn- token-text [tok]
  (let [v (or (:raw tok) (:text tok) "")]
    (if (string? v) v (str v))))

(defn- indent-guide-spans
  "Return a vector of hiccup :span nodes for the indent guides on
   this line. Empty vector when there's no indent."
  [line-text]
  (let [cols (indent/indent-columns line-text)]
    (if (empty? cols)
      []
      (mapv (fn [c]
        [:span {:class "veil-indent-guide"
                :style (str "left:" c "ch")}]) cols))))

(defn- search-highlight-spans
  "Render one absolute-positioned bar per search-match range on this
   line. Each range is {:from :to :current}. Positioned under the
   tokens via CSS — no token splitting needed."
  [ranges]
  (if (or (nil? ranges) (zero? (count ranges)))
    []
    (mapv (fn [i]
      (let [r (nth ranges i)
            from (:from r)
            to (:to r)
            width (- to from)
            cls (str "veil-search-hit"
                     (when (:current r) " veil-search-hit-current"))]
        [:span {:class cls
                :replicant/key i
                :style (str "left:" from "ch; width:" width "ch")}])) (range (count ranges)))))

(defn- extra-caret-spans [caret-cols]
  ;; Defensive: only iterate when caret-cols is genuinely a
  ;; sequential — map values from extra-carets-per-line can arrive
  ;; nil, as a vector of ints, or (harmlessly) as a map if a caller
  ;; passes the wrong thing. (sequential? falls back to vector? in
  ;; vs's stdlib.)
  (if (and caret-cols
           (or (vector? caret-cols)
               (sequential? caret-cols))
           (pos? (count caret-cols)))
    (mapv (fn [i]
      (let [col (nth caret-cols i)]
        [:span {:class "veil-extra-caret"
                :replicant/key i
                :style (str "left:" col "ch")}])) (range (count caret-cols)))
    []))

;; ── line token cache ─────────────────────────────────────────────────────────────
;; The js/window.__veilTokenCacheGet/Put hook the old boot installed is dead on
;; the vs.dom page (nothing installs it), so every render re-tokenized every
;; visible line. This is the .vs-side replacement: content-keyed — a line's
;; tokens depend only on (lang, text) — so unchanged lines tokenize once and
;; render for free afterwards. Bounded (512 entries, FIFO eviction): it cannot
;; grow with the session.
(def line-token-cache-cap 512)
(def -line-token-cache (atom {:order [] :by-key {}}))

(defn- line-token-cache-get [lang-key line-text]
  (get (:by-key @-line-token-cache) [lang-key line-text]))

(defn- line-token-cache-put! [lang-key line-text tokens]
  (swap! -line-token-cache
         (fn [c]
           (let [k [lang-key line-text]
                 by-key (assoc (:by-key c) k tokens)
                 order (:order c)]
             (if (contains? (:by-key c) k)
               (assoc c :by-key by-key)
               (let [order (conj order k)]
                 (if (> (count order) line-token-cache-cap)
                   {:order (subvec order 1) :by-key (dissoc by-key (nth order 0))}
                   {:order order :by-key by-key}))))))
  nil)

(defn editor-line
  "Render one line. `match-cols` is the bracket-match column set,
   `search-ranges` is the list of search ranges, `extra-carets` is
   the list of secondary-cursor columns on THIS line."
  [line-text line-num cursor-line lang file-path match-cols search-ranges extra-carets]
  (let [cls (if (= line-num cursor-line) "veil-line veil-line-active" "veil-line")
        guides (indent-guide-spans line-text)
        hits (search-highlight-spans search-ranges)
        carets (extra-caret-spans extra-carets)]
    (if (= "" line-text)
      [:div {:class cls
             :data-testid (str "line-" line-num)
             :data-line line-num}
        (vec hits)
        (vec carets)
        "\u200b"]
      ;; Try CST nodes first — already in slab, no allocation.
      ;; Otherwise consult the JS-side LRU cache (Phase 34.8) when the host
      ;; installed it, else the .vs-side content cache below; unchanged lines
      ;; render for free.
      (let [cst-nodes (when file-path (get-cst-line-tokens file-path line-num))
            lang-key (cond
                       (= :clojure lang) "clj"
                       (= :javascript lang) "js"
                       :else "plain")
            cached (when (nil? cst-nodes)
                     (or (when js/window.__veilTokenCacheGet
                           (js/window.__veilTokenCacheGet lang-key line-text))
                         (line-token-cache-get lang-key line-text)))
            tokens (or cst-nodes
                       cached
                       ;; TEMP: bypass allocating tokenizer (per-char subs leaks
                       ;; without GC, OOMs on second file open). Plain text.
                       (let [fresh [{:text line-text :type :symbol}]]
                         (when js/window.__veilTokenCachePut
                           (js/window.__veilTokenCachePut lang-key line-text fresh))
                         (line-token-cache-put! lang-key line-text fresh)
                         fresh))
            has-match (boolean (and match-cols (pos? (count match-cols))))]
        [:div {:class cls
               :data-testid (str "line-" line-num)
               :data-line line-num}
          (vec guides)
          (vec hits)
          (vec carets)
          (let [annotated
                (loop [ts tokens col 0 out []]
                  (if (empty? ts)
                    out
                    (let [t (first ts)
                          raw (:raw t)
                          txtv (or raw (:text t) "")
                          txt (cond
                                (keyword? txtv) (name txtv)
                                (string? txtv)  txtv
                                :else           (str txtv))
                          width (.-length txt)
                          match? (and has-match
                                      (= :paren (:type t))
                                      (contains? match-cols col))
                          base (theme/token-class (:type t))
                          cls (if match? (str base " tok-bracket-match") base)]
                      (recur (rest ts) (+ col width)
                             (conj out [:span {:class cls} txt])))))]
            annotated)]))))

(defn gutter-line [line-num cursor-line git-status]
  (let [active (= line-num cursor-line)
        git-cls (cond
                  (= :added git-status)          "veil-gutter-added"
                  (= :modified git-status)       "veil-gutter-modified"
                  (= :deleted-before git-status) "veil-gutter-deleted"
                  :else nil)
        cls (str "veil-gutter-line"
                 (when active " veil-gutter-active")
                 (when git-cls (str " " git-cls)))]
    [:div {:class cls :data-testid (str "gutter-line-" line-num)} (str line-num)]))

(defn- doc-offset->line-col
  "Convert a doc char offset to {:line :col} using a precomputed line
   starts vector. `line-starts` is [0, off1, off2, ...] where offN is
   the first char offset of (N+1)-th line."
  [line-starts offset]
  (let [n (count line-starts)]
    (loop [lo 0 hi (dec n)]
      (if (>= lo hi)
        {:line (inc lo) :col (- offset (nth line-starts lo))}
        (let [m (bit-shift-right (+ lo hi 1) 1)]
          (if (<= (nth line-starts m) offset)
            (recur m hi)
            (recur lo (dec m))))))))

(defn- line-starts-of [doc]
  (loop [i 0 out [0]]
    (if (>= i (vs.core/byte-count doc))
      out
      (if (= "\n" (vs.core/byte-subs doc i (inc i)))
        (recur (inc i) (conj out (inc i)))
        (recur (inc i) out)))))

(defn editor-content-view* [state]
  (let [doc (or (get state ":doc") "")
        lines (.split doc "\n")
        cursor-pos (or (get state ":cursor") 0)
        file-path (get state ":file")
        lang (highlight/detect-language file-path)
        ;; Calculate cursor line
        cursor-line (loop [i 0 pos 0]
                      (if (>= i (.-length lines))
                        (.-length lines)
                        (let [line-len (.-length (aget lines i))]
                          (if (>= (+ pos line-len) cursor-pos)
                            (inc i)
                            (recur (inc i) (+ pos line-len 1))))))
        total-lines (.-length lines)
        ;; Virtual viewport: only render lines near the cursor
        viewport-size 60
        viewport-start (max 0 (- cursor-line (quot viewport-size 2)))
        viewport-end (min total-lines (+ viewport-start viewport-size))
        ;; Bracket matching: if the cursor (or char-before) is on a
        ;; bracket, compute its match and turn the two doc-offsets
        ;; into per-line {line → #{cols}} so editor-line can check in O(1).
        bracket-at-cursor (or (bracket/find-matching-bracket doc cursor-pos)
                              (bracket/find-matching-bracket doc (dec cursor-pos)))
        line-starts (when (or bracket-at-cursor
                              (and (get state ":search") (:matches (get state ":search")))
                              (pos? (count (or (get state ":cursors") []))))
                      (line-starts-of doc))
        bracket-lines (when bracket-at-cursor
                        (let [o (doc-offset->line-col line-starts (:open-pos bracket-at-cursor))
                              c (doc-offset->line-col line-starts (:close-pos bracket-at-cursor))]
                          {(:line o) #{(:col o)}
                           (:line c) (if (= (:line o) (:line c))
                                       #{(:col o) (:col c)}
                                       #{(:col c)})}))
        ;; Per-line extra-caret columns (Phase 34.2 multi-cursor).
        extra-cursors (or (get state ":cursors") [])
        extra-carets-per-line (when (and line-starts (pos? (count extra-cursors)))
                                (loop [i 0 out {}]
                                  (if (>= i (count extra-cursors))
                                    out
                                    (let [pos (nth extra-cursors i)
                                          lc (doc-offset->line-col line-starts pos)
                                          ln (:line lc)
                                          col (:col lc)
                                          existing (get out ln [])]
                                      (recur (inc i)
                                             (assoc out ln (conj existing col)))))))
        ;; Per-line search-match ranges (Phase 33.2) —
        ;; {line → [{:from col :to col :current?} …]}.
        search-state (get state ":search")
        search-ranges (when (and search-state line-starts
                                 (:matches search-state))
                        (let [ms (:matches search-state)
                              cur-idx (:index search-state)]
                          (loop [i 0 out {}]
                            (if (>= i (count ms))
                              out
                              (let [m (nth ms i)
                                    from (:from m)
                                    to (:to m)
                                    fs (doc-offset->line-col line-starts from)
                                    fl (:line fs)
                                    fc (:col fs)
                                    ts (doc-offset->line-col line-starts to)
                                    tl (:line ts)
                                    tc (:col ts)
                                    ;; Same-line clip only; multi-line
                                    ;; matches are rare for in-file
                                    ;; search — clip to line end via tc.
                                    line-len (.-length (aget lines (dec fl)))
                                    end-col (if (= fl tl) tc line-len)
                                    range-entry {:from fc :to end-col
                                                 :current (= i cur-idx)}
                                    existing (get out fl [])]
                                (recur (inc i)
                                       (assoc out fl (conj existing range-entry))))))))]
    (let [git-line-status (or (get state ":git-line-status") {})]
      [:div {:class "veil-editor-area" :data-testid "editor-area"}
        ;; Gutter
        [:div {:class "veil-gutters" :data-testid "gutter"}
          (mapv (fn [i]
            [:div {:replicant/key i}
              (gutter-line (inc i) cursor-line
                           (get git-line-status (inc i)))]) (range viewport-start viewport-end))]
      ;; Content
      [:div {:class "veil-scroller" :data-testid "scroller"}
        [:div {:class "veil-content"
               :contenteditable "true"
               :spellcheck "false"
               :data-testid "content"}
          (mapv (fn [i]
            [:div {:replicant/key i}
              (editor-line (aget lines i) (inc i) cursor-line lang file-path
                           (and bracket-lines (get bracket-lines (inc i)))
                           (and search-ranges (get search-ranges (inc i)))
                           (and extra-carets-per-line
                                (get extra-carets-per-line (inc i))))]) (range viewport-start viewport-end))]]
      ])))

;; ── Tab bar view ──────────────────────────────────────────────

(defn tab-bar-view* [state]
  (let [tab-list (or (get state ":tabs") [])
        active (or (get state ":active-tab") 0)]
    (when (pos? (count tab-list))
      [:div {:class "veil-tabbar" :data-testid "tabbar"}
        (mapv (fn [i]
          (let [tab (nth tab-list i)
                is-active (= i active)
                fname (or (:file tab) "untitled")
                ext (last (.split fname "."))]
            [:div {:class (str "veil-tab" (when is-active " veil-tab-active"))
                   :data-testid (str "tab-" i)
                   :replicant/key i
                   :on {:click ["action/switch-tab" i]}}
              [:span {:class "veil-tab-icon"} (file-icon ext)]
              [:span {:class "veil-tab-name"} (last (.split fname "/"))]
              (when (:dirty tab)
                [:span {:class "veil-tab-dirty"} "\u25cf"])
              [:button {:class "veil-tab-close"
                        :data-testid (str "tab-close-" i)
                        :on {:click ["action/close-tab" i]}} "\u00d7"]])) (range (count tab-list)))])))

;; ── Welcome view ───────────────────────────────────────────────

(defn- shortcut-row [label keys]
  [:div {:class "veil-welcome-kbrow"}
    [:span {:class "veil-welcome-kblabel"} label]
    [:span {:class "veil-welcome-kbkey"} keys]])

(defn welcome-view []
  [:div {:class "veil-welcome" :data-testid "welcome"}
    [:div {:class "veil-welcome-hero"}
      [:h1 "Veil"]
      [:p {:class "veil-welcome-tagline"}
        "A slab-native code editor written in ValueScript."]]
    [:div {:class "veil-welcome-col"}
      [:h3 "Getting Started"]
      [:ul
        [:li "Pick a file from the sidebar."]
        [:li "Press " [:kbd "Ctrl+P"] " to search files."]
        [:li "Press " [:kbd "Ctrl+Shift+P"] " for commands."]
        [:li "Press " [:kbd "Ctrl+F"] " to find in file."]
        [:li "Press " [:kbd "F12"] " to go to definition."]]]
    [:div {:class "veil-welcome-col"}
      [:h3 "Keyboard Shortcuts"]
      (shortcut-row "Command Palette"  "Ctrl+Shift+P")
      (shortcut-row "Quick Open"       "Ctrl+P")
      (shortcut-row "Go to Symbol"     "Ctrl+Shift+O")
      (shortcut-row "Find"             "Ctrl+F")
      (shortcut-row "Save"             "Ctrl+S")
      (shortcut-row "Toggle Panel"     "Ctrl+\u0060")
      (shortcut-row "Toggle Sidebar"   "Ctrl+B")
      (shortcut-row "Explorer / Search / SCM / Ext" "Ctrl+Shift+E/F/G/X")]])

;; ── Panel view ─────────────────────────────────────────────────

(defn- problem-matches?
  "Filter rule: bare text matches substring of :message or :file.
   Prefix `!` excludes. Case-insensitive."
  [p raw-filter]
  (if (or (nil? raw-filter) (= "" raw-filter))
    true
    (let [q (.toLowerCase (.trim raw-filter))
          exclude (.startsWith q "!")
          needle  (if exclude (vs.core/byte-subs q 1) q)
          haystack (.toLowerCase
                     (str (or (:message p) "") " " (or (:file p) "")))
          hit (>= (.indexOf haystack needle) 0)]
      (if exclude (not hit) hit))))

(defn panel-view [state]
  (when (get state ":panel-open")
    (let [panel-height (or (get state ":panel-height") 200)
          panel-tab (or (get state ":panel-tab") "problems")
          problems (or (get state ":problems") [])
          output (or (get state ":output") [])
          filter-q (or (get state ":panel-filter") "")
          filtered (if (= "" filter-q)
                     problems
                     (filter (fn [p] (problem-matches? p filter-q)) problems))]
      [:div {:class "veil-panel"
             :data-testid "panel"
             :style (str "height:" panel-height "px")}
        [:div {:class "veil-panel-header" :data-testid "panel-header"}
          [:div {:class "veil-panel-tabs"}
            [:span {:class (str "veil-panel-tab"
                               (when (= panel-tab "problems") " veil-panel-tab-active"))
                    :data-tab "problems"
                    :data-testid "panel-tab-problems"
                    :on {:click ["action/set-panel-tab" "problems"]}}
              (str "PROBLEMS"
                   (when (pos? (count problems))
                     (str " (" (count problems) ")")))]
            [:span {:class (str "veil-panel-tab"
                               (when (= panel-tab "output") " veil-panel-tab-active"))
                    :data-tab "output"
                    :data-testid "panel-tab-output"
                    :on {:click ["action/set-panel-tab" "output"]}}
              "OUTPUT"]
            [:span {:class (str "veil-panel-tab"
                               (when (= panel-tab "terminal") " veil-panel-tab-active"))
                    :data-tab "terminal"
                    :data-testid "panel-tab-terminal"
                    :on {:click ["action/set-panel-tab" "terminal"]}}
              "TERMINAL"]]
          [:div {:class "veil-panel-actions"}
            (when (= panel-tab "problems")
              [:input {:class "veil-panel-filter"
                       :data-testid "panel-filter"
                       :type "text"
                       :placeholder "Filter (prefix ! excludes)"
                       :value filter-q
                       :on {:input ["action/panel-filter" :event/target.value]}}])
            (when (= panel-tab "output")
              [:button {:class "veil-panel-btn"
                        :title "Clear Output"
                        :data-testid "panel-clear-output"
                        :on {:click ["action/panel-clear-output"]}}
                "Clear"])
            [:button {:class "veil-panel-btn"
                      :data-testid "panel-close"
                      :title "Close Panel (Ctrl+`)"
                      :on {:click ["action/toggle-panel"]}}
              "\u00d7"]]]
        [:div {:class "veil-panel-content" :data-testid "panel-content"}
          (cond
            (= panel-tab "problems")
            (cond
              (zero? (count problems))
                [:div {:class "veil-panel-empty"} "No problems detected."]
              (and (pos? (count problems)) (zero? (count filtered)))
                [:div {:class "veil-panel-empty"} (str "No matches for '" filter-q "'.")]
              :else
                (mapv (fn [p]
                  (let [sev (or (:severity p) "error")
                        file (:file p)
                        line (or (:line p) 1)]
                    [:div {:class (str "veil-panel-problem veil-sev-" sev)
                           :replicant/key (str file ":" line ":" (:message p))
                           :on {:click ["action/problem-goto"
                                        [(or file "") line]]}}
                      [:span {:class "veil-problem-severity"} sev]
                      [:span {:class "veil-problem-message"} (or (:message p) "")]
                      (when file
                        [:span {:class "veil-problem-file"}
                          (str file ":" line)])])) filtered))

            (= panel-tab "terminal")
            (let [out (or (get state ":terminal-output") "")
                  cmd (or (get state ":terminal-cmd") "")
                  term-id (get state ":terminal-id")
                  raw (get state ":terminal-raw")
                  runs (ansi/parse out)]
              [:div {:class (str "veil-terminal" (when raw " veil-terminal-raw"))
                     :data-testid "terminal"}
                [:pre {:class "veil-terminal-stream"
                       :data-testid "terminal-stream"}
                  (if (and (= "" out) (nil? term-id))
                    "Connecting…"
                    (mapv (fn [i]
                      (let [r (nth runs i)
                            style (str (when (:fg r) (str "color:" (:fg r) ";"))
                                       (when (:bg r) (str "background:" (:bg r) ";"))
                                       (when (:bold r) "font-weight:bold;")
                                       (when (:italic r) "font-style:italic;")
                                       (when (:underline r) "text-decoration:underline;"))]
                        [:span {:replicant/key i
                                :style (if (= "" style) nil style)}
                          (:text r)])) (range (count runs))))]
                (if raw
                  ;; Raw mode — the DOM handler in boot.js owns the
                  ;; keyboard via a focused transparent textarea.
                  [:div {:class "veil-terminal-input veil-terminal-raw-input"}
                    [:span {:class "veil-term-prompt"} "raw"]
                    [:textarea {:class "veil-term-raw-field"
                                :data-testid "terminal-raw-input"
                                :autofocus true
                                :placeholder "Keystrokes pass through to the PTY. Click outside to exit focus."}]
                    [:button {:class "veil-panel-btn veil-panel-btn-on"
                              :title "Exit raw mode"
                              :data-testid "terminal-toggle-raw"
                              :on {:click ["action/terminal-toggle-raw"]}}
                      "raw"]
                    [:button {:class "veil-panel-btn"
                              :data-testid "terminal-clear"
                              :on {:click ["action/terminal-clear"]}}
                      "Clear"]]
                  [:div {:class "veil-terminal-input"}
                    [:span {:class "veil-term-prompt"} "\u276f"]
                    [:input {:class "veil-term-field"
                             :data-testid "terminal-input"
                             :type "text"
                             :value cmd
                             :placeholder "Enter to send — click raw for vim/less/top"
                             :on {:input ["action/terminal-input" :event/target.value]}}]
                    [:button {:class "veil-panel-btn"
                              :title "Raw keystroke mode (for vim/less/top)"
                              :data-testid "terminal-toggle-raw"
                              :on {:click ["action/terminal-toggle-raw"]}}
                      "raw"]
                    [:button {:class "veil-panel-btn"
                              :title "Send Ctrl+C"
                              :data-testid "terminal-sigint"
                              :on {:click ["action/terminal-signal" "\u0003"]}}
                      "^C"]
                    [:button {:class "veil-panel-btn"
                              :data-testid "terminal-clear"
                              :on {:click ["action/terminal-clear"]}}
                      "Clear"]])])

            :else
            (if (zero? (count output))
              [:div {:class "veil-panel-empty"} "No output."]
              (mapv (fn [line]
                [:div {:class "veil-output-line"} line]) output)))]])))

;; ── Status bar view ────────────────────────────────────────────

(defn status-bar-view* [state]
  (let [doc (or (get state ":doc") "")
        lines (.split doc "\n")
        cursor-pos (or (get state ":cursor") 0)
        total-lines (.-length lines)
        cursor-line (loop [i 0 pos 0]
                      (if (>= i (.-length lines))
                        (.-length lines)
                        (let [line-len (.-length (aget lines i))]
                          (if (>= (+ pos line-len) cursor-pos)
                            (inc i)
                            (recur (inc i) (+ pos line-len 1))))))
        cursor-col (loop [i 0 pos 0]
                     (if (>= i (.-length lines))
                       1
                       (let [line-len (.-length (aget lines i))]
                         (if (>= (+ pos line-len) cursor-pos)
                           (inc (- cursor-pos pos))
                           (recur (inc i) (+ pos line-len 1))))))
        file-path (get state ":file")]
    (let [branch (get state ":git-branch")
          problems (or (get state ":problems") [])
          error-count (count (filter (fn [p] (= "error" (or (:severity p) "error"))) problems))
          warn-count  (count (filter (fn [p] (= "warning" (:severity p))) problems))
          modified? (get state ":dirty")
          lang-name (cond
                      (nil? file-path) nil
                      (or (.endsWith file-path ".vs")
                          (.endsWith file-path ".clj")
                          (.endsWith file-path ".cljs")
                          (.endsWith file-path ".cljc")) "Clojure"
                      (or (.endsWith file-path ".js")
                          (.endsWith file-path ".mjs")
                          (.endsWith file-path ".cjs")) "JavaScript"
                      (or (.endsWith file-path ".ts")
                          (.endsWith file-path ".tsx")) "TypeScript"
                      (.endsWith file-path ".md") "Markdown"
                      (.endsWith file-path ".json") "JSON"
                      (.endsWith file-path ".css") "CSS"
                      (.endsWith file-path ".html") "HTML"
                      :else (.toUpperCase (last (.split file-path "."))))]
      [:div {:class "veil-statusbar" :data-testid "statusbar"}
        (when (and branch (not= "" branch))
          [:span {:class "veil-status-branch"
                  :data-testid "status-branch"
                  :title "Click to switch branches"
                  :on {:click ["action/branches-open"]}}
            [:span {:class "veil-status-branch-icon"} "\u2387"]
            [:span branch]])
        ;; Error / warning count — click to open the panel on Problems.
        (when (pos? (count problems))
          [:span {:class "veil-status-problems"
                  :data-testid "status-problems"
                  :title (str (count problems) " problem(s)")
                  :on {:click ["action/problems-focus"]}}
            [:span {:class "veil-status-err"} (str "\u2715 " error-count)]
            [:span {:class "veil-status-warn"} (str "\u26a0 " warn-count)]])
        [:span {:class "veil-cursor-info" :data-testid "cursor-info"}
          (str "Ln " cursor-line ", Col " cursor-col)]
        [:span {:class "veil-line-count" :data-testid "line-count"}
          (str total-lines " lines")]
        (when modified?
          [:span {:class "veil-status-modified" :data-testid "status-modified"
                  :title "Unsaved changes"} "\u25cf"])
        (when lang-name
          [:span {:class "veil-lang" :data-testid "status-lang"} lang-name])
        [:span {:class "veil-status-enc" :data-testid "status-encoding"} "UTF-8"]])))

;; ── Minimap (Phase 26) ─────────────────────────────────────────

(defn- minimap-view
  "A narrow 'sparkline' overview of the document: one row per line,
   colored by what it holds. No text rendering — just colored bars.
   The viewport indicator is the box around the lines currently
   shown by the virtual-viewport editor.
   Disabled for files over 500 lines: the per-row vdom construction
   OOMs the worker (exit 134), even with bucketing."
  [state]
  (let [doc (or (get state ":doc") "")
        lines (.split doc "\n")
        total (.-length lines)
        ;; Bucket: at most ~400 rows; each row covers mm-step lines.
        ;; (One div per line OOMs the worker past ~800 lines, exit 134.)
        ;; NOTE: (/ total 400) returns a Ratio (5/2) which Math/ceil can't
        ;; handle — use integer quot instead.
        mm-max-rows 400
        mm-step (max 1 (quot total mm-max-rows))
        cursor-pos (or (get state ":cursor") 0)
        cursor-line (loop [i 0 pos 0]
                      (if (>= i total)
                        total
                        (let [line-len (.-length (aget lines i))]
                          (if (>= (+ pos line-len) cursor-pos)
                            (inc i)
                            (recur (inc i) (+ pos line-len 1))))))
        viewport-size 60
        view-start (max 1 (- cursor-line (quot viewport-size 2)))
        view-end   (min total (+ view-start viewport-size))
        ;; Per-line kind: :empty :paren :ws :text
        kind-at (fn [i]
                  (let [ln (aget lines i)
                        t  (.trim ln)]
                    (cond
                      (= "" t) "empty"
                      (or (.startsWith t "(defn ") (.startsWith t "(def ")) "def"
                      (.startsWith t ";") "comment"
                      :else "text")))
        ;; Search-match lines (by :from offset → line). Skip when
        ;; there's no active search.
        search (get state ":search")
        match-lines (when (and search (:matches search))
                      (let [matches (:matches search)
                            offsets (loop [i 0 pos 0 acc [0]]
                                      (if (>= i (vs.core/byte-count doc))
                                        acc
                                        (if (= "\n" (vs.core/byte-subs doc i (inc i)))
                                          (recur (inc i) (inc i) (conj acc (inc i)))
                                          (recur (inc i) pos acc))))]
                        (into #{}
                          (map (fn [m]
                                 (let [from (:from m)]
                                   (loop [lo 0 hi (dec (count offsets))]
                                     (if (>= lo hi)
                                       (inc lo)
                                       (let [mid (bit-shift-right (+ lo hi 1) 1)]
                                         (if (<= (nth offsets mid) from)
                                           (recur mid hi)
                                           (recur lo (dec mid))))))))
                               matches))))
        ;; Problem lines for the current file (Phase 33.5) — a map of
        ;; line → severity so the minimap can draw red/yellow ticks
        ;; alongside the existing content rows.
        file-path (get state ":file")
        problems (or (get state ":problems") [])
        problem-lines (loop [i 0 out {}]
                        (if (>= i (count problems))
                          out
                          (let [p (nth problems i)
                                pf (:file p)
                                pl (or (:line p) 1)
                                sev (or (:severity p) "error")]
                            (recur (inc i)
                                   (if (and pf (= pf file-path))
                                     (if (and (get out pl)
                                              (= (get out pl) "error"))
                                       out  ; keep the worst severity
                                       (assoc out pl sev))
                                     out)))))]
    ;; The per-row vdom OOMs the worker past ~500 lines (exit 134).
    ;; Skip the minimap entirely for large files.
    (when (<= total 500)
      [:div {:class "veil-minimap" :data-testid "minimap"
            ;; Single delegated click handler for all rows (see row note above).
            :on {:click ["action/goto-line" :event/target.data-line]}}
      (mapv (fn [i]
        (let [n1 (inc i)
              k (kind-at i)
              in-view (and (>= n1 view-start) (< n1 view-end))
              match? (and match-lines (contains? match-lines n1))
              cursor? (= n1 cursor-line)
              prob (get problem-lines n1)
              cls (str "veil-mm-row veil-mm-" k
                       (when in-view " veil-mm-in-view")
                       (when match? " veil-mm-match")
                       (when cursor? " veil-mm-cursor")
                       (when prob (str " veil-mm-prob-" prob)))]
          [:div {:class cls
                 :replicant/key i
                 ;; NOTE: no per-row :on handler — 200 rows × click handlers OOMs the worker on file switch
                 ;; (exit 134). Clicks are delegated to the minimap container, which reads :data-line.
                 ;; :data-line is the bucket's first line (1-based); the row aggregates mm-step lines.
                 :data-line n1
                 :title (when prob
                          (or (some (fn [p]
                                      (when (and (= (:file p) file-path)
                                                 (= (or (:line p) 1) n1))
                                        (:message p)))
                                    problems)
                              ""))}])) (range 0 total mm-step))])))

;; ── Markdown preview (Phase 30) ────────────────────────────────

(defn- markdown? [file-path]
  (and file-path
       (or (.endsWith file-path ".md")
           (.endsWith file-path ".markdown"))))

(defn- preview-view [state]
  (let [doc (or (get state ":doc") "")]
    [:div {:class "veil-preview" :data-testid "markdown-preview"}
      (vec (cons :div (cons {:class "veil-md-root"} (md/render doc))))]))

(defn- preview-toggle-button [state]
  (let [file (get state ":file")]
    (when (markdown? file)
      [:button {:class (str "veil-preview-btn"
                            (when (get state ":preview-mode")
                              " veil-preview-btn-on"))
                :data-testid "preview-toggle"
                :title "Toggle Markdown preview (Ctrl+Shift+V)"
                :on {:click ["action/toggle-preview"]}}
        "\ud83d\udc41"])))  ; eye

;; ── Peek flyout (Phase 34.3) ───────────────────────────────────

(defn- peek-view [state]
  (let [p (get state ":peek")]
    (when p
      [:div {:class "veil-peek-backdrop"
             :data-testid "peek-backdrop"
             :on {:click ["action/peek-close"]}}
        [:div {:class "veil-peek"
               :data-testid "peek"
               :on {:click ["noop"]}}
          [:div {:class "veil-peek-header"}
            [:span {:class "veil-peek-sym"} (:symbol p)]
            [:span {:class "veil-peek-line"}
              (str "line " (:line p))]
            [:button {:class "veil-panel-btn"
                      :title "Jump to definition"
                      :data-testid "peek-jump"
                      :on {:click ["action/goto-definition" (:symbol p)]}}
              "Go"]
            [:button {:class "veil-panel-btn"
                      :title "Close (Esc)"
                      :data-testid "peek-close"
                      :on {:click ["action/peek-close"]}}
              "\u2715"]]
          [:pre {:class "veil-peek-body"} (:source p)]]])))

;; ── Hover tooltip (Phase 27) ───────────────────────────────────

(defn- hover-tooltip-view [state]
  (let [h (get state ":hover")]
    (when (and h (:symbol h))
      [:div {:class "veil-hover-tooltip"
             :data-testid "hover-tooltip"
             :style (str "left:" (or (:x h) 0) "px; top:" (or (:y h) 0) "px")}
        [:div {:class "veil-hover-sym"} (:symbol h)]
        [:div {:class "veil-hover-doc"} (:doc h)]])))

;; ── Search-bar view (Ctrl+F) ───────────────────────────────────

(defn- search-bar-view [state]
  (let [s (get state ":search")]
    (when (and s (:open s))
      (let [matches (or (:matches s) [])
            idx (or (:index s) -1)
            count-text (cond
                         (zero? (count matches)) (if (= "" (or (:query s) "")) "" "No matches")
                         :else (str (inc idx) " of " (count matches)))
            replace-mode (:replace-mode s)
            flag-btn (fn [k label title]
                       [:button {:class (str "veil-search-flag"
                                             (when (get s k) " veil-search-flag-on"))
                                 :title title
                                 :data-testid (str "search-flag-" (name k))
                                 :on {:click [(cond
                                                (= k :case-sensitive) "action/search-toggle-case"
                                                (= k :regex)          "action/search-toggle-regex"
                                                (= k :whole-word)     "action/search-toggle-word")]}}
                         label])]
        [:div {:class "veil-search-bar" :data-testid "search-bar"}
          [:div {:class "veil-search-row"}
            [:input {:class "veil-search-input"
                     :data-testid "search-input"
                     :type "text"
                     :autofocus true
                     :placeholder "Find"
                     :value (or (:query s) "")
                     :on {:input ["action/search-query" :event/target.value]}}]
            (flag-btn :case-sensitive "Aa" "Match case")
            (flag-btn :whole-word "\u2423W" "Whole word")
            (flag-btn :regex ".*" "Regex")
            [:span {:class "veil-search-count"
                    :data-testid "search-count"} count-text]
            [:button {:class "veil-search-nav"
                      :title "Previous (Shift+Enter)"
                      :data-testid "search-prev"
                      :on {:click ["action/search-prev"]}} "\u2191"]
            [:button {:class "veil-search-nav"
                      :title "Next (Enter)"
                      :data-testid "search-next"
                      :on {:click ["action/search-next"]}} "\u2193"]
            [:button {:class "veil-search-close"
                      :title "Close (Escape)"
                      :data-testid "search-close"
                      :on {:click ["action/search-close"]}} "\u2715"]]
          (when replace-mode
            [:div {:class "veil-search-row"}
              [:input {:class "veil-search-input"
                       :data-testid "search-replace-input"
                       :type "text"
                       :placeholder "Replace"
                       :value (or (:replace s) "")
                       :on {:input ["action/search-replace-input" :event/target.value]}}]
              [:button {:class "veil-search-nav"
                        :title "Replace"
                        :data-testid "search-replace-one"
                        :on {:click ["action/search-replace-one"]}} "R"]
              [:button {:class "veil-search-nav"
                        :title "Replace All"
                        :data-testid "search-replace-all"
                        :on {:click ["action/search-replace-all"]}} "R*"]])]))))

;; ── Palette overlay view ───────────────────────────────────────

(defn- palette-placeholder [mode]
  (cond
    (= :files mode) "Go to File…"
    (= :goto mode)  "Go to Line…"
    :else           "Type a command"))

(defn- palette-view [state]
  (let [p (get state ":palette")]
    (when (and p (:open p))
      (let [items (:items p)
            selected (or (:selected p) 0)
            query (or (:query p) "")
            mode (:mode p)]
        [:div {:class "veil-cmd-palette"
               :data-testid "palette"
               :on {:click ["action/palette-close"]}}
          [:div {:class "veil-palette-box"
                 :data-testid "palette-box"
                 :on {:click ["noop"]}}  ; prevent backdrop-close when clicking box
            [:input {:class "veil-palette-input"
                     :data-testid "palette-input"
                     :type "text"
                     :autofocus true
                     :placeholder (palette-placeholder mode)
                     :value query
                     :on {:input ["action/palette-query" :event/target.value]}}]
            [:div {:class "veil-palette-items" :data-testid "palette-items"}
              (if (zero? (count items))
                [:div {:class "veil-palette-empty"} "No matches"]
                (mapv (fn [i]
                  (let [it (nth items i)
                        active (= i selected)]
                    [:div {:class (str "veil-palette-item"
                                       (when active " veil-palette-item-active"))
                           :replicant/key (:id it)
                           :data-testid (str "palette-item-" i)
                           :on {:click ["action/palette-pick" i]}}
                      [:span (:name it)]
                      (when (:keybinding it)
                        [:span {:class "veil-palette-keybinding"} (:keybinding it)])])) (range (count items))))]]]))))

;; ── Rename prompt (Phase 33.6) ─────────────────────────────────

(defn- rename-prompt-view [state]
  (let [p (get state ":rename-prompt")]
    (when p
      (let [doc (or (get state ":doc") "")
            from (:from p)
            ;; Quick preview of how many occurrences will be renamed.
            matches (fsearch/find-matches
                      doc from
                      {:case-sensitive true :whole-word true :regex false})
            n (count matches)]
        [:div {:class "veil-cmd-palette"
               :data-testid "rename-backdrop"
               :on {:click ["action/rename-cancel"]}}
          [:div {:class "veil-palette-box"
                 :data-testid "rename-prompt"
                 :on {:click ["noop"]}}
            [:div {:class "veil-ft-prompt-title"}
              (str "Rename " from " (" n " occurrence" (if (= n 1) "" "s") ")")]
            [:input {:class "veil-palette-input"
                     :data-testid "rename-input"
                     :type "text"
                     :autofocus true
                     :placeholder "New name"
                     :value (or (:input p) "")
                     :on {:input ["action/rename-input" :event/target.value]}}]
            [:div {:class "veil-ft-prompt-actions"}
              [:button {:class "veil-panel-btn"
                        :data-testid "rename-cancel"
                        :on {:click ["action/rename-cancel"]}}
                "Cancel"]
              [:button {:class "veil-scm-commit-btn"
                        :data-testid "rename-submit"
                        :on {:click ["action/rename-submit"]}}
                "Rename"]]]]))))

;; ── Diff viewer (Phase 33.4) ───────────────────────────────────

(defn- diff-row
  "Render one diff row as two columns. :ctx spans both."
  [row]
  (let [kind (:kind row)
        left (:left-line row)
        right (:right-line row)
        text (or (:text row) "")]
    (cond
      (= :del kind)
      [:div {:class "veil-diff-row veil-diff-del"}
        [:span {:class "veil-diff-num"} (if left (str left) "")]
        [:span {:class "veil-diff-sign"} "-"]
        [:span {:class "veil-diff-text"} text]
        [:span {:class "veil-diff-num"} ""]
        [:span {:class "veil-diff-sign"} ""]
        [:span {:class "veil-diff-text veil-diff-empty"} ""]]

      (= :add kind)
      [:div {:class "veil-diff-row veil-diff-add"}
        [:span {:class "veil-diff-num"} ""]
        [:span {:class "veil-diff-sign"} ""]
        [:span {:class "veil-diff-text veil-diff-empty"} ""]
        [:span {:class "veil-diff-num"} (if right (str right) "")]
        [:span {:class "veil-diff-sign"} "+"]
        [:span {:class "veil-diff-text"} text]]

      :else
      [:div {:class "veil-diff-row veil-diff-ctx"}
        [:span {:class "veil-diff-num"} (if left (str left) "")]
        [:span {:class "veil-diff-sign"} " "]
        [:span {:class "veil-diff-text"} text]
        [:span {:class "veil-diff-num"} (if right (str right) "")]
        [:span {:class "veil-diff-sign"} " "]
        [:span {:class "veil-diff-text"} text]])))

(defn- diff-viewer [state]
  (let [dv (get state ":diff-viewer")]
    (when dv
      (let [hunks (or (:hunks dv) [])
            sum (diff/summary hunks)
            added (:added sum)
            removed (:removed sum)]
        [:div {:class "veil-diff-backdrop"
               :data-testid "diff-backdrop"
               :on {:click ["action/scm-diff-close"]}}
          [:div {:class "veil-diff-modal"
                 :data-testid "diff-modal"
                 :on {:click ["noop"]}}
            [:div {:class "veil-diff-header"}
              [:span {:class "veil-diff-title"} (:file dv)]
              [:span {:class "veil-diff-stat"}
                [:span {:class "veil-diff-stat-add"} (str "+" added)]
                " "
                [:span {:class "veil-diff-stat-del"} (str "-" removed)]]
              [:button {:class "veil-panel-btn"
                        :data-testid "diff-close"
                        :on {:click ["action/scm-diff-close"]}}
                "\u2715"]]
            [:div {:class "veil-diff-body"}
              (if (zero? (count hunks))
                [:div {:class "veil-diff-empty"} "No changes in this file."]
                (mapv (fn [h-idx]
                  (let [h (nth hunks h-idx)]
                    [:div {:class "veil-diff-hunk"
                           :replicant/key h-idx}
                      [:div {:class "veil-diff-hunk-header"}
                        (:header h)
                        (when (not= "" (or (:section h) ""))
                          [:span {:class "veil-diff-hunk-section"}
                            (str "  " (:section h))])]
                      (mapv (fn [r-idx]
                        (let [row (nth (:rows h) r-idx)]
                          [:div {:replicant/key r-idx}
                            (diff-row row)])) (range (count (:rows h))))])) (range (count hunks))))]]]))))

;; ── File-tree context menu + prompt (Phase 33.3) ───────────────

(defn- ft-context-menu-view [state]
  (let [m (get state ":ft-menu")]
    (when m
      (let [path (:path m)
            parent (if (.includes path "/")
                     (vs.core/byte-subs path 0 (vs.core/byte-last-index-of path "/"))
                     "")]
        [:div {:class "veil-ft-menu-backdrop"
               :data-testid "ft-menu-backdrop"
               :on {:click ["action/ft-context-close"]}}
          [:div {:class "veil-ft-menu"
                 :data-testid "ft-menu"
                 :style (str "left:" (:x m) "px; top:" (:y m) "px")
                 :on {:click ["noop"]}}
            [:div {:class "veil-ft-menu-item"
                   :data-testid "ft-menu-new-file"
                   :on {:click ["action/ft-new-file" parent]}}
              "New File…"]
            [:div {:class "veil-ft-menu-item"
                   :data-testid "ft-menu-new-dir"
                   :on {:click ["action/ft-new-dir" parent]}}
              "New Folder…"]
            [:div {:class "veil-ft-menu-sep"}]
            [:div {:class "veil-ft-menu-item"
                   :data-testid "ft-menu-rename"
                   :on {:click ["action/ft-rename-start" path]}}
              "Rename…"]
            [:div {:class "veil-ft-menu-item veil-ft-menu-dangerous"
                   :data-testid "ft-menu-delete"
                   :on {:click ["action/ft-delete" path]}}
              (str "Delete  " path)]]]))))

(defn- ft-prompt-view [state]
  (let [p (get state ":ft-prompt")]
    (when p
      (let [kind (:kind p)
            title (cond
                    (= kind "new-file") "New file"
                    (= kind "new-dir")  "New folder"
                    (= kind "rename")   "Rename"
                    :else               "File")
            placeholder (cond
                          (= kind "new-file") "Relative path, e.g. src/hello.vs"
                          (= kind "new-dir")  "Relative path, e.g. src/util"
                          (= kind "rename")   "New path"
                          :else "")
            input (or (:input p) "")]
        [:div {:class "veil-cmd-palette"
               :data-testid "ft-prompt-backdrop"
               :on {:click ["action/ft-prompt-cancel"]}}
          [:div {:class "veil-palette-box"
                 :data-testid "ft-prompt"
                 :on {:click ["noop"]}}
            [:div {:class "veil-ft-prompt-title"} title]
            [:input {:class "veil-palette-input"
                     :data-testid "ft-prompt-input"
                     :type "text"
                     :autofocus true
                     :placeholder placeholder
                     :value input
                     :on {:input ["action/ft-prompt-input" :event/target.value]}}]
            [:div {:class "veil-ft-prompt-actions"}
              [:button {:class "veil-panel-btn"
                        :data-testid "ft-prompt-cancel"
                        :on {:click ["action/ft-prompt-cancel"]}}
                "Cancel"]
              [:button {:class "veil-scm-commit-btn"
                        :data-testid "ft-prompt-submit"
                        :on {:click ["action/ft-prompt-submit"]}}
                (cond
                  (= kind "rename") "Rename"
                  :else             "Create")]]]]))))

;; ── Breadcrumbs (Phase 32) ─────────────────────────────────────

(defn- nearest-symbol
  "Scan from line `target` backward looking for a (defn NAME or
   (def NAME form and return its name, or nil when no enclosing
   def is found."
  [doc target-line]
  (when (and doc (pos? (vs.core/byte-count doc)))
    (let [lines (.split doc "\n")
          n (.-length lines)
          t (max 0 (min target-line (dec n)))]
      (loop [i t]
        (if (< i 0)
          nil
          (let [ln (aget lines i)
                trimmed (.trim ln)]
            ;; Match (defn <name> or (def <name> at the very start of
            ;; the trimmed line, stopping at the first whitespace.
            (cond
              (.startsWith trimmed "(defn ")
                (let [rest (vs.core/byte-subs trimmed 6)
                      sp (or (vs.core/byte-index-of rest " ") -1)
                      name (if (< sp 0) rest (vs.core/byte-subs rest 0 sp))
                      name (.trim (.replace name (js/RegExp. "^-+") ""))]
                  (if (> (count name) 0) name (recur (dec i))))
              (.startsWith trimmed "(def ")
                (let [rest (vs.core/byte-subs trimmed 5)
                      sp (or (vs.core/byte-index-of rest " ") -1)
                      name (if (< sp 0) rest (vs.core/byte-subs rest 0 sp))]
                  (if (> (count name) 0) name (recur (dec i))))
              :else (recur (dec i)))))))))

(defn- path-segments [path]
  (if (or (nil? path) (= "" path))
    []
    (filter (fn [s] (not= "" s)) (.split path "/"))))

(defn- bc-seg-dropdown-view [state]
  "Dropdown rendered underneath the clicked breadcrumb segment.
   Contents depend on what was clicked — folder → sibling entries,
   file (last seg) → symbols in the file."
  (let [bc (get state ":bc-dropdown")]
    (when bc
      [:div {:class "veil-bc-dropdown"
             :data-testid "bc-dropdown"
             :style (str "left:" (:x bc) "px; top:" (:y bc) "px")}
        (if (and (= :folder (:kind bc)) (nil? (:items bc)))
          [:div {:class "veil-bc-dropdown-empty"} "(empty folder)"]
          (mapv (fn [i]
            (let [it (nth (:items bc) i)]
              [:div {:class "veil-bc-dropdown-item"
                     :replicant/key i
                     :data-testid (str "bc-item-" (:id it))
                     :on {:click [(:action it) (:arg it)]}}
                (:name it)])) (range (count (:items bc)))))])))

(defn- breadcrumbs-view [state]
  ;; Simplified: show path segments only. The previous version split the
  ;; entire doc on every render to find the cursor line and nearest symbol,
  ;; allocating thousands of strings (leaks without GC, 1-2s latency).
  (let [file (get state ":file")
        root (or (get state ":root") "")
        segs (path-segments file)]
    (when (pos? (count segs))
      (let [segs-count (count segs)]
        [:div {:class "veil-breadcrumbs" :data-testid "breadcrumbs"}
          (when (not= "" root)
            [:span {:class "veil-bc-root"} root])
          (mapv (fn [i]
            (let [seg (nth segs i)
                  prefix (loop [j 0 p ""]
                           (if (> j i)
                             p
                             (recur (inc j) (if (= p "")
                                              (nth segs j)
                                              (str p "/" (nth segs j))))))
                  is-file (= i (dec segs-count))
                  testid (str "bc-seg-" i)]
              [:span {:class "veil-bc-seg veil-bc-clickable"
                      :replicant/key i
                      :data-testid testid
                      :on {:click ["action/bc-click"
                                   [(if is-file "file" "folder")
                                    prefix i testid]]}}
                [:span {:class "veil-bc-sep"} "\u276f"]
                [:span seg]])) (range segs-count))]))))

(defn root-view [state]
  (let [file-path (get state ":file")
        root-name (or (get state ":root") "editor")
        dirty (get state ":dirty")
        sidebar-open (not= false (get state ":sidebar-open"))
        has-tree (pos? (count (or (get state ":file-tree") [])))]
    [:div {:class "veil-app" :data-testid "veil-app"}
      ;; Titlebar
      [:div {:class "veil-titlebar" :data-testid "titlebar"}
        [:button {:class "veil-sidebar-toggle"
                  :data-testid "sidebar-toggle"
                  :on {:click ["action/toggle-sidebar"]}}
          (if sidebar-open "◀" "▶")]
        [:span {:class "veil-root-name"} root-name]
        [:span {:class "veil-filename" :data-testid "filename"}
          (or file-path root-name)]
        (when dirty
          [:span {:class "veil-dirty" :data-testid "dirty-indicator"} " \u25cf"])
        (preview-toggle-button state)]
      ;; Tab bar
      (tab-bar-view state)
      ;; Breadcrumbs (Phase 32) — project / folder / file  plus optional
      ;; symbol context derived from the current line's nearest (defn/def …).
      (breadcrumbs-view state)
      ;; Main
      [:div {:class "veil-main"}
        (when has-tree
          (activity-bar-view state))
        (when (and sidebar-open has-tree)
          (let [activity-view (or (get state ":activity-view") "explorer")]
            (cond
              (= activity-view "search")     (search-sidebar-view state)
              (= activity-view "scm")        (scm-sidebar-view state)
              (= activity-view "extensions") (extensions-sidebar-view state)
              (= activity-view "settings")   (settings-sidebar-view state)
              :else                          (sidebar-view state))))
        (if (and (not file-path) has-tree)
          (welcome-view)
          [:div {:class "veil-editor-column"}
            (search-bar-view state)
            (let [show-preview (and (markdown? file-path)
                                    (get state ":preview-mode"))]
              (if show-preview
                [:div {:class "veil-editor-split" :data-testid "editor-split"}
                  (editor-content-view state)
                  (preview-view state)]
                (editor-content-view state)))])]
      ;; Bottom panel
      (panel-view state)
      ;; Status bar
      (status-bar-view state)
      ;; Palette overlay (Ctrl+Shift+P / Ctrl+P) — rendered last so it stacks on top
      (palette-view state)
      ;; Hover tooltip — positioned absolutely near the cursor
      (hover-tooltip-view state)
      ;; File-tree context menu + prompt (Phase 33.3)
      (ft-context-menu-view state)
      (ft-prompt-view state)
      ;; Diff viewer (Phase 33.4)
      (diff-viewer state)
      ;; Rename prompt (Phase 33.6)
      (rename-prompt-view state)
      ;; Peek flyout (Phase 34.3)
      (peek-view state)
      ;; Breadcrumb dropdown (Phase 34.7)
      (bc-seg-dropdown-view state)]))
