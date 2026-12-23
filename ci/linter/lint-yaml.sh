#!/usr/bin/env bash
# ci/linter/lint-yaml.sh -- yamllint over every *.yml/*.yaml, plus actionlint
# over .github/workflows/*.
#
# Workflows are code that fails silently: a bad `if:` expression, an unknown
# context or a shell error inside a `run:` block does not stop the run, it
# makes the job pass while checking nothing. actionlint is the only checker
# here that reads them as GitHub Actions rather than as YAML.
#
#   -ignore 'label ".+" is unknown'
#       actionlint 1.7.7 carries a FIXED list of runner images and flags newer
#       ones (ubuntu-26.04, ubuntu-26.04-arm) as unknown. Every such report is
#       about the linter's age, not the workflow. Drop the ignore once
#       actionlint is new enough to know the labels this repo targets.
#   SHELLCHECK_OPTS=-Swarning
#       actionlint's embedded shellcheck otherwise reports at info while
#       lint-sh.sh gates at warning -- same finding, two verdicts.
#
# No --strict on yamllint, on purpose: warnings (long inline `run:` lines) stay
# visible without failing the gate, errors still block. The rule set lives in
# .yamllint at the repo root so editors and this script agree.
#
# actionlint and zizmor are not alternatives: actionlint reads a workflow as
# SYNTAX (bad if:, unknown context, shell error in run:), zizmor reads it as an
# ATTACK SURFACE (template injection, dangerous triggers, leaked credentials,
# unpinned actions, over-broad permissions). This repo targets self-hosted
# runners, where a workflow-level mistake is arbitrary code execution on the
# build host -- so the security pass is not optional here.
#
# --persona=pedantic, not the default: the default already passes on this tree,
# so gating on it would never go red. Pedantic is what caught the matrix
# interpolations in ci-deep.yml and the undocumented CodeQL permissions. Findings
# that are genuinely inapplicable get a `# zizmor: ignore[rule]` at the line,
# with the reason -- never a blanket rule disable in zizmor.yml.
#
# zizmor's self-repository rule wants `uses: $/...` for a local action or
# workflow. Do NOT take its autofix: actionlint 1.7.7 rejects `$/` as an invalid
# reference (actionlint#711) and both tools gate here, so the fix only moves the
# red. Each local `uses:` carries a per-line ignore instead; drop them once the
# pinned actionlint accepts the syntax.
#
# --offline: no API calls from a commit hook. The online audits need a token and
# only add repo-settings context, which belongs in a periodic review, not here.
#
# Usage: ci/linter/lint-yaml.sh [files...]   Env: LINT_MODE=staged|all
# Extend: yamllint rules live in .yamllint at the repo root.

# shellcheck source=ci/linter/lib.sh
. "$(git rev-parse --show-toplevel)/ci/linter/lib.sh"

FILES=()
lint_files_into FILES '\.ya?ml$' "$@"
[ "${#FILES[@]}" -gt 0 ] || { echo "lint-yaml: no YAML files to check"; exit 0; }

echo "lint-yaml: ${#FILES[@]} file(s)"
rc=0

need yamllint "apt-get install yamllint"
say "yamllint"
# Gate on the severity reported, not on the exit status. yamllint is unpinned and
# switches to its own GitHub output format on a runner, and the status it returns
# for a warnings-only run has differed between builds. `-f parsable` prints one
# shape everywhere. Findings go to stdout; a non-zero status with anything on
# stderr, or with no finding at all, means some file was not linted (bad config,
# unreadable file, traceback). Above 1 it was killed: 2 needs --strict.
yaml_rc=0
yaml_err="$(mktemp)"
yaml_out="$(yamllint -f parsable "${FILES[@]}" 2>"$yaml_err")" || yaml_rc=$?
yaml_msg="$(cat "$yaml_err")"
rm -f "$yaml_err"
[ -z "$yaml_out" ] || printf '%s\n' "$yaml_out"
[ -z "$yaml_msg" ] || printf '%s\n' "$yaml_msg" >&2
if [ "$yaml_rc" -gt 1 ] || { [ "$yaml_rc" -ne 0 ] && { [ -n "$yaml_msg" ] || [ -z "$yaml_out" ]; }; }; then
    die "yamllint did not finish (exit $yaml_rc)"
fi
# The severity field, not the text: a path may contain "[error]" too.
if grep -qE ':[0-9]+:[0-9]+: \[error\]' <<<"$yaml_out"; then rc=1; fi

WF=()
for f in "${FILES[@]}"; do
    case "$f" in .github/workflows/*) WF+=("$f") ;; esac
done
if [ "${#WF[@]}" -gt 0 ]; then
    need actionlint "go install github.com/rhysd/actionlint/cmd/actionlint@latest  (see install-linters.sh)"
    say "actionlint (${#WF[@]} workflow(s))"
    SHELLCHECK_OPTS=-Swarning \
        actionlint -ignore 'label ".+" is unknown' "${WF[@]}" || rc=1

    need zizmor "pipx install zizmor"
    say "zizmor (workflow security, pedantic)"
    zizmor --offline --persona=pedantic --no-progress "${WF[@]}" || rc=1
fi

exit "$rc"
