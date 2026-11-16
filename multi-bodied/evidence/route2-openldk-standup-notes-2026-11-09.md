# OpenLDK stand-up notes (box: Ubuntu 24.04, 4 CPU, 15 GB, root) — started 2026-11-10
OpenLDK commit 380e5422a3c2b672b0305d4ef3690844aeb69ed2 (pre-cloned at /home/user/w/r2/openldk)
Stock JDK on box: openjdk 21.0.12.1 (/usr/bin/java)

## Step 1 prerequisites
- `apt-get update` OK. apt candidate sbcl = 2:2.2.9-1ubuntu2 (2022; OpenLDK CI uses `brew install sbcl` = current) -> NOT used.
  libffi-dev 3.4.6-1build1, pkg-config 1.8.1-2build1, build-essential 12.10ubuntu1 were already installed.
- SBCL 2.6.10 x86-64 linux binary from sbcl.org platform table -> sourceforge
  (sha256 96e26b0be3aa6ca2a3f03dfd5fc117647fffb96790a9c235e8dcf27df2eba726), installed with
  `INSTALL_ROOT=/home/user/w/r2/sbcl sh install.sh`. `sbcl --version` -> "SBCL 2.6.10".
  Env: PATH=/home/user/w/r2/sbcl/bin:$PATH SBCL_HOME=/home/user/w/r2/sbcl/lib/sbcl
- JDK: Temurin 25.0.5+8 (OpenJDK25U-jdk_x64_linux_hotspot_25.0.5_8.tar.gz via Adoptium API) at /home/user/w/r2/jdk25/jdk-25.0.5+8
- ocicl: github.com web/API returned 403 through proxy (release page unreachable), git clone worked:
  /home/user/w/r2/ocicl-src at b01e2fb07ac40f551351c0237c617f0e3773983e (2026-10-20); built with `sbcl --non-interactive --load setup.lisp` -> ~/.local/bin/ocicl
- Classpath for step 4: /home/user/w/r2/cp.txt (20 :paths + 3 jars); jars only: /home/user/w/r2/jars.txt
- ocicl built in 1m29.6s: `ocicl version` -> "2.21.0-gb01e2fb / SBCL 2.6.10 configured with 3GB memory / ASDF 3.3.7 / pure-tls 1.15.1".
  `ocicl setup > ~/.sbclrc` (as OpenLDK CI does; the only file written outside r2 besides ~/.local/{bin,share}/ocicl and ~/.cache/common-lisp).
- Control (stock JDK 21.0.12, verified): `MB_DIR=/home/user/w/r2/domain-ctl21 java -cp "$(cat cp.txt)" clojure.main /home/user/mb/multi-bodied/probe/read.clj` -> real 7.7s
  READER VALUE= {:step 0, :trail [], :by {}}
  READER DIGESTS= {:seal {:ptr 2, :name-hash -923584863, :blocks 5, :digest 1165872224}, :sha256 [-1955255442 -1285317267 -915517598 2136015495 -385497632 497567401 2103027124 -1086622997]}
  READER DONE

## Step 2 build OpenLDK
- env: /home/user/w/r2/env.sh (JAVA_HOME, SBCL_HOME, PATH; unsets JAVA_TOOL_OPTIONS)
- `ocicl install` in openldk: 13.1s, OK (ghcr.io reachable)
- `make DYNAMIC_SPACE_SIZE=8192` -> log /home/user/w/r2/make.log
- Control on Temurin 25.0.5 HotSpot (verified): same 3 READER lines, identical digests, real 8.07s.
- Reduction probe prepared: /home/user/w/r2/probe/MapProbe.java (mirrors eve region.clj: FileChannel.map RW, byteBufferViewVarHandle LE,
  toMethodHandle+asSpreader, volatile get/set, CAE, getAndAdd, getAndSet, 2-thread counter, CRC32). HotSpot 25 output:
  mapped direct=true; cas witness=41 now=42; add prev=42 xchg prev=43; cas64 now=1122334455667788; threads counter=2000;
  crc32=3610a686; file bytes[8..12]=7,0 [16]=88; heap cas threw IllegalStateException: Atomic access not supported for heap buffer; PROBE DONE
- openldk image built (DYNAMIC_SPACE_SIZE=8192, chosen per task brief; 32 GB default NOT tried). 264,759,272 bytes; built ~2-3 min after make start.
- `./openldk Hello.java` -> "Hello, World!" real 1.84s (first), 1.12s (second).  `./openldk -version` -> openldk version "25" / OpenLDK Runtime Environment (build 25+36)

## Step 3 stock Clojure
- MapProbe under OpenLDK (verified, while javacl build + clojure run were also running): identical STEP lines to HotSpot 25, PROBE DONE, rc=0, real 11.2s.
  File bytes on disk confirm mapping is a real shared file mapping (07 00 00 00 at off 8; 88 77 66 55 44 33 22 11 at 16; d0 07 at 24).
  Note: SBCL compiler notes ("; note: unable to optimize ...") are printed into the process output during method-handle compilation.
- make complete: rc=0, real 3m20.3s (jni + openldk + javacl). javacl 385,506,088 bytes; libopenldk-jni.so 106,608 bytes.
- COLD: `./openldk -cp "$(cat ../jars.txt)" clojure.main -e '(println (+ 40 2) (clojure-version))'` -> output `42 1.12.0`, rc=0, real 2m55.4s (user 2m46.9s)
  (javacl build was still running for the first ~2 min of this). Code cache at ~/.cache/openldk (66M after).
