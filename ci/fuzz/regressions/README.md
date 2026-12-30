# Fuzz regressions

Every crash the fuzzer finds gets its reproducer committed here, named for the
bug it triggers. `ci/fuzz/run.sh` replays every file in this directory on each pull
request that changes the source, so a fixed crash can never silently come back.

To replay one by hand:

    bash ci/tools/ci-build.sh nginx
    CC=clang bash ci/fuzz/build.sh
    ci/fuzz/fuzz_scan ci/fuzz/regressions/<file>

Empty until the first crash lands. That is the point.
