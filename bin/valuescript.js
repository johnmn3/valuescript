#!/usr/bin/env node
/**
 * vs — the ValueScript CLI entry.
 *
 * Every `vs` invocation executes through the hostless wasm artifact
 * src/vs/kernel/wasm/valuescript.wasm, driven by scripts/vs-wasm-leg, which owns
 * the whole CLI (verbs, the compile and test contracts, exit codes; run
 * `scripts/vs-wasm-leg --help`). This file spawns `scripts/vs-wasm-leg --cli`
 * with the command-line arguments and exits with its exit code; it loads no
 * ValueScript source, no artifact and no compiler. bin/vs imports it, and
 * package.json's `bin.vs` names it.
 */
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const leg = fileURLToPath(new URL('../scripts/vs-wasm-leg', import.meta.url));
const r = spawnSync('bash', [leg, '--cli', ...process.argv.slice(2)], { stdio: 'inherit' });
if (r.error) {
  process.stderr.write(`vs: cannot spawn ${leg}: ${r.error.message}\n`);
  process.exit(1);
}
process.exit(r.status ?? (r.signal ? 128 : 1));
