/*
 *  Copyright 2026 Alexey Andreev.
 *
 *  Licensed under the Apache License, Version 2.0 (the "License");
 *  you may not use this file except in compliance with the License.
 *  You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 *  Unless required by applicable law or agreed to in writing, software
 *  distributed under the License is distributed on an "AS IS" BASIS,
 *  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *  See the License for the specific language governing permissions and
 *  limitations under the License.
 */
package org.teavm.backend.wasm.transformation;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.function.Supplier;
import org.teavm.backend.wasm.BaseWasmFunctionRepository;
import org.teavm.backend.wasm.WasmFunctionTypes;
import org.teavm.backend.wasm.generate.classes.WasmGCClassInfoProvider;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmLocal;
import org.teavm.backend.wasm.model.WasmType;
import org.teavm.backend.wasm.model.expression.WasmBlock;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmConditional;
import org.teavm.backend.wasm.model.expression.WasmExpression;
import org.teavm.backend.wasm.model.expression.WasmFloat32Constant;
import org.teavm.backend.wasm.model.expression.WasmFloat64Constant;
import org.teavm.backend.wasm.model.expression.WasmGetLocal;
import org.teavm.backend.wasm.model.expression.WasmInt32Constant;
import org.teavm.backend.wasm.model.expression.WasmInt64Constant;
import org.teavm.backend.wasm.model.expression.WasmIsNull;
import org.teavm.backend.wasm.model.expression.WasmNullConstant;
import org.teavm.backend.wasm.model.expression.WasmReturn;
import org.teavm.backend.wasm.model.expression.WasmSetLocal;
import org.teavm.backend.wasm.model.expression.WasmUnreachable;

public class CoroutineTransformation {
    private static final String FIBER = "org.teavm.runtime.Fiber";
    private WasmFunctionTypes functionTypes;
    private WasmGCClassInfoProvider classInfoProvider;
    private CoroutineFunctions coroutineFunctions;

    public CoroutineTransformation(WasmFunctionTypes functionTypes, BaseWasmFunctionRepository functions,
            WasmGCClassInfoProvider classInfoProvider) {
        this.functionTypes = functionTypes;
        this.classInfoProvider = classInfoProvider;
        coroutineFunctions = new CoroutineFunctions(functions);
    }

    public void transform(WasmFunction function) {
        var suspensionPoints = new SuspensionPointCollector();
        for (var part : function.getBody()) {
            part.acceptVisitor(suspensionPoints);
        }
        var nonOptimizableBlockCollector = new NonOptimizableBlockCollector();
        nonOptimizableBlockCollector.suspendable = suspensionPoints;
        nonOptimizableBlockCollector.nonOptimizableBlocks = new LinkedHashSet<>();
        for (var part : function.getBody()) {
            part.acceptVisitor(nonOptimizableBlockCollector);
        }
        var transformationVisitor = new CoroutineTransformationVisitor(functionTypes, coroutineFunctions);
        transformationVisitor.nonOptimizableBlocks = nonOptimizableBlockCollector.nonOptimizableBlocks;
        transformationVisitor.collector = suspensionPoints;

        var locals = List.copyOf(function.getLocalVariables());

        var stateLocal = new WasmLocal(WasmType.INT32, "_teavm_fiberState");
        var fiberLocal = new WasmLocal(classInfoProvider.getClassInfo(FIBER).getType(), "_teavm_fiber");
        function.add(stateLocal);
        function.add(fiberLocal);

        transformationVisitor.stateLocal = stateLocal;
        transformationVisitor.fiberLocal = fiberLocal;
        transformationVisitor.tmpValueLocalSupplier = new Supplier<>() {
            private WasmLocal local;

            @Override
            public WasmLocal get() {
                if (local == null) {
                    local = new WasmLocal(WasmType.FUNC, "_teavm_fiberTmp");
                    function.add(local);
                }
                return local;
            }
        };
        transformationVisitor.init();
        for (var part : function.getBody()) {
            part.acceptVisitor(transformationVisitor);
        }
        if (!transformationVisitor.resultList.isEmpty()) {
            var lastIndex = transformationVisitor.resultList.size() - 1;
            var last = transformationVisitor.resultList.get(lastIndex);
            if (!last.isTerminating()) {
                if (function.getType().getSingleReturnType() != null && last instanceof WasmBlock
                        && ((WasmBlock) last).getResultTypes().isEmpty()) {
                    // The body's tail yields no value: the source method cannot complete
                    // normally (its exit is dead, e.g. the body ends in an endless loop),
                    // so wrapping the tail in a return would emit a return with an empty
                    // stack. Mark the dead fall-through unreachable instead, exactly as
                    // the unsplit backend emits it after such a loop.
                    transformationVisitor.resultList.add(new WasmUnreachable());
                } else {
                    transformationVisitor.resultList.set(lastIndex, new WasmReturn(last));
                }
            }
        }

        function.getBody().clear();
        function.getBody().addAll(generatePrologue(fiberLocal, stateLocal, locals));
        transformationVisitor.mainBlock.getBody().addAll(transformationVisitor.resultList);
        function.getBody().add(transformationVisitor.mainBlock);
        function.getBody().addAll(generateEpilogue(fiberLocal, stateLocal, locals,
                function.getType().getSingleReturnType()));

        transformationVisitor.complete();
    }

