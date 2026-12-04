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
    // spike patch: see InliningStepImpl.isSmallSpikeMethod
    static final int SMALL_MAX = Integer.getInteger("teavm.inline.smallMethodMax", 0);
    static final String[] SMALL_PREFIXES = System.getProperty("teavm.inline.smallMethodPrefixes", "").split(",");
    // spike patch: also into callers past the total budget (-Dteavm.inline.smallIntoLarge=true)
    static final boolean SMALL_INTO_LARGE = Boolean.getBoolean("teavm.inline.smallIntoLarge");
    // spike patch (docs/chicory-selfhost/STATUS.md, native runner): methods that always inline, whatever their size,
    // into any caller the inliner visits (depth still bounded): -Dteavm.inline.always=<ClassSuffix>.<method>,...
    // where <method> is an exact name, or a prefix when it ends in '*'. (Prefix-only matching took LinearMemory's
    // bulk read/write methods along with its hot loads, and TeaVM ran out of a 12 GB heap.)
    // For Endive's per-program helpers (spike.aot.<P>MachineShaded.readGlobal, .memory*): with Instance.global
    // inlined into it, readGlobal outgrew the small-method cap and stayed a call on every global read — 22.4% of the
    // native p.wasm run's instructions.
    static final String[] ALWAYS = System.getProperty("teavm.inline.always", "").isEmpty()
            ? new String[0] : System.getProperty("teavm.inline.always").split(",");

    static boolean isAlways(MethodReference method) {
        for (var entry : ALWAYS) {
            int dot = entry.lastIndexOf('.');
            String name = entry.substring(dot + 1);
            boolean match = name.endsWith("*")
                    ? method.getName().startsWith(name.substring(0, name.length() - 1))
                    : method.getName().equals(name);
            if (match && method.getClassName().endsWith(entry.substring(0, dot))) {
                return true;
            }
        }
        return false;
    }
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
            // spike patch: a caller past the total budget (Endive's compiled guest functions mostly are) still
            // inlines small spike methods — small-only, outside the budget; see isSmallSpikeMethod
            if (SMALL_INTO_LARGE && SMALL_MAX > 0 && hasSmallPrefix(method.getClassName())) {
                return new InliningStepImpl(new ComplexityHolder(), true);
            }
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

    static boolean hasSmallPrefix(String className) {
        for (var prefix : SMALL_PREFIXES) {
            if (!prefix.isEmpty() && className.startsWith(prefix)) {
                return true;
            }
        }
        return false;
    }

    class InliningStepImpl implements InliningStep {
        ComplexityHolder complexityHolder;
        final boolean smallOnly; // spike patch: inside a caller past the budget

        InliningStepImpl(ComplexityHolder complexityHolder) {
            this(complexityHolder, false);
        }

        InliningStepImpl(ComplexityHolder complexityHolder, boolean smallOnly) {
            this.complexityHolder = complexityHolder;
            this.smallOnly = smallOnly;
        }

        @Override
        public InliningStep tryInline(MethodReference method, ProgramReader program, InliningContext context) {
            if (context.getDepth() > depthThreshold) {
                return null;
            }

            if (isAlways(method)) {
                return new InliningStepImpl(complexityHolder, smallOnly);
            }
            Complexity complexity = getComplexity(method, context);
            if (smallOnly) {
                return isSmallSpikeMethod(method, complexity) ? new InliningStepImpl(complexityHolder, true) : null;
            }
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
                    if (!isBoxingValueOf(method) && !isSmallSpikeMethod(method, complexity)) {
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

        // Spike patch (valuescript docs/chicory-selfhost, runner speed): the once-used-only rule leaves a wasm call
        // frame on every tiny accessor the runner's AOT guest code runs through millions of times
        // (Instance.global, GlobalInstance.getValue, Shaded's memory and global helpers, LinearMemory's loads and
        // stores, OpcodeImpl's integer ops) — the frame, not the body, is the cost, as for valueOf above. Behind
        // -Dteavm.inline.smallMethodMax=<complexity> and -Dteavm.inline.smallMethodPrefixes=<a,b,...> (class-name
        // prefixes), such methods inline when no more complex than the max, still bounded by the per-caller total
        // below. Unset: the sister's policy, unchanged. A call to a once-used method does not disqualify one (it
        // did until the native runner's profile): such a call is a cold fallback (Instance.global's globalSlow),
        // which then stays a call instead of being inlined into its one caller; keeping the rule left
        // Instance.global, 39.9% of the native p.wasm run's instructions, a call on every global read.
        private boolean isSmallSpikeMethod(MethodReference method, Complexity complexity) {
            if (SMALL_MAX <= 0 || complexity.score > SMALL_MAX) {
                return false;
            }
            return hasSmallPrefix(method.getClassName());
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
