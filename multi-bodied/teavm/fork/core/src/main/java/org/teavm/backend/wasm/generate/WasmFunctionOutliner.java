/*
 *  Copyright 2026 the atom.broker TeaVM compiler campaign.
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
package org.teavm.backend.wasm.generate;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.teavm.backend.wasm.WasmFunctionTypes;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmGlobal;
import org.teavm.backend.wasm.model.WasmLocal;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.model.WasmType;
import org.teavm.backend.wasm.model.expression.WasmBlock;
import org.teavm.backend.wasm.model.expression.WasmBranch;
import org.teavm.backend.wasm.model.expression.WasmBreak;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmCallReference;
import org.teavm.backend.wasm.model.expression.WasmCast;
import org.teavm.backend.wasm.model.expression.WasmCastBranch;
import org.teavm.backend.wasm.model.expression.WasmConditional;
import org.teavm.backend.wasm.model.expression.WasmDefaultExpressionVisitor;
import org.teavm.backend.wasm.model.expression.WasmExpression;
import org.teavm.backend.wasm.model.expression.WasmFloat32Constant;
import org.teavm.backend.wasm.model.expression.WasmFloat64Constant;
import org.teavm.backend.wasm.model.expression.WasmGetGlobal;
import org.teavm.backend.wasm.model.expression.WasmGetLocal;
import org.teavm.backend.wasm.model.expression.WasmIndirectCall;
import org.teavm.backend.wasm.model.expression.WasmInt32Constant;
import org.teavm.backend.wasm.model.expression.WasmArrayNewDefault;
import org.teavm.backend.wasm.model.expression.WasmArraySet;
import org.teavm.backend.wasm.model.expression.WasmArrayNewFixed;
import org.teavm.backend.wasm.model.expression.WasmStructNew;
import org.teavm.backend.wasm.model.expression.WasmStructSet;
import org.teavm.backend.wasm.model.expression.WasmStructNewDefault;
import org.teavm.backend.wasm.model.expression.WasmInt64Constant;
import org.teavm.backend.wasm.model.expression.WasmIntBinary;
import org.teavm.backend.wasm.model.expression.WasmIntBinaryOperation;
import org.teavm.backend.wasm.model.expression.WasmIntType;
import org.teavm.backend.wasm.model.expression.WasmNullBranch;
import org.teavm.backend.wasm.model.expression.WasmNullConstant;
import org.teavm.backend.wasm.model.expression.WasmReturn;
import org.teavm.backend.wasm.model.expression.WasmSetGlobal;
import org.teavm.backend.wasm.model.expression.WasmSetLocal;
import org.teavm.backend.wasm.model.expression.WasmSwitch;
import org.teavm.backend.wasm.model.expression.WasmTry;
import org.teavm.backend.wasm.render.WasmSignature;

/**
 * Segment-aware splitting for oversized synchronous functions.
 *
 * <p>The renderer refuses any function body over 65,536 bytes, and the
 * statement-chunk splitter ({@link WasmFunctionBodySplitter}) can only carve a
 * body's top-level statement list, so a single giant block (a compiled
 * dispatch chain, say) is unreachable by it. This pass outlines ranges of
 * consecutive statements — any statement list, at any depth, whose elements
 * sit in void positions — into fresh void functions, and splices a call
 * scaffold at the original position.
 *
 * <p>Crossing locals travel as parameters (read set union write set, remapped
 * 1:1). Results travel back through per-site globals. The outlined body is
 * [trap block { the range, with exits replaced }, writebacks]: an exit
 * (a break to an outside target, or a return) becomes [result store] exit-code
 * store, break-to-trap, so the exit path and the fall-through path converge
 * on the one writeback copy behind the trap — per-exit writeback copies made
 * exit-dense ranges grow the child past budget and segmentation cascaded.
 * The scaffold reads the globals into fresh locals (with a ref.cast bridge
 * where a slot is typed non-null and the channel global is declared
 * nullable), restores the globals' saved values, and re-executes the break
 * or return at the original position, where the ancestor relation is
 * unchanged. Save/restore around the call makes the channel sound under
 * recursion and under nested outlined calls. It is sound only while the
 * outlined function cannot suspend mid-extent (a fiber switch would
 * interleave another extent of the same site), so any function containing
 * a suspension-point call is refused whole.
 *
 * <p>Range selection prices the child a window produces: range nodes
 * + 2 per subtree exit + 2 per distinct written local (the writeback
 * tail) + slack, capped under the budget — a window whose child would
 * land over budget is exactly the cascade this pricing prevents.
 */
public final class WasmFunctionOutliner {
    /** Node budget per function after outlining. Calibration from the wall
     *  function: 52,230 nodes rendered to 156,060 bytes (~3 bytes/node), so
     *  12,000 nodes lands at roughly 36–48 KB of real body, under the 64 KiB
     *  limit. That size-only budget still packed ~2,800 {@code struct.new}
     *  operations into one chunk (76 such 0-local 20 KiB+ functions on the
     *  8.5 MB image, each ~11,425 ops, just under RANGE_CAP). Cranelift's
     *  inline-alloc lowering of one of those chunks peaked at about 1.5 GiB
     *  of compile-function temps (regalloc2 LiveRange / VRegs / MInst) on
     *  top of the module's compiled output, for a 4,358 MB RSS peak.
     *  Overridable via teavm.wasm.outlineBudget. */
    static final int BUDGET_NODES = Integer.getInteger("teavm.wasm.outlineBudget", 12_000);
    /** Extra estimate weight per GC allocation ({@code struct.new},
     *  {@code struct.new_default}, {@code array.new_*}). A weight of 20
     *  makes a 2,800-alloc chunk look like ~67k nodes, so the 12,000-node
     *  budget splits it into about six fragments of ~500 allocs. That is
     *  the compile-memory lever: engines lower each alloc into a large IR
     *  sequence, and regalloc is super-linear in that size. Overridable
     *  via teavm.wasm.outlineAllocWeight. */
    static final int ALLOC_WEIGHT = Integer.getInteger("teavm.wasm.outlineAllocWeight", 20);
    /** Ranges are capped below the budget by the scaffold/writeback overhead
     *  an outlined function adds, so an outlined function lands under budget
     *  itself instead of being re-segmented level by level. */
    private static final int RANGE_CAP_NODES = BUDGET_NODES - 512;
    private static final int MIN_NODES = 512;
    private static final int MAX_CROSSING = 200;
    private static final boolean TRACE = Boolean.getBoolean("teavm.wasm.outlineTrace");
    /** Test scope: only functions whose name contains this (and their segments) are outlined,
     *  so a miniature can force segmentation of one function at a small budget. */
    private static final String ONLY = System.getProperty("teavm.wasm.outlineOnly");
    /** Per-function split cap. The previous 1,000 hard stop left alloc-heavy
     *  parents (initReflection at ALLOC_WEIGHT=20: ~907k estimated nodes)
     *  still at ~197k after 1,000 successful splits, so the leftover was
     *  emitted over budget. Keep splitting while the estimate shrinks.
     *  Overridable via teavm.wasm.outlineMaxSplits. */
    static final int MAX_SPLITS = Integer.getInteger("teavm.wasm.outlineMaxSplits", 20_000);
    /** Fill helpers take the instance plus at most this many parent locals.
     *  An unbounded crossing list produced a function type / call that
     *  wasmtime 50 rejected ("function params size is out of bounds"). */
    static final int MAX_FILL_EXTRA_PARAMS = 16;
    /** Range-outlined helpers take at most this many crossing locals as
     *  params. pickRange used to grab the largest node-legal window, which
     *  pulled thousands of distinct locals into one type (measured: 3,578
     *  params) and wasmtime 50 rejected anything over
     *  MAX_WASM_FUNCTION_PARAMS (1,000). High arity also inflates stack
     *  maps on every backend, so the cap sits far below that hard limit.
     *  Overridable via teavm.wasm.outlineMaxParams. */
    static final int MAX_OUTLINE_PARAMS = Integer.getInteger("teavm.wasm.outlineMaxParams", 16);