    private List<WasmExpression> generatePrologue(WasmLocal fiberLocal, WasmLocal stateLocal,
            List<WasmLocal> locals) {
        var prologue = new ArrayList<WasmExpression>();
        prologue.add(new WasmSetLocal(fiberLocal, new WasmCall(coroutineFunctions.currentFiber())));
        var restoreCond = new WasmConditional(new WasmCall(coroutineFunctions.isResuming(),
                new WasmGetLocal(fiberLocal)));
        restoreCond.getElseBlock().getBody().add(new WasmSetLocal(stateLocal, new WasmInt32Constant(0)));
        // A split method can run before the first fiber starts (a module
        // initializer is the proven case): with no current fiber, nothing can
        // be resuming, so enter at state 0 without dereferencing the null fiber.
        var noFiberCond = new WasmConditional(new WasmIsNull(new WasmGetLocal(fiberLocal)));
        noFiberCond.getThenBlock().getBody().add(new WasmSetLocal(stateLocal, new WasmInt32Constant(0)));
        noFiberCond.getElseBlock().getBody().add(restoreCond);
        prologue.add(noFiberCond);

        var restoreBody = restoreCond.getThenBlock().getBody();
        restoreBody.add(new WasmSetLocal(stateLocal, new WasmCall(coroutineFunctions.popInt(),
                new WasmGetLocal(fiberLocal))));
        for (var i = locals.size() - 1; i >= 0; i--) {
            var local = locals.get(i);
            restoreBody.add(new WasmSetLocal(local, coroutineFunctions.restoreValue(local.getType(), fiberLocal)));
        }

        return prologue;
    }

    private List<WasmExpression> generateEpilogue(WasmLocal fiberLocal, WasmLocal stateLocal,
            List<WasmLocal> locals, WasmType returnType) {
        var epilogue = new ArrayList<WasmExpression>();
        // The prologue's null-fiber rule, on the way out: a split method that
        // completes before the first fiber starts has no fiber state to save
        // into, so the save/push block runs only when a fiber exists.
        var fiberState = new ArrayList<WasmExpression>();
        for (var local : locals) {
            fiberState.add(coroutineFunctions.saveValue(local.getType(), fiberLocal, new WasmGetLocal(local)));
        }
        fiberState.add(new WasmCall(coroutineFunctions.pushInt(), new WasmGetLocal(stateLocal),
                new WasmGetLocal(fiberLocal)));
        var noFiberCond = new WasmConditional(new WasmIsNull(new WasmGetLocal(fiberLocal)));
        noFiberCond.getElseBlock().getBody().addAll(fiberState);
        epilogue.add(noFiberCond);

        if (returnType != null) {
            if (returnType instanceof WasmType.Number) {
                switch (((WasmType.Number) returnType).number) {
                    case INT32:
                        epilogue.add(new WasmInt32Constant(0));
                        break;
                    case INT64:
                        epilogue.add(new WasmInt64Constant(0));
                        break;
                    case FLOAT32:
                        epilogue.add(new WasmFloat32Constant(0));
                        break;
                    case FLOAT64:
                        epilogue.add(new WasmFloat64Constant(0));
                        break;
                }
            } else {
                epilogue.add(new WasmNullConstant((WasmType.Reference) returnType));
            }
        }

        return epilogue;
    }
}
