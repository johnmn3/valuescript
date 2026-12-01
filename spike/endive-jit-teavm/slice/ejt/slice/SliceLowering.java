package ejt.slice;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.teavm.ast.ArrayFromDataExpr;
import org.teavm.ast.AssignmentStatement;
import org.teavm.ast.BinaryExpr;
import org.teavm.ast.BlockStatement;
import org.teavm.ast.BoundCheckExpr;
import org.teavm.ast.BreakStatement;
import org.teavm.ast.CastExpr;
import org.teavm.ast.ConditionalExpr;
import org.teavm.ast.ConditionalStatement;
import org.teavm.ast.ConstantExpr;
import org.teavm.ast.ContinueStatement;
import org.teavm.ast.Expr;
import org.teavm.ast.ExprVisitor;
import org.teavm.ast.GotoPartStatement;
import org.teavm.ast.IdentifiedStatement;
import org.teavm.ast.InitClassStatement;
import org.teavm.ast.InstanceOfExpr;
import org.teavm.ast.InvocationExpr;
import org.teavm.ast.InvocationType;
import org.teavm.ast.MonitorEnterStatement;
import org.teavm.ast.MonitorExitStatement;
import org.teavm.ast.NewArrayExpr;
import org.teavm.ast.NewExpr;
import org.teavm.ast.NewMultiArrayExpr;
import org.teavm.ast.OperationType;
import org.teavm.ast.PrimitiveCastExpr;
import org.teavm.ast.QualificationExpr;
import org.teavm.ast.RegularMethodNode;
import org.teavm.ast.ReturnStatement;
import org.teavm.ast.SequentialStatement;
import org.teavm.ast.Statement;
import org.teavm.ast.StatementVisitor;
import org.teavm.ast.SubscriptExpr;
import org.teavm.ast.SwitchClause;
import org.teavm.ast.SwitchStatement;
import org.teavm.ast.ThrowStatement;
import org.teavm.ast.TryCatchStatement;
import org.teavm.ast.UnaryExpr;
import org.teavm.ast.UnwrapArrayExpr;
import org.teavm.ast.VariableExpr;
import org.teavm.ast.VariableNode;
import org.teavm.ast.WhileStatement;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmFunctionType;
import org.teavm.backend.wasm.model.WasmLocal;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.model.WasmNumType;
import org.teavm.backend.wasm.model.WasmType;
import org.teavm.backend.wasm.model.expression.WasmBlock;
import org.teavm.backend.wasm.model.expression.WasmBranch;
import org.teavm.backend.wasm.model.expression.WasmBreak;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmConditional;
import org.teavm.backend.wasm.model.expression.WasmConversion;
import org.teavm.backend.wasm.model.expression.WasmCopy;
import org.teavm.backend.wasm.model.expression.WasmDrop;
import org.teavm.backend.wasm.model.expression.WasmExpression;
import org.teavm.backend.wasm.model.expression.WasmFill;
import org.teavm.backend.wasm.model.expression.WasmFloat32Constant;
import org.teavm.backend.wasm.model.expression.WasmFloat64Constant;
import org.teavm.backend.wasm.model.expression.WasmFloatBinary;
import org.teavm.backend.wasm.model.expression.WasmFloatBinaryOperation;
import org.teavm.backend.wasm.model.expression.WasmFloatType;
import org.teavm.backend.wasm.model.expression.WasmFloatUnary;
import org.teavm.backend.wasm.model.expression.WasmFloatUnaryOperation;
import org.teavm.backend.wasm.model.expression.WasmGetLocal;
import org.teavm.backend.wasm.model.expression.WasmInt32Constant;
import org.teavm.backend.wasm.model.expression.WasmInt64Constant;
import org.teavm.backend.wasm.model.expression.WasmIntBinary;
import org.teavm.backend.wasm.model.expression.WasmIntBinaryOperation;
import org.teavm.backend.wasm.model.expression.WasmIntType;
import org.teavm.backend.wasm.model.expression.WasmIntUnary;
import org.teavm.backend.wasm.model.expression.WasmIntUnaryOperation;
import org.teavm.backend.wasm.model.expression.WasmInt64Subtype;
import org.teavm.backend.wasm.model.expression.WasmInt32Subtype;
import org.teavm.backend.wasm.model.expression.WasmMemoryGrow;
import org.teavm.backend.wasm.model.expression.WasmStoreFloat64;
import org.teavm.backend.wasm.model.expression.WasmStoreFloat32;
import org.teavm.backend.wasm.model.expression.WasmStoreInt64;
import org.teavm.backend.wasm.model.expression.WasmStoreInt32;
import org.teavm.backend.wasm.model.expression.WasmLoadFloat64;
import org.teavm.backend.wasm.model.expression.WasmLoadFloat32;
import org.teavm.backend.wasm.model.expression.WasmLoadInt64;
import org.teavm.backend.wasm.model.expression.WasmLoadInt32;
import org.teavm.backend.wasm.model.expression.WasmReturn;
import org.teavm.backend.wasm.model.expression.WasmSetLocal;
import org.teavm.backend.wasm.model.expression.WasmSwitch;
import org.teavm.backend.wasm.model.expression.WasmUnreachable;
import org.teavm.model.MethodReference;
import org.teavm.model.ValueType;
import org.teavm.model.util.VariableType;

/**
 * Lowers the decompiled AST of a slice unit onto TeaVM's wasm expression model: the primitive subset, endive's
 * generated-code object model ({@link EndiveModel}) and the java.lang statics in {@link JavaLang}.
 * Java semantics that wasm does not give for free are spelled out: MIN / -1 and MIN % -1 (no trap in Java),
 * lcmp/fcmpl/fcmpg, trunc_sat for float-to-int casts, i2b/i2s/i2c, and long shift counts. Everything outside the
 * subset throws {@link UnsupportedInSlice} naming the construct.
 */
final class SliceLowering implements StatementVisitor, ExprVisitor {
    private final Set<String> loaded;
    private final Set<String> withStaticInit;
    private final Map<String, WasmFunction> imports = new LinkedHashMap<>();
    private MethodReference hot;
    private final WasmModule module = new WasmModule();
    private final Map<MethodReference, WasmFunction> functions = new HashMap<>();
    private final Map<String, WasmFunctionType> signatures = new HashMap<>();

    // per-function state
    private WasmFunction function;
    private List<WasmLocal> locals;
    private List<Boolean> erased; // per variable: an erased Memory/Instance parameter (or a copy of one)
    private List<WasmExpression> target;
    private WasmExpression result;
    private WasmType resultType;
    private final Map<IdentifiedStatement, WasmBlock> breakTargets = new IdentityHashMap<>();
    private final Map<IdentifiedStatement, WasmBlock> continueTargets = new IdentityHashMap<>();
    private IdentifiedStatement currentBreakTarget;
    private IdentifiedStatement currentContinueTarget;
    private final Map<WasmType, List<WasmLocal>> temps = new HashMap<>();
    private final Map<WasmType, Integer> tempsInUse = new HashMap<>();

