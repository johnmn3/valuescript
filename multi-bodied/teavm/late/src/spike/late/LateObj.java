package spike.late;

/**
 * Open world (C2 G2.4): base of every host shape (generated S<k>, see GenHosts). An
 * instance of a run-time deftype / reify / defrecord is one of the pool subclasses
 * S<k>.H<j>; its Class is rebadged as the run-time class, its fields live in {@link #fs}
 * and every method dispatches into the late module through {@link LateClass#slot}.
 */
public abstract class LateObj {
  public final LateClass lc;
  public final Object[] fs;
  protected LateObj(LateClass lc) { this.lc = lc; this.fs = lc.nFields == 0 ? Late.NOFS : new Object[lc.nFields]; }
  public boolean equals(Object o) { int f = lc.mEquals; if (f < 0) return super.equals(o); return Hosts.tOO_I(lc.id, f, this, o) != 0; }
  public int hashCode() { int f = lc.mHash; if (f < 0) return super.hashCode(); return Hosts.tO_I(lc.id, f, this); }
  public String toString() { int f = lc.mString; if (f < 0) return lc.name + "@" + Integer.toHexString(System.identityHashCode(this)); return (String) Hosts.tO_O(lc.id, f, this); }
}
