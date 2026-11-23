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

/**
 * Encoded wasm function-body ceiling. Cranelift holds a 1 MB body at gigabytes of RSS.
 *
 * <p>Spike patch (valuescript docs/chicory-selfhost, runner speed): the ceiling is the wasmtime host's, so it is a
 * property, {@code teavm.wasm.maxFunctionBodyBytes}, defaulting to the 64 KiB the sister pins
 * (WasmFunctionBodyLimitTest). A build for V8 (Node, the sister's run-gc.js) may raise it: V8 enforces its own,
 * larger per-function limit. Endive's build-time compiler emits call_indirect dispatchers past 64 KiB that the
 * outliner skips.
 */
public final class WasmFunctionBodyLimit {
    public static final int MAX_BODY_BYTES = Integer.getInteger("teavm.wasm.maxFunctionBodyBytes", 64 * 1024);

    private WasmFunctionBodyLimit() {
    }
}
