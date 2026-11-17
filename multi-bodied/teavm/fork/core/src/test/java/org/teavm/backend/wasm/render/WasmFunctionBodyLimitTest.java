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
package org.teavm.backend.wasm.render;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import java.util.ArrayList;
import java.util.List;
import org.junit.Test;
import org.teavm.backend.wasm.generate.WasmFunctionBodySplitter;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmFunctionType;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.model.WasmType;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmDrop;
import org.teavm.backend.wasm.model.expression.WasmExpression;
import org.teavm.backend.wasm.model.expression.WasmInt32Constant;

public class WasmFunctionBodyLimitTest {
    /** i32.const + drop is 3 bytes. 25000 of them pass 64 KB before the end opcode. */
    private static final int DROPS = 25000;

    @Test
    public void oversizedBodyIsRefused() {
        var module = moduleWithDrops("big");
        try {
            render(module);
            fail("expected the body limit");
        } catch (IllegalStateException e) {
            assertTrue(e.getMessage(), e.getMessage().contains("exceeds"));
            assertTrue(e.getMessage(), e.getMessage().contains("big"));
            assertTrue(e.getMessage(), e.getMessage().contains("65536"));
        }
    }

    @Test
    public void splitterKeepsEachBodyUnderTheLimitAndPreservesOrder() {
        var module = moduleWithDrops("init");
        var fn = module.functions.get(0);
        var original = List.copyOf(fn.getBody());
        WasmFunctionBodySplitter.split(fn, module);
        render(module);
        var flattened = new ArrayList<WasmExpression>();
        for (var expr : fn.getBody()) {
            var call = (WasmCall) expr;
            flattened.addAll(call.getFunction().getBody());
        }
        assertEquals(original.size(), flattened.size());
        for (var i = 0; i < original.size(); i++) {
            assertTrue(original.get(i) == flattened.get(i));
        }
    }

    private static WasmModule moduleWithDrops(String name) {
        var module = new WasmModule();
        var type = new WasmFunctionType("void", (WasmType) null, List.of());
        module.types.add(type);
        var fn = new WasmFunction(type);
        fn.setName(name);
        for (var i = 0; i < DROPS; i++) {
            fn.getBody().add(new WasmDrop(new WasmInt32Constant(i)));
        }
        module.functions.add(fn);
        return module;
    }

    private static void render(WasmModule module) {
        var writer = new WasmBinaryWriter();
        var renderer = new WasmBinaryRenderer(writer, WasmBinaryVersion.V_0x1, true, null, null, null, null,
                WasmBinaryStatsCollector.EMPTY);
        renderer.render(module);
    }
}