    SliceLowering(Set<String> loaded, Set<String> withStaticInit) {
        this.loaded = loaded;
        this.withStaticInit = withStaticInit;
    }

    int importCount() {
        return imports.size();
    }

    WasmModule lower(List<RegularMethodNode> methods, MethodReference hot) {
        this.hot = hot;
        for (RegularMethodNode method : methods) {
            MethodReference ref = method.getReference();
            WasmFunction fn = new WasmFunction(signature(ref));
            fn.setName(ref.getClassName() + "." + ref.getDescriptor().toString());
            fn.setJavaMethod(ref);
            if (ref.equals(hot)) {
                fn.setExportName(ref.getName());
            }
            functions.put(ref, fn);
            module.functions.add(fn);
        }
        for (RegularMethodNode method : methods) {
            lowerBody(method);
        }
        if (!imports.isEmpty()) {
            // wasm numbers imported functions first; imports were created on first use, after the unit's
            List<WasmFunction> defined = new ArrayList<>();
            for (WasmFunction fn : module.functions) {
                if (fn.getImportName() == null) {
                    defined.add(fn);
                }
            }
            module.functions.clear();
            for (WasmFunction fn : imports.values()) {
                module.functions.add(fn);
            }
            for (WasmFunction fn : defined) {
                module.functions.add(fn);
            }
        }
        return module;
    }

    // the wasm signature of a unit method or generated function: its parameters minus the erased Memory/Instance
    private WasmFunctionType signature(MethodReference ref) {
        List<WasmType> params = new ArrayList<>();
        for (ValueType p : ref.getParameterTypes()) {
            if (!EndiveModel.erased(p)) {
                params.add(wasmType(p, ref));
            }
        }
        WasmType ret = ref.getReturnType() == ValueType.VOID ? null : wasmType(ref.getReturnType(), ref);
        return type(ret, params);
    }

    private WasmFunctionType type(WasmType ret, List<WasmType> params) {
        String key = ret + "" + params;
        WasmFunctionType type = signatures.get(key);
        if (type == null) {
            type = new WasmFunctionType(null, ret, params);
            signatures.put(key, type);
            module.types.add(type);
        }
        return type;
    }

    // an imported function, created on first use; imports keep first-use order, so the output is deterministic
    private WasmFunction importFunction(String moduleName, String name, WasmFunctionType type) {
        String key = moduleName + "." + name;
        WasmFunction fn = imports.get(key);
        if (fn == null) {
            fn = new WasmFunction(type);
            fn.setName(key);
            fn.setImportModule(moduleName);
            fn.setImportName(name);
            imports.put(key, fn);
            module.functions.add(fn);
        }
        return fn;
    }

    // endive's generated code serves VS's modules, whose memory is shared (threads): the import says so, which also
    // makes linking to an unshared memory fail instead of silently changing what an atomic means
    private void useMemory() {
        if (module.memoryImportName == null) {
            module.memoryImportModule = "env";
            module.memoryImportName = "memory";
            module.sharedMemory = true;
            module.setMinMemorySize(0);
            module.setMaxMemorySize(65536);
        }
    }

    private void lowerBody(RegularMethodNode method) {
        MethodReference ref = method.getReference();
        function = functions.get(ref);
        locals = new ArrayList<>();
        erased = new ArrayList<>();
        temps.clear();
        tempsInUse.clear();
        List<VariableNode> variables = method.getVariables();
        ValueType[] params = ref.getParameterTypes();
        // static method: variable 0 is the unused 'this' slot, 1..n the parameters
        for (int i = 1; i < variables.size(); i++) {
            VariableNode v = variables.get(i);
            boolean isErasedParam = i <= params.length && EndiveModel.erased(params[i - 1]);
            if (isErasedParam || v.getType() == VariableType.OBJECT) {
                // no wasm local: an erased Memory/Instance parameter, or an object slot that may only be copied
                // from one (any other use is refused where it happens)
                locals.add(null);
                erased.add(isErasedParam);
                continue;
            }
            WasmLocal local = new WasmLocal(wasmType(v.getType(), ref), v.getName());
            function.add(local);
            locals.add(local);
            erased.add(false);
        }
        target = function.getBody();
        method.getBody().acceptVisitor(this);
        if (ref.getReturnType() != ValueType.VOID) {
            target.add(new WasmUnreachable());
        }
    }

    private WasmLocal temp(WasmType type) {
        List<WasmLocal> pool = temps.computeIfAbsent(type, t -> new ArrayList<>());
        int used = tempsInUse.getOrDefault(type, 0);
        if (used == pool.size()) {
            WasmLocal local = new WasmLocal(type, "slice_tmp_" + typeName(type) + "_" + pool.size());
            function.add(local);
            pool.add(local);
        }
        tempsInUse.put(type, used + 1);
        return pool.get(used);
    }

    // spelled out: WasmType.toString differs between the JVM and TeaVM's classlib, and names reach the output
    private static String typeName(WasmType type) {
        if (type == WasmType.INT32) {
            return "i32";
        } else if (type == WasmType.INT64) {
            return "i64";
        } else if (type == WasmType.FLOAT32) {
            return "f32";
        }
        return "f64";
    }

    private void release(WasmType type) {
        tempsInUse.put(type, tempsInUse.get(type) - 1);
    }

    private static WasmType wasmType(ValueType type, MethodReference where) {
        if (type instanceof ValueType.Primitive) {
            switch (((ValueType.Primitive) type).getKind()) {
                case BOOLEAN:
                case BYTE:
                case SHORT:
                case CHARACTER:
                case INTEGER:
                    return WasmType.INT32;
                case LONG:
                    return WasmType.INT64;
                case FLOAT:
                    return WasmType.FLOAT32;
                case DOUBLE:
                    return WasmType.FLOAT64;
                default:
                    break;
            }
        }
        throw new UnsupportedInSlice(where + ": type " + type + " (objects need the memory/instance model)");
    }

    private static WasmType wasmType(VariableType type, MethodReference where) {
        if (type == null) {
            return WasmType.INT32; // a slot the optimizer left unused; never read
        }
        switch (type) {
            case INT:
                return WasmType.INT32;
            case LONG:
                return WasmType.INT64;
            case FLOAT:
                return WasmType.FLOAT32;
            case DOUBLE:
                return WasmType.FLOAT64;
            default:
                throw new UnsupportedInSlice(where + ": variable of type " + type);
        }
    }

