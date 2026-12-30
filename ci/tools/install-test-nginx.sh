#!/usr/bin/env bash
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
#
# ci/tools/install-test-nginx.sh -- install the one Test::Nginx that CI uses.
#
# cpanm runs install code as root, so the archive has a fixed version and digest.
# To move the pin, take both from https://metacpan.org/dist/Test-Nginx.
# Exit: 0 installed or already there, else the download, digest or install failed.
set -euo pipefail

SHA256="8b47ac9d3489ab2289cb2d8bbdbf059878b8fef222b6fe74ad6148e1a280a6dc"
URL="https://cpan.metacpan.org/authors/id/A/AG/AGENT/Test-Nginx-0.32.tar.gz"

want="${URL##*/Test-Nginx-}"
have="$(perl -MTest::Nginx -e 'print $Test::Nginx::VERSION' 2>/dev/null || true)"
if [ "$have" = "${want%.tar.gz}" ]; then
    echo "Test::Nginx $have is installed"
    exit 0
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
sudo=()
[ "$(id -u)" -eq 0 ] || sudo=(sudo)
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT
bash "$root/.github/scripts/fetch-verify.sh" "$URL" "$SHA256" "$tmp/${URL##*/}"
"${sudo[@]}" cpanm --notest --quiet "$tmp/${URL##*/}"
