/*
 *  Copyright 2018 Alexey Andreev.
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
package org.teavm.backend.c.generate;

import org.teavm.hppc.IntContainer;
import java.util.List;
import org.teavm.ast.MethodNode;
import org.teavm.ast.RecursiveVisitor;
import org.teavm.ast.RegularMethodNode;
import org.teavm.ast.TryCatchStatement;
import org.teavm.ast.VariableNode;
import org.teavm.backend.c.analyze.VolatileDefinitionFinder;
import org.teavm.backend.lowlevel.generate.NameProvider;
import org.teavm.model.ElementModifier;
import org.teavm.model.MethodDescriptor;
import org.teavm.model.MethodReference;
import org.teavm.model.lowlevel.CallSiteDescriptor;

public class CodeGenerator {
    private GenerationContext context;
    private ClassGenerationContext classContext;
    private CodeWriter writer;
    private CodeWriter localsWriter;
    private NameProvider names;
    private IncludeManager includes;
    private List<CallSiteDescriptor> callSites;

    public CodeGenerator(ClassGenerationContext classContext, CodeWriter writer, IncludeManager includes) {
        this.classContext = classContext;
        this.context = classContext.getContext();
        this.writer = writer;
        this.names = context.getNames();
        this.includes = includes;
    }

    public ClassGenerationContext getClassContext() {
        return classContext;
    }

    public void setCallSites(List<CallSiteDescriptor> callSites) {
        this.callSites = callSites;
    }

    public void generateMethod(RegularMethodNode methodNode) {
        int[] tries = tries(methodNode);
        if (tries[1] > MANY_TRIES) {
            writer.print("__attribute__((optnone, noinline)) ");
        }
        generateMethodSignature(writer, names, methodNode.getReference(),
                methodNode.getModifiers().contains(ElementModifier.STATIC), true);

        writer.print(" {").indent().println();

        if (tries[0] > 0) {
            writer.println("enum { teavm_tries = " + tries[0] + " };");   // the frame's jump buffers (stack.h)
        }
        localsWriter = writer.fragment();
        CodeGenerationVisitor visitor = generateMethodBody(methodNode);
        generateLocals(methodNode, visitor.getTemporaries(), visitor.getSpilledVariables());

        writer.outdent().println("}");
    }

    // valuescript src/engine/sister-c: a method of more tries than this keeps its values in memory. What clang's setjmp
    // costs is values x tries x calls (stack.h), and inlining and common subexpressions add values; a method that parks a
    // fiber has its try once more for every place it can resume at. MEASURED 2026-12-25 (commons-lang3 3.12.0, clang 20):
    // ToStringStyle's object 1,589,672 bytes in 5.7 s, so 548,349 in 2.7 s; under some eight tries it saved nothing
    private static final int MANY_TRIES = 8;

    /** How deep the method's tries nest (or more: a try's handlers count as inside it), and how many there are. */
    private static int[] tries(RegularMethodNode methodNode) {
        int[] n = new int[2];
        methodNode.getBody().acceptVisitor(new RecursiveVisitor() {
            private int depth;

            @Override
            public void visit(TryCatchStatement statement) {
                n[0] = Math.max(n[0], ++depth);
                n[1]++;
                super.visit(statement);
                --depth;
            }
        });
        return n;
    }

    private CodeGenerationVisitor generateMethodBody(RegularMethodNode methodNode) {
        VolatileDefinitionFinder volatileDefinitions = new VolatileDefinitionFinder();
        volatileDefinitions.findVolatileDefinitions(methodNode.getBody());
        CodeGenerationVisitor visitor = new CodeGenerationVisitor(classContext, writer, includes, callSites,
                volatileDefinitions);
        visitor.setAsync(context.isAsync(methodNode.getReference()));
        visitor.setCallingMethod(methodNode.getReference());
        methodNode.getBody().acceptVisitor(visitor);
        return visitor;
    }

    public static void generateMethodSignature(CodeWriter writer, NameProvider names,
            MethodReference methodRef, boolean isStatic, boolean withNames) {
        writer.printType(methodRef.getReturnType()).print(" ").print(names.forMethod(methodRef)).print("(");

        generateMethodParameters(writer, methodRef.getDescriptor(), isStatic, withNames);

        writer.print(")");
    }

    public static void generateMethodParameters(CodeWriter writer, MethodDescriptor methodRef, boolean isStatic,
            boolean withNames) {
        if (methodRef.parameterCount() == 0 && isStatic) {
            return;
        }

        int start = 0;
        if (!isStatic) {
            writer.print("void*");
            if (withNames) {
                writer.print(" teavm_this_");
            }
        } else {
            writer.printType(methodRef.parameterType(0));
            if (withNames) {
                writer.print(" teavm_local_1");
            }
            start++;
        }

        for (int i = start; i < methodRef.parameterCount(); ++i) {
            writer.print(", ").printType(methodRef.parameterType(i));
            if (withNames) {
                writer.print(" ").print("teavm_local_").print(String.valueOf(i + 1));
            }
        }
    }

    // valuescript src/engine/sister-c: a spill is the copy of a local a catch handler reads after the longjmp, so the
    // variable itself must be volatile (C11 7.13.2.1). 0.14.1 printed "volatile void* teavm_spill_N" -- a pointer TO
    // volatile, the variable not volatile -- so at -O2 an object spill read back stale after the jump. MEASURED
    // 2026-12-05 (the sister's probe): a wait() interrupted inside synchronized (lock) {} exited a null monitor,
    // because the handler's lock came back null; "void* volatile" ran it right.
    private void generateLocals(MethodNode methodNode, int[] temporaryCount, IntContainer spilledVariables) {
        int start = methodNode.getReference().parameterCount() + 1;

        for (int i = 0; i < start; ++i) {
            if (spilledVariables.contains(i)) {
                VariableNode variableNode = methodNode.getVariables().get(i);
                localsWriter.printType(variableNode.getType()).print(" volatile teavm_spill_")
                        .print(String.valueOf(i)).println(";");
            }
        }

        for (int i = start; i < methodNode.getVariables().size(); ++i) {
            VariableNode variableNode = methodNode.getVariables().get(i);
            if (variableNode.getType() == null) {
                continue;
            }
            localsWriter.printType(variableNode.getType()).print(" teavm_local_").print(String.valueOf(i))
                    .println(";");
            if (spilledVariables.contains(i)) {
                localsWriter.printType(variableNode.getType()).print(" volatile teavm_spill_")
                        .print(String.valueOf(i)).println(";");
            }
        }

        for (CVariableType type : CVariableType.values()) {
            for (int i = 0; i < temporaryCount[type.ordinal()]; ++i) {
                localsWriter.print(type.text + " teavm_tmp_" + type.name().toLowerCase() + "_" + i).println(";");
            }
        }
    }
}