    private static WasmType wasmType(OperationType type) {
        switch (type) {
            case INT:
                return WasmType.INT32;
            case LONG:
                return WasmType.INT64;
            case FLOAT:
                return WasmType.FLOAT32;
            case DOUBLE:
                return WasmType.FLOAT64;
            default:
                throw new UnsupportedInSlice("operation type " + type);
        }
    }

    private static WasmNumType numType(OperationType type) {
        switch (type) {
            case INT:
                return WasmNumType.INT32;
            case LONG:
                return WasmNumType.INT64;
            case FLOAT:
                return WasmNumType.FLOAT32;
            default:
                return WasmNumType.FLOAT64;
        }
    }

    private static boolean isInt(OperationType type) {
        return type == OperationType.INT || type == OperationType.LONG;
    }

    private static WasmIntType intType(OperationType type) {
        return type == OperationType.LONG ? WasmIntType.INT64 : WasmIntType.INT32;
    }

    private static WasmFloatType floatType(OperationType type) {
        return type == OperationType.FLOAT ? WasmFloatType.FLOAT32 : WasmFloatType.FLOAT64;
    }

    private static WasmExpression intConst(OperationType type, long value) {
        return type == OperationType.LONG ? new WasmInt64Constant(value) : new WasmInt32Constant((int) value);
    }

    private static WasmExpression i32(int value) {
        return new WasmInt32Constant(value);
    }

    private WasmExpression lower(Expr expr) {
        expr.acceptVisitor(this);
        WasmExpression r = result;
        result = null;
        return r;
    }

    private void lowerInto(List<Statement> statements, List<WasmExpression> into) {
        List<WasmExpression> old = target;
        target = into;
        for (Statement s : statements) {
            s.acceptVisitor(this);
        }
        target = old;
    }

    private void set(WasmExpression expr, WasmType type) {
        result = expr;
        resultType = type;
    }

    // ---- statements ----

    @Override
    public void visit(AssignmentStatement statement) {
        if (statement.getLeftValue() == null) {
            WasmExpression value = lower(statement.getRightValue());
            if (value != null) {
                target.add(resultType == null ? value : new WasmDrop(value));
            }
            return;
        }
        if (!(statement.getLeftValue() instanceof VariableExpr)) {
            throw new UnsupportedInSlice("assignment to " + statement.getLeftValue().getClass().getSimpleName());
        }
        int index = ((VariableExpr) statement.getLeftValue()).getIndex();
        if (index > 0 && index <= locals.size() && locals.get(index - 1) == null) {
            // an object slot: only a copy of an erased Memory/Instance, which itself carries no value
            if (!isErased(statement.getRightValue())) {
                throw new UnsupportedInSlice("object value assigned to a variable");
            }
            erased.set(index - 1, true);
            return;
        }
        WasmLocal local = local(index);
        target.add(new WasmSetLocal(local, lower(statement.getRightValue())));
    }

    private boolean isErased(Expr expr) {
        if (!(expr instanceof VariableExpr)) {
            return false;
        }
        int index = ((VariableExpr) expr).getIndex();
        return index > 0 && index <= erased.size() && erased.get(index - 1);
    }

    private WasmLocal local(int index) {
        if (index <= 0 || index > locals.size()) {
            throw new UnsupportedInSlice("variable " + index + " outside the method's frame");
        }
        WasmLocal local = locals.get(index - 1);
        if (local == null) {
            throw new UnsupportedInSlice("object variable " + index + " used as a value");
        }
        return local;
    }

    @Override
    public void visit(SequentialStatement statement) {
        for (Statement s : statement.getSequence()) {
            s.acceptVisitor(this);
        }
    }

    @Override
    public void visit(ConditionalStatement statement) {
        WasmConditional cond = new WasmConditional(lower(statement.getCondition()));
        lowerInto(statement.getConsequent(), cond.getThenBlock().getBody());
        lowerInto(statement.getAlternative(), cond.getElseBlock().getBody());
        target.add(cond);
    }

