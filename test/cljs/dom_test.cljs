(ns dom-test
    "CLJSJ Phase 3: the DOM a ClojureScript program reaches through js/document and js/window, served by vs.dom with no
   page (the shadow document is the document; docs/cljs-compat/design.md §4.4). Hiccup rendered to nodes, listeners
   firing through dispatch (bubbling, stopPropagation), attributes, classList, style, text, removal; history
   pushState / back with popstate on the virtual location stack."
    (:require [clojure.string]
              [clojure.test :refer [deftest is]]))

(defn render
      "hiccup -> a DOM node: [:tag {attrs, :on-<event> fn} children…], strings and numbers as text nodes"
      [h]
      (cond
       (vector? h)
       (let [tag (name (first h))
             attrs (if (map? (second h)) (second h) {})
             kids (if (map? (second h)) (drop 2 h) (rest h))
             el (.createElement js/document tag)]
            (doseq [[k v] attrs]
                   (let [k (name k)]
                        (if (clojure.string/starts-with? k "on-")
                            (.addEventListener el (subs k 3) v)
                            (.setAttribute el k v))))
            (doseq [k kids]
                   (if (seq? k)
                       (doseq [x k] (.appendChild el (render x)))
                       (.appendChild el (render k))))
            el)
       :else (.createTextNode js/document (str h))))

(def log (atom []))

(deftest render-and-listen
         (let [app (.getElementById js/document "app")
               btn (render [:button {:id "b" :class "primary" :on-click (fn [e] (swap! log conj [:button (.-type e)]))} "Go"])
               box (render [:div {:class "box" :on-click (fn [e] (swap! log conj [:box (.-id (.-target e))]))}
                            [:p "hello " [:b "world"]]
                            [:ul (for [i [1 2 3]] [:li i])]])]
              (.appendChild box btn)
              (.appendChild app box)
    ;; the button's two attributes are not compared as text: a map's entries come in its own order here, not the
    ;; insertion order of ClojureScript's array maps (docs/cljs-compat/design.md, the measured defects)
              (is (= "<div class=\"box\"><p>hello <b>world</b></p><ul><li>1</li><li>2</li><li>3</li></ul>"
                     (subs (.-innerHTML app) 0 (count "<div class=\"box\"><p>hello <b>world</b></p><ul><li>1</li><li>2</li><li>3</li></ul>"))))
              (is (= ["b" "primary" "Go"] [(.getAttribute btn "id") (.getAttribute btn "class") (.-textContent btn)]))
              (is (= 2 (.-length (.-attributes btn))))
              (is (= "hello world123Go" (.-textContent box)))
              (is (= btn (.querySelector js/document "#b")))
              (is (= 3 (.-length (.querySelectorAll box "li"))))
              (is (= "B" (.-tagName (.-firstElementChild (.-firstChild box)))))
    ;; a click on the button bubbles to the box
              (.click btn)
              (is (= [[:button "click"] [:box "b"]] @log))
    ;; stopPropagation keeps it at the button
              (.addEventListener btn "click" (fn [e] (.stopPropagation e)))
              (reset! log [])
              (.click btn)
              (is (= [[:button "click"]] @log))))

(deftest attributes-and-style
         (let [btn (.getElementById js/document "b")]
              (.add (.-classList btn) "active")
              (is (= "primary active" (.getAttribute btn "class")))
              ;; splint/disable reason: DOMTokenList.contains, not a String method —
              ;; clojure.string/includes? does not apply to a DOMTokenList.
              #_{:splint/disable [style/prefer-clj-string]}
              (is (.contains (.-classList btn) "active"))
              (.remove (.-classList btn) "primary")
              (is (= "active" (.-className btn)))
              (set! (.. btn -style -backgroundColor) "red")
              (.setProperty (.-style btn) "width" "10px")
              (is (= "red" (.. btn -style -backgroundColor)))
              (is (= "background-color: red; width: 10px;" (.getAttribute btn "style")))
              (set! (.-textContent btn) "Done")
              (is (= "Done" (.-textContent btn)))
              (set! (.-value btn) "v")
              (is (= "v" (.-value btn)))
              (.setAttribute btn "data-x" "1")
              (is (= "1" (.. btn -dataset -x)))
              (.remove btn)
              (is (nil? (.getElementById js/document "b")))
              (is (not (.-isConnected btn)))))

(def pops (atom []))

(deftest inner-html-is-the-children
  ;; innerHTML is the children, parsed: setting it to "" leaves none and keeps no text, so nodes appended afterwards are
  ;; what it reads back — replicant.dom's first render of an element (set! (.-innerHTML el) ""), then its nodes
  ;; (real-libs-not-ports report, Unit 2: MEASURED before, the kept "" answered every later read)
         (let [host (.createElement js/document "div")]
              (.appendChild host (.createTextNode js/document "old"))
              (set! (.-innerHTML host) "")
              (is (= "" (.-innerHTML host)))
              (is (zero? (.-length (.-childNodes host))))
              (.appendChild host (.createElement js/document "ul"))
              (is (= "<ul></ul>" (.-innerHTML host)))
              (set! (.-innerHTML host) "<b>x</b>")
              (is (= "<b>x</b>" (.-innerHTML host)))))

(deftest history
         (.addEventListener js/window "popstate"
                            (fn [e] (swap! pops conj [(.-pathname js/location) (when (.-state e) (.-page (.-state e)))])))
         (.pushState js/history #js {:page 1} "" "/a")
         (.pushState js/history #js {:page 2} "" "/b?x=1#top")
         (is (= "/b" (.-pathname js/location)))
         (is (= "?x=1" (.-search js/location)))
         (is (= "#top" (.-hash js/location)))
         (is (= 3 (.-length js/history)))
         (.back js/history)
         (.back js/history)
         (is (= [] @pops)))                       ; popstate is a task: it runs after this code, in the loop

;; clj-kondo/ignore reason: vs.dom is a ValueScript runtime namespace (implemented
;; in .vs, loaded by the VS cljs test harness before this file); it is not a source
;; namespace in this repo and cannot be required from here.
#_{:clj-kondo/ignore [:unresolved-namespace]}
(vs.dom/run!)

(deftest after-the-loop
         (is (= [["/a" 1] ["/" nil]] @pops))
         (is (= "/" (.-pathname js/location))))
