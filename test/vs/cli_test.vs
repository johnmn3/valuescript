;; vs-test-timeout: 120
(ns cli-test
  "vs.cli (src/vs/cli.vs) holds clojure.tools.cli 1.2.245's contract. Every expected value in this file is JVM
   tools.cli's own answer: each assertion's form was evaluated by clojure.tools.cli 1.2.245 under Clojure 1.12.0
   (OpenJDK 21, 2026-11-23) and the value it returned is the one compared here, the form unchanged but for the
   namespace alias. Exceptions are compared by their str, which the shipped pair spells as the JVM does for the
   AssertionErrors and IllegalArgumentExceptions below; the one host-worded message (a ClassCastException's) is
   compared by its class. No string here names a Java class that has a shim under src/ (the comment below says why).

   One spelling differs from tools.cli's own docs, for a gap of the shipped pair and not of vs.cli: a :parse-fn of
   `not` is written (fn [v] (not v)) — `not` as a value trips at run time (RUN-TRIP … not)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cli :as cli]))

;; THE JAVA PRELUDE (scripts/vs-wasm-leg, java_scan) reads string literals too: a string naming
;; clojure.lang.ExceptionInfo or java.util.MissingFormatArgumentException composes vs.interop and those classes' shims
;; in front of this file, and vs.cli would then be tested in a configuration no program that requires it runs in. So
;; the two JVM answers that spell such a name are computed (a :parse-fn error) or compared by message (format's
;; missing argument), each with the JVM's text beside it. With the prelude composed, (str e) of format's
;; MissingFormatArgumentException reads `#error {…}` where the JVM's reads "java.util.MissingFormatArgumentException:
;; Format specifier '%-3s'" — measured 2026-11-23, a gap of the shipped pair, not of vs.cli.

(defn- thrown-str
  "The str of what (f) throws; nil when it returns."
  [f]
  (try (f) nil (catch Throwable e (str e))))

(defn- thrown-message
  "The message of what (f) throws; nil when it returns."
  [f]
  (try (f) nil (catch Throwable e (ex-message e))))

;; cohost's dev/cli-demo/src/demo/main.cljc options, verbatim.
(def demo-options
  [["-g" "--greeting WORD" "the greeting" :default "hello"]
   ["-n" "--times N" "how many lines" :default 1 :parse-fn parse-long]
   ;; a flag: no argument (tools.cli reads that from an unmatched regex group)
   ["-l" "--loud" "upper-case the greeting"]])

(deftest long-options
  ;; --long value and --long=value; an option that takes no argument ignores a =value
  (testing "--long value"
    (is (= {:options {:port "80"}, :arguments ["x"], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["--port" "80" "x"] [["-p" "--port PORT"]])))
    (is (= {:options {:port "80"}, :arguments ["x"], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["x" "--port" "80"] [["-p" "--port PORT"]]))))
  (testing "--long=value, the value kept whole after the first ="
    (is (= {:options {:port "80"}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["--port=80"] [["-p" "--port PORT"]])))
    (is (= {:options {:port "a=b"}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["--port=a=b"] [["-p" "--port PORT"]])))
    (is (= {:options {:port ""}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["--port="] [["-p" "--port PORT"]]))))
  (testing "a toggle given =value is still true"
    (is (= {:options {:loud true}, :arguments [], :summary "  -l, --loud", :errors nil}
           (cli/parse-opts ["--loud=yes"] [["-l" "--loud"]]))))
  (testing "the spec may spell the argument with = too"
    (is (= {:options {:port "1"}, :arguments [], :summary "  -p, --port PORT  eq form", :errors nil}
           (cli/parse-opts ["--port" "1"] [["-p" "--port=PORT" "eq form"]]))))
  (testing "the last value wins"
    (is (= {:options {:port 81}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["-p" "80" "--port" "81"] [["-p" "--port PORT" :parse-fn parse-long]])))))