    @Override
    public void visit(SwitchStatement statement) {
        List<SwitchClause> clauses = statement.getClauses();
        if (clauses.isEmpty()) {
            target.add(new WasmDrop(lower(statement.getValue())));
            lowerInto(statement.getDefaultClause(), target);
            return;
        }
        int min = Integer.MAX_VALUE;
        int max = Integer.MIN_VALUE;
        for (SwitchClause clause : clauses) {
            for (int c : clause.getConditions()) {
                min = Math.min(min, c);
                max = Math.max(max, c);
            }
        }
        if ((long) max - min > 4096) {
            throw new UnsupportedInSlice("sparse switch over a range of " + ((long) max - min));
        }
        // block $break [ block $n-1 [ ... block $0 [ block $dispatch [ br_table ] clause 0 ] ... clause n-1 ]
        //   default ]: the end of $dispatch is where clause 0 starts, the end of $i where clause i+1 starts
        WasmBlock breakBlock = new WasmBlock(false);
        IdentifiedStatement oldBreak = currentBreakTarget;
        breakTargets.put(statement, breakBlock);
        currentBreakTarget = statement;

        WasmBlock dispatch = new WasmBlock(false);
        WasmBlock[] nest = new WasmBlock[clauses.size()];
        WasmBlock inner = dispatch;
        for (int i = 0; i < clauses.size(); i++) {
            nest[i] = new WasmBlock(false);
            nest[i].getBody().add(inner);
            inner = nest[i];
        }
        breakBlock.getBody().add(nest[clauses.size() - 1]);

        WasmExpression selector = lower(statement.getValue());
        if (min != 0) {
            selector = new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.SUB, selector, i32(min));
        }
        WasmBlock defaultTarget = nest[clauses.size() - 1];
        WasmSwitch table = new WasmSwitch(selector, defaultTarget);
        WasmBlock[] byValue = new WasmBlock[max - min + 1];
        for (int i = 0; i < clauses.size(); i++) {
            for (int c : clauses.get(i).getConditions()) {
                byValue[c - min] = i == 0 ? dispatch : nest[i - 1];
            }
        }
        for (WasmBlock b : byValue) {
            table.getTargets().add(b != null ? b : defaultTarget);
        }
        dispatch.getBody().add(table);
        for (int i = 0; i < clauses.size(); i++) {
            lowerInto(clauses.get(i).getBody(), nest[i].getBody());
        }
        lowerInto(statement.getDefaultClause(), breakBlock.getBody());
        breakTargets.remove(statement);
        currentBreakTarget = oldBreak;
        target.add(breakBlock);
    }

    @Override
    public void visit(WhileStatement statement) {
        IdentifiedStatement oldBreak = currentBreakTarget;
        IdentifiedStatement oldContinue = currentContinueTarget;
        currentBreakTarget = statement;
        currentContinueTarget = statement;
        WasmBlock outer = new WasmBlock(false);
        WasmBlock loop = new WasmBlock(true);
        outer.getBody().add(loop);
        breakTargets.put(statement, outer);
        continueTargets.put(statement, loop);
        if (statement.getCondition() != null) {
            WasmExpression cond = lower(statement.getCondition());
            loop.getBody().add(new WasmBranch(new WasmIntUnary(WasmIntType.INT32, WasmIntUnaryOperation.EQZ, cond),
                    outer));
        }
        lowerInto(statement.getBody(), loop.getBody());
        loop.getBody().add(new WasmBreak(loop));
        breakTargets.remove(statement);
        continueTargets.remove(statement);
        currentBreakTarget = oldBreak;
        currentContinueTarget = oldContinue;
        target.add(outer);
    }

    @Override
    public void visit(BlockStatement statement) {
        WasmBlock block = new WasmBlock(false);
        breakTargets.put(statement, block);
        lowerInto(statement.getBody(), block.getBody());
        breakTargets.remove(statement);
        target.add(block);
    }

    @Override
    public void visit(BreakStatement statement) {
        IdentifiedStatement to = statement.getTarget() != null ? statement.getTarget() : currentBreakTarget;
        WasmBlock block = breakTargets.get(to);
        if (block == null) {
            throw new UnsupportedInSlice("break to a statement outside the lowered scope");
        }
        target.add(new WasmBreak(block));
    }

    @Override
    public void visit(ContinueStatement statement) {
        IdentifiedStatement to = statement.getTarget() != null ? statement.getTarget() : currentContinueTarget;
        WasmBlock block = continueTargets.get(to);
        if (block == null) {
            throw new UnsupportedInSlice("continue to a statement outside the lowered scope");
        }
        target.add(new WasmBreak(block));
    }

    @Override
    public void visit(ReturnStatement statement) {
        target.add(statement.getResult() != null ? new WasmReturn(lower(statement.getResult())) : new WasmReturn());
    }

    @Override
    public void visit(InitClassStatement statement) {
        String cls = statement.getClassName();
        // a unit class with no <clinit> has nothing to run; Shaded's <clinit> only sets memCopyWorkaround, which the
        // slice reads as false for the reason given in EndiveModel
        if (!cls.equals(EndiveModel.SHADED) && (!loaded.contains(cls) || withStaticInit.contains(cls))) {
            throw new UnsupportedInSlice("class initialization of " + cls);
        }
    }

    @Override
    public void visit(GotoPartStatement statement) {
        throw new UnsupportedInSlice("async goto part");
    }

    @Override
    public void visit(ThrowStatement statement) {
        // endive's trap exceptions: nothing in the unit can catch them (try/catch is refused), so they end the wasm
        // call, which is a trap
        Expr exception = statement.getException();
        if (exception instanceof InvocationExpr) {
            InvocationExpr call = (InvocationExpr) exception;
            if (EndiveModel.key(call.getMethod()).equals(EndiveModel.THROW_TRAP)) {
                target.add(new WasmUnreachable());
                return;
            }
            if (call.getType() == InvocationType.CONSTRUCTOR
                    && EndiveModel.TRAPS.contains(call.getMethod().getClassName())) {
                for (Expr arg : call.getArguments()) {
                    if (!(arg instanceof ConstantExpr)) {
                        throw new UnsupportedInSlice("trap message that is not a constant");
                    }
                }
                target.add(new WasmUnreachable());
                return;
            }
        }
        throw new UnsupportedInSlice("throw");
    }

    @Override
    public void visit(TryCatchStatement statement) {
        throw new UnsupportedInSlice("try/catch");
    }

    @Override
    public void visit(MonitorEnterStatement statement) {
        throw new UnsupportedInSlice("monitorenter");
    }

    @Override
    public void visit(MonitorExitStatement statement) {
        throw new UnsupportedInSlice("monitorexit");
    }

    // ---- expressions ----

    @Override
    public void visit(BinaryExpr expr) {
        OperationType type = expr.getType();
        switch (expr.getOperation()) {
            case AND: {
                WasmConditional cond = new WasmConditional(lower(expr.getFirstOperand()));
                cond.setType(WasmType.INT32.asBlock());
                cond.getThenBlock().getBody().add(lower(expr.getSecondOperand()));
                cond.getElseBlock().getBody().add(i32(0));
                set(cond, WasmType.INT32);
                return;
            }
            case OR: {
                WasmConditional cond = new WasmConditional(lower(expr.getFirstOperand()));
                cond.setType(WasmType.INT32.asBlock());
                cond.getThenBlock().getBody().add(i32(1));
                cond.getElseBlock().getBody().add(lower(expr.getSecondOperand()));
                set(cond, WasmType.INT32);
                return;
            }
            default:
                break;
        }
        if (type == null) {
            throw new UnsupportedInSlice("reference comparison");
        }
        switch (expr.getOperation()) {
            case ADD:
                arith(expr, WasmIntBinaryOperation.ADD, WasmFloatBinaryOperation.ADD, false);
                break;
            case SUBTRACT:
                arith(expr, WasmIntBinaryOperation.SUB, WasmFloatBinaryOperation.SUB, false);
                break;
            case MULTIPLY:
                arith(expr, WasmIntBinaryOperation.MUL, WasmFloatBinaryOperation.MUL, false);
                break;
            case DIVIDE:
                if (isInt(type)) {
                    javaDivRem(expr, true);
                } else {
                    arith(expr, null, WasmFloatBinaryOperation.DIV, false);
                }
                break;
            case MODULO:
                if (!isInt(type)) {
                    throw new UnsupportedInSlice("floating-point remainder");
                }
                javaDivRem(expr, false);
                break;
            case BITWISE_AND:
                arith(expr, WasmIntBinaryOperation.AND, null, false);
                break;
            case BITWISE_OR:
                arith(expr, WasmIntBinaryOperation.OR, null, false);
                break;
            case BITWISE_XOR:
                arith(expr, WasmIntBinaryOperation.XOR, null, false);
                break;
            case LEFT_SHIFT:
                shift(expr, WasmIntBinaryOperation.SHL);
                break;
            case RIGHT_SHIFT:
                shift(expr, WasmIntBinaryOperation.SHR_SIGNED);
                break;
            case UNSIGNED_RIGHT_SHIFT:
                shift(expr, WasmIntBinaryOperation.SHR_UNSIGNED);
                break;
            case EQUALS:
                arith(expr, WasmIntBinaryOperation.EQ, WasmFloatBinaryOperation.EQ, true);
                break;
            case NOT_EQUALS:
                arith(expr, WasmIntBinaryOperation.NE, WasmFloatBinaryOperation.NE, true);
                break;
            case LESS:
                arith(expr, WasmIntBinaryOperation.LT_SIGNED, WasmFloatBinaryOperation.LT, true);
                break;
            case LESS_OR_EQUALS:
                arith(expr, WasmIntBinaryOperation.LE_SIGNED, WasmFloatBinaryOperation.LE, true);
                break;
            case GREATER:
                arith(expr, WasmIntBinaryOperation.GT_SIGNED, WasmFloatBinaryOperation.GT, true);
                break;
            case GREATER_OR_EQUALS:
                arith(expr, WasmIntBinaryOperation.GE_SIGNED, WasmFloatBinaryOperation.GE, true);
                break;
            case COMPARE_GREATER:
                compare(expr, 1);
                break;
            case COMPARE_LESS:
                compare(expr, -1);
                break;
            default:
                throw new UnsupportedInSlice("binary " + expr.getOperation());
        }
    }

    private void arith(BinaryExpr expr, WasmIntBinaryOperation intOp, WasmFloatBinaryOperation floatOp,
            boolean comparison) {
        OperationType type = expr.getType();
        WasmExpression a = lower(expr.getFirstOperand());
        WasmExpression b = lower(expr.getSecondOperand());
        WasmType rt = comparison ? WasmType.INT32 : wasmType(type);
        if (isInt(type)) {
            if (intOp == null) {
                throw new UnsupportedInSlice("integer " + expr.getOperation());
            }
            set(new WasmIntBinary(intType(type), intOp, a, b), rt);
        } else {
            if (floatOp == null) {
                throw new UnsupportedInSlice("floating-point " + expr.getOperation());
            }
            set(new WasmFloatBinary(floatType(type), floatOp, a, b), rt);
        }
    }

    // Java: a / -1 == 0 - a and a % -1 == 0 for every a (wasm traps on MIN / -1); division by zero traps
    private void javaDivRem(BinaryExpr expr, boolean divide) {
        OperationType type = expr.getType();
        WasmType wt = wasmType(type);
        WasmIntType it = intType(type);
        WasmLocal a = temp(wt);
        WasmLocal b = temp(wt);
        WasmBlock block = new WasmBlock(false);
        block.setType(wt.asBlock());
        block.getBody().add(new WasmSetLocal(a, lower(expr.getFirstOperand())));
        block.getBody().add(new WasmSetLocal(b, lower(expr.getSecondOperand())));
        WasmConditional cond = new WasmConditional(new WasmIntBinary(it, WasmIntBinaryOperation.EQ,
                new WasmGetLocal(b), intConst(type, -1)));
        cond.setType(wt.asBlock());
        cond.getThenBlock().getBody().add(divide
                ? new WasmIntBinary(it, WasmIntBinaryOperation.SUB, intConst(type, 0), new WasmGetLocal(a))
                : intConst(type, 0));
        cond.getElseBlock().getBody().add(new WasmIntBinary(it,
                divide ? WasmIntBinaryOperation.DIV_SIGNED : WasmIntBinaryOperation.REM_SIGNED,
                new WasmGetLocal(a), new WasmGetLocal(b)));
        block.getBody().add(cond);
        release(wt);
        release(wt);
        set(block, wt);
    }

    private void shift(BinaryExpr expr, WasmIntBinaryOperation op) {
        WasmExpression a = lower(expr.getFirstOperand());
        WasmExpression count = lower(expr.getSecondOperand());
        if (expr.getType() == OperationType.LONG) {
            // the count is an int in Java; wasm wants i64 (both mask it to 6 bits)
            count = new WasmConversion(WasmNumType.INT32, WasmNumType.INT64, true, count);
            set(new WasmIntBinary(WasmIntType.INT64, op, a, count), WasmType.INT64);
        } else if (expr.getType() == OperationType.INT) {
            set(new WasmIntBinary(WasmIntType.INT32, op, a, count), WasmType.INT32);
        } else {
            throw new UnsupportedInSlice("shift of " + expr.getType());
        }
    }

    // lcmp, fcmpg/dcmpg (nanResult = 1), fcmpl/dcmpl (nanResult = -1)
    private void compare(BinaryExpr expr, int nanResult) {
        OperationType type = expr.getType();
        WasmType wt = wasmType(type);
        WasmLocal a = temp(wt);
        WasmLocal b = temp(wt);
        WasmBlock block = new WasmBlock(false);
        block.setType(WasmType.INT32.asBlock());
        block.getBody().add(new WasmSetLocal(a, lower(expr.getFirstOperand())));
        block.getBody().add(new WasmSetLocal(b, lower(expr.getSecondOperand())));
        if (isInt(type)) {
            WasmIntType it = intType(type);
            // (a > b) - (a < b)
            block.getBody().add(new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.SUB,
                    new WasmIntBinary(it, WasmIntBinaryOperation.GT_SIGNED, new WasmGetLocal(a), new WasmGetLocal(b)),
                    new WasmIntBinary(it, WasmIntBinaryOperation.LT_SIGNED, new WasmGetLocal(a),
                            new WasmGetLocal(b))));
        } else {
            WasmFloatType ft = floatType(type);
            // a < b ? -1 : a > b ? 1 : a == b ? 0 : nanResult
            WasmConditional eq = select(new WasmFloatBinary(ft, WasmFloatBinaryOperation.EQ, new WasmGetLocal(a),
                    new WasmGetLocal(b)), i32(0), i32(nanResult));
            WasmConditional gt = select(new WasmFloatBinary(ft, WasmFloatBinaryOperation.GT, new WasmGetLocal(a),
                    new WasmGetLocal(b)), i32(1), eq);
            block.getBody().add(select(new WasmFloatBinary(ft, WasmFloatBinaryOperation.LT, new WasmGetLocal(a),
                    new WasmGetLocal(b)), i32(-1), gt));
        }
        release(wt);
        release(wt);
        set(block, WasmType.INT32);
    }

    private static WasmConditional select(WasmExpression condition, WasmExpression then, WasmExpression otherwise) {
        WasmConditional cond = new WasmConditional(condition);
        cond.setType(WasmType.INT32.asBlock());
        cond.getThenBlock().getBody().add(then);
        cond.getElseBlock().getBody().add(otherwise);
        return cond;
    }

    @Override
    public void visit(UnaryExpr expr) {
        OperationType type = expr.getType();
        WasmExpression operand = lower(expr.getOperand());
        switch (expr.getOperation()) {
            case NOT:
                set(new WasmIntUnary(WasmIntType.INT32, WasmIntUnaryOperation.EQZ, operand), WasmType.INT32);
                break;
            case NEGATE:
                if (isInt(type)) {
                    set(new WasmIntBinary(intType(type), WasmIntBinaryOperation.SUB, intConst(type, 0), operand),
                            wasmType(type));
                } else {
                    set(new WasmFloatUnary(floatType(type), WasmFloatUnaryOperation.NEG, operand), wasmType(type));
                }
                break;
            case INT_TO_BYTE:
                set(signExtend(operand, 24), WasmType.INT32);
                break;
            case INT_TO_SHORT:
                set(signExtend(operand, 16), WasmType.INT32);
                break;
            case INT_TO_CHAR:
                set(new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.AND, operand, i32(0xFFFF)),
                        WasmType.INT32);
                break;
            default:
                throw new UnsupportedInSlice("unary " + expr.getOperation());
        }
    }

    private static WasmExpression signExtend(WasmExpression value, int bits) {
        return new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.SHR_SIGNED,
                new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.SHL, value, i32(bits)), i32(bits));
    }

    @Override
    public void visit(PrimitiveCastExpr expr) {
        WasmExpression value = lower(expr.getValue());
        OperationType from = expr.getSource();
        OperationType to = expr.getTarget();
        if (from == to) {
            set(value, wasmType(to));
            return;
        }
        WasmConversion conversion = new WasmConversion(numType(from), numType(to), true, value);
        if (isInt(to) && !isInt(from)) {
            conversion.setNonTrapping(true); // trunc_sat: NaN -> 0, saturating, exactly Java's d2i/d2l/f2i/f2l
        }
        set(conversion, wasmType(to));
    }

    @Override
    public void visit(ConditionalExpr expr) {
        WasmConditional cond = new WasmConditional(lower(expr.getCondition()));
        WasmExpression then = lower(expr.getConsequent());
        WasmType type = resultType;
        WasmExpression otherwise = lower(expr.getAlternative());
        cond.setType(type.asBlock());
        cond.getThenBlock().getBody().add(then);
        cond.getElseBlock().getBody().add(otherwise);
        set(cond, type);
    }

    @Override
    public void visit(ConstantExpr expr) {
        Object value = expr.getValue();
        if (value instanceof Integer) {
            set(i32((Integer) value), WasmType.INT32);
        } else if (value instanceof Boolean) {
            set(i32((Boolean) value ? 1 : 0), WasmType.INT32);
        } else if (value instanceof Long) {
            set(new WasmInt64Constant((Long) value), WasmType.INT64);
        } else if (value instanceof Float) {
            set(new WasmFloat32Constant((Float) value), WasmType.FLOAT32);
        } else if (value instanceof Double) {
            set(new WasmFloat64Constant((Double) value), WasmType.FLOAT64);
        } else if (value instanceof Character) {
            set(i32((Character) value), WasmType.INT32);
        } else if (value instanceof Byte || value instanceof Short) {
            set(i32(((Number) value).intValue()), WasmType.INT32);
        } else {
            throw new UnsupportedInSlice("constant " + (value == null ? "null" : value.getClass().getName()));
        }
    }

    @Override
    public void visit(VariableExpr expr) {
        WasmLocal local = local(expr.getIndex());
        set(new WasmGetLocal(local), local.getType());
    }

    @Override
    public void visit(InvocationExpr expr) {
        MethodReference m = expr.getMethod();
        String key = EndiveModel.key(m);
        List<Expr> args = expr.getArguments();
        if (m.getClassName().equals(EndiveModel.MEMORY)) {
            memoryAccess(expr);
            return;
        }
        if (key.equals(EndiveModel.CHECK_INTERRUPTION)) {
            set(new WasmCall(importFunction("env", "interrupt", type(null, List.of()))), null);
            return;
        }
        if (key.equals(EndiveModel.READ_GLOBAL)) {
            WasmCall call = new WasmCall(importFunction("env", "global_get",
                    type(WasmType.INT64, List.of(WasmType.INT32))));
            call.getArguments().add(lower(args.get(0)));
            requireErased(args.get(1));
            set(call, WasmType.INT64);
            return;
        }
        if (key.equals(EndiveModel.WRITE_GLOBAL)) {
            WasmCall call = new WasmCall(importFunction("env", "global_set",
                    type(null, List.of(WasmType.INT64, WasmType.INT32))));
            call.getArguments().add(lower(args.get(0)));
            call.getArguments().add(lower(args.get(1)));
            requireErased(args.get(2));
            set(call, null);
            return;
        }
        if (JavaLang.handles(key)) {
            javaLang(key, args);
            return;
        }
        if (key.equals(EndiveModel.THROW_TRAP)) {
            throw new UnsupportedInSlice("throwTrapException() outside a throw");
        }
        WasmFunction callee = functions.get(m);
        if (callee == null && !m.equals(hot) && EndiveModel.generatedFunction(m)) {
            callee = importFunction("f", m.getName(), signature(m));
        }
        if (expr.getType() != InvocationType.STATIC || callee == null) {
            throw new UnsupportedInSlice(expr.getType() + " call to " + m + " leaves the unit");
        }
        WasmCall call = new WasmCall(callee);
        ValueType[] params = m.getParameterTypes();
        for (int i = 0; i < params.length; i++) {
            if (EndiveModel.erased(params[i])) {
                requireErased(args.get(i));
            } else {
                call.getArguments().add(lower(args.get(i)));
            }
        }
        ValueType ret = m.getReturnType();
        set(call, ret == ValueType.VOID ? null : wasmType(ret, m));
    }

    private void requireErased(Expr expr) {
        if (!isErased(expr)) {
            throw new UnsupportedInSlice("a Memory/Instance argument that is not the function's own");
        }
    }

    private void memoryAccess(InvocationExpr expr) {
        MethodReference m = expr.getMethod();
        List<Expr> args = expr.getArguments(); // the receiver first
        if (expr.getType() == InvocationType.STATIC || args.isEmpty()) {
            throw new UnsupportedInSlice("static call into Memory");
        }
        requireErased(args.get(0));
        useMemory();
        String name = m.getName() + m.getDescriptor().signatureToString();
        switch (name) {
            case "read(I)B":
                set(new WasmLoadInt32(1, lower(args.get(1)), WasmInt32Subtype.INT8), WasmType.INT32);
                break;
            case "readShort(I)S":
                set(new WasmLoadInt32(2, lower(args.get(1)), WasmInt32Subtype.INT16), WasmType.INT32);
                break;
            case "readInt(I)I":
                set(new WasmLoadInt32(4, lower(args.get(1)), WasmInt32Subtype.INT32), WasmType.INT32);
                break;
            case "readLong(I)J":
                set(new WasmLoadInt64(8, lower(args.get(1)), WasmInt64Subtype.INT64), WasmType.INT64);
                break;
            case "readFloat(I)F":
                set(new WasmLoadFloat32(4, lower(args.get(1))), WasmType.FLOAT32);
                break;
            case "readDouble(I)D":
                set(new WasmLoadFloat64(8, lower(args.get(1))), WasmType.FLOAT64);
                break;
            case "writeByte(IB)V":
                set(new WasmStoreInt32(1, lower(args.get(1)), lower(args.get(2)), WasmInt32Subtype.INT8), null);
                break;
            case "writeShort(IS)V":
                set(new WasmStoreInt32(2, lower(args.get(1)), lower(args.get(2)), WasmInt32Subtype.INT16), null);
                break;
            case "writeI32(II)V":
                set(new WasmStoreInt32(4, lower(args.get(1)), lower(args.get(2)), WasmInt32Subtype.INT32), null);
                break;
            case "writeLong(IJ)V":
                set(new WasmStoreInt64(8, lower(args.get(1)), lower(args.get(2)), WasmInt64Subtype.INT64), null);
                break;
            case "writeF32(IF)V":
                set(new WasmStoreFloat32(4, lower(args.get(1)), lower(args.get(2))), null);
                break;
            case "writeF64(ID)V":
                set(new WasmStoreFloat64(8, lower(args.get(1)), lower(args.get(2))), null);
                break;
            case "copy(III)V": {
                // memory.copy dest, src, n. Endive checks dest and src with checkBounds(off, n, size) before moving a
                // byte (off < 0, n < 0, off > size or off + n > size throws); for memories under 2 GiB that is
                // exactly wasm's trap rule on the unsigned operands, and neither side writes before it traps.
                // Overlap is memmove on both sides.
                WasmCopy copy = new WasmCopy();
                copy.setDestinationIndex(lower(args.get(1)));
                copy.setSourceIndex(lower(args.get(2)));
                copy.setCount(lower(args.get(3)));
                set(copy, null);
                break;
            }
            case "fill(BII)V": {
                // Memory.fill(value, from, to) with to = from + n (Shaded.memoryFill, int arithmetic): endive checks
                // checkBounds(from, to - from, size) and to - from == n in two's complement, so this is memory.fill
                // from, value, n with wasm's trap rule (memories under 2 GiB). The value's low byte is stored.
                WasmLocal value = temp(WasmType.INT32);
                WasmLocal from = temp(WasmType.INT32);
                WasmLocal to = temp(WasmType.INT32);
                WasmBlock block = new WasmBlock(false);
                block.getBody().add(new WasmSetLocal(value, lower(args.get(1))));
                block.getBody().add(new WasmSetLocal(from, lower(args.get(2))));
                block.getBody().add(new WasmSetLocal(to, lower(args.get(3))));
                WasmFill fill = new WasmFill();
                fill.setIndex(new WasmGetLocal(from));
                fill.setValue(new WasmGetLocal(value));
                fill.setCount(new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.SUB, new WasmGetLocal(to),
                        new WasmGetLocal(from)));
                block.getBody().add(fill);
                release(WasmType.INT32);
                release(WasmType.INT32);
                release(WasmType.INT32);
                set(block, null);
                break;
            }
            case "pages()I":
                // grow by 0 returns the current size in pages; TeaVM's model has no memory.size, so MethodSlice
                // turns this i32.const 0; memory.grow into memory.size after rendering (pagesAsMemorySize)
                set(new WasmMemoryGrow(i32(0)), WasmType.INT32);
                break;
            default:
                if (m.getName().startsWith("atomic")) {
                    // TeaVM 0.14.1's wasm model has no atomic ops: the host does the atomic access on the same
                    // memory (endive: Memory.atomic*), keeping the order and atomicity a plain access would lose
                    List<WasmType> params = new ArrayList<>();
                    for (ValueType p : m.getParameterTypes()) {
                        params.add(wasmType(p, m));
                    }
                    ValueType ret = m.getReturnType();
                    WasmType wret = ret == ValueType.VOID ? null : wasmType(ret, m);
                    WasmCall call = new WasmCall(importFunction("env", "atomic." + m.getName(), type(wret, params)));
                    for (int i = 1; i < args.size(); i++) {
                        call.getArguments().add(lower(args.get(i)));
                    }
                    set(call, wret);
                    break;
                }
                throw new UnsupportedInSlice("Memory." + name);
        }
    }

    private void javaLang(String key, List<Expr> args) {
        WasmIntType i32 = WasmIntType.INT32;
        WasmIntType i64 = WasmIntType.INT64;
        switch (key) {
            case "java.lang.Integer.compareUnsigned(II)I":
                compareUnsigned(args, WasmType.INT32, i32);
                return;
            case "java.lang.Long.compareUnsigned(JJ)I":
                compareUnsigned(args, WasmType.INT64, i64);
                return;
            case "java.lang.Integer.divideUnsigned(II)I":
                intBinary(args, i32, WasmIntBinaryOperation.DIV_UNSIGNED, WasmType.INT32);
                return;
            case "java.lang.Integer.remainderUnsigned(II)I":
                intBinary(args, i32, WasmIntBinaryOperation.REM_UNSIGNED, WasmType.INT32);
                return;
            case "java.lang.Long.divideUnsigned(JJ)J":
                intBinary(args, i64, WasmIntBinaryOperation.DIV_UNSIGNED, WasmType.INT64);
                return;
            case "java.lang.Long.remainderUnsigned(JJ)J":
                intBinary(args, i64, WasmIntBinaryOperation.REM_UNSIGNED, WasmType.INT64);
                return;
            case "java.lang.Integer.rotateLeft(II)I":
                intBinary(args, i32, WasmIntBinaryOperation.ROTL, WasmType.INT32);
                return;
            case "java.lang.Integer.rotateRight(II)I":
                intBinary(args, i32, WasmIntBinaryOperation.ROTR, WasmType.INT32);
                return;
            case "java.lang.Long.rotateLeft(JI)J":
            case "java.lang.Long.rotateRight(JI)J": {
                WasmExpression value = lower(args.get(0));
                WasmExpression distance = new WasmConversion(WasmNumType.INT32, WasmNumType.INT64, true,
                        lower(args.get(1)));
                set(new WasmIntBinary(i64, key.contains("Left") ? WasmIntBinaryOperation.ROTL
                        : WasmIntBinaryOperation.ROTR, value, distance), WasmType.INT64);
                return;
            }
            case "java.lang.Integer.toUnsignedLong(I)J":
                set(new WasmConversion(WasmNumType.INT32, WasmNumType.INT64, false, lower(args.get(0))),
                        WasmType.INT64);
                return;
            case "java.lang.Integer.numberOfLeadingZeros(I)I":
                set(new WasmIntUnary(i32, WasmIntUnaryOperation.CLZ, lower(args.get(0))), WasmType.INT32);
                return;
            case "java.lang.Integer.numberOfTrailingZeros(I)I":
                set(new WasmIntUnary(i32, WasmIntUnaryOperation.CTZ, lower(args.get(0))), WasmType.INT32);
                return;
            case "java.lang.Integer.bitCount(I)I":
                set(new WasmIntUnary(i32, WasmIntUnaryOperation.POPCNT, lower(args.get(0))), WasmType.INT32);
                return;
            case "java.lang.Long.numberOfLeadingZeros(J)I":
                wrapped(WasmIntUnaryOperation.CLZ, args);
                return;
            case "java.lang.Long.numberOfTrailingZeros(J)I":
                wrapped(WasmIntUnaryOperation.CTZ, args);
                return;
            case "java.lang.Long.bitCount(J)I":
                wrapped(WasmIntUnaryOperation.POPCNT, args);
                return;
            case "java.lang.Float.floatToRawIntBits(F)I":
                reinterpret(args, WasmNumType.FLOAT32, WasmNumType.INT32, WasmType.INT32);
                return;
            case "java.lang.Float.intBitsToFloat(I)F":
                reinterpret(args, WasmNumType.INT32, WasmNumType.FLOAT32, WasmType.FLOAT32);
                return;
            case "java.lang.Double.doubleToRawLongBits(D)J":
                reinterpret(args, WasmNumType.FLOAT64, WasmNumType.INT64, WasmType.INT64);
                return;
            case "java.lang.Double.longBitsToDouble(J)D":
                reinterpret(args, WasmNumType.INT64, WasmNumType.FLOAT64, WasmType.FLOAT64);
                return;
            case "java.lang.Float.isNaN(F)Z":
                isNaN(args, WasmType.FLOAT32, WasmFloatType.FLOAT32);
                return;
            case "java.lang.Double.isNaN(D)Z":
                isNaN(args, WasmType.FLOAT64, WasmFloatType.FLOAT64);
                return;
            case "java.lang.Math.abs(D)D":
                floatUnary(args, WasmFloatType.FLOAT64, WasmFloatUnaryOperation.ABS, WasmType.FLOAT64);
                return;
            case "java.lang.Math.abs(F)F":
                floatUnary(args, WasmFloatType.FLOAT32, WasmFloatUnaryOperation.ABS, WasmType.FLOAT32);
                return;
            case "java.lang.Math.sqrt(D)D":
                floatUnary(args, WasmFloatType.FLOAT64, WasmFloatUnaryOperation.SQRT, WasmType.FLOAT64);
                return;
            case "java.lang.Math.floor(D)D":
                floatUnary(args, WasmFloatType.FLOAT64, WasmFloatUnaryOperation.FLOOR, WasmType.FLOAT64);
                return;
            case "java.lang.Math.ceil(D)D":
                floatUnary(args, WasmFloatType.FLOAT64, WasmFloatUnaryOperation.CEIL, WasmType.FLOAT64);
                return;
            case "java.lang.Math.rint(D)D":
                floatUnary(args, WasmFloatType.FLOAT64, WasmFloatUnaryOperation.NEAREST, WasmType.FLOAT64);
                return;
            default:
                throw new UnsupportedInSlice("java.lang call " + key);
        }
    }

    private void compareUnsigned(List<Expr> args, WasmType type, WasmIntType it) {
        WasmLocal a = temp(type);
        WasmLocal b = temp(type);
        WasmBlock block = new WasmBlock(false);
        block.setType(WasmType.INT32.asBlock());
        block.getBody().add(new WasmSetLocal(a, lower(args.get(0))));
        block.getBody().add(new WasmSetLocal(b, lower(args.get(1))));
        block.getBody().add(new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.SUB,
                new WasmIntBinary(it, WasmIntBinaryOperation.GT_UNSIGNED, new WasmGetLocal(a), new WasmGetLocal(b)),
                new WasmIntBinary(it, WasmIntBinaryOperation.LT_UNSIGNED, new WasmGetLocal(a),
                        new WasmGetLocal(b))));
        release(type);
        release(type);
        set(block, WasmType.INT32);
    }

    private void intBinary(List<Expr> args, WasmIntType it, WasmIntBinaryOperation op, WasmType type) {
        WasmExpression a = lower(args.get(0));
        WasmExpression b = lower(args.get(1));
        set(new WasmIntBinary(it, op, a, b), type);
    }

    private void wrapped(WasmIntUnaryOperation op, List<Expr> args) {
        set(new WasmConversion(WasmNumType.INT64, WasmNumType.INT32, false,
                new WasmIntUnary(WasmIntType.INT64, op, lower(args.get(0)))), WasmType.INT32);
    }

    private void reinterpret(List<Expr> args, WasmNumType from, WasmNumType to, WasmType type) {
        WasmConversion conversion = new WasmConversion(from, to, false, lower(args.get(0)));
        conversion.setReinterpret(true);
        set(conversion, type);
    }

    private void isNaN(List<Expr> args, WasmType type, WasmFloatType ft) {
        WasmLocal x = temp(type);
        WasmBlock block = new WasmBlock(false);
        block.setType(WasmType.INT32.asBlock());
        block.getBody().add(new WasmSetLocal(x, lower(args.get(0))));
        block.getBody().add(new WasmFloatBinary(ft, WasmFloatBinaryOperation.NE, new WasmGetLocal(x),
                new WasmGetLocal(x)));
        release(type);
        set(block, WasmType.INT32);
    }

    private void floatUnary(List<Expr> args, WasmFloatType ft, WasmFloatUnaryOperation op, WasmType type) {
        set(new WasmFloatUnary(ft, op, lower(args.get(0))), type);
    }

    @Override
    public void visit(SubscriptExpr expr) {
        throw new UnsupportedInSlice("array element access");
    }

    @Override
    public void visit(UnwrapArrayExpr expr) {
        throw new UnsupportedInSlice("array unwrap");
    }

    @Override
    public void visit(QualificationExpr expr) {
        if (expr.getQualified() == null && expr.getField().getClassName().equals(EndiveModel.SHADED)
                && expr.getField().getFieldName().equals(EndiveModel.MEM_COPY_WORKAROUND)) {
            set(i32(0), WasmType.INT32); // see EndiveModel: either value gives the same results
            return;
        }
        throw new UnsupportedInSlice("field access " + expr.getField());
    }

    @Override
    public void visit(NewExpr expr) {
        throw new UnsupportedInSlice("new " + expr.getConstructedClass());
    }

    @Override
    public void visit(NewArrayExpr expr) {
        throw new UnsupportedInSlice("new array");
    }

    @Override
    public void visit(NewMultiArrayExpr expr) {
        throw new UnsupportedInSlice("new multi-array");
    }

    @Override
    public void visit(ArrayFromDataExpr expr) {
        throw new UnsupportedInSlice("array literal");
    }

    @Override
    public void visit(InstanceOfExpr expr) {
        throw new UnsupportedInSlice("instanceof");
    }

    @Override
    public void visit(CastExpr expr) {
        throw new UnsupportedInSlice("reference cast");
    }

    @Override
    public void visit(BoundCheckExpr expr) {
        throw new UnsupportedInSlice("array bound check");
    }
}
