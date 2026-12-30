#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# ci/tools/fanalyzer.sh against a real gcc: it must go red on a real leak (gcc
# itself exits 0 on one), stay green on clean code, and refuse to call a file it
# never analysed clean.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
# A space in the path and a macro with one: word-splitting the recorded argv
# would turn either into two arguments and break the replay. The recorded flags
# also hide the finding in every way gcc offers.
proj="$work/pro ject"
mkdir -p "$proj/src" "$work/logs"

db() {
    PROJ="$proj" python3 - <<'PY'
import json, os
p = os.environ["PROJ"]
json.dump(
    [
        {
            "directory": p,
            "file": "src/a.c",
            "arguments": ["gcc", "-DNAME=two words",
                          *os.environ.get("EXTRA", "").split(),
                          "-MMD", "-MF", "a.d", "-Wp,-MMD,a.d",
                          "-fno-diagnostics-show-option",
                          "-fdiagnostics-format=sarif-stderr", "-fno-analyzer",
                          "-Wno-analyzer-malloc-leak", "-w", "--no-warnings", "-fsyntax-only", "-c", "src/a.c", "-o", "a b.o"],
        }
    ],
    open(os.path.join(p, "compile_commands.json"), "w"),
)
PY
}
rc=0
analyse() {
    rc=0
    out="$(cd "$work/logs" && FANALYZER_SOURCE_ROOT="$proj" FANALYZER_TOOL_ROOT="$ROOT" \
        bash "$ROOT/ci/tools/fanalyzer.sh" "$proj" 2>&1)" || rc=$?
}
fail() { printf 'FAIL %s (exit %s)\n%s\n' "$1" "$rc" "$out" >&2; exit 1; }

analyse
[ "$rc" -eq 2 ] || fail "no compile database is 'could not run'"

db
analyse
[ "$rc" -eq 2 ] || fail "no source files is 'could not run'"

cat >"$proj/src/a.c" <<'C'
#define STR2(x) #x
#define STR(x) STR2(x)
const char *name(void);
const char *name(void) { return STR(NAME); }
C
analyse
[ "$rc" -eq 0 ] || fail "clean file passes"
EXTRA="-O2 -D_FORTIFY_SOURCE=2 -Werror" db
analyse
[ "$rc" -eq 0 ] || fail "clean file passes on optimised -Werror flags"
db
[ ! -e "$proj/a.d" ] || fail "the replay leaves the build's depfile alone"

# No -Werror here: gcc exits 0, so only the check on its text can go red.
cat >>"$proj/src/a.c" <<'C'
#include <stdlib.h>
void leak(int n);
void leak(int n) { char *p = malloc(16); if (n) return; free(p); }
C
analyse
[ "$rc" -eq 1 ] && grep -qE 'W(error=)?analyzer-malloc-leak' <<<"$out" || fail "a leak is a finding"

EXTRA=-O2 db
# gcc folds this buffer away when optimising, and the leak with it.
cat >"$proj/src/a.c" <<'C'
#include <stdlib.h>
int folded(int n);
int folded(int n) { int *p = malloc(4); if (!p) return 0; *p = n; if (n > 3) return *p; free(p); return 1; }
C
analyse
[ "$rc" -eq 1 ] && grep -qE 'W(error=)?analyzer-malloc-leak' <<<"$out" || fail "a leak the optimiser hides is a finding"

echo 'int f(void) { return undeclared; }' >"$proj/src/a.c"
analyse
[ "$rc" -eq 1 ] || fail "a replay that does not compile is not clean"

echo 'int b(void); int b(void) { return 0; }' | tee "$proj/src/a.c" >"$proj/src/b.c"
analyse
[ "$rc" -eq 1 ] && grep -q 'no compile_commands entry' <<<"$out" \
    || fail "a file missing from the database is a finding"

echo "test-fanalyzer: pass"
