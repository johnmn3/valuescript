#!/usr/bin/env bash
# queue9.sh — discriminators for the session posture's trap (VS_CLI_HOST=embed VS_CLI_COMPILE=session): a program with
# no macro; a macro defined and never called; a macro of no parameters called once. Each alone behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
SES="VS_CLI_HOST=embed VS_CLI_COMPILE=session"
PROBE_TIMEOUT=300 PROBE_ENV="$SES" PROBE_BODY='(ns sc.main)
(defn f [x] (+ x 1))
(println "no macro" (f 41))' $B "$L/c-session-nomacro.log" "$T/flat-probe.sh" session-nomacro "$PIN" session
PROBE_TIMEOUT=300 PROBE_ENV="$SES" PROBE_BODY='(ns sc.main)
(defmacro twice [x] (list (quote do) x x))
(println "macro defined, never called")' $B "$L/c-session-unused.log" "$T/flat-probe.sh" session-unused "$PIN" session
PROBE_TIMEOUT=300 PROBE_ENV="$SES" PROBE_BODY='(ns sc.main)
(defmacro one [] 1)
(println "macro of no parameters ->" (one))' $B "$L/c-session-noarg.log" "$T/flat-probe.sh" session-noarg "$PIN" session
echo QUEUE9-DONE
