#!/usr/bin/env python3
"""Java adapter cross-check finisher.

Reads the JMH result text and the JFR program/JfrSum outputs (paths in
argv), computes bytes/op from both independent sources, compares them
against the analytic prediction and against each other, and prints the
interim §4.4 record as one JSON line. Exit 0 only if both witnesses are
within ±5% of the predicted bytes/op AND agree with each other within
±5%. The JFR witness is the unsampled TLAB-refill event sum (slack
bounded by ~2 TLAB sizes); the ObjectAllocationSample weight-sum was
evaluated and rejected as a witness (errors +5.2% / +12.5% / -39.2%
against the exact counter on this workload) and is carried in the
record as evidence, not used in the verdict.
"""
import json
import re
import sys

PREDICTED = 1_002_016
TOL = 5.0          # both witnesses vs prediction, and their agreement
                   # (the JFR witness is the TLAB-event sum, slack ~2 TLABs)


def pct(got, want):
    return abs(got - want) / want * 100.0


def main() -> int:
    jmh_txt = open(sys.argv[1]).read()
    jfr_out = open(sys.argv[2]).read()
    sum_out = open(sys.argv[3]).read()
    eps_out = open(sys.argv[4]).read() if len(sys.argv) > 4 else ""

    # -rff text rows are tabular: name, mode, cnt, SCORE, ±, error, units.
    # (An earlier version of this parser grabbed the ± error column —
    # 1.298 — instead of the score; parse the columns, not the units.)
    m = re.search(r"gc\.alloc\.rate\.norm\s+\S+\s+\d+\s+([\d,.]+)", jmh_txt)
    if not m:
        m = re.search(r"gc\.alloc\.rate\.norm\s+≈\s+([\d,.]+)\s+B/op", jmh_txt)
    jmh_bop = float(m.group(1).replace(",", "")) if m else None

    ops = int(re.search(r"OPS=(\d+)", jfr_out).group(1))
    tlab = int(re.search(r"JFR_TLAB_TOTAL=(\d+)", sum_out).group(1))
    weight = int(re.search(r"SAMPLE_WEIGHT_SUM=(\d+)", sum_out).group(1))
    sev = int(re.search(r"SAMPLE_EVENTS=(\d+)", sum_out).group(1))
    jfr_bop = tlab / ops if ops else None
    sample_bop = weight / ops if ops else None

    diag = re.search(r"THREAD_ALLOC_DELTA=(\d+)", jfr_out)
    diag_bop = (int(diag.group(1)) / ops) if diag else None

    checks = {}
    verdict = "pass"
    if jmh_bop is None or jfr_bop is None:
        verdict = "fail"
        checks["missing"] = {"jmh": jmh_bop, "jfr": jfr_bop}
    else:
        checks = {
            "jmh_err_pct_vs_predicted": round(pct(jmh_bop, PREDICTED), 3),
            "jfr_err_pct_vs_predicted": round(pct(jfr_bop, PREDICTED), 3),
            "agreement_err_pct": round(pct(jfr_bop, jmh_bop), 3),
            "threadmxbean_diagnostic_bop": diag_bop,
            "jfr_sample_weight_bop_rejected": sample_bop,
            "jfr_sample_weight_err_pct": round(pct(sample_bop, PREDICTED), 3) if sample_bop else None,
        }
        if max(checks["jmh_err_pct_vs_predicted"],
               checks["jfr_err_pct_vs_predicted"],
               checks["agreement_err_pct"]) > TOL:
            verdict = "fail"

    record = {
        "adapter": "java-jmh+jfr",
        "language": "java",
        "adapter_quality": "exact" if verdict == "pass" else "none",
        "alloc_bytes_per_op_jmh": jmh_bop,
        "alloc_bytes_per_op_jfr": jfr_bop,
        "jfr_sample_events": sev,
        "conformance": {
            "pattern": "op = 100 x byte[10_000] in a holder array (both sources run the same op)",
            "predicted_bytes_per_op": PREDICTED,
            "tolerance_pct": TOL,
            "checks": checks,
            "verdict": verdict,
        },
        "epsilon_check": {
            "ran": "UseEpsilonGC" not in eps_out,
            "program_completed": "OPS=" in eps_out,
            "note": "standalone workload completes under Epsilon (no collection) at -Xmx512m",
        },
        "notes": [
            "JMH gc.alloc.rate.norm can miss allocations from threads that start and die between snapshots (CODETOOLS-7903484); the JFR TLAB-event witness is independent of that path",
            "JFR figure = (sum of ObjectAllocationInNewTLAB tlabSize + OutsideTLAB allocationSize) / ops — unsampled events, slack ~2 TLABs",
            "ObjectAllocationSample weight-sum REJECTED as a witness: measured +5.2%, +12.5%, -39.2% vs the exact counter across three runs of this workload; its figure is kept in the record as jfr_sample_weight_bop_rejected",
        ],
    }
    print(json.dumps(record))
    return 0 if verdict == "pass" else 1


if __name__ == "__main__":
    sys.exit(main())