(deftest short-options
  ;; -p value, -pvalue, and -abc clusters that stop at the first option taking an argument
  (testing "-p value and -pvalue"
    (is (= {:options {:port 80}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["-p" "80"] [["-p" "--port PORT" :parse-fn parse-long]])))
    (is (= {:options {:port 80}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["-p80"] [["-p" "--port PORT" :parse-fn parse-long]]))))
  (testing "clusters"
    (is (= {:options {:aa true, :bb true}, :arguments ["c"], :summary "  -a, --aa\n  -b, --bb", :errors nil}
           (cli/parse-opts ["-ab" "c"] [["-a" "--aa"] ["-b" "--bb"]])))
    (is (= {:options {:verbosity 3, :port 80}, :arguments ["x"], :summary "  -p, --port PORT\n  -v               0  verbosity", :errors nil}
           (cli/parse-opts ["-vvvp" "80" "x"] [["-p" "--port PORT" :parse-fn parse-long] ["-v" nil "verbosity" :id :verbosity :default 0 :update-fn inc]])))
    (is (= {:options {:verbosity 1, :port "v"}, :arguments ["x"], :summary "  -p, --port PORT\n  -v               0  verbosity", :errors nil}
           (cli/parse-opts ["-vpv" "x"] [["-p" "--port PORT"] ["-v" nil "verbosity" :id :verbosity :default 0 :update-fn inc]])))
    (is (= {:options {:aa true}, :arguments [], :summary "  -a, --aa", :errors ["Unknown option: \"-x\""]}
           (cli/parse-opts ["-ax"] [["-a" "--aa"]]))))
  (testing "a lone - is an argument; a leading digit is an option"
    (is (= {:options {}, :arguments ["-"], :summary "  -a, --aa", :errors ["Unknown option: \"-1\""]}
           (cli/parse-opts ["-" "-1"] [["-a" "--aa"]]))))
  (testing "characters, not bytes"
    (is (= {:options {:e-acute true, :aa true, :nom "héllo"}, :arguments [], :summary "  -é, --e-acute\n  -a, --aa\n  -n, --nom NOM", :errors nil}
           (cli/parse-opts ["-éa" "--nom=héllo"] [["-é" "--e-acute"] ["-a" "--aa"] ["-n" "--nom NOM"]])))))

(deftest end-of-options
  ;; -- ends the options; :in-order ends them at the first argument
  (testing "--"
    (is (= {:options {:loud true}, :arguments ["-p" "x"], :summary "  -p, --port PORT\n  -l, --loud", :errors nil}
           (cli/parse-opts ["-l" "--" "-p" "x"] [["-p" "--port PORT"] ["-l" "--loud"]])))
    (is (= {:options {:aa true, :bb true}, :arguments ["-" "--" "-c"], :summary "  -a, --aa\n  -b, --bb", :errors nil}
           (cli/parse-opts ["-ab" "-" "--" "--" "-c"] [["-a" "--aa"] ["-b" "--bb"]])))
    (is (= {:options {:port "--"}, :arguments [], :summary "  -p, --port PORT", :errors nil}
           (cli/parse-opts ["--port" "--"] [["-p" "--port PORT"]]))))
  (testing ":in-order"
    (is (= {:options {}, :arguments ["a" "-l" "b"], :summary "  -p, --port PORT\n  -l, --loud", :errors nil}
           (cli/parse-opts ["a" "-l" "b"] [["-p" "--port PORT"] ["-l" "--loud"]] :in-order true)))
    (is (= {:options {:loud true, :port "8"}, :arguments ["sub" "-l" "--x"], :summary "  -p, --port PORT\n  -l, --loud", :errors nil}
           (cli/parse-opts ["-l" "-p" "8" "sub" "-l" "--x"] [["-p" "--port PORT"] ["-l" "--loud"]] :in-order true)))
    (is (= {:options {:aa true}, :arguments ["x"], :summary "  -a, --aa", :errors ["Unknown option: \"-q\""]}
           (cli/parse-opts ["--aa" "-q" "x"] [["-a" "--aa"]] :in-order true)))
    (is (= {:options {:loud true}, :arguments ["a" "b"], :summary "  -p, --port PORT\n  -l, --loud", :errors nil}
           (cli/parse-opts ["a" "-l" "b"] [["-p" "--port PORT"] ["-l" "--loud"]])))))

