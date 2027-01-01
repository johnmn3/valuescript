# A program that uses a Java class starts slower the more files the engine pack has

For such a program `shim-trees` (`src/vs/main/java.vs`) looks at every file under every folder of `src/` but `vs/`. An engine pack is unpacked in
`src/engine/aot/prebuilt`. The pack of 2027-01-01 has 10,411 objects there and 16,982 files of eve's stream, the one before it 2,834 objects.

`vs run` of a small program with a `HashMap`, launched again, medians of five turns: 5,189 ms with the older pack, 6,859 with the newer, 4,891 with the newer and those two folders moved
away for the run.

`01-skips-the-engine.patch`, one line: `engine/` is left out, as `vs/` is. No `.vs` file under `src/engine` registers a class.

- `shim_trees_test.vs`, by the interpreter: 2 of 2 with the patch, 0 of 2 without.
- On a source tree with as many empty files as that pack has, 28,557 in all, the search answers the same five trees in 97 to 105 ms, where it took 4,426 to 5,329 (interpreter, six
  calls each). The native front with the patch has not been built, so a launch with it has not been timed.

`java.vs` is a front source: it needs a new front seed and engine packs.