    private final WasmModule module;
    private final WasmFunctionTypes functionTypes;
    private int siteCounter;
    int relaxedCount;
    int localizedCount;
    private int outlinedCount;
    private int skippedCount;

    private WasmFunctionOutliner(WasmModule module, WasmFunctionTypes functionTypes) {
        this.module = module;
        this.functionTypes = functionTypes;
    }

    public static void outlineOversized(WasmModule module, WasmFunctionTypes functionTypes) {
        var outliner = new WasmFunctionOutliner(module, functionTypes);
        var work = new ArrayDeque<WasmFunction>();
        for (var function : module.functions) {
            work.add(function);
        }
        var largest = new ArrayList<WasmFunction>();
        for (var function : module.functions) {
            if (!function.getBody().isEmpty() && estimateList(function.getBody()) > BUDGET_NODES / 2) {
                largest.add(function);
            }
        }
        largest.sort((a, b) -> estimateList(b.getBody()) - estimateList(a.getBody()));
        for (var i = 0; i < Math.min(5, largest.size()); i++) {
            var function = largest.get(i);
            System.out.println("OUTLINER: candidate " + function.getName()
                    + " nodes=" + estimateList(function.getBody()));
        }
        while (!work.isEmpty()) {
            outliner.segment(work.poll(), work);
        }
        System.out.println("OUTLINER: relaxed-non-defaultable=" + outliner.relaxedCount
                + " localized=" + outliner.localizedCount);
        System.out.println("OUTLINER: outlined=" + outliner.outlinedCount
                + " skipped=" + outliner.skippedCount);
    }

    /** The crossing-local cap of the pass in progress: MAX_OUTLINE_PARAMS (the wasmtime line's, tight: low arity keeps
     *  stack maps small), or MAX_CROSSING for the second pass over a function the tight pass left over the budget. */
    private int crossingCap = MAX_OUTLINE_PARAMS;

    private void segment(WasmFunction function, ArrayDeque<WasmFunction> work) {
        if (function.getBody().isEmpty() || function.getImportName() != null) {
            return;
        }
        if (ONLY != null && (function.getName() == null || !function.getName().contains(ONLY))) {
            return;
        }
        if (estimateList(function.getBody()) <= BUDGET_NODES) {
            return;
        }
        if (hasSuspension(function)) {
            skippedCount++;
            return;
        }
        if (estimateList(function.getBody()) > BUDGET_NODES) {
            flattenOversized(function, work);
        }
        // Two passes. The first is the wasmtime line's: ranges of at most MAX_OUTLINE_PARAMS crossing locals, stopping
        // when a split does not shrink the parent. A function it leaves over the budget is refused by the size limit
        // (measured on the merged tree: clojure.core__init::load stopped after one split at 91,606 nodes and the build
        // died "wasm function body exceeds 65536 bytes"; Bridges::call15/16 and Hosts::make failed all 8 tries), so
        // the second pass is the REPL line's: up to MAX_CROSSING crossing locals, and it keeps splitting through a
        // split that did not shrink, stopping after 8 of those in a row.
        var guard = 0;
        var failures = 0;
        var made = 0;
        for (var pass = 0; pass < 2 && estimateList(function.getBody()) > BUDGET_NODES; pass++) {
            crossingCap = pass == 0 ? MAX_OUTLINE_PARAMS : Math.max(MAX_OUTLINE_PARAMS, MAX_CROSSING);
            var rejected = Collections.newSetFromMap(new IdentityHashMap<WasmExpression, Boolean>());
            var passFailures = 0;
            var noShrink = 0;
            while (estimateList(function.getBody()) > BUDGET_NODES && guard++ < MAX_SPLITS) {
                var before = estimateList(function.getBody());
                var range = pickRange(function, rejected);
                if (range == null) {
                    break;
                }
                if (TRACE) {
                    System.out.println("OUTLINER-TRACE " + function.getName() + " range=" + (range.to - range.from)
                            + " of " + range.list.size() + " nodes="
                            + estimateList(range.list.subList(range.from, range.to))
                            + " fn=" + estimateList(function.getBody()));
                }
                if (!outline(function, range, work)) {
                    rejected.add(range.list.get(range.from));
                    failures++;
                    // A function whose ranges keep refusing is structural, not unlucky: stop after a few full
                    // analyses instead of burning the build heap on hundreds of retries.
                    if (++passFailures >= 8) {
                        break;
                    }
                } else {
                    made++;
                    if (estimateList(function.getBody()) >= before) {
                        if (pass == 0 || ++noShrink >= 8) {
                            break;
                        }
                    } else {
                        noShrink = 0;
                    }
                }
            }
        }
        crossingCap = MAX_OUTLINE_PARAMS;
        if (estimateList(function.getBody()) > BUDGET_NODES) {
            skippedCount++;
            System.out.println("OUTLINER: leftover " + function.getName()
                    + " bodyElems=" + function.getBody().size()
                    + " nodes=" + estimateList(function.getBody()));
        }
        System.out.println("OUTLINER: fn " + function.getName() + " outlined=" + made
                + " failed=" + failures + " nodes=" + estimateList(function.getBody()));
    }

    // ----- candidate search -------------------------------------------------

    /** A consecutive range of statements in one statement list. */
    private static final class Range {
        final List<WasmExpression> list;
        final int from;
        final int to; // exclusive

        Range(List<WasmExpression> list, int from, int to) {
            this.list = list;
            this.from = from;
            this.to = to;
        }
    }

    /** A statement list plus how many trailing elements are off-limits for
     *  ranges (1 when the list's final element produces the owner's value,
     *  or for try/catch bodies whose value semantics belong to the try). */
    private static final class ListInfo {
        final List<WasmExpression> list;
        final boolean finalUsable;

        ListInfo(List<WasmExpression> list, boolean finalUsable) {
            this.list = list;
            this.finalUsable = finalUsable;
        }
    }


    // ----- flatten oversized alloc trees ------------------------------------

    /**
     * Alloc-heavy {@code struct.new} trees sit in a single value expression
     * (often a {@code struct.set} value), so the range picker cannot carve
     * them. Hoisting initializers into parent locals makes range-outlining
     * those locals emit a giant writeback tail / high-arity call and the
     * parent does not shrink. Instead: {@code struct.new_default}, then
     * void fill helpers that {@code struct.set} a budget-sized slice of
     * fields on the instance. The parent is a default-new plus a few calls;
     * each fill helper holds about one RANGE_CAP of allocs and is queued
     * for further flattening if a single field is still oversized.
     */
    private void flattenOversized(WasmFunction function, ArrayDeque<WasmFunction> work) {
        var guard = 0;
        var hoists = 0;
        while (estimateList(function.getBody()) > BUDGET_NODES && guard++ < 256) {
            var progressed = false;
            for (var info : collectLists(function)) {
                var n = flattenList(function, info.list, work);
                if (n > 0) {
                    hoists += n;
                    progressed = true;
                    break;
                }
            }
            if (!progressed) {
                break;
            }
        }
        if (hoists > 0) {
            System.out.println("OUTLINER: flattened " + function.getName()
                    + " hoists=" + hoists + " nodes=" + estimateList(function.getBody()));
        }
    }

