#!/usr/bin/env bash
# sync-sha: bfc3f7669e5b6d81508ed216ea52024874ad5fd7ea892f37f4261c0a276c6e52
# load-versions.sh — export every pin from .github/versions.env into the
# workflow environment. Run as the first step of every CI job:
#
#   - run: bash .github/scripts/load-versions.sh
#
# Skips comments/blanks; validates each line is KEY=value so a malformed
# versions.env fails loudly instead of injecting garbage into $GITHUB_ENV.
set -euo pipefail

# shellcheck source=ci/tools/versions-env.sh
. ci/tools/versions-env.sh

f=".github/versions.env"
# Outside a GitHub Actions step $GITHUB_ENV is unset, and set -u turns that
# into a bare "unbound variable" -- give anyone running this by hand a
# message that says what actually went wrong.
[ -n "${GITHUB_ENV:-}" ] || { echo "::error::GITHUB_ENV unset -- run this inside a GitHub Actions step" >&2; exit 1; }

validate_versions_env "$f"

while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    ''|\#*) continue ;;
  esac
  printf '%s\n' "$line" >> "$GITHUB_ENV"
  echo "loaded: ${line%%=*}"
done < "$f"
