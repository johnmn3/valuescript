(ns jvmprobe.reader
  "Which reader-conditional branch does ValueScript take of a .cljc file? A measurement probe.")
(println "READER #?(:vs :clj :default) ->" #?(:vs "vs" :clj "clj" :default "default"))
(println "READER #?(:jank :bb :default) ->" #?(:jank "jank" :bb "bb" :default "default"))
(println "READER #?(:cljs :cljd) ->" (pr-str #?(:cljs "cljs" :cljd "cljd")))
(println "READER #?(:default :clj) ->" #?(:default "default-first" :clj "clj"))