    private int flattenList(WasmFunction function, List<WasmExpression> list,
            ArrayDeque<WasmFunction> work) {
        for (var i = 0; i < list.size(); i++) {
            var stmt = list.get(i);
            WasmType valueType = null;
            WasmExpression oldValue = null;
            if (stmt instanceof WasmStructSet) {
                var set = (WasmStructSet) stmt;
                if (estimate(set.getValue()) > RANGE_CAP_NODES) {
                    valueType = set.getType().getFields().get(set.getFieldIndex()).getUnpackedType();
                    oldValue = set.getValue();
                    var before = list.size();
                    set.setValue(flattenOrHoist(function, list, i, oldValue, valueType, work));
                    if (set.getValue() != oldValue || list.size() != before) {
                        return 1;
                    }
                }
            } else if (stmt instanceof WasmSetLocal) {
                var set = (WasmSetLocal) stmt;
                if (estimate(set.getValue()) > RANGE_CAP_NODES) {
                    oldValue = set.getValue();
                    var before = list.size();
                    set.setValue(flattenOrHoist(function, list, i, oldValue,
                            set.getLocal().getType(), work));
                    if (set.getValue() != oldValue || list.size() != before) {
                        return 1;
                    }
                }
            } else if (stmt instanceof WasmSetGlobal) {
                var set = (WasmSetGlobal) stmt;
                if (estimate(set.getValue()) > RANGE_CAP_NODES) {
                    oldValue = set.getValue();
                    var before = list.size();
                    set.setValue(flattenOrHoist(function, list, i, oldValue,
                            set.getGlobal().getType(), work));
                    if (set.getValue() != oldValue || list.size() != before) {
                        return 1;
                    }
                }
            }
        }
        return 0;
    }

    private WasmExpression flattenOrHoist(WasmFunction function, List<WasmExpression> list,
            int at, WasmExpression expr, WasmType type, ArrayDeque<WasmFunction> work) {
        var inner = expr;
        while (inner instanceof WasmCast) {
            inner = ((WasmCast) inner).getValue();
        }
        if (inner instanceof WasmStructNew && estimate(inner) > RANGE_CAP_NODES) {
            var flat = emitFillChunks(function, list, at, (WasmStructNew) inner, work);
            return rewriteInner(expr, inner, flat);
        }
        if (inner instanceof WasmArrayNewFixed && estimate(inner) > RANGE_CAP_NODES) {
            var flat = emitArrayFillChunks(function, list, at, (WasmArrayNewFixed) inner, work);
            return rewriteInner(expr, inner, flat);
        }
        // Do not wrap a non-splittable value in another local.set: that
        // loops (SetLocal of the same tree, hoisted again) until the flatten
        // guard (measured: 10,000 no-ops on a fill helper).
        return expr;
    }

    private static WasmExpression rewriteInner(WasmExpression root, WasmExpression inner,
            WasmExpression replacement) {
        if (root == inner) {
            return replacement;
        }
        if (root instanceof WasmCast) {
            var cast = (WasmCast) root;
            cast.setValue(rewriteInner(cast.getValue(), inner, replacement));
            return cast;
        }
        return root;
    }

    private WasmExpression emitFillChunks(WasmFunction function, List<WasmExpression> list,
            int at, WasmStructNew sn, ArrayDeque<WasmFunction> work) {
        var structType = sn.getType();
        var instanceLocal = new WasmLocal(structType.getReference());
        function.add(instanceLocal);
        var inserted = 0;
        list.add(at + inserted++, new WasmSetLocal(instanceLocal, new WasmStructNewDefault(structType)));
        var inits = sn.getInitializers();
        var i = 0;
        while (i < inits.size()) {
            var crossing = collectGetLocals(inits.get(i));
            if (crossing.size() > MAX_FILL_EXTRA_PARAMS) {
                list.add(at + inserted++, new WasmStructSet(structType,
                        new WasmGetLocal(instanceLocal), i, inits.get(i)));
                i++;
                continue;
            }
            var start = i;
            var est = estimate(inits.get(i));
            var acc = new LinkedHashSet<>(crossing);
            i++;
            while (i < inits.size()) {
                var extra = collectGetLocals(inits.get(i));
                var merged = new LinkedHashSet<>(acc);
                merged.addAll(extra);
                if (merged.size() > MAX_FILL_EXTRA_PARAMS) {
                    break;
                }
                var n = estimate(inits.get(i));
                if (est > 0 && est + n > RANGE_CAP_NODES) {
                    break;
                }
                acc = merged;
                est += n;
                i++;
            }
            var fill = makeFillFunction(function, structType, inits, start, i);
            module.functions.add(fill);
            work.add(fill);
            var call = new WasmCall(fill, new WasmGetLocal(instanceLocal));
            for (var extra : fillParamsTail(fill)) {
                call.getArguments().add(new WasmGetLocal(extra));
            }
            list.add(at + inserted++, call);
        }
        return new WasmGetLocal(instanceLocal);
    }

    /** Locals of the parent that a fill helper receives as parameters after
     *  the instance; stored as the helper's own param locals, whose names
     *  are the parent local names. The call site must pass the parent
     *  locals themselves. We keep that map on the helper via param names
     *  matching... actually we stash it in a side list returned from
     *  makeFillFunction through the helper's remaining param slots using
     *  a convention: fill.params[1..] correspond 1:1 with the crossing
     *  parent locals, recorded in fillCrossing. */
    private final IdentityHashMap<WasmFunction, List<WasmLocal>> fillCrossing = new IdentityHashMap<>();

    private List<WasmLocal> fillParamsTail(WasmFunction fill) {
        var xs = fillCrossing.get(fill);
        return xs != null ? xs : List.of();
    }

    private static java.util.LinkedHashSet<WasmGetLocal> collectGetLocals(WasmExpression expr) {
        var found = new java.util.LinkedHashSet<WasmGetLocal>();
        class Walk extends WasmDefaultExpressionVisitor {
            @Override public void visit(WasmGetLocal e) { found.add(e); }
        }
        expr.acceptVisitor(new Walk());
        return found;
    }

