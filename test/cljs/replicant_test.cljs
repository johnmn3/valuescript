(ns replicant-test
    "CLJSJ Phase 4: vs.replicant (vs/src/vs/replicant.vs — replicant.core's reconciliation in .vs, its IRender over
   vs.dom) rendering into the document a ClojureScript program sees (no page: eve.dom's headless document, vs.dom/headless!). Hiccup to string;
   render, then re-render: keyed children move (the same nodes), an unchanged tree mutates nothing, a text change is one
   mutation; events as data through set-dispatch!, and as functions; life-cycle hooks (mount, render with
   remember / memory, unmount); aliases; a mounting transition (its attributes swapped after the next frame); unmount."
    (:require [clojure.test :refer [deftest is]]
              [vs.dom :as dom]
              [vs.replicant :as r]))

(dom/headless!)

(defn el [id] (.getElementById js/document id))
(def app (el "app"))

(deftest string-rendering
         (is (= "<div id=\"main\">hi<br><i>x</i></div>"
                (r/render-to-string [:div#main "hi" [:br] nil (list [:i "x"])])))
         (is (= "<p class=\"a b\">&lt;&amp;&gt;</p>" (r/render-to-string [:p.a.b "<&>"])))
         (is (= "<span style=\"width: 100px;\"></span>" (r/render-to-string [:span {:style {:width 100}}])))
         (is (= "<button>x</button>" (r/render-to-string [:button {:on {:click [:a]}} "x"]))))

(deftest render-and-keyed-moves
         (r/render app [:ul [:li {:replicant/key 1} "a"] [:li {:replicant/key 2} "b"] [:li {:replicant/key 3} "c"]])
         (is (= "<ul><li>a</li><li>b</li><li>c</li></ul>" (.-innerHTML app)))
         (let [ul (.-firstChild app)
               li1 (.-firstChild ul)
               li3 (.-lastChild ul)]
              (r/render app [:ul [:li {:replicant/key 3} "c"] [:li {:replicant/key 1} "a"] [:li {:replicant/key 2} "b"]])
              (is (= "<ul><li>c</li><li>a</li><li>b</li></ul>" (.-innerHTML app)))
              (is (= ul (.-firstChild app)))                      ; the same ul
              (is (= li3 (.-firstChild ul)))                      ; the same li, moved
              (is (= li1 (aget (.-childNodes ul) 1)))
              (r/render app [:ul [:li {:replicant/key 1} "a!"]])
              (is (= "<ul><li>a!</li></ul>" (.-innerHTML app)))
              (is (= li1 (.-firstChild ul)))))

(def log (volatile! []))

(deftest minimal-mutations
         (let [host (.createElement js/document "div")]
              (.appendChild (.-body js/document) host)
              (r/render host [:div [:p "x"] [:p "y"]] {:renderer (r/logging-renderer (r/dom-renderer) log)})
              (is (pos? (count @log)))
              (vreset! log [])
              (r/render host [:div [:p "x"] [:p "y"]])
              (is (= [] @log))                                    ; nothing changed: nothing done
              (r/render host [:div [:p "x"] [:p "z"]])
              (is (= [:create-text-node :replace-child] (mapv first @log)))   ; one text node made, replacing the old
              (is (= "<div><p>x</p><p>z</p></div>" (.-innerHTML host)))
              (vreset! log [])
              (r/render host [:div {:title "t"} [:p "x"] [:p "z"]])
              (is (= [[:set-attribute "title" "t"]] (mapv (fn [m] [(nth m 0) (nth m 2) (nth m 3)]) @log)))))

(deftest contenteditable-keeps-minimal-diff
         ;; cjohansen/replicant#15 makes upstream replicant recreate a contenteditable
         ;; element's children on every change (a live DOM can be mangled outside
         ;; replicant). The headless document's only writer is the renderer, so the
         ;; port diffs children normally: a change inside contenteditable must
         ;; stay minimal, like anywhere else.
         (let [host (.createElement js/document "div")]
              (.appendChild (.-body js/document) host)
              (r/render host
                        [:div
                         {:contenteditable "true"}
                         [:div {:replicant/key 1} [:span "aaa"]]
                         [:div {:replicant/key 2} [:span "bbb"]]]
                        {:renderer (r/logging-renderer (r/dom-renderer) log)})
              (vreset! log [])
              (r/render host
                        [:div
                         {:contenteditable "true"}
                         [:div {:replicant/key 1} [:span "aaax"]]
                         [:div {:replicant/key 2} [:span "bbb"]]])
              (is (= [:create-text-node :replace-child] (mapv first @log)))  ; only the changed token's text
              (is (not-any? (fn [m] (= :remove-all-children (first m))) @log))  ; no child-nuke
              (is (= "<div contenteditable=\"true\"><div><span>aaax</span></div><div><span>bbb</span></div></div>"
                     (.-innerHTML host)))))

(def dispatched (atom []))

;; a listener runs after the op that reached it: on the headless document a click files the program's callback and
;; dom/flush! runs it (3f6f334e179; vs.dom/flush!'s docstring)
(deftest events-as-data
         (r/set-dispatch! (fn [event-data handler-data]
                              (swap! dispatched conj [handler-data (= (.-id (:replicant/node event-data)) "go")
                                                      (:replicant/trigger event-data)])))
         (r/render app [:div [:button#go {:on {:click [:action/greet "world"]}} "Hi"]])
         (.click (el "go"))
         (dom/flush!)
         (is (= [[[:action/greet "world"] true :replicant.trigger/dom-event]] @dispatched))
         (let [clicks (atom 0)]
              (r/render app [:div [:button#go {:on {:click (fn [_e] (swap! clicks inc))}} "Hi"]])
              (.click (el "go"))
              (.click (el "go"))
              (dom/flush!)
              (is (= 2 @clicks))
              (is (= 1 (count @dispatched)))))                     ; the data handler was replaced, not kept

(def hooks (atom []))
(defn note-hook [tag] (fn [{:replicant/keys [life-cycle memory remember node]}]
                          (swap! hooks conj [tag life-cycle memory (some? node)])
                          (remember (inc (or memory 0)))))

(deftest life-cycle
         (reset! hooks [])
         (r/render app [:div [:p {:replicant/on-render (note-hook :render)} "1"]])
         (r/render app [:div [:p {:replicant/on-render (note-hook :render) :title "2"} "2"]])
         (r/render app [:div [:span {:replicant/on-mount (note-hook :mount)} "3"]])
         (is (= [[:render :replicant.life-cycle/mount nil true]
                 [:render :replicant.life-cycle/update 1 true]
                 [:mount :replicant.life-cycle/mount nil true]
                 [:render :replicant.life-cycle/unmount 2 true]]
                (sort-by (fn [h] (case (nth h 1) :replicant.life-cycle/mount (if (= :mount (first h)) 2 0)
                                       :replicant.life-cycle/update 1 3))
                         @hooks))))

(r/register-alias! :ui/button (fn [{:keys [label]} children] [:button.btn label children]))

(deftest aliases
         (r/render app [:div [:ui/button {:label "Save"} "!"]])
         (is (= "<div><button class=\"btn\">Save!</button></div>" (.-innerHTML app)))
         (is (= "<button class=\"btn\">Go</button>" (r/render-to-string [:ui/button {:label "Go"}])))
         (r/render app [:div [:ui/missing {} "x"]])
         (is (= "Undefined alias :ui/missing" (.getAttribute (.-firstChild (.-firstChild app)) "data-replicant-error"))))

(deftest mounting
         (r/render app [:div [:p#m {:style {:opacity 1} :replicant/mounting {:style {:opacity 0}}} "fade"]])
         (is (= "0" (.. (el "m") -style -opacity))))           ; the mounting attributes first

(dom/run!)
;; the renderer's :next-frame is two animation frames, as replicant.dom's (vs.replicant dom-renderer): the first files
;; the second, which writes the real attributes
(dom/frame!)
(dom/frame!)

(deftest after-the-frame
         (is (= "1" (.. (el "m") -style -opacity)))
         (r/unmount app)
         (is (= "" (.-innerHTML app))))
