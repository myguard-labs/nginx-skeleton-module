#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# ci/tools/sanitizer-suite.sh with a real ASan and UBSan binary: a report must be red
# although the suite passes, and the exit status of the suite must survive.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
cd "$work"
cat >bad.c <<'C'
#include <stdlib.h>
int main(int argc, char **argv) {
    volatile int big = 2147483647;
    char *p = malloc(4);
    if (argc > 1 && argv[1][0] == 'a') { p[argc + 3] = 1; }
    if (argc > 1 && argv[1][0] == 'u') { big += argc; }
    free(p);
    return 0;
}
C
# Linked as in ci-build.sh.
gcc -g -fsanitize=address,undefined -static-libasan -static-libubsan -o bad bad.c
want() { # want NAME EXIT TEXT COMMAND...
    local rc=0
    bash "$root/ci/tools/sanitizer-suite.sh" "${@:4}" >out 2>&1 || rc=$?
    [ "$rc" -eq "$2" ] && grep -q "$3" out \
        || { echo "FAIL $1: exit $rc, want $2 and '$3'" >&2; cat out >&2; exit 1; }
}
export ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 UBSAN_OPTIONS=print_stacktrace=1
want "a clean suite" 0 passed sh -c './bad; echo passed'
want "an ASan report that the suite ignores" 1 heap-buffer-overflow sh -c './bad a; echo passed'
want "a UBSan report that the suite ignores" 1 "signed integer overflow" sh -c './bad u; echo passed'
want "a failed suite" 7 failed sh -c 'echo failed; exit 7'
want "a failed suite with a report" 7 heap-buffer-overflow sh -c './bad a; exit 7'
unset ASAN_OPTIONS UBSAN_OPTIONS
want "no options set" 1 heap-buffer-overflow sh -c './bad a; echo passed'
want "no command" 2 usage
echo "sanitizer suite: ok"