(deftest negatable-flags
  ;; --[no-]flag: both spellings, false for --no-, the last one wins
  (testing "both spellings"
    (is (= {:options {:color false}, :arguments [], :summary "      --[no-]color  true", :errors nil}
           (cli/parse-opts ["--no-color"] [[nil "--[no-]color" :default true]])))
    (is (= {:options {:color true}, :arguments [], :summary "      --[no-]color", :errors nil}
           (cli/parse-opts ["--no-color" "--color"] [[nil "--[no-]color"]])))
    (is (= {:options {:color false}, :arguments [], :summary "  -c, --[no-]color  colors", :errors nil}
           (cli/parse-opts ["-c" "--no-color"] [["-c" "--[no-]color" "colors"]]))))
  (testing "only the spec's own name"
    (is (= {:options {:color true}, :arguments [], :summary "      --[no-]color  true", :errors ["Unknown option: \"--no-colour\""]}
           (cli/parse-opts ["--no-colour"] [[nil "--[no-]color" :default true]])))
    (is (= {:options {}, :arguments [], :summary "  -l, --loud", :errors ["Unknown option: \"--no-loud\""]}
           (cli/parse-opts ["--no-loud"] [["-l" "--loud"]]))))
  (testing ":parse-fn sees the toggle's value"
    (is (= {:options {:verbose false}, :arguments [], :summary "  -q, --quiet  true", :errors nil}
           (cli/parse-opts ["-q"] [["-q" "--quiet" :id :verbose :default true :parse-fn (fn [v] (not v))]])))))

(deftest required-arguments
  ;; an option's missing argument, :missing options, :strict
  (testing "a missing argument"
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Missing required argument for \"--port PORT\""]}
           (cli/parse-opts ["--port"] [["-p" "--port PORT"]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Missing required argument for \"-p PORT\""]}
           (cli/parse-opts ["-p"] [["-p" "--port PORT"]])))
    (is (= {:options {:loud true}, :arguments [], :summary "  -p, --port PORT\n  -l, --loud", :errors ["Missing required argument for \"-p PORT\""]}
           (cli/parse-opts ["-lp"] [["-p" "--port PORT"] ["-l" "--loud"]]))))
  (testing ":missing, in spec order, and satisfied by a :default"
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT\n  -x, --xx X", :errors ["port is required" "xx needed"]}
           (cli/parse-opts [] [["-p" "--port PORT" :missing "port is required"] ["-x" "--xx X" :missing "xx needed"]])))
    (is (= {:options {:xx "1"}, :arguments [], :summary "  -p, --port PORT\n  -x, --xx X", :errors ["port is required"]}
           (cli/parse-opts ["-x" "1"] [["-p" "--port PORT" :missing "port is required"] ["-x" "--xx X" :missing "xx needed"]])))
    (is (= {:options {:port 80}, :arguments [], :summary "  -p, --port PORT  80  the port", :errors nil}
           (cli/parse-opts [] [["-p" "--port PORT" "the port" :default 80 :missing "port is required"]]))))
  (testing ":strict: an argument that is itself an option is missing"
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT\n  -l, --loud", :errors ["Missing required argument for \"--port PORT\""]}
           (cli/parse-opts ["--port" "--loud"] [["-p" "--port PORT"] ["-l" "--loud"]] :strict true)))
    (is (= {:options {:port "--loud"}, :arguments [], :summary "  -p, --port PORT\n  -l, --loud", :errors nil}
           (cli/parse-opts ["--port" "--loud"] [["-p" "--port PORT"] ["-l" "--loud"]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT\n  -l, --loud", :errors ["Missing required argument for \"-p PORT\""]}
           (cli/parse-opts ["-p" "-l"] [["-p" "--port PORT"] ["-l" "--loud"]] :strict true)))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT\n      --[no-]c", :errors ["Missing required argument for \"-p PORT\""]}
           (cli/parse-opts ["-p" "--no-c"] [["-p" "--port PORT"] [nil "--[no-]c"]] :strict true)))
    (is (= {:options {:port "-x"}, :arguments [], :summary "  -p, --port PORT\n  -l, --loud", :errors nil}
           (cli/parse-opts ["-p" "-x"] [["-p" "--port PORT"] ["-l" "--loud"]] :strict true)))))