    private WasmFunction makeFillFunction(WasmFunction parent, org.teavm.backend.wasm.model.WasmStructure structType,
            List<WasmExpression> inits, int start, int end) {
        var crossing = new ArrayList<WasmLocal>();
        var seen = Collections.newSetFromMap(new IdentityHashMap<WasmLocal, Boolean>());
        var reader = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmGetLocal expression) {
                if (seen.add(expression.getLocal())) {
                    crossing.add(expression.getLocal());
                }
                super.visit(expression);
            }
        };
        for (var j = start; j < end; j++) {
            inits.get(j).acceptVisitor(reader);
        }
        var paramTypes = new ArrayList<WasmType>();
        paramTypes.add(structType.getReference());
        for (var local : crossing) {
            paramTypes.add(local.getType());
        }
        var type = functionTypes.get(new WasmSignature(List.of(), paramTypes));
        var fill = new WasmFunction(type);
        fill.setName(parent.getName() + "$fill" + siteCounter++);
        var instParam = new WasmLocal(structType.getReference(), "$inst");
        fill.add(instParam);
        var remap = new IdentityHashMap<WasmLocal, WasmLocal>();
        for (var local : crossing) {
            var param = new WasmLocal(local.getType(), local.getName());
            fill.add(param);
            remap.put(local, param);
        }
        var remapper = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmGetLocal expression) {
                var mapped = remap.get(expression.getLocal());
                if (mapped != null) {
                    expression.setLocal(mapped);
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmSetLocal expression) {
                var mapped = remap.get(expression.getLocal());
                if (mapped != null) {
                    expression.setLocal(mapped);
                }
                super.visit(expression);
            }
        };
        for (var j = start; j < end; j++) {
            var init = inits.get(j);
            init.acceptVisitor(remapper);
            fill.getBody().add(new WasmStructSet(structType, new WasmGetLocal(instParam), j, init));
        }
        fillCrossing.put(fill, crossing);
        return fill;
    }


    private WasmExpression emitArrayFillChunks(WasmFunction function, List<WasmExpression> list,
            int at, WasmArrayNewFixed an, ArrayDeque<WasmFunction> work) {
        var arrayType = an.getType();
        var elems = an.getElements();
        var instanceLocal = new WasmLocal(arrayType.getReference());
        function.add(instanceLocal);
        var inserted = 0;
        list.add(at + inserted++, new WasmSetLocal(instanceLocal,
                new WasmArrayNewDefault(arrayType, new WasmInt32Constant(elems.size()))));
        var i = 0;
        while (i < elems.size()) {
            var crossing = collectGetLocals(elems.get(i));
            if (crossing.size() > MAX_FILL_EXTRA_PARAMS) {
                list.add(at + inserted++, new WasmArraySet(arrayType,
                        new WasmGetLocal(instanceLocal), new WasmInt32Constant(i), elems.get(i)));
                i++;
                continue;
            }
            var start = i;
            var est = estimate(elems.get(i));
            var acc = new LinkedHashSet<>(crossing);
            i++;
            while (i < elems.size()) {
                var extra = collectGetLocals(elems.get(i));
                var merged = new LinkedHashSet<>(acc);
                merged.addAll(extra);
                if (merged.size() > MAX_FILL_EXTRA_PARAMS) {
                    break;
                }
                var n = estimate(elems.get(i));
                if (est > 0 && est + n > RANGE_CAP_NODES) {
                    break;
                }
                acc = merged;
                est += n;
                i++;
            }
            var fill = makeArrayFillFunction(function, arrayType, elems, start, i);
            module.functions.add(fill);
            work.add(fill);
            var call = new WasmCall(fill, new WasmGetLocal(instanceLocal));
            for (var extra : fillParamsTail(fill)) {
                call.getArguments().add(new WasmGetLocal(extra));
            }
            list.add(at + inserted++, call);
        }
        return new WasmGetLocal(instanceLocal);
    }

    private WasmFunction makeArrayFillFunction(WasmFunction parent,
            org.teavm.backend.wasm.model.WasmArray arrayType,
            List<WasmExpression> elems, int start, int end) {
        var crossing = new ArrayList<WasmLocal>();
        var seen = Collections.newSetFromMap(new IdentityHashMap<WasmLocal, Boolean>());
        var reader = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmGetLocal expression) {
                if (seen.add(expression.getLocal())) {
                    crossing.add(expression.getLocal());
                }
                super.visit(expression);
            }
        };
        for (var j = start; j < end; j++) {
            elems.get(j).acceptVisitor(reader);
        }
        var paramTypes = new ArrayList<WasmType>();
        paramTypes.add(arrayType.getReference());
        for (var local : crossing) {
            paramTypes.add(local.getType());
        }
        var type = functionTypes.get(new WasmSignature(List.of(), paramTypes));
        var fill = new WasmFunction(type);
        fill.setName(parent.getName() + "$afill" + siteCounter++);
        var instParam = new WasmLocal(arrayType.getReference(), "$inst");
        fill.add(instParam);
        var remap = new IdentityHashMap<WasmLocal, WasmLocal>();
        for (var local : crossing) {
            var param = new WasmLocal(local.getType(), local.getName());
            fill.add(param);
            remap.put(local, param);
        }
        var remapper = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmGetLocal expression) {
                var mapped = remap.get(expression.getLocal());
                if (mapped != null) {
                    expression.setLocal(mapped);
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmSetLocal expression) {
                var mapped = remap.get(expression.getLocal());
                if (mapped != null) {
                    expression.setLocal(mapped);
                }
                super.visit(expression);
            }
        };
        for (var j = start; j < end; j++) {
            var el = elems.get(j);
            el.acceptVisitor(remapper);
            fill.getBody().add(new WasmArraySet(arrayType, new WasmGetLocal(instParam),
                    new WasmInt32Constant(j), el));
        }
        fillCrossing.put(fill, crossing);
        return fill;
    }

    private Range pickRange(WasmFunction function, Set<WasmExpression> rejected) {
        Range best = null;
        var bestSize = -1;
        Range bestAny = null;
        var bestAnySize = -1;
        // Subtree node/exit counts for every expression, from ONE post-order pass. Counting each
        // list element's subtree afresh made a pick O(depth x nodes): a compiled dispatch switch
        // (Bridges.call: one nested block per case, ~2,000 deep) re-counted the whole function
        // once per nesting level, and the per-element write sets churned the heap of a 12g body
        // build into back-to-back full GCs (kind-hypatia #51). Write sets are taken only for
        // elements small enough to ever sit inside a window.
        var sizes = subtreeSizes(function);
        for (var info : collectLists(function)) {
            var list = info.list;
            var limit = info.finalUsable ? list.size() : list.size() - 1;
            if (limit <= 0) {
                continue;
            }
            // Price a window as the size of the CHILD it produces:
            //   child = range nodes
            //         + 2 per exit (an exit node becomes a 3-node exit
            //           sequence; internal breaks overcounted, safely)
            //         + 2 per DISTINCT written local (the writeback tail:
            //           load-style ranges write hundreds of distinct
            //           locals, and range + tail over budget is what made
            //           segmentation cascade — every child re-entered
            //           over budget by exactly the tail)
            //         + a constant for the trap block and slack.
            // The window below is the largest whose priced size fits the
            // range cap, with distinct-written tracked as a sliding
            // multiset.
            var elemNodes = new int[limit];
            var elemExits = new int[limit];
            var elemWrites = new ArrayList<Set<WasmLocal>>(limit);
            var elemReads = new ArrayList<Set<WasmLocal>>(limit);
            for (var i = 0; i < limit; i++) {
                var size = sizes.get(list.get(i));
                if (size == null) {
                    var counter = new CountingVisitor();
                    list.get(i).acceptVisitor(counter);
                    size = new int[] { counter.count, counter.exits };
                }
                elemNodes[i] = size[0];
                elemExits[i] = size[1];
                if (size[0] + 2 * size[1] + 64 > RANGE_CAP_NODES) {
                    elemWrites.add(Collections.emptySet());
                    elemReads.add(Collections.emptySet());
                } else {
                    var counter = new CountingVisitor();
                    list.get(i).acceptVisitor(counter);
                    elemWrites.add(counter.writes);
                    elemReads.add(counter.reads);
                }
            }
            var from = 0;
            var sumNodes = 0;
            var sumExits = 0;
            var writeRefs = new java.util.HashMap<WasmLocal, Integer>();
            var crossingRefs = new java.util.HashMap<WasmLocal, Integer>();
            for (var to = 0; to < limit; to++) {
                sumNodes += elemNodes[to];
                sumExits += elemExits[to];
                for (var local : elemWrites.get(to)) {
                    writeRefs.merge(local, 1, Integer::sum);
                }
                var entering = new java.util.LinkedHashSet<WasmLocal>();
                entering.addAll(elemWrites.get(to));
                entering.addAll(elemReads.get(to));
                for (var local : entering) {
                    crossingRefs.merge(local, 1, Integer::sum);
                }
                while (from <= to && (sumNodes + 2 * sumExits + 2 * writeRefs.size() + 64
                        > RANGE_CAP_NODES || crossingRefs.size() > crossingCap)) {
                    sumNodes -= elemNodes[from];
                    sumExits -= elemExits[from];
                    for (var local : elemWrites.get(from)) {
                        if (writeRefs.merge(local, -1, Integer::sum) == 0) {
                            writeRefs.remove(local);
                        }
                    }
                    var leaving = new java.util.LinkedHashSet<WasmLocal>();
                    leaving.addAll(elemWrites.get(from));
                    leaving.addAll(elemReads.get(from));
                    for (var local : leaving) {
                        if (crossingRefs.merge(local, -1, Integer::sum) == 0) {
                            crossingRefs.remove(local);
                        }
                    }
                    from++;
                }
                if (from > to) {
                    continue;
                }
                if (!rejected.contains(list.get(from))) {
                    if (sumNodes > bestSize && sumNodes >= MIN_NODES) {
                        bestSize = sumNodes;
                        best = new Range(list, from, to + 1);
                    }
                    if (sumNodes > bestAnySize) {
                        bestAnySize = sumNodes;
                        bestAny = new Range(list, from, to + 1);
                    }
                }
            }
        }
        return best != null ? best : bestAny;
    }

    /** expression -> {subtree nodes, subtree breaks+returns}, the same counts CountingVisitor
     *  gives for a root, for every expression of the function at once. */
    private static IdentityHashMap<WasmExpression, int[]> subtreeSizes(WasmFunction function) {
        var sizes = new IdentityHashMap<WasmExpression, int[]>();
        var visitor = new WasmDefaultExpressionVisitor() {
            int count;
            int exits;

            @Override
            public void visitDefault(WasmExpression expression) {
                var c0 = count;
                var x0 = exits;
                count++;
                super.visitDefault(expression);
                sizes.put(expression, new int[] { count - c0, exits - x0 });
            }

            @Override
            public void visit(WasmBreak expression) {
                exits++;
                super.visit(expression);
            }

            @Override
            public void visit(WasmReturn expression) {
                exits++;
                super.visit(expression);
            }
        };
        for (var element : function.getBody()) {
            visitor.visitDefault(element);
        }
        return sizes;
    }

    private List<ListInfo> collectLists(WasmFunction function) {
        var lists = new ArrayList<ListInfo>();
        lists.add(new ListInfo(function.getBody(), function.getType().getReturnTypes().isEmpty()));
        var visitor = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmBlock block) {
                lists.add(new ListInfo(block.getBody(), block.getResultTypes().isEmpty()));
                super.visit(block);
            }

            @Override
            public void visit(WasmConditional expression) {
                // The base visitor traverses then/else bodies without ever
                // visiting the blocks as nodes, so register their lists here.
                lists.add(new ListInfo(expression.getThenBlock().getBody(),
                        expression.getThenBlock().getResultTypes().isEmpty()));
                lists.add(new ListInfo(expression.getElseBlock().getBody(),
                        expression.getElseBlock().getResultTypes().isEmpty()));
                super.visit(expression);
            }

            @Override
            public void visit(WasmTry expression) {
                lists.add(new ListInfo(expression.getBody(), false));
                for (var catchClause : expression.getCatches()) {
                    lists.add(new ListInfo(catchClause.getBody(), false));
                }
                super.visit(expression);
            }
        };
        for (var element : function.getBody()) {
            element.acceptVisitor(visitor);
        }
        return lists;
    }

    // ----- analysis -----------------------------------------------------------

    private static final class Exit {
        final WasmBlock target; // null => the function return exit
        final boolean hasResult;
        final WasmType resultType;
        int code;

        Exit(WasmBlock target, boolean hasResult, WasmType resultType) {
            this.target = target;
            this.hasResult = hasResult;
            this.resultType = resultType;
        }
    }

    private static final class Analysis {
        final Set<WasmExpression> nodes = Collections.newSetFromMap(new IdentityHashMap<>());
        final Set<WasmBlock> insideBlocks = Collections.newSetFromMap(new IdentityHashMap<>());
        final List<List<WasmExpression>> insideLists = new ArrayList<>();
        final LinkedHashSet<WasmLocal> reads = new LinkedHashSet<>();
        final LinkedHashSet<WasmLocal> writes = new LinkedHashSet<>();
        final Set<WasmLocal> internalLocals = Collections.newSetFromMap(new IdentityHashMap<>());
        final List<WasmBreak> externalBreaks = new ArrayList<>();
        final List<WasmReturn> returns = new ArrayList<>();
        boolean bad;
    }

    private Analysis analyze(WasmFunction function, List<WasmExpression> forest) {
        var analysis = new Analysis();
        analysis.insideLists.add(forest);
        for (var root : forest) {
            analysis.nodes.add(root);
        }
        // Pass 1: structure — inside blocks, inside statement lists, internal
        // (catch-bound) locals.
        var structure = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmBlock block) {
                analysis.insideBlocks.add(block);
                analysis.insideLists.add(block.getBody());
                super.visit(block);
            }

            @Override
            public void visit(WasmConditional expression) {
                // Then/else blocks are traversed transparently by the base
                // visitor (their bodies are visited, the blocks are not), so
                // register them explicitly.
                analysis.insideBlocks.add(expression.getThenBlock());
                analysis.insideLists.add(expression.getThenBlock().getBody());
                analysis.insideBlocks.add(expression.getElseBlock());
                analysis.insideLists.add(expression.getElseBlock().getBody());
                super.visit(expression);
            }

            @Override
            public void visit(WasmTry expression) {
                analysis.insideLists.add(expression.getBody());
                for (var catchClause : expression.getCatches()) {
                    analysis.insideLists.add(catchClause.getBody());
                    analysis.internalLocals.addAll(catchClause.getCatchVariables());
                }
                super.visit(expression);
            }
        };
        for (var root : forest) {
            root.acceptVisitor(structure);
        }
        // Pass 2: locals and exits, classified against the complete block set.
        var detail = new WasmDefaultExpressionVisitor() {
            @Override
            public void visitDefault(WasmExpression expression) {
                analysis.nodes.add(expression);
                super.visitDefault(expression);
            }

            @Override
            public void visit(WasmGetLocal expression) {
                if (!analysis.internalLocals.contains(expression.getLocal())) {
                    analysis.reads.add(expression.getLocal());
                }
            }

            @Override
            public void visit(WasmSetLocal expression) {
                if (!analysis.internalLocals.contains(expression.getLocal())) {
                    analysis.writes.add(expression.getLocal());
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmBreak expression) {
                if (!analysis.insideBlocks.contains(expression.getTarget())) {
                    analysis.externalBreaks.add(expression);
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmReturn expression) {
                analysis.returns.add(expression);
                super.visit(expression);
            }

            @Override
            public void visit(WasmBranch expression) {
                if (!analysis.insideBlocks.contains(expression.getTarget())) {
                    analysis.bad = true;
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmCastBranch expression) {
                if (!analysis.insideBlocks.contains(expression.getTarget())) {
                    analysis.bad = true;
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmNullBranch expression) {
                if (!analysis.insideBlocks.contains(expression.getTarget())) {
                    analysis.bad = true;
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmSwitch expression) {
                for (var target : expression.getTargets()) {
                    if (!analysis.insideBlocks.contains(target)) {
                        analysis.bad = true;
                    }
                }
                if (!analysis.insideBlocks.contains(expression.getDefaultTarget())) {
                    analysis.bad = true;
                }
                super.visit(expression);
            }
        };
        for (var root : forest) {
            root.acceptVisitor(detail);
        }
        if (analysis.bad) {
            return analysis;
        }
        // No break from outside the subtree may target a block inside it.
        var intoCheck = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmBreak expression) {
                if (!analysis.nodes.contains(expression)
                        && analysis.insideBlocks.contains(expression.getTarget())) {
                    analysis.bad = true;
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmBranch expression) {
                if (!analysis.nodes.contains(expression)
                        && analysis.insideBlocks.contains(expression.getTarget())) {
                    analysis.bad = true;
                }
                super.visit(expression);
            }
        };
        for (var element : function.getBody()) {
            element.acceptVisitor(intoCheck);
        }
        return analysis;
    }

    /** Locals every use of which (get, set) lies inside the range are the range's own: they
     *  become internal locals of the outlined function (cloned, like catch-bound locals)
     *  instead of crossing parameters with a writeback channel. A compiled dispatch switch
     *  gives each case its own temporaries, so a range of N cases otherwise crossed ~5N
     *  locals: params past V8's 1,000 limit, a writeback global per local, and children that
     *  grew instead of shrinking (kind-hypatia #51's Bridges.call). Same semantics: such a
     *  local's value never flows in or out of the range; a read before any set sees the type's
     *  default in both places; validation of non-defaultable ones is unchanged because their
     *  set/get nesting is the same inside the trap block. Parameters stay crossing. */
    private void localizeRangeOnly(WasmFunction function, List<WasmExpression> forest, Analysis analysis) {
        var candidates = new LinkedHashSet<WasmLocal>(analysis.reads);
        candidates.addAll(analysis.writes);
        var params = function.getType().getParameterTypes().size();
        candidates.removeIf(l -> l.getIndex() < params);
        if (candidates.isEmpty()) {
            return;
        }
        var inside = countUses(forest, candidates);
        var total = countUses(function.getBody(), candidates);
        for (var local : candidates) {
            if (inside.getOrDefault(local, 0).equals(total.getOrDefault(local, 0))) {
                analysis.reads.remove(local);
                analysis.writes.remove(local);
                analysis.internalLocals.add(local);
                localizedCount++;
            }
        }
    }

    private static IdentityHashMap<WasmLocal, Integer> countUses(List<WasmExpression> roots,
            Set<WasmLocal> of) {
        var uses = new IdentityHashMap<WasmLocal, Integer>();
        var visitor = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmGetLocal expression) {
                if (of.contains(expression.getLocal())) {
                    uses.merge(expression.getLocal(), 1, Integer::sum);
                }
            }

            @Override
            public void visit(WasmSetLocal expression) {
                if (of.contains(expression.getLocal())) {
                    uses.merge(expression.getLocal(), 1, Integer::sum);
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmTry expression) {
                for (var catchClause : expression.getCatches()) {
                    for (var v : catchClause.getCatchVariables()) {
                        if (of.contains(v)) {
                            uses.merge(v, 1, Integer::sum);
                        }
                    }
                }
                super.visit(expression);
            }
        };
        for (var root : roots) {
            root.acceptVisitor(visitor);
        }
        return uses;
    }

    // ----- transformation -----------------------------------------------------

    private boolean outline(WasmFunction function, Range range, ArrayDeque<WasmFunction> work) {
        // The forest is a detached copy of the range's elements; exit
        // replacement mutates it, and it becomes the outlined function's body.
        // The originals leave the parent only when the scaffold is spliced.
        var forest = new ArrayList<>(range.list.subList(range.from, range.to));
        var analysis = analyze(function, forest);
        if (analysis.bad) {
            return false;
        }
        localizeRangeOnly(function, forest, analysis);
        var returnTypes = function.getType().getReturnTypes();
        // Classify exits: one record per distinct outside break target, plus
        // at most one return exit.
        var exitsByTarget = new LinkedHashMap<WasmBlock, Exit>();
        var exitNodes = new ArrayList<WasmExpression>();
        var hasReturnExit = false;
        for (var breakNode : analysis.externalBreaks) {
            var target = breakNode.getTarget();
            var exit = exitsByTarget.get(target);
            if (exit == null) {
                var hasResult = !target.getResultTypes().isEmpty();
                WasmType resultType = null;
                if (hasResult) {
                    if (target.getResultTypes().size() > 1) {
                        return false;
                    }
                    resultType = target.getResultTypes().get(0);
                }
                exit = new Exit(target, hasResult, resultType);
                exitsByTarget.put(target, exit);
            }
            if (exit.hasResult && breakNode.getResult() == null) {
                return false; // dead-code break to a value block: no value to carry
            }
            exitNodes.add(breakNode);
        }
        if (!analysis.returns.isEmpty()) {
            hasReturnExit = true;
            if (returnTypes.size() > 1) {
                return false;
            }
            exitNodes.addAll(analysis.returns);
        }
        var exits = new ArrayList<>(exitsByTarget.values());
        Exit returnExit = null;
        if (hasReturnExit) {
            returnExit = new Exit(null, !returnTypes.isEmpty(),
                    returnTypes.isEmpty() ? null : returnTypes.get(0));
            exits.add(returnExit);
        }
        for (var i = 0; i < exits.size(); i++) {
            exits.get(i).code = i + 1;
        }
        // Progress: the scaffold left in the parent costs ~5 nodes per exit (conditional +
        // break), ~1 per crossing local (call argument) and ~6 per written local or valued
        // exit (save, read back, restore). A range whose scaffold is not at most half its own
        // size makes no progress: a dispatch switch whose cases break to hundreds of distinct
        // blocks re-outlined its own scaffold until the 1,000-round guard (om.sh, 2,000 cases).
        var crossingEstimate = new LinkedHashSet<WasmLocal>(analysis.reads);
        crossingEstimate.addAll(analysis.writes);
        var valued = 0;
        for (var exit : exits) {
            if (exit.hasResult) {
                valued++;
            }
        }
        var scaffoldEstimate = 8 + 5 * exits.size() + crossingEstimate.size()
                + 6 * (analysis.writes.size() + valued);
        if (scaffoldEstimate * 2 > estimateList(forest)) {
            return false;
        }
        var exitByNode = new IdentityHashMap<WasmExpression, Exit>();
        for (var breakNode : analysis.externalBreaks) {
            exitByNode.put(breakNode, exitsByTarget.get(breakNode.getTarget()));
        }
        for (var returnNode : analysis.returns) {
            exitByNode.put(returnNode, returnExit);
        }
        var returnExitFinal = returnExit;
        var exitsByTargetFinal = exitsByTarget;
        // Exit nodes must sit as direct elements of a statement list inside
        // the forest (the forest itself counts), where the exit sequence can
        // be spliced in their place.
        var found = 0;
        for (var list : analysis.insideLists) {
            for (var element : list) {
                if (exitByNode.containsKey(element)) {
                    found++;
                }
            }
        }
        if (found != exitNodes.size()) {
            return false;
        }

        var site = siteCounter++;
        var prefix = "$outline" + site + "$";
        var codeGlobal = new WasmGlobal("$outline$" + site + "$code", WasmType.INT32,
                new WasmInt32Constant(0));
        module.globals.add(codeGlobal);
        var exitGlobals = new IdentityHashMap<Exit, WasmGlobal>();
        for (var exit : exits) {
            if (exit.hasResult) {
                var global = new WasmGlobal(prefix + (exit.target == null ? "ret" : "brk" + exit.code),
                        globalType(exit.resultType), defaultValue(exit.resultType));
                module.globals.add(global);
                exitGlobals.put(exit, global);
            }
        }
        var returnGlobal = returnExitFinal != null && returnExitFinal.hasResult
                ? exitGlobals.get(returnExitFinal) : null;

        // Crossing locals: (reads union writes) minus internal catch locals,
        // ordered param-locals of the outlined function.
        var crossing = new ArrayList<WasmLocal>();
        for (var local : analysis.reads) {
            if (!crossing.contains(local)) {
                crossing.add(local);
            }
        }
        for (var local : analysis.writes) {
            if (!crossing.contains(local)) {
                crossing.add(local);
            }
        }
        // A range whose crossing locals exceed the cap is all plumbing (params in, globals out): refuse it and
        // let a smaller range win. The cap is the wasmtime line's (MAX_OUTLINE_PARAMS: wasmtime 50 rejects a type
        // over 1,000 params and high arity inflates stack maps), tighter than the 200 this line carried.
        if (crossing.size() > crossingCap) {
            return false;
        }
        relaxNonDefaultable(function, crossing);
        var paramTypes = new ArrayList<WasmType>();
        for (var local : crossing) {
            paramTypes.add(local.getType());
        }
        var type = functionTypes.get(new WasmSignature(List.of(), paramTypes));
        var outlined = new WasmFunction(type);
        outlined.setName(function.getName() + "$seg" + site);
        module.functions.add(outlined);
        var paramLocals = new ArrayList<WasmLocal>();
        for (var i = 0; i < crossing.size(); i++) {
            var param = new WasmLocal(crossing.get(i).getType(), crossing.get(i).getName());
            outlined.add(param);
            paramLocals.add(param);
        }
        var internalClones = new IdentityHashMap<WasmLocal, WasmLocal>();
        for (var internal : analysis.internalLocals) {
            var clone = new WasmLocal(internal.getType(), internal.getName());
            outlined.add(clone);
            internalClones.put(internal, clone);
        }
        var writtenLocals = new ArrayList<WasmLocal>();
        var writtenGlobals = new ArrayList<WasmGlobal>();
        for (var local : crossing) {
            if (analysis.writes.contains(local)) {
                var global = new WasmGlobal(prefix + "w" + writtenGlobals.size(),
                        globalType(local.getType()), defaultValue(local.getType()));
                module.globals.add(global);
                writtenLocals.add(local);
                writtenGlobals.add(global);
            }
        }
        var writtenIndex = new IdentityHashMap<WasmLocal, Integer>();
        for (var i = 0; i < writtenLocals.size(); i++) {
            writtenIndex.put(writtenLocals.get(i), i);
        }
        // The writeback sequence is rebuilt for every use: expression objects
        // form a tree and must not be shared between sequences.
        java.util.function.Supplier<List<WasmExpression>> writebacks = () -> {
            var sequence = new ArrayList<WasmExpression>();
            for (var i = 0; i < writtenLocals.size(); i++) {
                sequence.add(new WasmSetGlobal(writtenGlobals.get(i),
                        new WasmGetLocal(paramLocals.get(crossing.indexOf(writtenLocals.get(i))))));
            }
            return sequence;
        };

        // Transfer the forest into the outlined function: remap crossing
        // locals to parameters, internal locals to clones, and re-point
        // catch clauses at the clones.
        var remap = new IdentityHashMap<WasmLocal, WasmLocal>();
        for (var i = 0; i < crossing.size(); i++) {
            remap.put(crossing.get(i), paramLocals.get(i));
        }
        remap.putAll(internalClones);
        var remapVisitor = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmGetLocal expression) {
                var mapped = remap.get(expression.getLocal());
                if (mapped != null) {
                    expression.setLocal(mapped);
                }
            }

            @Override
            public void visit(WasmSetLocal expression) {
                var mapped = remap.get(expression.getLocal());
                if (mapped != null) {
                    expression.setLocal(mapped);
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmTry expression) {
                for (var catchClause : expression.getCatches()) {
                    var variables = catchClause.getCatchVariables();
                    for (var i = 0; i < variables.size(); i++) {
                        var mapped = remap.get(variables.get(i));
                        if (mapped != null) {
                            variables.set(i, mapped);
                        }
                    }
                }
                super.visit(expression);
            }
        };
        for (var element : forest) {
            element.acceptVisitor(remapVisitor);
        }

        // Replace exit nodes (still the original objects) with their exit
        // sequences, spliced as bare statements in whichever inside list
        // holds them. The sequences are short — [result store] code store,
        // break to the trap block — because the written-local writebacks
        // are hoisted behind the trap: the outlined body is
        // [trap block { forest }, writebacks], so an exit break and the
        // fall-through path converge on the ONE writeback copy. (Per-exit
        // writeback copies made exit-dense ranges node-negative: hundreds
        // of exits times the writeback list grew the child past budget
        // and segmentation cascaded.)
        var trap = new WasmBlock(false);
        for (var list : analysis.insideLists) {
            for (var i = 0; i < list.size(); i++) {
                var exit = exitByNode.get(list.get(i));
                if (exit != null) {
                    var sequence = exitSequence(list.get(i), exit, exitGlobals, codeGlobal, trap);
                    list.remove(i);
                    list.addAll(i, sequence);
                    i += sequence.size() - 1;
                }
            }
        }
        trap.getBody().addAll(forest);
        outlined.getBody().add(trap);
        outlined.getBody().addAll(writebacks.get());
        verify(outlined, returnGlobal);

        // ----- scaffold at the original position -----
        var scaffold = new ArrayList<WasmExpression>();
        var savedLocals = new ArrayList<WasmLocal>();
        var watchedGlobals = new ArrayList<WasmGlobal>();
        watchedGlobals.add(codeGlobal);
        watchedGlobals.addAll(writtenGlobals);
        for (var exit : exits) {
            if (exit.hasResult) {
                watchedGlobals.add(exitGlobals.get(exit));
            }
        }
        for (var global : watchedGlobals) {
            var saved = new WasmLocal(global.getType());
            function.add(saved);
            savedLocals.add(saved);
            scaffold.add(new WasmSetLocal(saved, new WasmGetGlobal(global)));
        }
        scaffold.add(new WasmSetGlobal(codeGlobal, new WasmInt32Constant(0)));
        var call = new WasmCall(outlined);
        for (var local : crossing) {
            call.getArguments().add(new WasmGetLocal(local));
        }
        scaffold.add(call);
        var codeTemp = new WasmLocal(WasmType.INT32);
        function.add(codeTemp);
        scaffold.add(new WasmSetLocal(codeTemp, new WasmGetGlobal(codeGlobal)));
        var resultTemps = new IdentityHashMap<Exit, WasmLocal>();
        for (var exit : exits) {
            if (exit.hasResult) {
                var temp = new WasmLocal(exit.resultType);
                function.add(temp);
                resultTemps.put(exit, temp);
                scaffold.add(new WasmSetLocal(temp,
                        bridge(new WasmGetGlobal(exitGlobals.get(exit)), exit.resultType)));
            }
        }
        var returnTemp = returnExitFinal != null && returnExitFinal.hasResult
                ? resultTemps.get(returnExitFinal) : null;
        for (var i = 0; i < writtenLocals.size(); i++) {
            scaffold.add(new WasmSetLocal(writtenLocals.get(i),
                    bridge(new WasmGetGlobal(writtenGlobals.get(i)),
                            writtenLocals.get(i).getType())));
        }
        for (var i = 0; i < watchedGlobals.size(); i++) {
            scaffold.add(new WasmSetGlobal(watchedGlobals.get(i),
                    new WasmGetLocal(savedLocals.get(i))));
        }
        for (var exit : exits) {
            var conditional = new WasmConditional(codeEquals(codeTemp, exit.code));
            var thenBody = conditional.getThenBlock().getBody();
            if (exit.target != null) {
                var breakNode = new WasmBreak(exit.target);
                if (exit.hasResult) {
                    breakNode.setResult(new WasmGetLocal(resultTemps.get(exit)));
                }
                thenBody.add(breakNode);
            } else if (exit.hasResult) {
                thenBody.add(new WasmReturn(new WasmGetLocal(returnTemp)));
            } else {
                thenBody.add(new WasmReturn());
            }
            scaffold.add(conditional);
        }
        // Splice: remove the range's elements, insert the scaffold.
        range.list.subList(range.from, range.to).clear();
        range.list.addAll(range.from, scaffold);
        outlinedCount++;
        work.add(outlined);
        return true;
    }

    /** [result store] code store, break to the trap block — the statement
     *  sequence an exit node inside the outlined function is replaced
     *  with. The trap block wraps the forest; behind it sits the single
     *  writeback copy both the exit path and fall-through run. */
    private List<WasmExpression> exitSequence(WasmExpression node, Exit exit,
            Map<Exit, WasmGlobal> exitGlobals, WasmGlobal codeGlobal, WasmBlock trap) {
        var sequence = new ArrayList<WasmExpression>();
        if (exit.hasResult) {
            WasmExpression value;
            if (node instanceof WasmBreak) {
                value = ((WasmBreak) node).getResult();
            } else {
                value = ((WasmReturn) node).getValue();
            }
            sequence.add(new WasmSetGlobal(exitGlobals.get(exit), value));
        }
        sequence.add(new WasmSetGlobal(codeGlobal, new WasmInt32Constant(exit.code)));
        sequence.add(new WasmBreak(trap));
        return sequence;
    }

    private void verify(WasmFunction outlined, WasmGlobal returnGlobal) {
        var blocks = Collections.newSetFromMap(new IdentityHashMap<WasmBlock, Boolean>());
        var locals = new LinkedHashSet<>(outlined.getLocalVariables());
        var collect = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmBlock block) {
                blocks.add(block);
                super.visit(block);
            }

            @Override
            public void visit(WasmConditional expression) {
                blocks.add(expression.getThenBlock());
                blocks.add(expression.getElseBlock());
                super.visit(expression);
            }
        };
        for (var element : outlined.getBody()) {
            element.acceptVisitor(collect);
        }
        var check = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmBreak expression) {
                if (!blocks.contains(expression.getTarget())) {
                    throw new IllegalStateException("OUTLINER: break escapes outlined function "
                            + outlined.getName());
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmReturn expression) {
                if (expression.getValue() != null) {
                    throw new IllegalStateException("OUTLINER: valued return left in outlined function "
                            + outlined.getName());
                }
            }

            @Override
            public void visit(WasmGetLocal expression) {
                if (!locals.contains(expression.getLocal())) {
                    throw new IllegalStateException("OUTLINER: unregistered local in outlined function "
                            + outlined.getName());
                }
            }

            @Override
            public void visit(WasmSetLocal expression) {
                if (!locals.contains(expression.getLocal())) {
                    throw new IllegalStateException("OUTLINER: unregistered local in outlined function "
                            + outlined.getName());
                }
                super.visit(expression);
            }
        };
        for (var element : outlined.getBody()) {
            element.acceptVisitor(check);
        }
    }

    // ----- small helpers --------------------------------------------------------

    private boolean hasSuspension(WasmFunction function) {
        var found = new boolean[1];
        var visitor = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmCall expression) {
                if (expression.isSuspensionPoint()) {
                    found[0] = true;
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmCallReference expression) {
                if (expression.isSuspensionPoint()) {
                    found[0] = true;
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmIndirectCall expression) {
                if (expression.isSuspensionPoint()) {
                    found[0] = true;
                }
                super.visit(expression);
            }
        };
        for (var element : function.getBody()) {
            element.acceptVisitor(visitor);
        }
        return found[0];
    }

    private WasmExpression codeEquals(WasmLocal codeTemp, int code) {
        return new WasmIntBinary(WasmIntType.INT32, WasmIntBinaryOperation.EQ,
                new WasmGetLocal(codeTemp), new WasmInt32Constant(code));
    }

    /** A crossing local of non-nullable reference type ((ref $T), non-defaultable) that the range
     *  WRITES may be unset at the range position: its first set lives inside the range, yet the
     *  scaffold passes it to the outlined call as an argument, so the caller reads it before any
     *  set and V8 rejects the caller ("uninitialized non-defaultable local"). Relax such locals
     *  to their nullable type, which is defaultable, and re-assert non-null at every read with a
     *  ref.cast to the original type. Sound: the original body only read the local where the
     *  validator had proven it set, so every read still sees the non-null value it saw before;
     *  the argument read and the channel writeback just carry the (possibly null) default.
     *  Parameters are always set and keep their declared type. */
    private void relaxNonDefaultable(WasmFunction function, List<WasmLocal> crossing) {
        var params = function.getType().getParameterTypes().size();
        var relaxed = new IdentityHashMap<WasmLocal, WasmType.Reference>();
        for (var local : crossing) {
            if (local.getIndex() >= params && local.getType() instanceof WasmType.Reference
                    && !((WasmType.Reference) local.getType()).isNullable()) {
                relaxed.put(local, (WasmType.Reference) local.getType());
                local.setType(globalType(local.getType()));
            }
        }
        if (relaxed.isEmpty()) {
            return;
        }
        relaxedCount += relaxed.size();
        new org.teavm.backend.wasm.model.expression.WasmReplacingExpressionVisitor(e -> {
            if (e instanceof WasmGetLocal) {
                var original = relaxed.get(((WasmGetLocal) e).getLocal());
                if (original != null) {
                    return new WasmCast(e, original);
                }
            }
            return e;
        }).replace(function);
    }

    /** Bridge a channel read into a slot of the given type: channel
     *  globals are declared nullable, so a read destined for a non-null
     *  reference slot needs a ref.cast. The cast is sound by
     *  construction — the value round-trips through the outlined
     *  function's parameter, which carries the slot's exact type, so
     *  whatever was stored already satisfied it. */
    private WasmExpression bridge(WasmExpression value, WasmType slotType) {
        if (slotType instanceof WasmType.Reference
                && !((WasmType.Reference) slotType).isNullable()) {
            return new WasmCast(value, (WasmType.Reference) slotType);
        }
        return value;
    }

    /** The type a channel global is declared with: for references, the
     *  nullable variant — a global initialized with ref.null does not
     *  validate against a non-null (ref N) declaration. */
    private WasmType globalType(WasmType type) {
        if (type instanceof WasmType.CompositeReference) {
            return ((WasmType.CompositeReference) type).composite.getReference();
        }
        if (type instanceof WasmType.SpecialReference) {
            return ((WasmType.SpecialReference) type).kind.asType();
        }
        return type;
    }

    private WasmExpression defaultValue(WasmType type) {
        if (type == WasmType.INT32) {
            return new WasmInt32Constant(0);
        } else if (type == WasmType.INT64) {
            return new WasmInt64Constant(0);
        } else if (type == WasmType.FLOAT32) {
            return new WasmFloat32Constant(0);
        } else if (type == WasmType.FLOAT64) {
            return new WasmFloat64Constant(0);
        }
        return new WasmNullConstant((WasmType.Reference) type);
    }

    static int estimateList(List<WasmExpression> list) {
        var total = 0;
        for (var expression : list) {
            total += estimate(expression);
        }
        return total;
    }

    static int estimate(WasmExpression root) {
        var counter = new CountingVisitor();
        root.acceptVisitor(counter);
        return counter.count;
    }

    private static final class CountingVisitor extends WasmDefaultExpressionVisitor {
        int count = 1;
        int exits;
        final Set<WasmLocal> writes = new LinkedHashSet<>();
        final Set<WasmLocal> reads = new LinkedHashSet<>();

        @Override
        public void visitDefault(WasmExpression expression) {
            count++;
            super.visitDefault(expression);
        }

        @Override
        public void visit(WasmBreak expression) {
            exits++;
            super.visit(expression);
        }

        @Override
        public void visit(WasmReturn expression) {
            exits++;
            super.visit(expression);
        }

        @Override
        public void visit(WasmGetLocal expression) {
            reads.add(expression.getLocal());
            super.visit(expression);
        }

        @Override
        public void visit(WasmSetLocal expression) {
            writes.add(expression.getLocal());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStructNew expression) {
            count += ALLOC_WEIGHT;
            super.visit(expression);
        }

        @Override
        public void visit(WasmStructNewDefault expression) {
            count += ALLOC_WEIGHT;
            super.visit(expression);
        }

        @Override
        public void visit(WasmArrayNewDefault expression) {
            count += ALLOC_WEIGHT;
            super.visit(expression);
        }

        @Override
        public void visit(WasmArrayNewFixed expression) {
            count += ALLOC_WEIGHT;
            super.visit(expression);
        }
    }
}
