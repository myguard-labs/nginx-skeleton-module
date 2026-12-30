#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# ci/tools/sanitizer-suite.sh COMMAND... -- run a test suite on a sanitizer build, and
# fail when any process left a report. Test::Nginx does not look at the exit status of
# the server, so an error while nginx stops would not fail a test.
#
# Exit: that of COMMAND, or 1 when it passed but a report is there.
set -euo pipefail

[ "$#" -gt 0 ] || { echo "usage: sanitizer-suite.sh COMMAND..." >&2; exit 2; }
reports="$(mktemp -d)"
trap 'rm -rf "${reports:?}"' EXIT
# The workers may run as another user.
chmod 1777 "$reports"
export ASAN_OPTIONS="${ASAN_OPTIONS:+$ASAN_OPTIONS:}log_path=$reports/report"
export UBSAN_OPTIONS="${UBSAN_OPTIONS:+$UBSAN_OPTIONS:}log_path=$reports/report"

rc=0
"$@" || rc=$?
shopt -s nullglob
for report in "$reports"/*; do
    echo "FAIL: ---- sanitizer ${report##*/} ----" >&2
    cat "$report" >&2
    [ "$rc" -ne 0 ] || rc=1
done
exit "$rc"
