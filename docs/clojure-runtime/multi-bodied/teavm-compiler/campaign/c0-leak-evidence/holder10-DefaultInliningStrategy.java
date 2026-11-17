/*
 *  Copyright 2019 Alexey Andreev.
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
package org.teavm.model.optimization;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.teavm.model.BasicBlockReader;
import org.teavm.model.MethodReference;
import org.teavm.model.ProgramReader;
import org.teavm.model.VariableReader;
import org.teavm.model.instructions.AbstractInstructionReader;
import org.teavm.model.instructions.BinaryBranchingCondition;
import org.teavm.model.instructions.BranchingCondition;
import org.teavm.model.instructions.InvocationType;
import org.teavm.model.instructions.SwitchTableEntryReader;

public class DefaultInliningStrategy implements InliningStrategy {
    private final int complexityThreshold;
    private final int depthThreshold;
    private final int totalComplexityThreshold;
    private final boolean onceUsedOnly;
    private int getComplexityDepth;
    private Map<MethodReference, Complexity> complexityCache = new HashMap<>();

    public DefaultInliningStrategy(int complexityThreshold, int depthThreshold, int totalComplexityThreshold,
            boolean onceUsedOnly) {
        this.complexityThreshold = complexityThreshold;
        this.depthThreshold = depthThreshold;
        this.totalComplexityThreshold = totalComplexityThreshold;
        this.onceUsedOnly = onceUsedOnly;
    }

    @Override
    public InliningStep start(MethodReference method, ProgramReader program) {
        Complexity complexity = getComplexity(program, null);
        if (complexity.score > totalComplexityThreshold) {
            return null;
        }

        ComplexityHolder complexityHolder = new ComplexityHolder();
        complexityHolder.complexity = complexity.score;
        return new InliningStepImpl(complexityHolder);
    }

    @Override
    public void methodChanged(MethodReference method) {
        complexityCache.remove(method);
    }

    private Complexity getComplexity(MethodReference methodRef, InliningContext context) {
        var result = complexityCache.get(methodRef);
        if (result == null) {
            result = getComplexity(context.getProgram(methodRef), context);
            complexityCache.put(methodRef, result);
        }
        return result;
    }

    private Complexity getComplexity(ProgramReader program, InliningContext context) {
        int complexity = 0;
        ComplexityCounter counter = new ComplexityCounter(context);
        for (int i = 0; i < program.basicBlockCount(); ++i) {
            BasicBlockReader block = program.basicBlockAt(i);
            counter.complexity = 0;
            block.readAllInstructions(counter);
            complexity += block.instructionCount() + counter.complexity;
        }
        Complexity result = new Complexity();
        result.score = complexity;
        result.callsToUsedOnceMethods = counter.callsToUsedOnceMethods;
        return result;
    }

    class InliningStepImpl implements InliningStep {
        ComplexityHolder complexityHolder;

        InliningStepImpl(ComplexityHolder complexityHolder) {
            this.complexityHolder = complexityHolder;
        }

        @Override
        public InliningStep tryInline(MethodReference method, ProgramReader program, InliningContext context) {
            // [C0-leak holder 10] Force-inline the reduce dispatch chain
            // for the IChunkedSeq path. Holder 9's triad proved the
            // realized seq prefix is retained by the ARGUMENT AREAS of
            // the in-flight calls core$reduce -> CollReduce dispatch ->
            // fn__8262 -> seq-reduce -> InternalReduce dispatch ->
            // fn__8270 (the chunk loop): every interposed frame parks
            // the seq'd head for the whole walk. Holder 10's Step-0
            // probe proved the collapse counterfactual (loop driven
            // from the seq'ing frame completes at 48 MB; every partial
            // chain still aborts at 64 MB). Inlining the whole named
            // chain into the reduce call site makes the seq'd head a
            // local of the driving frame and fn__8270's loop body part
            // of that frame. Checked FIRST, before the depth,
            // once-used and complexity refusals, and not charged to
            // the caller's complexity budget: the set is six small fn
            // classes whose call graph is a DAG (no self-inlining;
            // fn__8270's loop is an intra-method recur). Dispatch
            // bodies are spliced verbatim, so protocol class tests and
            // cache lookups still execute in stock order, strictly
            // before the loop runs.
            if (isReduceChainMethod(method)) {
                return new InliningStepImpl(complexityHolder);
            }

            if (context.getDepth() > depthThreshold) {
                return null;
            }

            Complexity complexity = getComplexity(method, context);
            if (onceUsedOnly && !context.isUsedOnce(method)) {
                if (complexity.callsToUsedOnceMethods || complexity.score > 1) {
                    // [C0-classlib O17a-3] The JVM boxing caches are the
                    // exception: Long.valueOf(long) / Integer.valueOf(int)
                    // are tiny, call-free, and among the hottest methods in
                    // any Clojure program (every generic Numbers op boxes
                    // through them). The once-used-only refusal leaves a
                    // wasm call frame per box — measured 21.8% of fib in
                    // self time even with a working value cache, because
                    // the frame, not the body, is the cost. Let them
                    // inline, still bounded by the complexity thresholds
                    // below (per-method and per-caller total).
                    if (!isBoxingValueOf(method)) {
                        return null;
                    }
                }
            }

            if (complexity.score > complexityThreshold
                    || complexityHolder.complexity + complexity.score > totalComplexityThreshold) {
                return null;
            }

            complexityHolder.complexity += complexity.score;
            return new InliningStepImpl(complexityHolder);
        }

        // [C0-leak holder 10] see tryInline. The named dispatch chain
        // between clojure.core/reduce and the IChunkedSeq chunk loop,
        // by holding class (method name unrestricted: every invoke
        // arity of a dispatch fn is part of the chain). Class names
        // verified against clojure-1.12.0.jar.
        private boolean isReduceChainMethod(MethodReference method) {
            switch (method.getClassName()) {
                case "clojure.core$reduce":
                case "clojure.core.protocols$fn__8203$G__8198__8216":
                case "clojure.core.protocols$fn__8262":
                case "clojure.core.protocols$seq_reduce":
                case "clojure.core.protocols$fn__8229$G__8224__8238":
                case "clojure.core.protocols$fn__8270":
                    return true;
                default:
                    return false;
            }
        }

        // [C0-classlib O17a-3] see tryInline.
        private boolean isBoxingValueOf(MethodReference method) {
            if (!method.getDescriptor().getName().equals("valueOf")) {
                return false;
            }
            var className = method.getClassName();
            if (method.getDescriptor().parameterCount() != 1) {
                return false;
            }
            var param = method.getDescriptor().parameterType(0);
            return (className.equals("java.lang.Long") && param == org.teavm.model.ValueType.LONG)
                    || (className.equals("java.lang.Integer") && param == org.teavm.model.ValueType.INTEGER);
        }
    }

    static class ComplexityHolder {
        int complexity;
    }

    class ComplexityCounter extends AbstractInstructionReader {
        InliningContext context;
        int complexity;
        boolean callsToUsedOnceMethods;

        ComplexityCounter(InliningContext context) {
            this.context = context;
        }

        @Override
        public void nop() {
            complexity--;
        }

        @Override
        public void assign(VariableReader receiver, VariableReader assignee) {
            complexity--;
        }

        @Override
        public void invoke(VariableReader receiver, VariableReader instance, MethodReference method,
                List<? extends VariableReader> arguments, InvocationType type) {
            if (type == InvocationType.SPECIAL && context != null && context.isUsedOnce(method)) {
                if (!isTrivialCall(method)) {
                    callsToUsedOnceMethods = true;
                }
            }
        }

        private boolean isTrivialCall(MethodReference methodRef) {
            if (context.getProgram(methodRef) == null || getComplexityDepth > 10) {
               return false;
            }
            getComplexityDepth++;
            Complexity complexity = getComplexity(methodRef, context);
            getComplexityDepth--;
            return complexity.score <= 1 && !complexity.callsToUsedOnceMethods;
        }

        @Override
        public void choose(VariableReader condition, List<? extends SwitchTableEntryReader> table,
                BasicBlockReader defaultTarget) {
            complexity += 2;
        }

        @Override
        public void jumpIf(BranchingCondition cond, VariableReader operand, BasicBlockReader consequent,
                BasicBlockReader alternative) {
            complexity += 1;
        }

        @Override
        public void jumpIf(BinaryBranchingCondition cond, VariableReader first, VariableReader second,
                BasicBlockReader consequent, BasicBlockReader alternative) {
            complexity += 1;
        }

        @Override
        public void jump(BasicBlockReader target) {
            complexity--;
        }

        @Override
        public void exit(VariableReader valueToReturn) {
            complexity--;
        }

        @Override
        public void raise(VariableReader exception) {
            complexity--;
        }
    }

    static class Complexity {
        int score;
        boolean callsToUsedOnceMethods;
    }
}
