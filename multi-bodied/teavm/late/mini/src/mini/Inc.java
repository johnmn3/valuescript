package mini;
/** Java-side clojure.core/inc for the miniature (no stock core in the mini image). */
public final class Inc extends clojure.lang.AFn {
  public Object invoke(Object x) { return clojure.lang.Numbers.inc(x); }
}
