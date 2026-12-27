;; run-library.vs — VS's own files that a program may load and no served stream carries, all loaded once at the factory: what
;; the launch keeps of them is the pack's shelf (toolchain/vs-build.vs run-library!, src/vs/main/library_store.vs), so no
;; user's first launch compiles them. These are the ones usermanager's launch compiled (2026-12-27: 48 files). A file missing
;; here costs its users a compile, no more.
(ns run-library
  (:require [cohost.ring]
            [ring.adapter.jetty]
            [vs.base.crypto]
            [vs.base.net.bytes]
            [vs.cap]
            [vs.cljs.json]
            [vs.cohost.leaves]
            [vs.host]
            [vs.http.net]
            [vs.java-seqs])
  (:import (clojure.lang Compiler LispReader$StringReader MultiFn)
           (java.security GeneralSecurityException SecureRandom)
           (java.sql Clob Connection DriverManager PreparedStatement ResultSet ResultSetMetaData SQLException Statement Timestamp Types Wrapper)
           (java.text NumberFormat)
           (java.time Instant LocalDateTime ZoneId)
           (java.time.format DateTimeFormatter FormatStyle)
           (java.time.temporal ChronoUnit)
           (java.util Base64 Locale StringTokenizer)
           (java.util.concurrent ForkJoinPool ForkJoinTask)
           (javax.crypto Cipher Mac)
           (javax.crypto.spec IvParameterSpec SecretKeySpec)
           (javax.sql DataSource)))

(println "loaded")
