(ns veil.app.theme
  "Color theme definitions for the Veil code editor.

   Uses the Catppuccin Mocha palette. Maps token types to CSS class names.

   Phase 19 of the Veil code editor." {:vs/lang true})

;; ── Catppuccin Mocha palette ─────────────────────────────────────

(def catppuccin-mocha
  {:keyword  "#cba6f7"   ;; mauve
   :string   "#a6e3a1"   ;; green
   :comment  "#585b70"   ;; surface2
   :number   "#fab387"   ;; peach
   :special  "#89b4fa"   ;; blue
   :paren    "#6c7086"   ;; overlay0
   :symbol   "#cdd6f4"   ;; text
   :operator "#89dceb"}) ;; sky

;; ── Token CSS class mapping ──────────────────────────────────────

(defn token-class
  "Returns the CSS class name for a given token type keyword.
   E.g., :keyword -> \"tok-keyword\", :string -> \"tok-string\"."
  [token-type]
  (str "tok-" (name token-type)))