(deftest parse-and-validate
  ;; :parse-fn, :validate pairs, :validate-fn / :validate-msg, :post-validation
  (testing ":parse-fn and the error a throw makes"
    (is (= {:options {:times 3}, :arguments [], :summary "  -n, --times N", :errors nil}
           (cli/parse-opts ["-n" "3"] [["-n" "--times N" :parse-fn parse-long]])))
    ;; The message ends with (str e) of what the :parse-fn threw. JVM: "Error while parsing option \"-p x\":
    ;; clojure.lang.ExceptionInfo: bad port {:s \"x\"}" — the same text (str e) gives here; the expectation computes it,
    ;; since a string naming that class would compose THE JAVA PRELUDE into this test (see the ns docstring).
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT  the port", :errors [(str "Error while parsing option \"-p x\": " (ex-info "bad port" {:s "x"}))]}
           (cli/parse-opts ["-p" "x"] [["-p" "--port PORT" "the port" :parse-fn (fn [s] (throw (ex-info "bad port" {:s s})))]]))))
  (testing ":validate, tried in order; a message may be a fn of the value"
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT  the port", :errors ["Failed to validate \"-p 0\": Must be positive"]}
           (cli/parse-opts ["-p" "0"] [["-p" "--port PORT" "the port" :parse-fn parse-long :validate [pos? "Must be positive" (fn [p] (< p 10)) "small"]]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT  the port", :errors ["Failed to validate \"-p 70\": 70 is too big"]}
           (cli/parse-opts ["-p" "70"] [["-p" "--port PORT" "the port" :parse-fn parse-long :validate [pos? "Must be positive" (fn [p] (< p 10)) (fn [v] (str v " is too big"))]]])))
    (is (= {:options {:port 7}, :arguments [], :summary "  -p, --port PORT  the port", :errors nil}
           (cli/parse-opts ["-p" "7"] [["-p" "--port PORT" "the port" :parse-fn parse-long :validate [pos? "Must be positive" (fn [p] (< p 10)) "small"]]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Failed to validate \"-p x\": Must be positive"]}
           (cli/parse-opts ["-p" "x"] [["-p" "--port PORT" :parse-fn parse-long :validate [pos? "Must be positive"]]]))))
  (testing "a validator that throws fails; a missing message is no message"
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Failed to validate \"-p x\": threw"]}
           (cli/parse-opts ["-p" "x"] [["-p" "--port PORT" :validate [(fn [s] (throw (ex-info "no" {}))) "threw"]]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Failed to validate \"-p x\""]}
           (cli/parse-opts ["-p" "x"] [["-p" "--port PORT" :validate [(fn [s] false)]]]))))
  (testing ":validate-fn / :validate-msg, one or many"
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT  the port", :errors ["Failed to validate \"-p 70\""]}
           (cli/parse-opts ["-p" "70"] [["-p" "--port PORT" "the port" :parse-fn parse-long :validate-fn (fn [p] (< p 10))]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Failed to validate \"-p 70\": under 10"]}
           (cli/parse-opts ["-p" "70"] [["-p" "--port PORT" :parse-fn parse-long :validate-fn (fn [p] (< p 10)) :validate-msg "under 10"]])))
    (is (= {:options {}, :arguments [], :summary "  -p, --port PORT", :errors ["Failed to validate \"-p 70\": under 10"]}
           (cli/parse-opts ["-p" "70"] [["-p" "--port PORT" :parse-fn parse-long :validate-fn [pos? (fn [p] (< p 10))] :validate-msg ["pos" "under 10"]]]))))
  (testing ":post-validation validates the stored value"
    (is (= {:options {:file []}, :arguments [], :summary "  -f, --file NAME  []", :errors ["Failed to validate \"-f a\": need two"]}
           (cli/parse-opts ["-f" "a"] [["-f" "--file NAME" :default [] :update-fn conj :multi true :post-validation true :validate [(fn [fs] (> (count fs) 1)) "need two"]]])))
    (is (= {:options {:file []}, :arguments [], :summary "  -f, --file NAME  []", :errors ["Failed to validate \"-f a\": need two" "Failed to validate \"-f b\": need two"]}
           (cli/parse-opts ["-f" "a" "-f" "b"] [["-f" "--file NAME" :default [] :update-fn conj :multi true :post-validation true :validate [(fn [fs] (> (count fs) 1)) "need two"]]])))))

