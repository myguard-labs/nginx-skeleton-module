#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# ci/tests/rename-smoke.sh -- the documented first step of a new module: copy,
# fresh `git init`, rename, build. Two failures shipped here before:
#   * in a fresh repository `git ls-files` prints nothing, and the rename did too;
#   * a bare s/skel/name/ turned the word "skeleton" into nonsense.
#
#   NGINX_VERSION=1.31.3 ci/tests/rename-smoke.sh
#
# Works on a copy in a temporary directory. Exit: 0 passed, 1 failed.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
: "${NGINX_VERSION:?set it, for example from .github/versions.env}"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

tar -C "$root" --exclude=./.git --exclude=./.build -cf - . | tar -C "$work" -xf -
cd "$work"
git init -q
# The cached tarball saves a download.
mkdir -p .build
tarball="$root/.build/nginx-${NGINX_VERSION}.tar.gz"
[ ! -f "$tarball" ] || cp "$tarball" .build/

bash ci/tools/rename-module.sh foo

# The literals are split so that this file does not match itself.
if grep -RIni 'foo''eton' . --exclude-dir=.git --exclude-dir=.build; then
    echo "FAIL: the rename corrupted the word 'skeleton'" >&2
    exit 1
fi
if grep -RInP 'sk''el(?!eton)|SK''EL(?!ETON)' src/ config ci/t/ ci/fuzz/*.c ci/tools/ci-build.sh ci/tools/check-module.sh; then
    echo "FAIL: a placeholder survived the rename" >&2
    exit 1
fi
for f in module.c scan.c scan.h; do test -f "src/ngx_http_foo_$f"; done

bash ci/tools/ci-build.sh nginx "$NGINX_VERSION"
bash ci/tools/check-module.sh ".build/nginx-${NGINX_VERSION}-debug"
echo "OK: a renamed module builds and loads from a fresh repository"
