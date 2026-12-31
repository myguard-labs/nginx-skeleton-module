# Fuzz regressions

Commit a minimized reproducer here with the fix, using a name that describes
the behavior it exercises. `ci/fuzz/run.sh` replays these inputs with every
target on pull requests that touch the module, build, or test inputs.

- `fuzz_scan` reads seeds from `ci/fuzz/corpus/fuzz_scan/`.
- `fuzz_body` reads seeds from `ci/fuzz/corpus/fuzz_body/`.

From the module root, build the targets and replay one input using the target
named in its crash artifact. Replace `INPUT_FILE` with that file's path.

```sh
bash ci/tools/ci-build.sh nginx
CC=clang bash ci/fuzz/build.sh
ci/fuzz/fuzz_scan INPUT_FILE
```

Run `bash ci/fuzz/run.sh` to replay the full corpus and all committed regressions.
CI Deep uploads new crash inputs as `fuzz-crashes` and any minimized corpus from
completed targets as `fuzz-corpus`.
