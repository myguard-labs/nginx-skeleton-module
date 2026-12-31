#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# ci/fuzz/run.sh with stub targets: a crash in the corpus or in a reproducer must
# be red, a target that was not built and a file that no target reads must not be
# passed over, and 0 seconds must not start a fuzzing run.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
cp "$root/ci/fuzz/run.sh" "$work/"
cd "$work"
mkdir -p corpus/fuzz_a corpus/fuzz_b regressions
touch fuzz_a.c fuzz_b.c corpus/fuzz_a/01 corpus/fuzz_b/01 regressions/README.md

# The stub logs its arguments and crashes on an argument that matches $CRASH_ON. A
# merge keeps one unit, and like libFuzzer it exits 0 after a crash ($MERGE_CRASH).
stub() {
    cat >"$1" <<'STUB'
#!/usr/bin/env bash
echo "$(basename "$0") $*" >>calls
if [ "$1" = -merge=1 ]; then
    [ -n "${MERGE_EMPTY:-}" ] || echo unit >"$3/unit"
    [ -z "${MERGE_CRASH:-}" ] || touch "${2#-artifact_prefix=}0123"
fi
if [[ "$1" == -max_total_time=* && "${CRASH_ON:-}" == "$(basename "$0") -max_total_time" ]]; then
    for arg; do
        [[ "$arg" != -artifact_prefix=* ]] || touch "${arg#-artifact_prefix=}0123"
    done
    exit 1
fi
[ -z "${CRASH_ON:-}" ] || ! grep -q -- "$CRASH_ON" <<<"$(basename "$0") $*"
STUB
    chmod +x "$1"
}
want() {
    local rc=0
    : >calls
    ./run.sh "${@:3}" >out 2>&1 || rc=$?
    [ "$rc" -eq "$2" ] || { echo "FAIL $1: exit $rc, want $2" >&2; cat out >&2; exit 1; }
}

stub fuzz_a
want "a missing binary" 2
stub fuzz_b
want "clean replay" 0
[ "$(grep -c -- -runs=0 calls)" -eq 2 ] || { echo "FAIL: replay every target" >&2; exit 1; }
! grep -q max_total_time calls || { echo "FAIL: 0 seconds must not fuzz" >&2; exit 1; }
! grep -q README calls || { echo "FAIL: README is not a reproducer" >&2; exit 1; }

mkdir regressions/README-dir
want "a directory with reproducers" 2
rmdir regressions/README-dir
mkdir corpus/fuzz_c
want "a corpus without a target" 2
rmdir corpus/fuzz_c
touch corpus/orphan
want "a file directly in corpus/" 2
rm corpus/orphan
mv corpus/fuzz_b/01 seed
want "a target without seeds" 2
mv seed corpus/fuzz_b/01

touch regressions/crash-1
want "clean reproducer" 0
[ "$(grep -c regressions/crash-1 calls)" -eq 2 ] || { echo "FAIL: reproducer not replayed" >&2; exit 1; }
CRASH_ON=regressions/crash-1 want "crashing reproducer" 1
CRASH_ON='fuzz_b -runs=0' want "crash in one corpus" 1
want "fuzzing" 0 5
[ "$(grep -c -- '-max_total_time=5 ' calls)" -eq 2 ] || { echo "FAIL: every target must fuzz" >&2; exit 1; }
grep -q 'dict' calls && { echo "FAIL: no dictionary exists" >&2; exit 1; }
touch fuzz.dict fuzz_b.dict
want "dictionaries" 0 5
grep -q 'fuzz_a .*-dict=fuzz.dict ' calls && grep -q 'fuzz_b .*-dict=fuzz_b.dict ' calls \
    || { echo "FAIL: wrong dictionary" >&2; cat calls >&2; exit 1; }
[ "$(cat corpus-min/fuzz_a/*)" = unit ] || { echo "FAIL: the merged corpus was not kept" >&2; exit 1; }
rm -rf corpus-min
CRASH_ON='fuzz_a -max_total_time' want "one target crashes while another keeps its corpus" 1 5
[ -f crash-fuzz_a-0123 ] && [ "$(cat corpus-min/fuzz_b/*)" = unit ] \
    || { echo "FAIL: missing crash input or partial corpus" >&2; exit 1; }
want "fuzzing after one target crashed" 0 5
MERGE_EMPTY=1 want "a merge that kept nothing" 1 5
[ "$(cat corpus-min/fuzz_a/*)" = unit ] || { echo "FAIL: an empty merge replaced the corpus" >&2; exit 1; }
MERGE_CRASH=1 want "a crash in the merge" 1 5
sleep 1.1
want "an old crash file" 0 5
want "bad duration" 2 '5;id'
echo "fuzz run: ok"
