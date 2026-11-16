package spike;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import org.teavm.backend.wasm.TeaVMWasmGCHost;
import org.teavm.backend.wasm.generate.classes.WasmGCClassInfoProvider;
import org.teavm.backend.wasm.intrinsics.WasmGCIntrinsic;
import org.teavm.backend.wasm.intrinsics.WasmGCIntrinsicContext;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmLocal;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.model.WasmStorageType;
import org.teavm.backend.wasm.model.WasmStructure;
import org.teavm.backend.wasm.model.WasmType;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmExpression;
import org.teavm.backend.wasm.model.expression.WasmGetGlobal;
import org.teavm.backend.wasm.model.expression.WasmGetLocal;
import org.teavm.backend.wasm.model.expression.WasmNullConstant;
import org.teavm.backend.wasm.model.expression.WasmSetLocal;
import org.teavm.backend.wasm.model.expression.WasmSignedType;
import org.teavm.backend.wasm.model.expression.WasmStructGet;
import org.teavm.backend.wasm.model.expression.WasmStructNew;
import org.teavm.backend.wasm.model.expression.WasmStructSet;
import org.teavm.model.MethodReference;
import org.teavm.model.ValueType;
import org.teavm.ast.InvocationExpr;

/**
 * pin17: a Class of its own for every run-time fn class (JVM parity: (class f) is the fn's class).
 *
 * Run-time fn classes keep sharing the host CODE (spike.late.LateFn / LateRestFn: one Java class, one
 * vtable layout, one set of virtual-method function refs), but each one gets its own ClassInfo and its
 * own copy of the host's virtual table whose class slot points at that ClassInfo. Instances carry the
 * copied vtable, so Object.getClass (vt.class), Class.forName, arrays of the class (built lazily from
 * the ClassInfo's arrayType), Class.isInstance (the rebadged supertype set) and protocol dispatch all
 * see the run-time class, while every virtual call reads the same function refs it did before.
 *
 *   java.lang.LateOverlay.cloneLateFn()/cloneLateRestFn() : ClassInfo  -- a fresh ClassInfo + vtable copy
 *   java.lang.LateOverlay.stamp0(Object, ClassInfo)                   -- obj.vt = ci.vtable
 */
final class FnClassIntrinsics implements WasmGCIntrinsic {
  static final String OV = "java.lang.LateOverlay";
  static final ValueType CI = ValueType.object("org.teavm.runtime.reflect.ClassInfo");

  static void install(TeaVMWasmGCHost gc) {
    FnClassIntrinsics in = new FnClassIntrinsics();
    gc.addIntrinsic(new MethodReference(OV, "cloneLateFn", CI), in);
    gc.addIntrinsic(new MethodReference(OV, "cloneLateRestFn", CI), in);
    gc.addIntrinsic(new MethodReference(OV, "stamp0", ValueType.object("java.lang.Object"), CI, ValueType.VOID), in);
    // pin18: spike.late.LatePrims.ci$P<sig>() -- a fresh ClassInfo + vtable copy of the prim host LatePrims$P<sig>
    gc.addIntrinsicFactory((ref, fctx) -> ref.getClassName().equals("spike.late.LatePrims") && ref.getName().startsWith("ci$")
        ? in : null);
  }

  private final Map<String, WasmFunction> cloners = new HashMap<>();
  private WasmModule forModule;

  @Override
  public WasmExpression apply(InvocationExpr inv, WasmGCIntrinsicContext ctx) {
    WasmGCClassInfoProvider cip = ctx.classInfoProvider();
    var ciType = cip.reflectionTypes().classInfo();
    switch (inv.getMethod().getName()) {
      case "stamp0": {
        WasmStructure objStruct = cip.getClassInfo("java.lang.Object").getStructure();
        WasmExpression obj = ctx.generate(inv.getArguments().get(0));
        WasmExpression ci = ctx.generate(inv.getArguments().get(1));
        return new WasmStructSet(objStruct, obj, WasmGCClassInfoProvider.VT_FIELD_OFFSET,
            new WasmStructGet(ciType.structure(), ci, ciType.vtableIndex()));
      }
      case "cloneLateFn":
        return new WasmCall(cloner(ctx, "spike.late.LateFn"));
      case "cloneLateRestFn":
        return new WasmCall(cloner(ctx, "spike.late.LateRestFn"));
      default:
        if (inv.getMethod().getName().startsWith("ci$"))
          return new WasmCall(cloner(ctx, "spike.late.LatePrims$" + inv.getMethod().getName().substring(3)));
        throw new IllegalArgumentException(inv.getMethod().toString());
    }
  }

  private static WasmExpression copyField(WasmStructure s, WasmExpression src, int i) {
    var g = new WasmStructGet(s, src, i);
    if (s.getFields().get(i).getType() instanceof WasmStorageType.Packed) g.setSignedType(WasmSignedType.UNSIGNED);
    return g;
  }

  private WasmFunction cloner(WasmGCIntrinsicContext ctx, String host) {
    if (forModule != ctx.module()) { cloners.clear(); forModule = ctx.module(); }
    WasmFunction f = cloners.get(host);
    if (f != null) return f;
    WasmGCClassInfoProvider cip = ctx.classInfoProvider();
    var ciType = cip.reflectionTypes().classInfo();
    WasmStructure ciStruct = ciType.structure();
    var hostInfo = cip.getClassInfo(host);
    WasmStructure vtStruct = hostInfo.getVirtualTableStructure();
    f = new WasmFunction(ctx.functionTypes().of(ciStruct.getReference()));
    f.setName(ctx.names().topLevel("teavm@lateFnClass@" + host));
    ctx.module().functions.add(f);
    cloners.put(host, f);
    WasmLocal ci = new WasmLocal(ciStruct.getReference(), "ci");
    WasmLocal vt = new WasmLocal(vtStruct.getReference(), "vt");
    f.add(ci);
    f.add(vt);
    // the ClassInfo: every field of the host's, less the canonical Class object (made lazily for the
    // new ClassInfo by teavm@classObject), the array class (made lazily by teavm@getArrayClass, so
    // arrays of the run-time class get their own class) and the vtable (set below)
    ciStruct.init();
    var ciNew = new WasmStructNew(ciStruct);
    for (int i = 0; i < ciStruct.getFields().size(); i++) {
      if (i == ciType.vtableIndex() || i == ciType.classObjectIndex() || i == ciType.arrayTypeIndex()) {
        ciNew.getInitializers().add(new WasmNullConstant((WasmType.Reference) ciStruct.getFields().get(i).getUnpackedType()));
      } else {
        ciNew.getInitializers().add(copyField(ciStruct, new WasmGetGlobal(hostInfo.getPointer()), i));
      }
    }
    f.getBody().add(new WasmSetLocal(ci, ciNew));
    // the vtable: the host's own function refs, class slot -> the new ClassInfo
    vtStruct.init();
    var vtNew = new WasmStructNew(vtStruct);
    for (int i = 0; i < vtStruct.getFields().size(); i++) {
      if (i == WasmGCClassInfoProvider.CLASS_FIELD_OFFSET) vtNew.getInitializers().add(new WasmGetLocal(ci));
      else vtNew.getInitializers().add(copyField(vtStruct, new WasmGetGlobal(hostInfo.getVirtualTablePointer()), i));
    }
    f.getBody().add(new WasmSetLocal(vt, vtNew));
    f.getBody().add(new WasmStructSet(ciStruct, new WasmGetLocal(ci), ciType.vtableIndex(), new WasmGetLocal(vt)));
    f.getBody().add(new WasmGetLocal(ci));
    return f;
  }
}
