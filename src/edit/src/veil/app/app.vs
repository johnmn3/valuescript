(ns veil.app
  "Veil editor application — renders from shared atom state using Replicant.

   This is the main editor application, following the same pattern as
   valuescript.inspector.app. All view functions return hiccup. Nexus handles
   action dispatch and effects. The vs runtime compiles this and serves
   it to the browser via PeerServer." {:vs/lang true}
  (:require [vs.replicant :as r]
            [vs.nexus :as nx]
            [veil.app.tabs :as tabs]
            [veil.app.highlight :as highlight]
            [veil.app.theme :as theme])
  (:refer-clojure :exclude [aget]))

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
     (let [doc (or (get state ":doc") "")
           new-doc (str (.slice doc 0 from) text (.slice doc to))
           new-cursor (+ from (.-length (or text "")))
           dirty (not= new-doc (get state ":original-doc"))]
       [["effect/swap-in" [":doc"] new-doc]
        ["effect/swap-in" [":cursor"] new-cursor]
        ["effect/swap-in" [":dirty"] dirty]]))

   "action/save"
   (fn [state _]
     [["effect/save-file"]])

   "action/set-activity-view"
   (fn [state view]
     [["effect/swap-in" [":activity-view"] view]])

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
     [["effect/prev-tab"]])})

;; ── Nexus Effects (impure: interact with peer, fetch, DOM) ─────

(def effects
  {"effect/swap-in"
   (fn [ctx store path value]
     (store (fn [s] (assoc-in s path value))))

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
                            new-tab (tabs/active-tab new-ts)]
                        (assoc s
                          ":doc" (:doc new-tab)
                          ":original-doc" (:original-doc new-tab)
                          ":file" (:file new-tab)
                          ":cursor" (:cursor new-tab)
                          ":scroll" (:scroll new-tab)
                          ":dirty" (:dirty new-tab)
                          ":tabs" (:tabs new-ts)
                          ":active-tab" (:active new-ts))))))))))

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
           s)))))})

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

(defn file-tree-view [tree expanded current-file depth]
  (for [item tree]
    [:div {:replicant/key (:path item)}
      (file-tree-item (if (and (= "file" (:type item))
                               (= (:path item) current-file))
                        (assoc item :active true)
                        item)
                      expanded depth)
      (when (and (= "dir" (:type item))
                 (get expanded (:path item))
                 (:children item))
        (file-tree-view (:children item) expanded current-file (inc depth)))]))

;; ── Activity bar view ──────────────────────────────────────────

(defn activity-bar-view [state]
  (let [active-view (or (get state ":activity-view") "explorer")]
    [:div {:class "veil-activitybar" :data-testid "activitybar"}
      [:div {:class (str "veil-ab-icon" (when (= active-view "explorer") " veil-ab-active"))
             :data-testid "ab-explorer"
             :title "Explorer (Ctrl+Shift+E)"
             :on {:click ["action/set-activity-view" "explorer"]}}
        "\ud83d\udcc1"]
      [:div {:class (str "veil-ab-icon" (when (= active-view "search") " veil-ab-active"))
             :data-testid "ab-search"
             :title "Search (Ctrl+Shift+F)"
             :on {:click ["action/set-activity-view" "search"]}}
        "\ud83d\udd0d"]
      [:div {:class "veil-ab-spacer"}]
      [:div {:class "veil-ab-icon"
             :data-testid "ab-settings"
             :title "Settings"
             :on {:click ["action/set-activity-view" "settings"]}}
        "\u2699\ufe0f"]]))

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

;; ── Sidebar view ───────────────────────────────────────────────

(defn sidebar-view [state]
  (let [tree (or (get state ":file-tree") [])
        expanded (or (get state ":sidebar-expanded") {})
        current-file (get state ":file")]
    [:div {:class "veil-sidebar" :data-testid "sidebar"}
      [:div {:class "veil-sidebar-header"} "FILES"]
      [:div {:class "veil-file-tree" :data-testid "file-tree"}
        (file-tree-view tree expanded current-file 0)]]))

;; ── Editor content view ────────────────────────────────────────

(defn editor-line [line-text line-num cursor-line lang file-path]
  (let [cls (if (= line-num cursor-line) "veil-line veil-line-active" "veil-line")]
    (if (= "" line-text)
      [:div {:class cls
             :data-testid (str "line-" line-num)
             :data-line line-num}
        "\u200b"]
      ;; Try CST nodes first — already in slab, no allocation
      (let [cst-nodes (when file-path (get-cst-line-tokens file-path line-num))
            tokens (or cst-nodes
                       (case lang
                         :clojure (highlight/tokenize-clj line-text)
                         :javascript (highlight/tokenize-js line-text)
                         [{:text line-text :type :symbol}]))]
        [:div {:class cls
               :data-testid (str "line-" line-num)
               :data-line line-num}
          (for [tok tokens]
            ;; CST nodes have :raw/:type, tokenizer has :text/:type
            [:span {:class (theme/token-class (:type tok))}
              (or (:raw tok) (:text tok))])]))))

