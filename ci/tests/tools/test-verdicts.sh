#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# Scripts whose own failure looks like a clean run, with stubs for the tools:
#   soak.sh             a Valgrind report with an error, without a summary or not
#                       there at all, and a server that does not stop
#   valgrind-suite.sh   the same reports, while every test passed
#   check-codeql-db.sh  a source that was not traced
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$work/bin" "$work/ci/tools" "$work/src" "$work/build/objs"
cp "$root"/ci/tools/{soak,valgrind-suite,check-codeql-db}.sh "$work/ci/tools/"
cd "$work"
export PATH="$work/bin:$PATH"

# want NAME EXIT TEXT COMMAND...
want() {
    local rc=0
    "${@:4}" >out 2>&1 || rc=$?
    [ "$rc" -eq "$2" ] && grep -qF -- "$3" out \
        || { echo "FAIL $1: exit $rc, want $2 and '$3'" >&2; cat out >&2; exit 1; }
}

# The server answers 200 to a harmless request and 403 to the rest. It sleeps through
# the first $DEAF signals and leaves with $LEAVE.
cat >nginx <<'STUB'
#!/usr/bin/env python3
import http.server, os, re, signal
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if re.search(r"ping|page=|q=|path=|=12345", self.path) else 403)
        self.end_headers()
    do_POST = do_GET
    def log_message(self, *a): pass
deaf = int(os.environ.get("DEAF", 0))
def leave(*a):
    global deaf
    deaf -= 1
    if deaf < 0:
        os._exit(int(os.environ.get("LEAVE", 0)))
signal.signal(signal.SIGQUIT, leave)
http.server.ThreadingHTTPServer(("127.0.0.1", int(os.environ["SOAK_PORT"])), H).serve_forever()
STUB
# One report with $SUMMARY, or none.
cat >bin/valgrind <<'STUB'
#!/usr/bin/env bash
while [[ "$1" == -* ]]; do
    case "$1" in --log-file=*) log="${1#--log-file=}" ;; esac
    shift
done
[ "$SUMMARY" = none ] || echo "==1== $SUMMARY" >"${log/\%p/1}"
exec "$@"
STUB
# Test::Nginx starts the server as `valgrind -q $TEST_NGINX_USE_VALGRIND nginx ...`.
cat >bin/prove <<'STUB'
#!/usr/bin/env bash
# shellcheck disable=SC2086  # options, split like Test::Nginx does
valgrind -q $TEST_NGINX_USE_VALGRIND true
exit "${PROVE:-0}"
STUB
chmod +x nginx bin/*
clean='ERROR SUMMARY: 0 errors from 0 contexts'
errors='ERROR SUMMARY: 10 errors from 1 contexts'

# Any free port: nothing here may meet a job on the same host.
SOAK_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
export SOAK_PORT QUIT_TRIES=3
soak() { want "soak: $1" "$2" "$3" env "${@:4}" bash ci/tools/soak.sh "$work/nginx" 1 1; }
soak "no Valgrind" 0 "soak clean" SUMMARY=none
soak "one signal is lost" 0 "soak clean" SUMMARY=none DEAF=1
soak "the server does not stop" 1 "did not stop after 3 signals" SUMMARY=none DEAF=9
soak "clean" 0 "soak clean" USE_VALGRIND=1 SUMMARY="$clean"
soak "errors" 1 "10 errors" USE_VALGRIND=1 SUMMARY="$errors"
soak "errors under Helgrind" 1 "10 errors" USE_HELGRIND=1 SUMMARY="$errors"
soak "no summary" 1 "killed" USE_VALGRIND=1 SUMMARY=killed
soak "no report" 1 "no Valgrind report" USE_VALGRIND=1 SUMMARY=none
soak "the exit status" 1 "exit 99" USE_VALGRIND=1 SUMMARY="$clean" LEAVE=99
for bad in 0 x 1.5; do
    want "soak: duration $bad" 2 "whole numbers" bash ci/tools/soak.sh "$work/nginx" "$bad" 1
done

suite() { want "suite: $1" "$2" "$3" env "${@:4}" ci/tools/valgrind-suite.sh memcheck build; }
suite "clean" 0 "1 reports, 0 with errors" SUMMARY="$clean"
suite "errors" 1 "10 errors" SUMMARY="$errors"
suite "no summary" 1 "killed" SUMMARY=killed
suite "no report" 1 "no Valgrind report" SUMMARY=none
suite "a failed test" 1 "1 reports, 0 with errors" SUMMARY="$clean" PROVE=1
want "suite: unknown tool" 2 "usage" ci/tools/valgrind-suite.sh drd build

touch src/a.c src/b.c
db() { # db FILE...: a database that has these sources
    rm -rf db && mkdir db
    python3 -c 'import sys, zipfile
z = zipfile.ZipFile("db/src.zip", "w")
[z.writestr(n, "") for n in sys.argv[1:]]' "$@"
}
db home/r/src/a.c home/r/src/b.c home/r/objs/modules.c
want "database: every source" 0 "ok   src/b.c" ci/tools/check-codeql-db.sh db
db home/r/src/a.c home/r/objs/b.c
want "database: one is missing" 1 "src/b.c was not traced" ci/tools/check-codeql-db.sh db
want "database: none" 2 "no source archive" ci/tools/check-codeql-db.sh nothing
echo "verdicts: ok"
