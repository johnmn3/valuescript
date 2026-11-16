package spike;
// What TeaVM's async (coroutine) primitives become in a one-thread body.
// A TeaVM body is one thread: nothing else in it can release a monitor,
// notify, or put to a queue, so a wait for one of those can never end.
// Cross-body coordination goes through Eve's region (its own wait/notify),
// not through these.
public final class SyncOps {
  public static void sleep(long millis) {
    long until = System.currentTimeMillis() + millis;
    while (System.currentTimeMillis() < until) { /* timed wait, no other thread to yield to */ }
  }
  public static void noop() { }
  public static RuntimeException wouldBlock(String what) {
    return new IllegalStateException(what + ": would block forever (a TeaVM body has one thread)");
  }
}