(defn gutter-line [line-num cursor-line]
  (let [cls (if (= line-num cursor-line) "veil-gutter-line veil-gutter-active" "veil-gutter-line")]
    [:div {:class cls :data-testid (str "gutter-line-" line-num)} (str line-num)]))

(defn editor-content-view [state]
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
        viewport-end (min total-lines (+ viewport-start viewport-size))]
    [:div {:class "veil-editor-area" :data-testid "editor-area"}
      ;; Gutter
      [:div {:class "veil-gutters" :data-testid "gutter"}
        (for [i (range viewport-start viewport-end)]
          [:div {:replicant/key i}
            (gutter-line (inc i) cursor-line)])]
      ;; Content
      [:div {:class "veil-scroller" :data-testid "scroller"}
        [:div {:class "veil-content"
               :contenteditable "true"
               :spellcheck "false"
               :data-testid "content"}
          (for [i (range viewport-start viewport-end)]
            [:div {:replicant/key i}
              (editor-line (aget lines i) (inc i) cursor-line lang file-path)])]]]))

;; ── Tab bar view ──────────────────────────────────────────────

(defn tab-bar-view [state]
  (let [tab-list (or (get state ":tabs") [])
        active (or (get state ":active-tab") 0)]
    (when (pos? (count tab-list))
      [:div {:class "veil-tabbar" :data-testid "tabbar"}
        (for [i (range (count tab-list))]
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
                        :on {:click ["action/close-tab" i]}} "\u00d7"]]))])))

;; ── Welcome view ───────────────────────────────────────────────

(defn welcome-view []
  [:div {:class "veil-welcome" :data-testid "welcome"}
    [:h2 "Veil Editor"]
    [:p "Select a file from the sidebar to start editing."]])

;; ── Panel view ─────────────────────────────────────────────────

(defn panel-view [state]
  (when (get state ":panel-open")
    (let [panel-height (or (get state ":panel-height") 200)
          panel-tab (or (get state ":panel-tab") "problems")
          problems (or (get state ":problems") [])
          output (or (get state ":output") [])]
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
              "PROBLEMS"]
            [:span {:class (str "veil-panel-tab"
                               (when (= panel-tab "output") " veil-panel-tab-active"))
                    :data-tab "output"
                    :data-testid "panel-tab-output"
                    :on {:click ["action/set-panel-tab" "output"]}}
              "OUTPUT"]]
          [:div {:class "veil-panel-actions"}
            [:button {:data-testid "panel-close"
                      :title "Close Panel"
                      :on {:click ["action/toggle-panel"]}}
              "\u00d7"]]]
        [:div {:class "veil-panel-content" :data-testid "panel-content"}
          (if (= panel-tab "problems")
            (if (zero? (count problems))
              [:div {:class "veil-panel-empty"} "No problems detected."]
              (for [p problems]
                [:div {:class "veil-panel-problem"}
                  [:span {:class "veil-problem-severity"} (or (:severity p) "error")]
                  [:span {:class "veil-problem-message"} (or (:message p) "")]
                  (when (:file p)
                    [:span {:class "veil-problem-file"} (str (:file p) ":" (or (:line p) 1))])]))
            (for [line output]
              [:div {:class "veil-output-line"} line]))]])))

;; ── Status bar view ────────────────────────────────────────────

(defn status-bar-view [state]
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
    [:div {:class "veil-statusbar" :data-testid "statusbar"}
      [:span {:class "veil-cursor-info" :data-testid "cursor-info"}
        (str "Ln " cursor-line ", Col " cursor-col)]
      [:span {:class "veil-line-count" :data-testid "line-count"}
        (str total-lines " lines")]
      (when file-path
        [:span {:class "veil-lang"}
          (.toUpperCase (last (.split file-path ".")))])]))

;; ── Root view ──────────────────────────────────────────────────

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
        (when file-path
          [:span {:class "veil-breadcrumb"} (str " / " file-path)])
        [:span {:class "veil-filename" :data-testid "filename"}
          (or file-path root-name)]
        (when dirty
          [:span {:class "veil-dirty" :data-testid "dirty-indicator"} " \u25cf"])]
      ;; Tab bar
      (tab-bar-view state)
      ;; Main
      [:div {:class "veil-main"}
        (when has-tree
          (activity-bar-view state))
        (when (and sidebar-open has-tree)
          (let [activity-view (or (get state ":activity-view") "explorer")]
            (if (= activity-view "search")
              (search-sidebar-view state)
              (sidebar-view state))))
        (if (and (not file-path) has-tree)
          (welcome-view)
          (editor-content-view state))]
      ;; Bottom panel
      (panel-view state)
      ;; Status bar
      (status-bar-view state)]))