- WARM (2nd run, nothing else running): same command -> `42 1.12.0`, rc=0, real 2m29.3s (user 2m20.8s). Code cache gives little here.
- Makefile has warm-image targets `make clojure` (lib/clojure/build-image.lisp -> ./clojure, pinned to clojure-1.12.4) and `make sbcl-clojure`; NOT built (docs only).

## Step 4 real target
cmd: MB_DIR=/home/user/w/r2/domain LDK_CODE_CACHE_STATS=1 ./openldk -cp "$(cat ../cp.txt)" clojure.main /home/user/mb/multi-bodied/probe/read.clj
     stdout -> /home/user/w/r2/read1.out, stderr -> /home/user/w/r2/read1.err, time -> read1.time (timeout 5400s)
- RESULT run 1: rc=1, real 5m9.5s. No domain dir created (failed before install!). stderr verbatim:
    Syntax error (ClassNotFoundException) compiling at (eve/mem.cljc:124:1).
    eve.mem.ISyncableRegion
    Full report at: /tmp/clojure-14876675810469331136.edn   (copied to /home/user/w/r2/read1-report.edn; :trace [] is EMPTY, phase :compile-syntax-check)
    ;; FASL-CACHE hits 2950, misses 1573, stale 0, writes 249, uncacheable 0, mismatches 0
  eve/mem.cljc:124 is `(defprotocol ISyncableRegion ...)` — the SECOND defprotocol in ns eve.mem (first, IMemRegion at line 43, got past).
- Reduction: /home/user/w/r2/probe/repro.clj (+ probe/src/repro/memcopy.clj = mem.cljc lines 43-133 verbatim). All cases OK on JDK 21.
- probe/SoftProbe.java (SoftReference + System.gc): HotSpot 25 -> "after gc: soft=true weak=false"; OpenLDK -> "after gc: soft=false weak=false" (verified).
  OpenLDK docs/COMPATIBILITY.md "Remaining limitations": "Soft references currently use an eager-clearing policy".
  Clojure's DynamicClassLoader finds classes defined by an earlier top-level form only via its static classCache of SoftReference<Class>
  (clojure-1.12.0 DynamicClassLoader.findInMemoryClass) -> hypothesis for the eve.mem.ISyncableRegion ClassNotFoundException.
- probe/repro2.clj: gen-interface; (System/gc); Class/forName -> JDK 21: both found.
- probe/repro.clj under OpenLDK (real 2m46s, verified): A1,A2,B,B2,C OK;
    CASE D require repro.memcopy (mem.cljc 43-133 verbatim) => FAIL CompilerException Syntax error compiling at (repro/memcopy.clj:83:1). cause: java.lang.ClassNotFoundException repro.memcopy.ISyncableRegion
    CASE E 10 defprotocols in one eval => FAIL ... cause: java.lang.ClassNotFoundException user.Q07
  printStackTrace of the ClassNotFoundException prints only its message line (no frames) under OpenLDK.
- probe/repro2.clj under OpenLDK (real ~2m35s, verified):
    no gc  : repro.G1
    after gc: FAIL java.lang.ClassNotFoundException: repro.G2
  => WALL CONFIRMED: a class defined through Clojure's DynamicClassLoader in one top-level form is lost after a GC under OpenLDK,
     because Clojure's cross-loader lookup is a SoftReference cache and OpenLDK clears SoftReferences at every GC.
  No OpenLDK launcher option/env var for soft-reference policy found (grep of docs + src/cli.lisp + src/native/references.lisp).

## Beyond the wall (diagnostic only; classpath shape differs from the brief: AOT classes prepended; no Eve or OpenLDK source changed)
- AOT with HotSpot 25: `java -cp "aot:$(cat cp.txt)" clojure.main -e "(binding [*compile-path* \"aot\"] (compile 'cohost.atom-eve-file) (compile 'cohost.atom))"` -> 3155 .class in /home/user/w/r2/aot (6.2s)
- Control HotSpot 25 with `-cp aot:<cp>`: 3 READER lines, same digests, real 1.78s.
- OpenLDK: MB_DIR=/home/user/w/r2/domain ./openldk -cp "../aot:$(cat ../cp.txt)" clojure.main read.clj -> read2.out/.err/.time
- RESULT (AOT-classpath diagnostic, verified): rc=0, real 8m9.7s (user 7m35.9s). stdout verbatim:
    READER VALUE= {:step 0, :trail [], :by {}}
    READER DIGESTS= {:seal {:ptr 2, :name-hash -923584863, :blocks 5, :digest 1165872224}, :sha256 [-1955255442 -1285317267 -915517598 2136015495 -385497632 497567401 2103027124 -1086622997]}
    READER DONE
  identical to the HotSpot 21/25 controls. stderr = 68 KB of SBCL compiler notes + ";; FASL-CACHE hits 3629, misses 8109, stale 0, writes 4368".
  /home/user/w/r2/domain: 37 files; every file byte-identical to the HotSpot-25 control domain except prog-0001.root
  (the two HotSpot control domains also differ from each other in prog-0001.root).
