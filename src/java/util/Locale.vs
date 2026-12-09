(ns java.util.Locale
  "java.util.Locale — a language and country tag (K6: next.jdbc's (.toLowerCase s Locale/US)). The string shims take a
   locale and case-map by Unicode's rules alone, so a Locale here names itself and changes no answer." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -locale [lang country]
  (i/new-object "java.util.Locale" {:language (str lang) :country (str country)}))

(i/register-class! "java.util.Locale"
  {:super "java.lang.Object" :interfaces ["java.io.Serializable" "java.lang.Cloneable"]
   :ctor (fn ([lang] (-locale lang "")) ([lang country] (-locale lang country)) ([lang country variant] (-locale lang country)))
   :methods {"getLanguage" (fn [this] (get this :language))
             "getCountry"  (fn [this] (get this :country))
             "toString"    (fn [this] (if (= "" (get this :country)) (get this :language) (str (get this :language) "_" (get this :country))))
             "toLanguageTag" (fn [this] (if (= "" (get this :country)) (get this :language) (str (get this :language) "-" (get this :country))))}})

(def US (-locale "en" "US"))
(def ENGLISH (-locale "en" ""))
(def UK (-locale "en" "GB"))
(def ROOT (-locale "" ""))
(defn getDefault [] US)
