#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause

# Test the actual Actions loader and its shared validator without a runner.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
cd "$work"
mkdir .github
ln -s "$root/ci" ci
export GITHUB_ENV="$work/github-env"
pins=.github/versions.env
loader="$root/.github/scripts/load-versions.sh"

# Preserve runner state and accept a final pin without a trailing newline.
printf 'EXISTING=yes\n' >"$GITHUB_ENV"
printf '# Pins\n\nNGINX_VERSION=1.31.0-rc.1\nEXAMPLE_SHA256=123abc' >"$pins"
bash "$loader"
printf 'EXISTING=yes\nNGINX_VERSION=1.31.0-rc.1\nEXAMPLE_SHA256=123abc\n' | cmp - "$GITHUB_ENV"

# Reject the whole file before appending any pin, including the valid first one.
cp "$GITHUB_ENV" expected
printf 'NGINX_VERSION=1.31.0\nEXAMPLE_SHA256=two words' >"$pins"
if bash "$loader" >output 2>&1; then
    echo "the loader accepted a malformed pin" >&2
    exit 1
fi
grep -q 'malformed line 2 in .github/versions.env' output
if grep -q 'two words' output; then
    echo "the loader printed the rejected value" >&2
    exit 1
fi
cmp expected "$GITHUB_ENV"
