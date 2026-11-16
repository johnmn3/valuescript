package org.teavm.classlib.java.util.concurrent;

import java.util.concurrent.TimeUnit;

/**
 * Synchronous java.util.concurrent.ForkJoinTask for the spike classlib
 * (absent from TeaVM 0.14.1; measured 2026-11-10, c0-conformance
 * chunk-05 build: "Class java.util.concurrent.ForkJoinTask was not
 * found", from clojure.core.reducers). The body's threads are fibers
 * under the async-made-synchronous transform, so fork() executes the
 * task immediately on the calling fiber and join() returns its result:
 * reduction RESULTS are identical to the parallel JVM execution (fork/
 * join ordering is not observable in reducers' folds), only the
 * parallelism is absent — which is the spike's design for all
 * concurrency. Exceptions from exec() are captured and rethrown by
 * join()/get(), as on the JVM.
 */
public abstract class TForkJoinTask<V> implements java.util.concurrent.Future<V>, java.io.Serializable {
    private static final long serialVersionUID = -7721805057305804111L;

    private V result;
    private Throwable exception;
    private boolean done;

    protected abstract boolean exec();

    public final TForkJoinTask<V> fork() {
        if (!done) {
            try {
                exec();
            } catch (Throwable t) {
                exception = t;
            }
            done = true;
        }
        return this;
    }

    public final V join() {
        fork();
        if (exception != null) {
            if (exception instanceof RuntimeException) {
                throw (RuntimeException) exception;
            }
            if (exception instanceof Error) {
                throw (Error) exception;
            }
            throw new RuntimeException(exception);
        }
        return result;
    }

    public final void invoke() {
        join();
    }

    public static void invokeAll(TForkJoinTask<?>... tasks) {
        for (TForkJoinTask<?> t : tasks) {
            t.fork();
        }
        for (TForkJoinTask<?> t : tasks) {
            t.join();
        }
    }

    public static void invokeAll(java.util.Collection<? extends TForkJoinTask<?>> tasks) {
        for (TForkJoinTask<?> t : tasks) {
            t.fork();
        }
        for (TForkJoinTask<?> t : tasks) {
            t.join();
        }
    }

    // Added 2026-11-10 (c0-conformance cleanup chunk-05 build): these
    // two were referenced by clojure.core.reducers compiled code and
    // missing ("Method java.util.concurrent.ForkJoinTask.adapt(...)",
    // "inForkJoinPool()Z").
    public static <T> TForkJoinTask<T> adapt(final java.util.concurrent.Callable<? extends T> callable) {
        return new TForkJoinTask<T>() {
            protected boolean exec() {
                try {
                    setRawResult(callable.call());
                } catch (Exception e) {
                    completeExceptionally(e);
                }
                return true;
            }
        };
    }

    public static TForkJoinTask<?> adapt(final Runnable runnable) {
        return new TForkJoinTask<Object>() {
            protected boolean exec() {
                runnable.run();
                return true;
            }
        };
    }

    public static boolean inForkJoinPool() {
        return false;
    }

    public boolean tryUnfork() {
        return false;
    }

    public int getForkJoinTaskTag() {
        return 0;
    }

    protected void setRawResult(V value) {
        result = value;
    }

    public V getRawResult() {
        return result;
    }

    protected boolean completeExceptionally(Throwable ex) {
        exception = ex;
        done = true;
        return true;
    }

    // Future
    public boolean cancel(boolean mayInterruptIfRunning) {
        return false;
    }

    public boolean isCancelled() {
        return false;
    }

    public boolean isDone() {
        return done;
    }

    public V get() {
        return join();
    }

    public V get(long timeout, TimeUnit unit) {
        return join();
    }

    public boolean isCompletedNormally() {
        return done && exception == null;
    }

    public boolean isCompletedAbnormally() {
        return exception != null;
    }

    public Throwable getException() {
        return exception;
    }
}
