(ns w2c.mini
  "the miniature fixture of the W2-C scripted session (Bazel build-out, session integration): a namespace small enough
   that an edit to one form is one request, and whose answers show the edit took")

(defn bump [x] (+ x 1))

(defn twice [x] (bump (bump x)))

(twice 40)
