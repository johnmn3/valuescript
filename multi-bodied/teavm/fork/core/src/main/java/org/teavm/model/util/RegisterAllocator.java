/*
 *  Copyright 2014 Alexey Andreev.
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
package org.teavm.model.util;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import org.teavm.common.DisjointSet;
import org.teavm.common.DominatorTree;
import org.teavm.common.Graph;
import org.teavm.common.GraphUtils;
import org.teavm.common.MutableGraphEdge;
import org.teavm.common.MutableGraphNode;
import org.teavm.model.BasicBlock;
import org.teavm.model.Incoming;
import org.teavm.model.Instruction;
import org.teavm.model.InvokeDynamicInstruction;
import org.teavm.model.MethodDescriptor;
import org.teavm.model.MethodReference;
import org.teavm.model.Phi;
import org.teavm.model.ValueType;
import org.teavm.model.Program;
import org.teavm.model.ProgramReader;
import org.teavm.model.TextLocation;
import org.teavm.model.TryCatchBlock;
import org.teavm.model.Variable;
import org.teavm.model.instructions.AssignInstruction;
import org.teavm.model.instructions.CastInstruction;
import org.teavm.model.instructions.GetFieldInstruction;
import org.teavm.model.instructions.InvokeInstruction;
import org.teavm.model.instructions.JumpInstruction;
import org.teavm.model.instructions.NullConstantInstruction;
import org.teavm.model.util.DefinitionExtractor;
import org.teavm.model.util.ProgramUtils;
import org.teavm.model.util.UsageExtractor;

public class RegisterAllocator {
    private VariableCategoryProvider variableCategoryProvider;

    public RegisterAllocator(VariableCategoryProvider variableCategoryProvider) {
        this.variableCategoryProvider = variableCategoryProvider;
    }

    public void allocateRegisters(MethodReference method, Program program, boolean debuggerFriendly) {
        // spike (C0 O1 placement): resolve clearing pairs from the GVN
        // shadow's labels NOW, while Variable objects are still the ones the
        // labels were stamped on. renameVariables below rewires every
        // reference through DisjointSet.pack()'s DENSE class ids, after
        // which position — not object identity — carries a class's meaning;
        // the post-step translates the resolved pairs through classArray.
        Map<Variable, Variable> c0pairs = new HashMap<>();
        Map<Variable, String> c0names = new HashMap<>();
        Set<Variable> c0atFormPairs = new HashSet<>();
        // SSA-ness must be sampled NOW, at entry: this class clears every
        // phi at the end of allocateRegisters, so by the post-step the
        // first run's program is indistinguishable from the second's.
        boolean c0ssaProgram = false;
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            if (!program.basicBlockAt(b).getPhis().isEmpty()) {
                c0ssaProgram = true;
                break;
            }
        }
        resolveClearingPairs(program, method, c0pairs, c0names, c0atFormPairs, c0ssaProgram);
        // spike (C0-leak holder4 — post-call dead-local nulling): pairs
        // synthesized by the first run's post-step, pinned by label
        // "c0postnull@<target index>" on the synthesized assign receiver,
        // resolved here for the phi-free second run.
        Map<Variable, Variable> c0postPairs = new HashMap<>();
        Map<Variable, List<Variable>> c0postBlockers = new HashMap<>();
        resolvePostNullPairs(program, c0postPairs, c0postBlockers);
        var categories = variableCategoryProvider.getCategories(program, method);
        var categoryList = new ArrayList<>(Arrays.asList(categories));
        insertPhiArgumentsCopies(program, categoryList);
        categories = categoryList.toArray();
        InterferenceGraphBuilder interferenceBuilder = new InterferenceGraphBuilder();
        LivenessAnalyzer liveness = new LivenessAnalyzer();
        liveness.analyze(program, method.getDescriptor());
        List<MutableGraphNode> interferenceGraph = interferenceBuilder.build(
                program, method.parameterCount(), liveness);
        DisjointSet congruenceClasses = buildPhiCongruenceClasses(program);
        joinClassNodes(interferenceGraph, congruenceClasses);
        removeRedundantCopies(program, interferenceGraph, congruenceClasses, categories);
        int[] classArray = congruenceClasses.pack(program.variableCount());
        renameVariables(program, classArray);
        int[] colors = new int[program.variableCount()];
        Arrays.fill(colors, -1);
        for (int i = 0; i <= method.parameterCount(); ++i) {
            colors[i] = i;
        }
        renameInterferenceGraph(interferenceGraph, congruenceClasses, classArray);
        GraphColorer colorer = new GraphColorer();

        int maxClass = 0;
        for (int cls : classArray) {
            maxClass = Math.max(maxClass, cls + 1);
        }
        String[] names = getVariableNames(program, debuggerFriendly);
        var newCategories = new Object[categories.length];
        for (int i = 0; i < categories.length; ++i) {
            var cls = classArray[i];
            newCategories[cls] = categories[i];
        }
        categories = newCategories;
        colorer.colorize(MutableGraphNode.toGraph(interferenceGraph), colors, categories, names);

        int maxColor = 0;
        for (int i = 0; i < colors.length; ++i) {
            program.variableAt(i).setRegister(colors[i]);
            maxColor = Math.max(maxColor, colors[i] + 1);
        }

        String[] namesByRegister = new String[maxColor];
        for (int i = 0; i < program.variableCount(); ++i) {
            Variable var = program.variableAt(i);
            if (var.getDebugName() != null && var.getRegister() >= 0) {
                namesByRegister[var.getRegister()] = names[i];
            }
        }
        for (int i = 0; i < program.variableCount(); ++i) {
            Variable var = program.variableAt(i);
            if (var.getRegister() >= 0) {
                var.setDebugName(namesByRegister[var.getRegister()]);
            }
        }

        for (int i = 0; i < program.basicBlockCount(); ++i) {
            program.basicBlockAt(i).getPhis().clear();
        }

        // spike (C0 deliverable 3, O1 — clearing-store placement post-step)
        applyClearingPlacement(program, c0pairs, c0names, classArray, method.getDescriptor(),
                method.getClassName() + "." + method.getName(), c0atFormPairs, c0ssaProgram);

        // spike (C0-leak holder4 — post-call dead-local nulling post-step)
        applyPostCallNulling(program, classArray, c0ssaProgram, c0postPairs, c0postBlockers,
                method.getClassName() + "." + method.getName(), method.getDescriptor(),
                method.parameterCount());
    }

    // spike (C0-leak holder4): resolve second-run pins for synthesized
    // post-call null stores. A pin is valid only if the labelled variable
    // is, in the CURRENT program, the receiver of an assign whose assignee
    // is null-defined (the synthesized pair's shape) and the pinned target
    // index is in range and not the receiver itself.
    private void resolvePostNullPairs(Program program, Map<Variable, Variable> pairs,
            Map<Variable, List<Variable>> blockers) {
        Set<Integer> nullDefined = new HashSet<>();
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            for (Instruction insn : program.basicBlockAt(b)) {
                if (insn instanceof NullConstantInstruction) {
                    nullDefined.add(((NullConstantInstruction) insn).getReceiver().getIndex());
                }
            }
        }
        Set<Integer> synthReceivers = new HashSet<>();
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            for (Instruction insn : program.basicBlockAt(b)) {
                if (insn instanceof AssignInstruction) {
                    AssignInstruction a = (AssignInstruction) insn;
                    if (nullDefined.contains(a.getAssignee().getIndex())) {
                        synthReceivers.add(a.getReceiver().getIndex());
                    }
                }
            }
        }
        for (int i = 0; i < program.variableCount(); ++i) {
            Variable v = program.variableAt(i);
            if (v.getLabel() == null || !v.getLabel().startsWith("c0postnull@")
                    || !synthReceivers.contains(i)) {
                continue;
            }
            try {
                String suffix = v.getLabel().substring("c0postnull@".length());
                String targetPart = suffix;
                String blockerPart = null;
                int colon = suffix.indexOf(':');
                if (colon >= 0) {
                    targetPart = suffix.substring(0, colon);
                    blockerPart = suffix.substring(colon + 1);
                }
                int idx = Integer.parseInt(targetPart);
                if (idx >= 0 && idx < program.variableCount() && idx != i) {
                    pairs.put(v, program.variableAt(idx));
                    if (blockerPart != null && !blockerPart.isEmpty()) {
                        List<Variable> bl = new ArrayList<>();
                        for (String part : blockerPart.split(",")) {
                            int bi = Integer.parseInt(part);
                            if (bi >= 0 && bi < program.variableCount()) {
                                bl.add(program.variableAt(bi));
                            }
                        }
                        if (!bl.isEmpty()) {
                            blockers.put(v, bl);
                        }
                    }
                }
            } catch (NumberFormatException e) {
                // not a pin; ignore
            }
        }
    }

    // pin23: primitive (non-reference) inferred type; arrays and objects are references.
    public static boolean isPrimitiveType(VariableType t) {
        return t == VariableType.INT || t == VariableType.LONG || t == VariableType.FLOAT
                || t == VariableType.DOUBLE;
    }

    // spike (C0-leak holder4): is the variable proved reference-typed by
    // its copy chain? Walk from V's defining assign through assignees
    // until a variable whose single definition declares a type, or a
    // method parameter. Anything unproven is treated as non-reference
    // (a null store to a primitive local would be invalid Wasm).
    private boolean isReferenceChain(int vi, AssignInstruction defAssign, int[] defCount,
            Instruction[] defInsn, MethodDescriptor descriptor, int paramCount) {
        Set<Integer> seen = new HashSet<>();
        Variable cur = defAssign.getAssignee();
        while (cur != null && seen.add(cur.getIndex())) {
            int ci = cur.getIndex();
            if (ci >= 1 && ci <= paramCount) {
                ValueType t = descriptor.parameterType(ci - 1);
                return t instanceof ValueType.Object || t instanceof ValueType.Array;
            }
            if (defCount[ci] != 1 || defInsn[ci] == null) {
                return false;
            }
            Instruction d = defInsn[ci];
            if (d instanceof AssignInstruction) {
                cur = ((AssignInstruction) d).getAssignee();
            } else if (d instanceof InvokeInstruction) {
                ValueType t = ((InvokeInstruction) d).getMethod().getReturnType();
                return t instanceof ValueType.Object || t instanceof ValueType.Array;
            } else if (d instanceof CastInstruction) {
                ValueType t = ((CastInstruction) d).getTargetType();
                return t instanceof ValueType.Object || t instanceof ValueType.Array;
            } else if (d instanceof GetFieldInstruction) {
                ValueType t = ((GetFieldInstruction) d).getFieldType();
                return t instanceof ValueType.Object || t instanceof ValueType.Array;
            } else {
                return false;
            }
        }
        return false;
    }

    // spike (C0-leak holder4 — post-call dead-local nulling): the O1
    // placement pass handles locals Clojure cleared in bytecode. A second
    // retainer shape has no clearing store to place: bytecode OPERAND-STACK
    // transients — copies materialized for one call (e.g. the copy of `s`
    // made for (first s) in clojure.core.protocols$seq_reduce) whose last
    // use precedes a subsequent call in the same block. On the JVM the
    // stack slot dies at the consuming invoke; in decompiled Wasm the copy
    // is a frame local that keeps rooting its value (an early seq node,
    // whose forward chain is the whole realized walk) across the later
    // call. This post-step synthesizes the missing store: immediately
    // after such a variable's last use, a null assign forced onto its
    // register. Shape class (all conditions measured on the final,
    // colored program with THIS class's textbook liveness over the v1
    // CFG — the stock LivenessAnalyzer stays banned):
    //   SSA run: V is reference-typed, defined exactly once in the block
    //   by an AssignInstruction (a copy), every direct use of V is in the
    //   block, V has no phi uses and is not live-out of the block, a call
    //   (Invoke/InvokeDynamic) follows V's last use in the block, and at
    //   the insertion point (immediately after the last-use instruction)
    //   no other variable on V's register is live.
    //   Phi-free run: no synthesis — only the first run's pinned pairs are
    //   re-forced onto their target register, and only when that register
    //   is free immediately after the store's current position.
    private void applyPostCallNulling(Program program, int[] classArray,
            boolean ssaProgram, Map<Variable, Variable> postPairs,
            Map<Variable, List<Variable>> postBlockers, String methodId,
            MethodDescriptor descriptor, int paramCount) {
        boolean debug = Boolean.getBoolean("c0leak.debug") || System.getenv("C0LEAK_DEBUG") != null;
        if (!ssaProgram) {
            // Phi-free (second) run: re-force pinned synthesized stores.
            if (postPairs.isEmpty()) {
                return;
            }
            Set<Integer> nullDefined = new HashSet<>();
            for (int b = 0; b < program.basicBlockCount(); ++b) {
                for (Instruction insn : program.basicBlockAt(b)) {
                    if (insn instanceof NullConstantInstruction) {
                        nullDefined.add(((NullConstantInstruction) insn).getReceiver().getIndex());
                    }
                }
            }
            java.util.BitSet[] liveOuts = computeLiveOuts(program);
            for (Map.Entry<Variable, Variable> e : postPairs.entrySet()) {
                Variable synthF = program.variableAt(classArray[e.getKey().getIndex()]);
                Variable targetF = program.variableAt(classArray[e.getValue().getIndex()]);
                BasicBlock storeBlock = null;
                int storePos = -1;
                List<Instruction> insns = null;
                for (int b = 0; b < program.basicBlockCount() && storeBlock == null; ++b) {
                    List<Instruction> cur = new ArrayList<>();
                    for (Instruction insn : program.basicBlockAt(b)) {
                        cur.add(insn);
                    }
                    for (int p = 0; p < cur.size(); ++p) {
                        if (cur.get(p) instanceof AssignInstruction
                                && ((AssignInstruction) cur.get(p)).getReceiver() == synthF
                                && nullDefined.contains(
                                        ((AssignInstruction) cur.get(p)).getAssignee().getIndex())) {
                            storeBlock = program.basicBlockAt(b);
                            storePos = p;
                            insns = cur;
                            break;
                        }
                    }
                }
                if (storeBlock == null) {
                    if (debug) {
                        System.err.println("[c0leak] postnull skip (store not found) in " + methodId);
                    }
                    continue;
                }
                // register-free check immediately AFTER the store
                java.util.BitSet live = (java.util.BitSet) liveOuts[storeBlock.getIndex()].clone();
                DefinitionExtractor de = new DefinitionExtractor();
                UsageExtractor ue = new UsageExtractor();
                boolean[] regLiveAfter = new boolean[insns.size() + 1];
                // liveBefore[i] semantics via backward walk; we need the
                // set live before instruction storePos+1 == after storePos.
                java.util.BitSet[] liveBefore = new java.util.BitSet[insns.size() + 1];
                liveBefore[insns.size()] = (java.util.BitSet) live.clone();
                for (int i = insns.size() - 1; i >= 0; --i) {
                    Instruction insn = insns.get(i);
                    insn.acceptVisitor(de);
                    for (Variable d : de.getDefinedVariables()) {
                        if (d != null) {
                            live.clear(d.getIndex());
                        }
                    }
                    insn.acceptVisitor(ue);
                    for (Variable u : ue.getUsedVariables()) {
                        if (u != null) {
                            live.set(u.getIndex());
                        }
                    }
                    liveBefore[i] = (java.util.BitSet) live.clone();
                }
                java.util.BitSet after = liveBefore[storePos + 1];
                // The target itself live after the store is a hard veto.
                // A live SHARER the first run stamped as a separated
                // blocker for this pair is recolored onto a fresh register
                // (new maximum — collides with nothing, the banked
                // separation mechanism); any other sharer vetoes.
                Set<Variable> blockerReps = new HashSet<>();
                List<Variable> stamped = postBlockers.get(e.getKey());
                if (stamped != null) {
                    for (Variable bv : stamped) {
                        blockerReps.add(program.variableAt(classArray[bv.getIndex()]));
                    }
                }
                int nextReg = 0;
                for (int i = 0; i < program.variableCount(); ++i) {
                    nextReg = Math.max(nextReg, program.variableAt(i).getRegister() + 1);
                }
                boolean free = true;
                for (int w = after.nextSetBit(0); w >= 0; w = after.nextSetBit(w + 1)) {
                    Variable wv = program.variableAt(w);
                    if (wv == synthF || wv.getRegister() != targetF.getRegister()) {
                        continue;
                    }
                    if (wv == targetF || wv.getIndex() <= paramCount) {
                        free = false;
                        break;
                    }
                    if (blockerReps.contains(wv)) {
                        wv.setRegister(nextReg++);
                        if (debug) {
                            System.err.println("[c0leak] postnull separated blocker $" + wv.getIndex()
                                    + " off register " + targetF.getRegister() + " in " + methodId);
                        }
                        continue;
                    }
                    free = false;
                    break;
                }
                if (!free) {
                    if (debug) {
                        System.err.println("[c0leak] postnull skip (target register live after store) in "
                                + methodId);
                    }
                    continue;
                }
                synthF.setRegister(targetF.getRegister());
                if (debug) {
                    System.err.println("[c0leak] postnull re-forced -> register " + targetF.getRegister()
                            + " in " + methodId + " block " + storeBlock.getIndex());
                }
            }
            return;
        }
        // SSA (first) run: synthesize.
        int varCount = program.variableCount();
        java.util.BitSet[] liveOuts = computeLiveOuts(program);
        List<List<int[]>> uses = new ArrayList<>();
        List<Set<Integer>> phiUseVars = new ArrayList<>();
        for (int i = 0; i < varCount; ++i) {
            uses.add(new ArrayList<>());
            phiUseVars.add(new HashSet<>());
        }
        int[] defCount = new int[varCount];
        int[] defBlock = new int[varCount];
        int[] defPos = new int[varCount];
        Instruction[] defInsn = new Instruction[varCount];
        Arrays.fill(defBlock, -1);
        Arrays.fill(defPos, -1);
        UsageExtractor ue = new UsageExtractor();
        DefinitionExtractor de = new DefinitionExtractor();
        List<List<Instruction>> blockInsns = new ArrayList<>();
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            BasicBlock block = program.basicBlockAt(b);
            List<Instruction> insns = new ArrayList<>();
            for (Instruction insn : block) {
                insns.add(insn);
            }
            blockInsns.add(insns);
            if (block.getExceptionVariable() != null) {
                defCount[block.getExceptionVariable().getIndex()]++;
            }
            for (Phi phi : block.getPhis()) {
                defCount[phi.getReceiver().getIndex()]++;
                for (Incoming inc : phi.getIncomings()) {
                    phiUseVars.get(inc.getValue().getIndex()).add(inc.getSource().getIndex());
                }
            }
            for (int p = 0; p < insns.size(); ++p) {
                Instruction insn = insns.get(p);
                insn.acceptVisitor(ue);
                for (Variable u : ue.getUsedVariables()) {
                    if (u != null) {
                        uses.get(u.getIndex()).add(new int[] {b, p});
                    }
                }
                insn.acceptVisitor(de);
                for (Variable dv : de.getDefinedVariables()) {
                    if (dv != null) {
                        defCount[dv.getIndex()]++;
                        defBlock[dv.getIndex()] = b;
                        defPos[dv.getIndex()] = p;
                        defInsn[dv.getIndex()] = insn;
                    }
                }
            }
        }
        // Decisions are taken on this snapshot; insertions happen after
        // the scan of each block so positions stay valid.
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            BasicBlock block = program.basicBlockAt(b);
            List<Instruction> insns = blockInsns.get(b);
            // per-position live sets for the free-point scan
            java.util.BitSet[] liveBefore = new java.util.BitSet[insns.size() + 1];
            java.util.BitSet live = (java.util.BitSet) liveOuts[b].clone();
            liveBefore[insns.size()] = (java.util.BitSet) live.clone();
            for (int i = insns.size() - 1; i >= 0; --i) {
                Instruction insn = insns.get(i);
                insn.acceptVisitor(de);
                for (Variable d : de.getDefinedVariables()) {
                    if (d != null) {
                        live.clear(d.getIndex());
                    }
                }
                insn.acceptVisitor(ue);
                for (Variable u : ue.getUsedVariables()) {
                    if (u != null) {
                        live.set(u.getIndex());
                    }
                }
                liveBefore[i] = (java.util.BitSet) live.clone();
            }
            boolean hasCallAfter = false;
            boolean[] callAtOrAfter = new boolean[insns.size() + 1];
            for (int p = insns.size() - 1; p >= 0; --p) {
                if (insns.get(p) instanceof InvokeInstruction
                        || insns.get(p) instanceof InvokeDynamicInstruction) {
                    hasCallAfter = true;
                }
                callAtOrAfter[p] = hasCallAfter;
            }
            for (int vi = 0; vi < varCount; ++vi) {
                if (defCount[vi] != 1 || defBlock[vi] != b || !(defInsn[vi] instanceof AssignInstruction)) {
                    continue;
                }
                Variable v = program.variableAt(vi);
                AssignInstruction defAssign = (AssignInstruction) defInsn[vi];
                if (defAssign.getAssignee() == v) {
                    continue;
                }
                // reference-typed only. NOTE: the allocator's categories
                // are backend objects (WasmGC: PreciseValueType, or a plain
                // Object sentinel), NOT model ValueTypes — measured in
                // probe16, where every candidate died on a ValueType
                // instanceof check. Reference-typedness is therefore
                // derived backend-agnostically from V's copy chain: walk
                // assign assignees to a variable whose defining instruction
                // declares its type (invoke result, cast target, field
                // type) or to a method parameter. Unknown -> skip.
                if (!isReferenceChain(vi, defAssign, defCount, defInsn, descriptor, paramCount)) {
                    if (debug) {
                        System.err.println("[c0leak] postnull veto $" + vi
                                + " (not proven reference-typed) in " + methodId + " block " + b);
                    }
                    continue;
                }
                if (!phiUseVars.get(vi).isEmpty() || liveOuts[b].get(vi)) {
                    if (debug) {
                        System.err.println("[c0leak] postnull veto $" + vi + " (phiUse/liveOut) in "
                                + methodId + " block " + b);
                    }
                    continue;
                }
                List<int[]> vUses = uses.get(vi);
                if (vUses.isEmpty()) {
                    continue;
                }
                int lastUse = -1;
                boolean allInBlock = true;
                for (int[] u : vUses) {
                    if (u[0] != b) {
                        allInBlock = false;
                        break;
                    }
                    lastUse = Math.max(lastUse, u[1]);
                }
                if (!allInBlock || lastUse < 0 || lastUse + 1 >= callAtOrAfter.length
                        || !callAtOrAfter[lastUse + 1]) {
                    if (debug) {
                        System.err.println("[c0leak] postnull veto $" + vi + " (uses/call-after lastUse="
                                + lastUse + " allInBlock=" + allInBlock + ") in " + methodId + " block " + b);
                    }
                    continue;
                }
                // free-point scan at insertion point lastUse+1: a live
                // sharer of V's register vetoes — UNLESS it is a
                // single-instruction-defined variable, in which case it is
                // separated onto a fresh register (new maximum, the banked
                // separation mechanism: a fresh color is a valid coloring
                // for any one variable) and stamped into the pin label so
                // the second run can repeat the separation. The common
                // case is the consuming call's own result, colored onto
                // the copy's register because the copy dies at the call
                // (e.g. seq_reduce block 8: the (first s) result shares
                // the s copy's register and is live at the insertion
                // point, before internal_reduce).
                java.util.BitSet at = liveBefore[lastUse + 1];
                List<Variable> blockers = new ArrayList<>();
                boolean free = true;
                for (int w = at.nextSetBit(0); w >= 0; w = at.nextSetBit(w + 1)) {
                    if (program.variableAt(w).getRegister() != v.getRegister()) {
                        continue;
                    }
                    // Parameter OBJECTS (index <= paramCount) are never
                    // recolored: the decompiler and the Wasm generator
                    // build the function's parameter variables from
                    // program variables 0..paramCount and their registers.
                    // A different object merely sharing a parameter
                    // register is safe to recolor — the parameter object
                    // keeps the register.
                    // (Build-n1 evidence: the one method in 3,400 whose
                    // separated blocker was variable $1 — a parameter
                    // representative — was the one method whose generation
                    // failed with variableAt(-1) in the generator's
                    // representative map.)
                    if (w == vi || defCount[w] != 1 || defInsn[w] == null
                            || w <= paramCount) {
                        free = false;
                        break;
                    }
                    blockers.add(program.variableAt(w));
                }
                if (!free) {
                    if (debug) {
                        System.err.println("[c0leak] postnull skip $" + vi + " (register "
                                + v.getRegister() + " live at insertion) in " + methodId + " block " + b);
                    }
                    continue;
                }
                StringBuilder pin = new StringBuilder("c0postnull@" + vi);
                if (!blockers.isEmpty()) {
                    int nextReg = 0;
                    for (int i = 0; i < program.variableCount(); ++i) {
                        nextReg = Math.max(nextReg, program.variableAt(i).getRegister() + 1);
                    }
                    pin.append(':');
                    for (int bi = 0; bi < blockers.size(); ++bi) {
                        Variable bv = blockers.get(bi);
                        if (bi > 0) {
                            pin.append(',');
                        }
                        pin.append(bv.getIndex());
                        bv.setRegister(nextReg++);
                        if (debug) {
                            System.err.println("[c0leak] postnull separated blocker $" + bv.getIndex()
                                    + " off register " + v.getRegister() + " for $" + vi
                                    + " in " + methodId + " block " + b);
                        }
                    }
                }
                Variable nullVar = program.createVariable();
                Variable synth = program.createVariable();
                nullVar.setRegister(v.getRegister());
                synth.setRegister(v.getRegister());
                synth.setLabel(pin.toString());
                // Protect the target copy itself from the second run's
                // removeRedundantCopies: if the copy is merged into its
                // assignee's slot family there, the slot is live after
                // the store on other paths and the re-force correctly
                // vetoes — the pair silently dies (measured on seq_reduce
                // block 6, the $s_6 copy). The c0copy label is the
                // existing skip channel for that pass; GVN, the label's
                // other consumer, does not run between the two allocator
                // runs. Only stamped when the variable carries no label.
                if (v.getLabel() == null) {
                    v.setLabel("c0copy");
                }
                NullConstantInstruction nc = new NullConstantInstruction();
                nc.setReceiver(nullVar);
                nc.setLocation(insns.get(lastUse).getLocation());
                AssignInstruction store = new AssignInstruction();
                store.setReceiver(synth);
                store.setAssignee(nullVar);
                store.setLocation(insns.get(lastUse).getLocation());
                List<Instruction> synthInsns = new ArrayList<>();
                synthInsns.add(nc);
                synthInsns.add(store);
                insns.get(lastUse).insertNextAll(synthInsns);
                if (debug) {
                    System.err.println("[c0leak] postnull synthesized for $" + vi + " ("
                            + v.getDebugName() + ", register " + v.getRegister() + ") after pos "
                            + lastUse + " in " + methodId + " block " + b);
                }
            }
        }
    }

    // spike (C0 O1 placement): resolve clearing pairs for the post-step.
    // Two channels, by run:
    // - SSA (first) run: pairs are RE-DERIVED structurally from the
    //   current program, mirroring the GVN shadow's pairing rule — the
    //   GVN labels are NOT trusted here, because the pass pipeline
    //   between GVN and this run degrades them (GVN's own label
    //   propagation smears "c0clear:" onto value-carrying versions, and
    //   stamped targets get eliminated or merged before this run reads
    //   them; both failure modes were measured in probes of
    //   clojure.core$concat$fn__5577.invoke, where the first run resolved
    //   zero pairs from labels while the structure was intact).
    // - Phi-free (second) run: only the exact pins the first run's
    //   post-step stamped, "c0clear:<name>@<target index>", validated
    //   structurally (candidate is a clearing receiver in the current
    //   program; pinned target still carries "c0cleared").
    private void resolveClearingPairs(Program program, MethodReference method, Map<Variable, Variable> pairs,
            Map<Variable, String> names, Set<Variable> atFormPairs, boolean ssaProgram) {
        Set<Integer> nullDefined = new HashSet<>();
        Set<Integer> clearingReceivers = new HashSet<>();
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            for (Instruction insn : program.basicBlockAt(b)) {
                if (insn instanceof NullConstantInstruction) {
                    nullDefined.add(((NullConstantInstruction) insn).getReceiver().getIndex());
                }
            }
        }
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            for (Instruction insn : program.basicBlockAt(b)) {
                if (insn instanceof AssignInstruction) {
                    AssignInstruction a = (AssignInstruction) insn;
                    if (nullDefined.contains(a.getAssignee().getIndex())) {
                        clearingReceivers.add(a.getReceiver().getIndex());
                    }
                }
            }
        }
        // @-form pins (second run; also accepted in the first run, where
        // they cannot occur in practice).
        for (int i = 0; i < program.variableCount(); ++i) {
            Variable v = program.variableAt(i);
            if (v.getLabel() == null || !v.getLabel().startsWith("c0clear:")
                    || !clearingReceivers.contains(i)) {
                continue;
            }
            String suffix = v.getLabel().substring("c0clear:".length());
            int at = suffix.lastIndexOf('@');
            if (at <= 0) {
                continue;
            }
            String name = suffix.substring(0, at);
            try {
                int idx = Integer.parseInt(suffix.substring(at + 1));
                if (idx >= 0 && idx < program.variableCount()) {
                    Variable cand = program.variableAt(idx);
                    if ("c0cleared".equals(cand.getLabel()) && cand != v) {
                        pairs.put(v, cand);
                        names.put(v, name);
                        atFormPairs.add(v);
                    }
                }
            } catch (NumberFormatException e) {
                // not a pin; ignore
            }
        }
        if (!ssaProgram) {
            return;
        }
        // Structural derivation (SSA run): same rule as the GVN shadow's
        // computeClearingStamps pairing half, on the current program.
        TypeInferer types = null;
        int varCount = program.variableCount();
        List<List<int[]>> uses = new ArrayList<>();
        List<List<int[]>> phiUses = new ArrayList<>();
        for (int i = 0; i < varCount; ++i) {
            uses.add(new ArrayList<>());
            phiUses.add(new ArrayList<>());
        }
        UsageExtractor extractor = new UsageExtractor();
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            BasicBlock block = program.basicBlockAt(b);
            int pos = 0;
            for (Instruction insn : block) {
                insn.acceptVisitor(extractor);
                for (Variable u : extractor.getUsedVariables()) {
                    if (u != null) {
                        uses.get(u.getIndex()).add(new int[] {b, pos});
                    }
                }
                pos++;
            }
            for (Phi phi : block.getPhis()) {
                for (Incoming inc : phi.getIncomings()) {
                    phiUses.get(inc.getValue().getIndex()).add(new int[] {inc.getSource().getIndex(), 0});
                }
            }
        }
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            BasicBlock block = program.basicBlockAt(b);
            List<Instruction> insns = new ArrayList<>();
            for (Instruction insn : block) {
                insns.add(insn);
            }
            for (int i = 0; i < insns.size(); ++i) {
                if (!(insns.get(i) instanceof NullConstantInstruction)) {
                    continue;
                }
                Variable n = ((NullConstantInstruction) insns.get(i)).getReceiver();
                int assignPos = -1;
                Variable v = null;
                for (int j = i + 1; j < insns.size(); ++j) {
                    if (insns.get(j) instanceof AssignInstruction) {
                        AssignInstruction a = (AssignInstruction) insns.get(j);
                        if (a.getAssignee().getIndex() == n.getIndex()) {
                            assignPos = j;
                            v = a.getReceiver();
                            break;
                        }
                    }
                }
                if (v == null || pairs.containsKey(v)) {
                    continue;
                }
                if (!uses.get(v.getIndex()).isEmpty() || !phiUses.get(v.getIndex()).isEmpty()) {
                    continue;
                }
                Variable orig = null;
                Variable copyRecv = null;
                for (int k = i - 1; k >= 0; --k) {
                    if (!(insns.get(k) instanceof AssignInstruction)) {
                        continue;
                    }
                    AssignInstruction a = (AssignInstruction) insns.get(k);
                    if (nullDefined.contains(a.getAssignee().getIndex())) {
                        continue;
                    }
                    if (a.getReceiver().getIndex() == v.getIndex()) {
                        continue;
                    }
                    int cr = a.getReceiver().getIndex();
                    boolean usedAfter = !phiUses.get(cr).isEmpty();
                    if (!usedAfter) {
                        for (int[] u : uses.get(cr)) {
                            if (u[0] != b || u[1] > assignPos) {
                                usedAfter = true;
                                break;
                            }
                        }
                    }
                    if (!usedAfter) {
                        continue;
                    }
                    orig = a.getAssignee();
                    copyRecv = a.getReceiver();
                    break;
                }
                if (orig == null || orig.getDebugName() == null || orig.getIndex() == v.getIndex()) {
                    continue;
                }
                // pin23: same guard as GlobalValueNumbering.computeClearingStamps. The store must clear the
                // local the copy read: same debug name when the store has one, else strict adjacency
                // (copy; nullconst; assign). eve's JvmSlabCtx._sio_read_i32 clears `this` (astore_0) right
                // after `lload u; ldc2_w`; pairing it with the long `u` forced the null into u's i64 wasm
                // local ("local.set expected i64, found ref.null", invalid module).
                boolean adjacent = insns.get(i - 1) instanceof AssignInstruction
                        && ((AssignInstruction) insns.get(i - 1)).getReceiver() == copyRecv;
                if (v.getDebugName() != null ? !v.getDebugName().equals(orig.getDebugName()) : !adjacent) {
                    continue;
                }
                // pin23: Clojure clears reference locals only; a primitive original can never be the target
                // (eve.map.EveHashMap.seq: `lload_3 root_off; aconst_null; astore_0` is adjacent, store unnamed).
                // Forcing the null onto a primitive register is invalid in any typed-local backend.
                if (types == null) {
                    types = new TypeInferer();
                    types.inferTypes(program, method);
                }
                if (isPrimitiveType(types.typeOf(orig.getIndex()))) {
                    continue;
                }
                pairs.put(v, orig);
                names.put(v, orig.getDebugName());
            }
        }
    }

    // spike (C0 deliverable 3, O1 — clearing-store placement): the GVN
    // shadow pairs each locals-clearing version @v (a null store Clojure
    // emits after a local's last use, kept as an effect by the GVN / UVE
    // shadows) with the variable @X it clears. As SSA versions, @v and @X
    // interfere (the store precedes @X's last use), so coloring puts them in
    // different registers and the store lands on a fresh local, leaving
    // @X's local holding the value for the whole frame — the leak.
    // The pairs were resolved from labels at allocateRegisters entry (see
    // resolveClearingPairs); renameVariables has since rewired references
    // through classArray's dense class ids, so the final representatives
    // are program.variableAt(classArray[old index]). For each pair: move
    // @v's null store within its block to just after the last use of @X's
    // representative (or of any copy in its copy chain), then force @v's
    // representative onto @X's register, so decompilation emits the store
    // onto @X's own local. A pair is skipped when a direct use of @X's
    // representative sits in a block reachable from the clearing block or
    // in one of its exception handlers — such a use can execute after the
    // store and would read the nulled local. Labels are re-stamped onto the FINAL representatives (and
    // stale ones cleaned) so a second allocateRegisters run — the WasmGC
    // generator runs one right before decompiling — re-resolves, re-moves
    // (already placed: a no-op) and re-forces the same pairs.
    // Textbook SSA-aware liveness (live-out per block) over the v1 CFG
    // (which carries try->handler edges): phi incomings count as uses in
    // their source blocks, phi receivers and exception variables as
    // definitions in theirs. Correct for both the SSA first-run program
    // and the phi-free second-run program — unlike the stock
    // LivenessAnalyzer (see the note in applyClearingPlacement).
    private java.util.BitSet[] computeLiveOuts(Program program) {
        int n = program.basicBlockCount();
        List<Set<Integer>> use = new ArrayList<>();
        List<Set<Integer>> def = new ArrayList<>();
        List<Set<Integer>> phiRecv = new ArrayList<>();
        List<Map<Integer, Set<Integer>>> phiIn = new ArrayList<>();
        UsageExtractor ue = new UsageExtractor();
        DefinitionExtractor de = new DefinitionExtractor();
        Graph cfg = ProgramUtils.buildControlFlowGraph(program);
        for (int b = 0; b < n; ++b) {
            BasicBlock block = program.basicBlockAt(b);
            Set<Integer> u = new HashSet<>();
            Set<Integer> d = new HashSet<>();
            if (block.getExceptionVariable() != null) {
                d.add(block.getExceptionVariable().getIndex());
            }
            for (Phi phi : block.getPhis()) {
                d.add(phi.getReceiver().getIndex());
            }
            for (Instruction insn : block) {
                insn.acceptVisitor(ue);
                insn.acceptVisitor(de);
                for (Variable uv : ue.getUsedVariables()) {
                    if (uv != null && !d.contains(uv.getIndex())) {
                        u.add(uv.getIndex());
                    }
                }
                for (Variable dv : de.getDefinedVariables()) {
                    if (dv != null) {
                        d.add(dv.getIndex());
                    }
                }
            }
            use.add(u);
            def.add(d);
            Set<Integer> pr = new HashSet<>();
            Map<Integer, Set<Integer>> pim = new HashMap<>();
            for (Phi phi : block.getPhis()) {
                pr.add(phi.getReceiver().getIndex());
                for (Incoming inc : phi.getIncomings()) {
                    pim.computeIfAbsent(inc.getSource().getIndex(), k -> new HashSet<>())
                            .add(inc.getValue().getIndex());
                }
            }
            phiRecv.add(pr);
            phiIn.add(pim);
        }
        java.util.BitSet[] liveIn = new java.util.BitSet[n];
        java.util.BitSet[] liveOut = new java.util.BitSet[n];
        for (int b = 0; b < n; ++b) {
            liveIn[b] = new java.util.BitSet();
            liveOut[b] = new java.util.BitSet();
        }
        boolean changed = true;
        while (changed) {
            changed = false;
            for (int b = n - 1; b >= 0; --b) {
                java.util.BitSet out = new java.util.BitSet();
                for (int s : cfg.outgoingEdges(b)) {
                    java.util.BitSet inS = (java.util.BitSet) liveIn[s].clone();
                    for (int r : phiRecv.get(s)) {
                        inS.clear(r);
                    }
                    Set<Integer> inc = phiIn.get(s).get(b);
                    if (inc != null) {
                        for (int vi : inc) {
                            inS.set(vi);
                        }
                    }
                    out.or(inS);
                }
                java.util.BitSet in = (java.util.BitSet) out.clone();
                for (int dv : def.get(b)) {
                    in.clear(dv);
                }
                for (int uv : use.get(b)) {
                    in.set(uv);
                }
                if (!out.equals(liveOut[b]) || !in.equals(liveIn[b])) {
                    liveOut[b] = out;
                    liveIn[b] = in;
                    changed = true;
                }
            }
        }
        return liveOut;
    }

    // For every position p in [0, block size], whether some variable on
    // register xReg is live immediately BEFORE the instruction at p
    // (position size = the block's live-out). Computed by one backward
    // walk from the block's live-out set over the final program.
    private boolean[] registerLiveBefore(Program program, BasicBlock block,
            java.util.BitSet liveOutOfBlock, int xReg) {
        List<Instruction> insns = new ArrayList<>();
        for (Instruction insn : block) {
            insns.add(insn);
        }
        boolean[] regLive = new boolean[insns.size() + 1];
        java.util.BitSet live = (java.util.BitSet) liveOutOfBlock.clone();
        for (int w = live.nextSetBit(0); w >= 0; w = live.nextSetBit(w + 1)) {
            if (program.variableAt(w).getRegister() == xReg) {
                regLive[insns.size()] = true;
                break;
            }
        }
        DefinitionExtractor defExtractor = new DefinitionExtractor();
        UsageExtractor ue = new UsageExtractor();
        for (int i = insns.size() - 1; i >= 0; --i) {
            Instruction insn = insns.get(i);
            insn.acceptVisitor(defExtractor);
            for (Variable d : defExtractor.getDefinedVariables()) {
                if (d != null) {
                    live.clear(d.getIndex());
                }
            }
            insn.acceptVisitor(ue);
            for (Variable u : ue.getUsedVariables()) {
                if (u != null) {
                    live.set(u.getIndex());
                }
            }
            for (int w = live.nextSetBit(0); w >= 0; w = live.nextSetBit(w + 1)) {
                if (program.variableAt(w).getRegister() == xReg) {
                    regLive[i] = true;
                    break;
                }
            }
        }
        return regLive;
    }

    private void applyClearingPlacement(Program program, Map<Variable, Variable> pairs,
            Map<Variable, String> names, int[] classArray, MethodDescriptor descriptor, String methodId,
            Set<Variable> atFormPairs, boolean ssaProgram) {
        if (pairs.isEmpty()) {
            return;
        }
        // ssaProgram is captured at allocateRegisters ENTRY (see there):
        // the first run sees the SSA program (phis present in any method
        // with merges); the generator's second run sees the program after
        // the first run cleared every phi — slot-like, multiply-defined
        // variables, where the SSA placement protocol (anchor chain, move,
        // first-assign-with-this-receiver) is invalid. Phi-free programs
        // get the conservative protocol in applyClearingPlacement: only
        // pairs the first run actually placed (@-form labels), no move,
        // re-force only when the target register is free immediately
        // after the store's current position. A method with no merges is
        // phi-free in both runs, so its pairs are never placed — an
        // accepted scope limit (fallback = predecessor behavior); the
        // measured leak lives in phi-carrying methods (reduce & friends).
        boolean debug = Boolean.getBoolean("c0leak.debug") || System.getenv("C0LEAK_DEBUG") != null;
        // Liveness of the final program, for the register-clobber veto in
        // the pair loop: forcing @v onto @X's register writes null into a
        // local that coloring SHARES with every variable that does not
        // interfere with @X. A sharer whose live range ended before @X's
        // last use is harmless, but a sharer defined between that use and
        // the store (or live into the block from a phi) is live at the
        // store point and would be clobbered — the second placement build
        // crashed at startup exactly this way (a null String read in
        // clojure.core$load). Veto any pair whose insertion point has a
        // live variable on the target register.
        // The liveness is computed by THIS class's own dataflow
        // (computeLiveOuts), NOT by org.teavm.model.util.LivenessAnalyzer:
        // the stock analyzer is SSA-shaped and MISREPORTS the phi-free
        // second-run program — measured on
        // clojure.core$concat$fn__5577.invoke block 9, where it reports
        // liveOut={} while the chunk_cons result is provably live into
        // the exit block (hand dataflow: {21}); that empty set is what
        // let a store land after chunk_cons and null the return value.
        java.util.BitSet[] c0liveOuts = computeLiveOuts(program);
        List<List<int[]>> uses = new ArrayList<>();
        for (int i = 0; i < program.variableCount(); ++i) {
            uses.add(new ArrayList<>());
        }
        Map<Integer, Integer> assignSource = new HashMap<>();
        Map<Integer, Instruction> nullDefs = new HashMap<>();
        int[] defCount = new int[program.variableCount()];
        UsageExtractor extractor = new UsageExtractor();
        DefinitionExtractor c0defExtractor = new DefinitionExtractor();
        for (int b = 0; b < program.basicBlockCount(); ++b) {
            BasicBlock block = program.basicBlockAt(b);
            if (block.getExceptionVariable() != null) {
                defCount[block.getExceptionVariable().getIndex()]++;
            }
            for (Phi phi : block.getPhis()) {
                defCount[phi.getReceiver().getIndex()]++;
            }
            int pos = 0;
            for (Instruction insn : block) {
                insn.acceptVisitor(extractor);
                for (Variable u : extractor.getUsedVariables()) {
                    if (u != null) {
                        uses.get(u.getIndex()).add(new int[] {b, pos});
                    }
                }
                insn.acceptVisitor(c0defExtractor);
                for (Variable dv : c0defExtractor.getDefinedVariables()) {
                    if (dv != null) {
                        defCount[dv.getIndex()]++;
                    }
                }
                if (insn instanceof AssignInstruction) {
                    AssignInstruction a = (AssignInstruction) insn;
                    assignSource.put(a.getReceiver().getIndex(), a.getAssignee().getIndex());
                } else if (insn instanceof NullConstantInstruction) {
                    nullDefs.put(((NullConstantInstruction) insn).getReceiver().getIndex(), insn);
                }
                pos++;
            }
        }
        // NOTE: buildControlFlowGraph (v1), whose node indexes ARE block
        // indexes (and which carries try->handler edges). The v2 builder
        // makes TWO nodes per block (dominator-graph shape) — walking it
        // with block indexes, as an earlier version of this post-step
        // did, computes reachability over the wrong graph.
        Graph cfg = ProgramUtils.buildControlFlowGraph(program);
        Map<Integer, Set<Integer>> reachableCache = new HashMap<>();
        for (Map.Entry<Variable, Variable> e : pairs.entrySet()) {
            Variable v = e.getKey();
            Variable x = e.getValue();
            String name = names.get(v);
            Variable vF = program.variableAt(classArray[v.getIndex()]);
            Variable xF = program.variableAt(classArray[x.getIndex()]);
            // locate the clearing assign: receiver == vF AND assignee
            // null-defined. The assignee condition is load-bearing in the
            // phi-free (second) run, where vF is multiply defined and the
            // first receiver match need not be the clearing assign.
            BasicBlock clearBlock = null;
            AssignInstruction clearAssign = null;
            for (int b = 0; b < program.basicBlockCount() && clearAssign == null; ++b) {
                for (Instruction insn : program.basicBlockAt(b)) {
                    if (insn instanceof AssignInstruction
                            && ((AssignInstruction) insn).getReceiver() == vF
                            && nullDefs.containsKey(((AssignInstruction) insn).getAssignee().getIndex())) {
                        clearAssign = (AssignInstruction) insn;
                        clearBlock = program.basicBlockAt(b);
                        break;
                    }
                }
            }
            if (!ssaProgram && !atFormPairs.contains(v)) {
                // Phi-free (second) run: only pairs the first run placed
                // (exact @-form pins) are reconsidered; the placement
                // analysis below then runs on this run's program exactly
                // as in the first run.
                if (debug) {
                    System.err.println("[c0leak] skip c0clear:" + name
                            + " (second run: not placed by first run) in " + methodId);
                }
                continue;
            }
            if (clearAssign == null) {
                if (debug) {
                    System.err.println("[c0leak] skip " + name + " (clearing assign not found post-rename) in " + methodId);
                }
                continue;
            }
            int cb = clearBlock.getIndex();
            int xIdx = xF.getIndex();
            // Safety is REACHABILITY, not dominance: a use of the target in
            // any block the clearing block can reach (a merge block after a
            // branch, or a loop head via a back-edge) executes after the
            // store on some path and would read the nulled local. The first
            // placement build proved this the hard way — it compiled green
            // and crashed at startup in clojure.core$load with a null String
            // local under a dominance-only check.
            Set<Integer> reachable = reachableCache.get(cb);
            if (reachable == null) {
                reachable = new HashSet<>();
                ArrayDeque<Integer> work = new ArrayDeque<>();
                work.add(cb);
                while (!work.isEmpty()) {
                    int n = work.poll();
                    for (int succ : cfg.outgoingEdges(n)) {
                        if (reachable.add(succ)) {
                            work.add(succ);
                        }
                    }
                }
                reachableCache.put(cb, reachable);
            }
            boolean safe = true;
            for (int[] u : uses.get(xIdx)) {
                if (u[0] != cb && reachable.contains(u[0])) {
                    safe = false;
                    break;
                }
            }
            if (safe) {
                // Exception handlers: a handler of the clearing block, or of
                // any block reachable from it, can run after the store (the
                // CFG may or may not carry exception edges, so check the
                // try/handler structure directly).
                for (int b2 = 0; b2 < program.basicBlockCount() && safe; ++b2) {
                    if (b2 != cb && !reachable.contains(b2)) {
                        continue;
                    }
                    for (TryCatchBlock tc : program.basicBlockAt(b2).getTryCatchBlocks()) {
                        int hb = tc.getHandler().getIndex();
                        for (int[] u : uses.get(xIdx)) {
                            if (u[0] == hb) {
                                safe = false;
                                break;
                            }
                        }
                        if (!safe) {
                            break;
                        }
                    }
                }
            }
            if (!safe) {
                if (debug) {
                    System.err.println("[c0leak] skip c0clear:" + name + " (reachable/handler use) in " + methodId);
                }
                continue;
            }
            // copy chain of the target, on final representatives: every
            // variable whose assign-source chain reaches xF. Structural
            // (not label-based): over-inclusion only moves the store later
            // within the block, which is always safe.
            Set<Integer> chain = new HashSet<>();
            chain.add(xIdx);
            for (int i = 0; i < program.variableCount(); ++i) {
                if (defCount[i] != 1) {
                    continue;
                }
                Set<Integer> seen = new HashSet<>();
                int cur = i;
                boolean reliable = true;
                while (assignSource.containsKey(cur) && seen.add(cur)) {
                    cur = assignSource.get(cur);
                    if (cur == xIdx) {
                        break;
                    }
                    if (defCount[cur] != 1) {
                        reliable = false;
                        break;
                    }
                }
                if (reliable && cur == xIdx) {
                    chain.add(i);
                }
            }
            // move the store to just after the last in-block use of the chain
            List<Instruction> insns = new ArrayList<>();
            for (Instruction insn : clearBlock) {
                insns.add(insn);
            }
            Instruction nullDef = nullDefs.get(clearAssign.getAssignee().getIndex());
            boolean nullDefInBlock = nullDef != null && insns.contains(nullDef)
                    && uses.get(clearAssign.getAssignee().getIndex()).size() == 1;
            Instruction anchor = null;
            boolean beforeAnchor = false;
            for (int q = insns.size() - 1; q >= 0; --q) {
                Instruction insn = insns.get(q);
                if (insn == clearAssign || insn == nullDef) {
                    continue;
                }
                insn.acceptVisitor(extractor);
                boolean usesChain = false;
                for (Variable u : extractor.getUsedVariables()) {
                    if (u != null && chain.contains(u.getIndex())) {
                        usesChain = true;
                        break;
                    }
                }
                if (usesChain) {
                    anchor = insn;
                    beforeAnchor = q == insns.size() - 1;
                    break;
                }
            }
            // Register-clobber check: forcing @v onto @X's register writes
            // null into a local coloring SHARES with non-interfering
            // variables. The store may only sit where no variable on that
            // register is live — a sharer live across the store point (a
            // temp defined after @X's last use and read later, a phi result
            // flowing out, or @X itself via a use form the anchor scan
            // cannot see: phi edge, exception variable) would be clobbered.
            // The second placement build crashed at startup exactly this
            // way (null String read in clojure.core$load). So: walk the
            // block backwards from live-out, and place the store at the
            // FIRST position at/after the anchor (the anchor itself counts
            // when it reads only copies, not @X directly) whose live set
            // has no HARD blocker on the target register.
            // One blocker class is not hard: @X's own CHAIN COPIES that
            // coloring merged onto @X's register. Their value IS @X's
            // value, carried forward exactly as the bytecode's operand
            // stack carries it past the clearing store; separating them
            // onto a fresh register (new maximum — collides with nothing)
            // restores the bytecode shape and frees the target register
            // from that point on. This is the common case, not an edge:
            // in clojure.core$reduce's else branch the coll copy shares
            // coll's register and is live through the whole block, so no
            // register-free point exists there at all without separation.
            Instruction insertBefore = null;
            {
                int xReg = xF.getRegister();
                java.util.BitSet[] liveBefore = new java.util.BitSet[insns.size() + 1];
                java.util.BitSet live = (java.util.BitSet) c0liveOuts[cb].clone();
                liveBefore[insns.size()] = (java.util.BitSet) live.clone();
                DefinitionExtractor defExtractor = new DefinitionExtractor();
                for (int i = insns.size() - 1; i >= 0; --i) {
                    Instruction insn = insns.get(i);
                    insn.acceptVisitor(defExtractor);
                    for (Variable d : defExtractor.getDefinedVariables()) {
                        if (d != null) {
                            live.clear(d.getIndex());
                        }
                    }
                    insn.acceptVisitor(extractor);
                    for (Variable u : extractor.getUsedVariables()) {
                        if (u != null) {
                            live.set(u.getIndex());
                        }
                    }
                    liveBefore[i] = (java.util.BitSet) live.clone();
                }
                int pMin;
                if (anchor != null) {
                    int anchorIdx = insns.indexOf(anchor);
                    anchor.acceptVisitor(extractor);
                    boolean anchorUsesTarget = false;
                    for (Variable u : extractor.getUsedVariables()) {
                        if (u != null && u.getIndex() == xIdx) {
                            anchorUsesTarget = true;
                            break;
                        }
                    }
                    pMin = anchorUsesTarget ? anchorIdx + 1 : anchorIdx;
                } else {
                    pMin = 0;
                }
                int nextReg = 0;
                for (int i = 0; i < program.variableCount(); ++i) {
                    nextReg = Math.max(nextReg, program.variableAt(i).getRegister() + 1);
                }
                for (int p = pMin; p < insns.size() && insertBefore == null; ++p) {
                    Instruction cand = insns.get(p);
                    if (cand == clearAssign || cand == nullDef) {
                        continue;
                    }
                    java.util.BitSet at = liveBefore[p];
                    List<Variable> blockers = new ArrayList<>();
                    boolean hardBlock = false;
                    for (int w = at.nextSetBit(0); w >= 0; w = at.nextSetBit(w + 1)) {
                        Variable wv = program.variableAt(w);
                        if (wv.getRegister() != xReg || wv == vF) {
                            continue;
                        }
                        if (wv == xF || !chain.contains(w)) {
                            hardBlock = true;
                            break;
                        }
                        blockers.add(wv);
                    }
                    if (hardBlock) {
                        continue;
                    }
                    for (Variable wv : blockers) {
                        wv.setRegister(nextReg++);
                        if (debug) {
                            System.err.println("[c0leak] separated chain copy $" + wv.getIndex()
                                    + " off register " + xReg + " for c0clear:" + name
                                    + " in " + methodId);
                        }
                    }
                    insertBefore = cand;
                }
                if (insertBefore == null) {
                    if (debug) {
                        System.err.println("[c0leak] skip c0clear:" + name
                                + " (no register-free point in clearing block) in " + methodId);
                    }
                    continue;
                }
            }
            {
                List<Instruction> moving = new ArrayList<>();
                if (nullDefInBlock) {
                    moving.add(nullDef);
                }
                moving.add(clearAssign);
                for (Instruction m : moving) {
                    m.delete();
                }
                insertBefore.insertPreviousAll(moving);
            }
            vF.setRegister(xF.getRegister());
            // re-stamp labels onto the final representatives; clean stale
            // labels of the same pair-name from other representatives (phi
            // copies of the target carry its value: they join the copy chain)
            for (int i = 0; i < program.variableCount(); ++i) {
                Variable w = program.variableAt(i);
                if (w == vF || w == xF) {
                    continue;
                }
                if (("c0clear:" + name).equals(w.getLabel())
                        || (w.getLabel() != null && w.getLabel().startsWith("c0clear:" + name + "@"))) {
                    w.setLabel(null);
                } else if ("c0cleared".equals(w.getLabel()) && name.equals(w.getDebugName())) {
                    w.setLabel("c0copy");
                }
            }
            vF.setLabel("c0clear:" + name + "@" + xF.getIndex());
            xF.setLabel("c0cleared");
            if (debug) {
                System.err.println("[c0leak] placed c0clear:" + name + " -> register " + xF.getRegister() + " in " + methodId
                        + " in block " + cb + " anchor=" + (anchor != null
                                ? anchor.getClass().getSimpleName() : "none"));
            }
        }
        // copies keep their chain protection across runs: re-stamp "c0copy"
        // onto the final representatives of the copies resolved at entry
        for (int i = 0; i < program.variableCount(); ++i) {
            Variable orig = program.variableAt(i);
            if ("c0copy".equals(orig.getLabel())) {
                Variable rep = program.variableAt(classArray[i]);
                if (rep.getLabel() == null) {
                    rep.setLabel("c0copy");
                }
            }
        }
    }

    private String[] getVariableNames(ProgramReader program, boolean debuggerFriendly) {
        String[] names = new String[program.variableCount()];
        for (int i = 0; i < names.length; ++i) {
            names[i] = program.variableAt(i).getDebugName();
            if (debuggerFriendly && names[i] == null) {
                names[i] = "";
            }
        }
        return names;
    }

    private static void joinClassNodes(List<MutableGraphNode> graph, DisjointSet classes) {
        int sz = graph.size();
        for (int i = 0; i < sz; ++i) {
            int cls = classes.find(i);
            while (cls >= graph.size()) {
                graph.add(new MutableGraphNode(graph.size()));
            }
            if (cls != i) {
                for (MutableGraphEdge edge : graph.get(i).getEdges().toArray(new MutableGraphEdge[0])) {
                    if (edge.getFirst() == graph.get(i)) {
                        edge.setFirst(graph.get(cls));
                    }
                    if (edge.getSecond() == graph.get(i)) {
                        edge.setSecond(graph.get(cls));
                    }
                }
                graph.set(i, graph.get(cls));
            }
        }
    }

    private void insertPhiArgumentsCopies(Program program, List<Object> categories) {
        List<List<Incoming>> catchIncomingsByVariable = new ArrayList<>(
                Collections.nCopies(program.variableCount(), null));

        int sz = program.basicBlockCount();
        for (int i = 0; i < sz; ++i) {
            BasicBlock block = program.basicBlockAt(i);
            Map<BasicBlock, BasicBlock> blockMap = new HashMap<>();
            List<Incoming> incomingsToRepeat = new ArrayList<>();
            for (Phi phi : block.getPhis()) {
                for (Incoming incoming : phi.getIncomings()) {
                    boolean fromTry = incoming.getSource().getTryCatchBlocks().stream()
                            .anyMatch(tryCatch -> tryCatch.getHandler() == incoming.getPhi().getBasicBlock());
                    if (fromTry) {
                        int valueIndex = incoming.getValue().getIndex();
                        List<Incoming> catchIncomings = catchIncomingsByVariable.get(valueIndex);
                        if (catchIncomings == null) {
                            catchIncomings = new ArrayList<>(1);
                            catchIncomingsByVariable.set(valueIndex, catchIncomings);
                        }
                        catchIncomings.add(incoming);
                    } else {
                        insertCopy(incoming, blockMap, categories);
                        incomingsToRepeat.add(incoming);
                    }
                }
            }

            for (Incoming incoming : incomingsToRepeat) {
                insertCopy(incoming, blockMap, categories);
            }
        }

        DefinitionExtractor definitionExtractor = new DefinitionExtractor();
        List<Instruction> nextInstructions = new ArrayList<>();
        for (BasicBlock block : program.getBasicBlocks()) {
            for (Phi phi : block.getPhis()) {
                addExceptionHandlingCopies(catchIncomingsByVariable, phi.getReceiver(), block,
                        program, block.getFirstInstruction().getLocation(), nextInstructions, categories);
            }

            if (!nextInstructions.isEmpty()) {
                block.addFirstAll(nextInstructions);
                nextInstructions.clear();
            }

            for (Instruction instruction : block) {
                instruction.acceptVisitor(definitionExtractor);
                Variable[] definedVariables = definitionExtractor.getDefinedVariables();
                for (Variable definedVariable : definedVariables) {
                    addExceptionHandlingCopies(catchIncomingsByVariable, definedVariable, block,
                            program, instruction.getLocation(), nextInstructions, categories);
                }

                if (!nextInstructions.isEmpty()) {
                    instruction.insertNextAll(nextInstructions);
                    nextInstructions.clear();
                }
            }
        }

        for (List<Incoming> remainingIncomings : catchIncomingsByVariable) {
            if (remainingIncomings == null) {
                continue;
            }
            for (Incoming incoming : remainingIncomings) {
                BasicBlock block = incoming.getSource();

                Variable copy = program.createVariable();
                categories.add(categories.get(incoming.getPhi().getReceiver().getIndex()));
                copy.setLabel(incoming.getPhi().getReceiver().getLabel());
                copy.setDebugName(incoming.getPhi().getReceiver().getDebugName());

                AssignInstruction copyInstruction = new AssignInstruction();
                copyInstruction.setReceiver(copy);
                copyInstruction.setAssignee(incoming.getValue());
                copyInstruction.setLocation(block.getFirstInstruction().getLocation());
                incoming.setValue(copy);

                block.addFirst(copyInstruction);
            }
        }
    }

    private void addExceptionHandlingCopies(List<List<Incoming>> catchIncomingsByVariable, Variable definedVariable,
            BasicBlock block, Program program, TextLocation location, List<Instruction> nextInstructions,
            List<Object> categories) {
        if (definedVariable.getIndex() >= catchIncomingsByVariable.size()) {
            return;
        }
        List<Incoming> catchIncomings = catchIncomingsByVariable.get(definedVariable.getIndex());
        if (catchIncomings == null) {
            return;
        }

        for (Iterator<Incoming> iter = catchIncomings.iterator(); iter.hasNext();) {
            Incoming incoming = iter.next();
            if (incoming.getSource() == block) {
                Variable copy = program.createVariable();
                copy.setLabel(incoming.getPhi().getReceiver().getLabel());
                copy.setDebugName(incoming.getPhi().getReceiver().getDebugName());
                categories.add(categories.get(incoming.getPhi().getReceiver().getIndex()));

                AssignInstruction copyInstruction = new AssignInstruction();
                copyInstruction.setReceiver(copy);
                copyInstruction.setAssignee(incoming.getValue());
                copyInstruction.setLocation(location);

                incoming.setValue(copy);
                nextInstructions.add(copyInstruction);

                iter.remove();
            }
        }
    }

    private void insertCopy(Incoming incoming, Map<BasicBlock, BasicBlock> blockMap, List<Object> categories) {
        Phi phi = incoming.getPhi();
        Program program = phi.getBasicBlock().getProgram();
        AssignInstruction copyInstruction = new AssignInstruction();
        Variable firstCopy = program.createVariable();
        categories.add(categories.get(phi.getReceiver().getIndex()));
        firstCopy.setLabel(phi.getReceiver().getLabel());
        firstCopy.setDebugName(phi.getReceiver().getDebugName());
        copyInstruction.setReceiver(firstCopy);
        copyInstruction.setAssignee(incoming.getValue());
        BasicBlock source = blockMap.get(incoming.getSource());
        if (source == null) {
            source = incoming.getSource();
        } else {
            incoming.setSource(source);
        }
        if (!(incoming.getSource().getLastInstruction() instanceof JumpInstruction)) {
            BasicBlock copyBlock = program.createBasicBlock();
            JumpInstruction jumpInstruction = new JumpInstruction();
            jumpInstruction.setLocation(incoming.getSource().getLastInstruction().getLocation());
            jumpInstruction.setTarget(phi.getBasicBlock());
            copyBlock.add(jumpInstruction);
            incoming.getSource().getLastInstruction().acceptVisitor(new BasicBlockMapper((int block) ->
                    block == phi.getBasicBlock().getIndex() ? copyBlock.getIndex() : block));
            blockMap.put(source, copyBlock);
            incoming.setSource(copyBlock);
            source = copyBlock;
        }
        source.getLastInstruction().insertPrevious(copyInstruction);
        incoming.setValue(copyInstruction.getReceiver());
    }

    private void removeRedundantCopies(Program program, List<MutableGraphNode> interferenceGraph,
            DisjointSet congruenceClasses, Object[] categories) {
        for (int i = 0; i < program.basicBlockCount(); ++i) {
            BasicBlock block = program.basicBlockAt(i);
            Instruction nextInsn;
            for (Instruction insn = block.getFirstInstruction(); insn != null; insn = nextInsn) {
                nextInsn = insn.getNext();
                if (!(insn instanceof AssignInstruction)) {
                    continue;
                }
                AssignInstruction assignment = (AssignInstruction) insn;
                // spike (C0 O1 placement): a copy in a cleared variable's
                // copy chain must stay a distinct variable — merging it into
                // the cleared variable would rewire its downstream uses onto
                // the variable the clearing store nulls. The clearing assign
                // itself (receiver labelled "c0clear:<name>") must likewise
                // keep its own receiver, or the placement post-step can no
                // longer find the store.
                String recvLabel = assignment.getReceiver().getLabel();
                if ("c0copy".equals(recvLabel) || (recvLabel != null && recvLabel.startsWith("c0clear:"))
                        || (recvLabel != null && recvLabel.startsWith("c0postnull"))) {
                    continue;
                }
                boolean interfere = false;
                int copyClass = congruenceClasses.find(assignment.getReceiver().getIndex());
                int origClass = congruenceClasses.find(assignment.getAssignee().getIndex());
                for (MutableGraphEdge edge : interferenceGraph.get(origClass).getEdges()) {
                    if (edge.getFirst() == edge.getSecond()) {
                        continue;
                    }
                    int neighbour = congruenceClasses.find(edge.getSecond().getTag());
                    if (neighbour == copyClass || neighbour == origClass) {
                        interfere = true;
                        break;
                    }
                }
                if (!interfere && Objects.equals(categories[assignment.getReceiver().getIndex()],
                        categories[assignment.getAssignee().getIndex()])) {
                    int newClass = congruenceClasses.union(copyClass, origClass);
                    insn.delete();
                    if (newClass == interferenceGraph.size()) {
                        MutableGraphNode newNode = new MutableGraphNode(interferenceGraph.size());
                        interferenceGraph.add(newNode);
                    }
                    for (MutableGraphEdge edge : interferenceGraph.get(origClass).getEdges()
                            .toArray(new MutableGraphEdge[0])) {
                        if (edge.getFirst() == interferenceGraph.get(origClass)) {
                            edge.setFirst(interferenceGraph.get(newClass));
                        }
                        if (edge.getSecond() == interferenceGraph.get(origClass)) {
                            edge.setSecond(interferenceGraph.get(newClass));
                        }
                    }
                    for (MutableGraphEdge edge : interferenceGraph.get(copyClass).getEdges()
                            .toArray(new MutableGraphEdge[0])) {
                        if (edge.getFirst() == interferenceGraph.get(copyClass)) {
                            edge.setFirst(interferenceGraph.get(newClass));
                        }
                        if (edge.getSecond() == interferenceGraph.get(copyClass)) {
                            edge.setSecond(interferenceGraph.get(newClass));
                        }
                    }
                    interferenceGraph.set(copyClass, interferenceGraph.get(newClass));
                    interferenceGraph.set(origClass, interferenceGraph.get(newClass));
                }
            }
        }
    }

    private void renameVariables(Program program, int[] varMap) {
        InstructionVariableMapper mapper = new InstructionVariableMapper(var ->
                program.variableAt(varMap[var.getIndex()]));
        for (int i = 0; i < program.basicBlockCount(); ++i) {
            BasicBlock block = program.basicBlockAt(i);
            mapper.apply(block);
        }
        String[] originalNames = getVariableNames(program, false);
        for (int i = 0; i < program.variableCount(); ++i) {
            program.variableAt(i).setDebugName(null);
        }
        for (int i = 0; i < program.variableCount(); ++i) {
            Variable var = program.variableAt(varMap[i]);
            if (originalNames[i] != null) {
                var.setDebugName(originalNames[i]);
            }
        }
    }

    private void renameInterferenceGraph(List<MutableGraphNode> graph, DisjointSet classes, final int[] varMap) {
        List<MutableGraphNode> newGraph = new ArrayList<>();
        for (int i = 0; i < graph.size(); ++i) {
            int mapped = varMap[i];
            while (newGraph.size() <= mapped) {
                newGraph.add(null);
            }
            if (newGraph.get(mapped) == null) {
                int cls = classes.find(i);
                newGraph.set(mapped, graph.get(cls));
                graph.get(cls).setTag(mapped);
            }
        }
        graph.clear();
        graph.addAll(newGraph);
    }

    private DisjointSet buildPhiCongruenceClasses(Program program) {
        DisjointSet classes = new DisjointSet();
        for (int i = 0; i < program.variableCount(); ++i) {
            classes.create();
        }
        for (int i = 0; i < program.basicBlockCount(); ++i) {
            BasicBlock block = program.basicBlockAt(i);
            for (Phi phi : block.getPhis()) {
                for (Incoming incoming : phi.getIncomings()) {
                    classes.union(phi.getReceiver().getIndex(), incoming.getValue().getIndex());
                }
            }
        }
        return classes;
    }
}
