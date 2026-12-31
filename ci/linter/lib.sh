#!/usr/bin/env bash
# ci/linter/lib.sh -- shared helpers for the ci/linter/lint-*.sh scripts.
#
# Sourced, never executed. Provides:
#   repo_root            absolute path of the checkout
#   lint_files_into <array> <regex> [files...]
#                        what every wrapper calls: fill <array> with the files to
#                        lint, or exit 2 if they could not be listed
#                        Honours LINT_MODE:
#                          staged (default in the git hook) -- staged files only
#                          all                              -- every tracked file
#                        and an explicit file list passed in "$@" by run-all.sh.
#   need <tool> <hint>   hard-fail with an install hint when a linter is absent
#   lint_workflow_policy <check>
#                        run a check of workflow_policy.py on the whole tree; in
#                        staged mode on what the commit will hold
#   say / warn / die     consistent output
#
# Missing tools are a HARD FAILURE, never a silent skip: a gate that quietly
# disappears when its tool is uninstalled reports green while checking nothing.
# Run ci/linter/install-linters.sh to get them all.

set -euo pipefail

repo_root() { git rev-parse --show-toplevel; }

say()  { printf '  %s\n' "$*"; }
warn() { printf '  WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 2; }

need() {
    command -v "$1" >/dev/null 2>&1 && return 0
    die "$1 not found. Install it: $2   (or run ci/linter/install-linters.sh)"
}

# Paths never linted: byte-exact fuzz inputs, vendored trees, build output.
#
# `(^|/)vendor/` and not `^ci/vendor/`: the pattern matches a vendored tree at
# any depth, so a second one added later is excluded without editing this regex.
# Linting vendored code produces findings nobody may fix -- they are upstream's,
# and a hand-edit is reverted by the next refresh. Same regex shape as the
# top-level exclude in .pre-commit-config.yaml, so the hook and these scripts
# select the same files.
LINT_EXCLUDE_RE='^ci/fuzz/corpus/|^ci/fuzz/regressions/|(^|/)vendor/|(^|/)objs/|(^|/)\.build/|(^|/)node_modules/|(^|/)\.venv/'

lint_path_list() {
    if [ "$#" -gt 0 ]; then
        printf '%s\0' "$@"
    elif [ "${LINT_MODE:-all}" = "staged" ]; then
        git diff --cached --name-only -z --diff-filter=ACMR
    else
        git ls-files -z
    fi
}

# lint_files_into <array-name> <match-regex> [explicit files...]
#
# Keep paths NUL-delimited through discovery and check Git's status before
# reading the list. read -d works with the dispatcher's Bash 4.3 floor.
lint_files_into() {
    # shellcheck disable=SC2178  # a nameref to the caller's array, not a string
    local -n _lint_out="$1"; shift
    local match_re="$1"; shift
    local file list
    list="$(mktemp)" || die "cannot create the file list"
    if ! lint_path_list "$@" >"$list"; then
        rm -- "$list"
        die "file discovery failed"
    fi

    _lint_out=()
    while IFS= read -r -d '' file; do
        if [[ "$file" =~ $match_re && ! "$file" =~ $LINT_EXCLUDE_RE && -f "$file" ]]; then
            # Some tools take file arguments without a -- separator.
            [[ "$file" != -* ]] || file="./$file"
            _lint_out+=("$file")
        fi
    done < "$list"
    rm -- "$list"
}

# In staged mode the check reads a copy of the index. The worktree may already have
# the fix that is missing in the commit, or a file that it will not hold.
lint_workflow_policy() {
    local root tmp
    root="$(repo_root)"
    if [ "${LINT_MODE:-all}" != staged ]; then
        exec python3 "$root/ci/linter/workflow_policy.py" "$1"
    fi
    tmp="$(mktemp -d)" || die "mktemp failed"
    # shellcheck disable=SC2064  # tmp is local: expand it now
    trap "rm -rf -- '$tmp'" EXIT
    git -C "$root" ls-files -z -- .github ci/tools README.md \
        | git -C "$root" checkout-index -z --stdin --prefix="$tmp/" \
        || die "cannot read the index"
    WORKFLOW_POLICY_ROOT="$tmp" python3 "$root/ci/linter/workflow_policy.py" "$1"
}
