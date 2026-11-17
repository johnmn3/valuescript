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

import java.util.ArrayList;
import java.util.List;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmDefaultExpressionVisitor;
import org.teavm.backend.wasm.model.expression.WasmExpression;

/**
 * Splits a function body into ordered chunks so no one function carries
 * the whole static-init sequence. Call order is the original statement order.
 */
public final class WasmFunctionBodySplitter {
    /** Estimate budget. Each expression node counts as {@link #BYTES_PER_NODE},
     *  which is several times a real opcode, so a full chunk stays under the
     *  64 KB encoded-body limit checked at render. */
    public static final int CHUNK_ESTIMATE = 48 * 1024;
    static final int BYTES_PER_NODE = 64;
    private static final int MAX_DEPTH = 8;

    private WasmFunctionBodySplitter() {
    }

    public static void split(WasmFunction function, WasmModule module) {
        split(function, module, 0);
    }

    private static void split(WasmFunction function, WasmModule module, int depth) {
        var body = List.copyOf(function.getBody());
        if (body.isEmpty()) {
            return;
        }
        var sizes = new int[body.size()];
        var total = 0;
        for (var i = 0; i < body.size(); i++) {
            sizes[i] = estimate(body.get(i));
            total += sizes[i];
        }
        if (total <= CHUNK_ESTIMATE) {
            return;
        }
        function.getBody().clear();
        var chunk = new ArrayList<WasmExpression>();
        var size = 0;
        var part = 0;
        for (var i = 0; i < body.size(); i++) {
            if (!chunk.isEmpty() && size + sizes[i] > CHUNK_ESTIMATE) {
                function.getBody().add(new WasmCall(emit(function, module, part++, chunk)));
                chunk = new ArrayList<>();
                size = 0;
            }
            chunk.add(body.get(i));
            size += sizes[i];
        }
        if (!chunk.isEmpty()) {
            function.getBody().add(new WasmCall(emit(function, module, part, chunk)));
        }
        if (depth < MAX_DEPTH && estimateList(function.getBody()) > CHUNK_ESTIMATE) {
            split(function, module, depth + 1);
        }
    }

    private static WasmFunction emit(WasmFunction parent, WasmModule module, int part,
            List<WasmExpression> body) {
        var chunk = new WasmFunction(parent.getType());
        var base = parent.getName() != null ? parent.getName() : "teavm@init";
        chunk.setName(base + "$part" + part);
        chunk.getBody().addAll(body);
        module.functions.add(chunk);
        return chunk;
    }

    static int estimate(WasmExpression expression) {
        var visitor = new SizeVisitor();
        visitor.visitDefault(expression);
        return visitor.bytes;
    }

    private static int estimateList(List<WasmExpression> body) {
        var total = 0;
        for (var expression : body) {
            total += estimate(expression);
        }
        return total;
    }

    private static final class SizeVisitor extends WasmDefaultExpressionVisitor {
        int bytes;

        @Override
        public void visitDefault(WasmExpression expression) {
            bytes += BYTES_PER_NODE;
            super.visitDefault(expression);
        }
    }
}
