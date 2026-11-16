package spike.late;

import java.util.HashMap;

/** Run-time class record: one per class the in-image compiler (3a) turned into a late-linked module. */
public final class LateClass {
  public final int id;
  public final String name;      // binary name, dots
  public final String internal;  // internal name, slashes
  public boolean rest;           // extends RestFn (else AFunction)
  /** FN (LateFn/LateRestFn host), OBJ (open-world pool host), IFACE (pool interface) */
  public static final int FN = 0, OBJ = 1, IFACE = 2;
  public int kind;
  public int shape = -1, poolIdx = -1;
  /** the Class object the run-time class answers to (a rebadged pool class, or LateFn/LateRestFn) */
  public Class<?> cls;
  /** the forward declaration this class replaces (made when its compile stub was defined), or null */
  public LateClass fwd;
  public String superInternal;
  public String[] ifaces = new String[0];
  public int access;
  /** host shape method k -> late function (or -1) */
  public int[] slot = new int[0];
  public int mEquals = -1, mHash = -1, mString = -1;
  /** static methods: name+desc -> late function */
  public final HashMap<String, Integer> statics = new HashMap<>();
  /** interface (abstract) methods declared by a run-time interface: name+desc */
  public final java.util.ArrayList<String> abstracts = new java.util.ArrayList<>();
  /** public field name -> desc, for reflection (declared order) */
  public final java.util.ArrayList<String[]> fieldList = new java.util.ArrayList<>();
  public Object[] consts = new Object[0];
  public int nFields;
  public final HashMap<String, Integer> fieldIdx = new HashMap<>();
  public final HashMap<String, String> fieldDesc = new HashMap<>();
  /** ctor descriptor -> field index for each ctor parameter (simple Clojure ctors only). */
  public final HashMap<String, int[]> ctors = new HashMap<>();
  /** name+desc -> exported function index in the late module. */
  public final HashMap<String, Integer> methods = new HashMap<>();
  public final int[] inv = new int[21];
  public final int[] doInv = new int[22];
  public int reqArity = -1;
  /** pin18/19: LatePrims host index, and per IFn$<sig> it implements: the invokePrim desc and its late function */
  public int primHost = -1;
  public String[] primDescs = new String[0];
  public int[] primM = new int[0];
  public int meta = -1, withMeta = -1, clinit = -1;
  public int moduleBytes;
  public long compileNanos, linkNanos;

  LateClass(int id, String internal) {
    this.id = id;
    this.internal = internal;
    this.name = internal.replace('/', '.');
    java.util.Arrays.fill(inv, -1);
    java.util.Arrays.fill(doInv, -1);
  }
}
