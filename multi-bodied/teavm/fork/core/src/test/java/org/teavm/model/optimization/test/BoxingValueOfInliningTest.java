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
package org.teavm.model.optimization.test;

import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;

import org.junit.Test;
import org.teavm.model.BasicBlock;
import org.teavm.model.MethodReference;
import org.teavm.model.Program;
import org.teavm.model.ValueType;
import org.teavm.model.Variable;
import org.teavm.model.instructions.ExitInstruction;
import org.teavm.model.instructions.IntegerConstantInstruction;
import org.teavm.model.optimization.DefaultInliningStrategy;
import org.teavm.model.optimization.InliningContext;
import org.teavm.model.optimization.InliningStep;

/**
 * Pins the C0 classlib inlining-policy delta (G0.5 Long term) inside the
 * fork: ADVANCED's once-used-only refusal
 * ({@code DefaultInliningStrategy(100, 7, 300, true)}) still lets
 * {@code Long.valueOf(long)} and {@code Integer.valueOf(int)} inline, and
 * still refuses every other multiply-used method whose complexity is above 1.
 */
public class BoxingValueOfInliningTest {
    private static final int ADVANCED_COMPLEXITY = 100;
    private static final int ADVANCED_DEPTH = 7;
    private static final int ADVANCED_TOTAL = 300;

    @Test
    public void boxingValueOfInlinesWhenMultiplyUsed() {
        assertNotNull(tryInline(longValueOf(), 5, false, 0));
        assertNotNull(tryInline(intValueOf(), 5, false, 0));
    }

    @Test
    public void otherMultiplyUsedMethodsStayRefused() {
        assertNull(tryInline(stringValueOfInt(), 5, false, 0));
        assertNull(tryInline(longSum(), 5, false, 0));
        assertNull(tryInline(longValueOfString(), 5, false, 0));
    }

    @Test
    public void boxingValueOfStillObeysDepthAndComplexity() {
        assertNull(tryInline(longValueOf(), 5, false, ADVANCED_DEPTH + 1));
        assertNull(tryInline(longValueOf(), ADVANCED_COMPLEXITY + 1, false, 0));
    }

    @Test
    public void usedOnceMethodsInlineWithoutTheException() {
        assertNotNull(tryInline(stringValueOfInt(), 5, true, 0));
    }

    private static InliningStep tryInline(MethodReference callee, int calleeScore, boolean usedOnce, int depth) {
        DefaultInliningStrategy strategy = new DefaultInliningStrategy(
                ADVANCED_COMPLEXITY, ADVANCED_DEPTH, ADVANCED_TOTAL, true);
        Program caller = constants(1);
        InliningStep step = strategy.start(
                new MethodReference("pkg.Caller", "call", ValueType.INTEGER), caller);
        if (step == null) {
            return null;
        }
        Program body = constants(calleeScore);
        return step.tryInline(callee, body, context(body, usedOnce, depth));
    }

    private static InliningContext context(Program body, boolean usedOnce, int depth) {
        return new InliningContext() {
            @Override
            public boolean isUsedOnce(MethodReference method) {
                return usedOnce;
            }

            @Override
            public org.teavm.model.ProgramReader getProgram(MethodReference method) {
                return body;
            }

            @Override
            public int getDepth() {
                return depth;
            }
        };
    }

    /** n integer constants plus a return. Complexity score is n. */
    private static Program constants(int n) {
        Program program = new Program();
        BasicBlock block = program.createBasicBlock();
        Variable last = program.createVariable();
        for (int i = 0; i < n; i++) {
            Variable v = program.createVariable();
            IntegerConstantInstruction insn = new IntegerConstantInstruction();
            insn.setReceiver(v);
            insn.setConstant(i);
            block.add(insn);
            last = v;
        }
        ExitInstruction exit = new ExitInstruction();
        exit.setValueToReturn(last);
        block.add(exit);
        return program;
    }

    private static MethodReference longValueOf() {
        return new MethodReference("java.lang.Long", "valueOf",
                ValueType.LONG, ValueType.object("java.lang.Long"));
    }

    private static MethodReference intValueOf() {
        return new MethodReference("java.lang.Integer", "valueOf",
                ValueType.INTEGER, ValueType.object("java.lang.Integer"));
    }

    private static MethodReference stringValueOfInt() {
        return new MethodReference("java.lang.String", "valueOf",
                ValueType.INTEGER, ValueType.object("java.lang.String"));
    }

    private static MethodReference longSum() {
        return new MethodReference("java.lang.Long", "sum",
                ValueType.LONG, ValueType.LONG, ValueType.LONG);
    }

    private static MethodReference longValueOfString() {
        return new MethodReference("java.lang.Long", "valueOf",
                ValueType.object("java.lang.String"), ValueType.object("java.lang.Long"));
    }
}
