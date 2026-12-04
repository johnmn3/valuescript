(ns st-sleep "run.py --self-test (C2): a program that sleeps past the harness's 8 s bound -- TIMEOUT.")
(Thread/sleep 60000)
(println "answer=" 42)