(deftest storing-values
  ;; :assoc-fn, :update-fn with and without :multi, shared ids
  (testing ":update-fn"
    (is (= {:options {:verbose 3}, :arguments [], :summary "  -v, --verbose  0", :errors nil}
           (cli/parse-opts ["-vvv"] [["-v" "--verbose" :default 0 :update-fn inc]])))
    (is (= {:options {:verbose 2}, :arguments [], :summary "  -v, --verbose", :errors nil}
           (cli/parse-opts ["-v" "-v"] [["-v" "--verbose" :update-fn (fnil inc 0)]])))
    (is (= {:options {:file ["a" "b"]}, :arguments [], :summary "  -f, --file NAME  []", :errors nil}
           (cli/parse-opts ["-f" "a" "-f" "b"] [["-f" "--file NAME" :default [] :update-fn conj :multi true]])))
    (is (= {:options {:file ["a" "b"]}, :arguments [], :summary "  -f, --file NAME", :errors nil}
           (cli/parse-opts ["-f" "a" "-f" "b"] [["-f" "--file NAME" :update-fn (fnil conj []) :multi true]])))
    (is (= {:options {:file 0}, :arguments [], :summary "  -f, --file NAME  []", :errors nil}
           (cli/parse-opts ["-f" "a"] [["-f" "--file NAME" :default [] :update-fn count]]))))
  (testing ":assoc-fn"
    (is (= {:options {:file #{"a" "b"}}, :arguments [], :summary "  -f, --file NAME", :errors nil}
           (cli/parse-opts ["-f" "a" "-f" "b"] [["-f" "--file NAME" :assoc-fn (fn [m k v] (update m k (fnil conj #{}) v))]]))))
  (testing "two specs, one id"
    (is (= {:options {:aa true}, :arguments [], :summary "  -a, --aa  1\n  -b, --bb  false", :errors nil}
           (cli/parse-opts ["-a" "-b"] [["-a" "--aa" :default 1] ["-b" "--bb" :id :aa :default false]])))
    (is (= {:options {:verbosity 0}, :arguments [], :summary "  -v, --verbose  1\n  -q, --quiet", :errors nil}
           (cli/parse-opts ["-q"] [["-v" "--verbose" :id :verbosity :default 1 :update-fn inc] ["-q" "--quiet" :id :verbosity :update-fn dec]]))))
  (testing "unknown options"
    (is (= {:options {}, :arguments [], :summary "  -a, --aa", :errors ["Unknown option: \"-x\"" "Unknown option: \"--why\"" "Unknown option: \"--why\""]}
           (cli/parse-opts ["-x" "--why" "--why=1"] [["-a" "--aa"]])))))

(deftest defaults
  ;; :default, :default-fn, :no-defaults
  (testing ":default-fn sees the parsed options and runs only for an option not given"
    (is (= {:options {:aa 2, :bb 20}, :arguments [], :summary "  -a, --aa N  1\n  -b, --bb N  <computed>", :errors nil}
           (cli/parse-opts ["-a" "2"] [["-a" "--aa N" :default 1 :parse-fn parse-long] ["-b" "--bb N" :default-fn (fn [m] (* 10 (:aa m)))]])))
    (is (= {:options {:aa 1, :bb 3}, :arguments [], :summary "  -a, --aa N  1\n  -b, --bb N  <computed>", :errors nil}
           (cli/parse-opts ["-b" "3"] [["-a" "--aa N" :default 1 :parse-fn parse-long] ["-b" "--bb N" :parse-fn parse-long :default-fn (fn [m] (* 10 (:aa m)))]])))
    (is (= {:options {:aa 2}, :arguments [], :summary "  -a, --aa N  1", :errors nil}
           (cli/parse-opts [] [["-a" "--aa N" :default 1 :default-fn (fn [_] 2)]]))))
  (testing ":no-defaults keeps only what the arguments set"
    (is (= {:options {:aa 1}, :arguments [], :summary "  -a, --aa N  1\n  -b, --bb N  9", :errors nil}
           (cli/parse-opts ["-a" "1"] [["-a" "--aa N" :default 1 :parse-fn parse-long] ["-b" "--bb N" :default 9 :default-fn (fn [m] (* 10 (:aa m)))]] :no-defaults true)))
    (is (= {:options {:bb "7"}, :arguments [], :summary "  -a, --aa N  1\n  -b, --bb N  9", :errors nil}
           (cli/parse-opts ["-b" "7"] [["-a" "--aa N" :default 1 :parse-fn parse-long] ["-b" "--bb N" :default 9]] :no-defaults true)))
    (is (= {:options {:verbose 7}, :arguments [], :summary "  -v, --verbose  5", :errors nil}
           (cli/parse-opts ["-v" "-v"] [["-v" "--verbose" :default 5 :update-fn inc]] :no-defaults true)))))

(deftest summaries
  ;; :summary, summarize, format-lines, make-summary-part, :summary-fn
  (testing "the default summary"
    (is (= "  -a, --aa N  desc a\n      --bb    desc b"
           (:summary (cli/parse-opts [] [["-a" "--aa N" "desc a"] [nil "--bb" "desc b"]]))))
    (is (= "  -a, --aa N                 desc a\n      --bb                   desc b\n  -c                         desc c\n  -d, --dd D     :kw\n  -e, --ee       nil\n  -f, --ff       dd\n  -g, --gg       <computed>\n  -h, --hh       1.5         desc h\n      --[no-]ii  false"
           (:summary (cli/parse-opts [] [["-a" "--aa N" "desc a"] [nil "--bb" "desc b"] ["-c" nil "desc c" :id :c] ["-d" "--dd D" :default :kw] ["-e" "--ee" :default nil] ["-f" "--ff" :default-fn identity :default-desc "dd"] ["-g" "--gg" :default-fn identity] ["-h" "--hh" "desc h" :default 1.5] [nil "--[no-]ii" :default false]]))))
    (is (= ""
           (:summary (cli/parse-opts [] []))))
    (is (= "  -é, --café C  été  naïve\n  -a, --aa           plain"
           (:summary (cli/parse-opts [] [["-é" "--café C" "naïve" :default "été"] ["-a" "--aa" "plain"]])))))
  (testing "summarize over compiled specs (:summary-fn identity hands them back)"
    (is (= "  -p, --port PORT  80  the port\n  -l, --loud"
           (cli/summarize (:summary (cli/parse-opts [] [["-p" "--port PORT" "the port" :default 80] ["-l" "--loud"]] :summary-fn identity)))))
    (is (= [{:id :port, :short-opt "-p", :long-opt "--port", :required "PORT", :desc "the port", :validate-fn nil, :validate-msg nil, :default 80} {:id :loud, :short-opt "-l", :long-opt "--loud", :required nil, :desc nil, :validate-fn nil, :validate-msg nil, :missing "m"} {:id :m, :long-opt "--m", :desc "map"}]
           (vec (:summary (cli/parse-opts [] [["-p" "--port PORT" "the port" :default 80] ["-l" "--loud" :missing "m"] {:id :m :long-opt "--m" :desc "map"}] :summary-fn identity)))))
    (is (= ""
           (cli/summarize []))))
  (testing "make-summary-part and format-lines"
    (is (= ["-a, --aa N" "1.5" "desc a"]
           (cli/make-summary-part true {:id :a :short-opt "-a" :long-opt "--aa" :required "N" :desc "desc a" :default 1.5})))
    (is (= ["-a, --aa N" "desc a"]
           (cli/make-summary-part false {:id :a :short-opt "-a" :long-opt "--aa" :required "N" :desc "desc a" :default 1.5})))
    (is (= ["    --bb" "" ""]
           (cli/make-summary-part true {:id :b :long-opt "--bb"})))
    (is (= ["-c" "<computed>" ""]
           (cli/make-summary-part true {:id :c :short-opt "-c" :default-fn identity})))
    (is (= [nil "zz"]
           (cli/make-summary-part false {:id :z :desc "zz"})))
    (is (= [" Z" "" ""]
           (cli/make-summary-part true {:id :z :required "Z"})))
    (is (= ["  a   b    c" "  dd       eee"]
           (cli/format-lines [2 3 0] [["a" "b" "c"] ["dd" "" "eee"]])))
    (is (= ["  null  x" "  ab"]
           (cli/format-lines [4 1] [[nil "x"] ["ab" ""]])))
    (is (= ["  a"]
           (cli/format-lines [2] [["a" "b"]])))
    (is (= [""]
           (cli/format-lines [] [["a"]])))
    ;; JVM: the str is "java.util.MissingFormatArgumentException: Format specifier '%-3s'"; compared by its message
    ;; for the same reason as the :parse-fn error above.
    (is (= "Format specifier '%-3s'"
           (thrown-message (fn [] (doall (cli/format-lines [2 3] [["a"]])))))))
  (testing "a long spec list, three columns"
    (is (= {:options {:verbose 1, :jobs 4, :color false, :out "out"}, :arguments ["src" "-x"], :summary "  -h, --help              this text\n  -v, --verbose     0     say more\n  -o, --out FILE          where to write\n  -j, --jobs N      1     files at a time\n      --[no-]color  true  color the output\n  -q, --quiet             say less", :errors nil}
           (cli/parse-opts ["-v" "-o" "out" "--jobs=4" "--no-color" "src" "--" "-x"] [["-h" "--help" "this text"] ["-v" "--verbose" "say more" :default 0 :update-fn inc] ["-o" "--out FILE" "where to write"] ["-j" "--jobs N" "files at a time" :default 1 :parse-fn parse-long :validate [pos? "at least one"]] [nil "--[no-]color" "color the output" :default true] ["-q" "--quiet" "say less"]])))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (remove nil? (map :short-opt %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa"] ["-b" "--bb"] ["-c" "--cc"] ["-d" "--dd"] ["-a" "--ee"]]))))))
  (testing ":summary-fn"
    (is (= {:options {}, :arguments [], :summary "(:aa)", :errors ["Unknown option: \"-x\""]}
           (cli/parse-opts ["-x"] [["-a" "--aa N"]] :summary-fn (fn [specs] (pr-str (map :id specs))))))))

(deftest option-specs
  ;; spec vectors and maps, and the conditions a spec list must meet
  (testing "vectors: positions, nils, props over positions"
    (is (= [{:id :aa, :short-opt "-a", :long-opt "--aa", :required nil, :desc "desc", :validate-fn nil, :validate-msg nil, :default 1}]
           (vec (:summary (cli/parse-opts [] [["-a" "--aa" "desc" "extra" :default 1]] :summary-fn identity)))))
    (is (= [{:id :x, :short-opt nil, :long-opt "--xx X", :required "X", :desc "desc", :validate-fn nil, :validate-msg nil}]
           (vec (:summary (cli/parse-opts [] [[nil nil "desc" :id :x :long-opt "--xx X"]] :summary-fn identity)))))
    (is (= [{:id :aa, :short-opt "-a", :long-opt "--aa", :required "A", :desc "from props", :validate-fn nil, :validate-msg nil}]
           (vec (:summary (cli/parse-opts [] [["-a" "--aa" :required "A" :desc "from props"]] :summary-fn identity)))))
    (is (= [{:id :a, :short-opt "-a", :long-opt nil, :required nil, :desc nil, :validate-fn nil, :validate-msg nil}]
           (vec (:summary (cli/parse-opts [] [["-a" "-aa" :id :a]] :summary-fn identity)))))
    (is (= {:options {:aa "v"}, :arguments [], :summary "  -a, --aa A", :errors nil}
           (cli/parse-opts ["-a" "v"] [["-a" "--aa" :required "A"]]))))
  (testing "maps"
    (is (= {:options {:foo "x"}, :arguments [], :summary "      --foo FOO  x  map spec", :errors nil}
           (cli/parse-opts [] [{:id :foo :long-opt "--foo" :required "FOO" :desc "map spec" :default "x"}])))
    (is (= {:options {:foo "y"}, :arguments [], :summary "      --foo FOO  x  map spec", :errors nil}
           (cli/parse-opts ["--foo" "y"] [{:id :foo :long-opt "--foo" :required "FOO" :desc "map spec" :default "x"}])))
    (is (= {:options {:foo "y"}, :arguments [], :summary "  -f F", :errors ["Failed to validate \"-f z\": only y"]}
           (cli/parse-opts ["-f" "y" "-f" "z"] [{:id :foo :short-opt "-f" :required "F" :validate-fn (fn [s] (= s "y")) :validate-msg "only y"}]))))
  (testing "an unknown key is named on *err* and dropped"
    (is (= "Warning: The following options to parse-opts are unrecognized: :frob\n"
           (with-out-str (binding [*err* *out*] (cli/parse-opts [] [["-a" "--aa" :frob 1]])))))
    (is (= {:options {}, :arguments [], :summary "  -a, --aa", :errors nil}
           (cli/parse-opts [] [["-a" "--aa" :frob 1]]))))
  (testing "the AssertionErrors"
    (is (= "java.lang.AssertionError: Assert failed: (every? :id %)"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" nil]])))))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (map :id (filter :default %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :default 1] ["-b" "--bb" :id :aa :default 2]])))))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (map :id (filter :default-fn %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :default-fn identity] ["-b" "--bb" :id :aa :default-fn identity]])))))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (remove nil? (map :short-opt %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa"] ["-a" "--bb"]])))))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (remove nil? (map :long-opt %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa"] ["-b" "--aa"]])))))
    (is (= "java.lang.AssertionError: Assert failed: (every? (comp not (partial every? identity)) (map (juxt :assoc-fn :update-fn) %))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :assoc-fn assoc :update-fn inc]])))))
    (is (= "java.lang.AssertionError: Assert failed: (every? :id %)"
           (thrown-str (fn [] (cli/get-default-options [["-a" nil]])))))
    (is (= nil
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :assoc-fn assoc]]))))))
  (testing "two conditions failing at once: the first in tools.cli's order is the one named"
    (is (= "java.lang.AssertionError: Assert failed: (every? :id %)"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" nil :assoc-fn assoc :update-fn inc]])))))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (remove nil? (map :short-opt %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :assoc-fn assoc :update-fn inc] ["-a" "--bb"]])))))
    (is (= "java.lang.AssertionError: Assert failed: (distinct?* (remove nil? (map :long-opt %)))"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :assoc-fn assoc :update-fn inc] ["-b" "--aa"]]))))))
  (testing "a spec's props must pair, and so must parse-opts' options"
    (is (= "java.lang.IllegalArgumentException: No value supplied for key: :default"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa" :default]])))))
    (is (= "java.lang.IllegalArgumentException: No value supplied for key: :strict"
           (thrown-str (fn [] (cli/parse-opts [] [["-a" "--aa"]] :strict)))))))

(deftest default-options
  ;; get-default-options: tools.cli 1.2.245's own semantics
  (testing ":default values"
    (is (= {:aa 1, :cc nil}
           (cli/get-default-options [["-a" "--aa N" :default 1] ["-b" "--bb"] ["-c" "--cc" :default nil]])))
    (is (= {:greeting "hello", :times 1}
           (cli/get-default-options demo-options)))
    (is (= {}
           (cli/get-default-options []))))
  (testing ":default-fn: called with the :default map, its result applied to the old value"
    (is (= {:xx 3, :yy 6}
           (cli/get-default-options [["-x" "--xx N" :default 3] ["-y" "--yy" :default-fn (fn [m] (fn [_] (* 2 (:xx m))))]])))
    (is (= {:xx 3}
           (cli/get-default-options [["-x" "--xx N" :default 3 :default-fn (constantly inc)]])))
    (is (= {:xx nil}
           (cli/get-default-options [["-x" "--xx N" :default-fn (constantly :k)]]))))
  (testing "a :default-fn answering a non-fn throws, as on the JVM (its message is the host's: compared by class)"
    (is (str/starts-with? (thrown-str (fn [] (cli/get-default-options [["-x" "--xx N" :default-fn (constantly 5)]])))
                          "java.lang.ClassCastException"))))

(deftest cohost-demo
  ;; cohost's dev/cli-demo/src/demo/main.cljc options, parsed as JVM tools.cli parses them
  (testing "what -main reads"
    (is (= {:options {:greeting "hello", :times 1}, :arguments [], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts [] demo-options)))
    (is (= {:options {:greeting "hello", :times 1}, :arguments ["jvm-user"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["jvm-user"] demo-options)))
    (is (= {:options {:greeting "hi", :times 3, :loud true}, :arguments ["bob"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["-g" "hi" "-n" "3" "-l" "bob"] demo-options)))
    (is (= {:options {:greeting "hey", :times 2, :loud true}, :arguments ["alice" "extra"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["--greeting=hey" "--times" "2" "--loud" "alice" "extra"] demo-options)))
    (is (= {:options {:greeting "hello", :times 2, :loud true}, :arguments ["carol"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["-ln2" "carol"] demo-options)))
    (is (= {:options {:greeting "yo", :times 1, :loud true}, :arguments ["dave"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["-lgyo" "dave"] demo-options)))
    (is (= {:options {:greeting "hello", :times 1, :loud true}, :arguments ["dave"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["dave" "-l"] demo-options)))
    (is (= {:options {:greeting "hello", :times 1}, :arguments ["-l"], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["--" "-l"] demo-options))))
  (testing "what -main reports and exits 2 on"
    (is (= {:options {:greeting "hello", :times 1}, :arguments [], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors ["Missing required argument for \"-n N\""]}
           (cli/parse-opts ["-n"] demo-options)))
    (is (= {:options {:greeting "hello", :times nil}, :arguments [], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors nil}
           (cli/parse-opts ["--times" "x"] demo-options)))
    (is (= {:options {:greeting "hello", :times 1}, :arguments [], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors ["Unknown option: \"--bogus\"" "Unknown option: \"-z\""]}
           (cli/parse-opts ["--bogus" "-z"] demo-options)))
    (is (= {:options {:greeting "hello", :times 1}, :arguments [], :summary "  -g, --greeting WORD  hello  the greeting\n  -n, --times N        1      how many lines\n  -l, --loud                  upper-case the greeting", :errors ["Missing required argument for \"--greeting WORD\""]}
           (cli/parse-opts ["--greeting"] demo-options)))))
