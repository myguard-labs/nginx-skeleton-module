#!/usr/bin/env bash
# ci/linter/selftest.sh -- negative controls for the lint gate itself.
#
# The gate is the thing that decides whether everything else is allowed to
# land, so "the gate ran and said clean" has to be distinguishable from "the
# gate ran nothing and said clean". That distinction is not observable from a
# green lint job: a selector typo used to make run-all.sh print
# "== all linters clean ==" and exit 0 having executed zero checkers.
#
# Every case here asserts the FAILING direction -- a check that only ever
# asserts the passing direction cannot detect its own disarming.
#
# Usage:  ci/linter/selftest.sh
# Exit:   0 all controls held, 1 one or more did not.
#
# Runs in a few seconds: no case needs a real checker (LINT_ONLY values are bogus
# or rejected before dispatch, tools are stubs), so no linter has to be installed.
#
# Extend: add a case() line. Keep each case asserting a specific exit status,
# and prefer a case where the OLD, broken behaviour would have passed.

set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 2

rc=0

# case <expected-exit> <description> -- command...
case_() {
    local want="$1" desc="$2"; shift 2
    local out got
    out="$("$@" 2>&1)"; got=$?
    if [ "$got" -eq "$want" ]; then
        echo "ok   $desc (exit $got)"
    else
        echo "FAIL $desc: expected exit $want, got $got" >&2
        echo "$out" | sed 's/^/       | /' >&2
        rc=1
    fi
}

# The regression itself: an unmatched selector must be "could not run" (2),
# not "clean" (0).
case_ 2 "unknown LINT_ONLY exits 2" \
    env LINT_ONLY=nosuchchecker ci/linter/run-all.sh

# ...including when only SOME of the listed names are bogus in a way that
# leaves nothing selected.
case_ 2 "LINT_ONLY of only-bogus names exits 2" \
    env LINT_ONLY="c-lang shellscript" ci/linter/run-all.sh

# The error names the offending value and the known checkers, or nobody can
# act on it.
# Captured first, not piped into grep: `set -o pipefail` would otherwise hand
# the pipeline run-all.sh's exit 2 and the assertion would read as failed no
# matter what the message said.
msg="$(env LINT_ONLY=nosuchchecker ci/linter/run-all.sh 2>&1)"
if printf '%s\n' "$msg" | grep -q 'matched no checker; known: .*sh'; then
    echo "ok   unmatched-selector message names value and known checkers"
else
    echo "FAIL unmatched-selector message is not actionable" >&2
    rc=1
fi

# Positive control: the selector still selects. --list is used rather than a
# real run so this stays independent of which linters are installed.
case_ 0 "--list works" ci/linter/run-all.sh --list

# ----------------------------------------------------------------------------
# workflow_policy.py -- the red path of each policy check.
#
# Every fixture below encodes a bypass that VALID YAML used to walk straight
# through while the checks parsed workflows by regex. Each was verified in both
# directions when it was written: red on the current parser, green on the
# regex one. They are committed rather than planted in .github/workflows/ at
# runtime so no cleanup failure can leave a probe workflow in the live tree.
#
# Extend: add a fixture directory with its own .github/workflows/ and a README
# stating which bypass it encodes, then a policy_ line here.

policy_() {  # policy_ <expected-exit> <fixture> <subcommand>
    local want="$1" fixture="$2" cmd="$3"
    case_ "$want" "policy $cmd: $fixture" \
        env "WORKFLOW_POLICY_ROOT=ci/linter/fixtures/policy/$fixture" \
        python3 ci/linter/workflow_policy.py "$cmd"
}

# policy_msg_ <fixture> <subcommand> <grep-ere> -- red, and red for the STATED
# reason.
#
# Exit status alone cannot tell a finding from a crash: an uncaught
# AttributeError also exits 1, so a fixture asserting only `1` stays green when
# the branch it covers is replaced by a traceback. That is not hypothetical --
# deleting the `isinstance(spec, dict)` guard in check_secrets() made
# secrets-untyped die on `None.get()` and every exit-1 control still passed.
# Use this wherever the guard under test is what stops a crash.
#
# Captured first, not piped: pipefail would hand the pipeline the checker's
# exit 1 and the assertion would read as failed whatever the message said.
policy_msg_() {
    local fixture="$1" cmd="$2" want_re="$3" out got
    out="$(env "WORKFLOW_POLICY_ROOT=ci/linter/fixtures/policy/$fixture" \
        python3 ci/linter/workflow_policy.py "$cmd" 2>&1)"; got=$?
    if [ "$got" -eq 1 ] && printf '%s\n' "$out" | grep -qE "$want_re"; then
        echo "ok   policy $cmd: $fixture (finding, not a crash)"
    else
        echo "FAIL policy $cmd: $fixture: expected exit 1 matching /$want_re/, got $got" >&2
        printf '%s\n' "$out" | sed 's/^/       | /' >&2
        rc=1
    fi
}

# THE control that makes the rest mean anything: a fixture tree that is simply
# a valid workflow must be GREEN on all three. Without it, a red on any bypass
# fixture could be the fixture shape rather than the bypass.
policy_ 0 clean runners
policy_ 0 clean ports
policy_ 0 clean docs
# Deliberately NO `policy_ 0 clean cadence`: the clean fixture has no
# workflow_call member, so that line would assert green over an empty set --
# vacuous, and indistinguishable from the check being broken. The green control
# for cadence is member-with-push-ok below, which has a member to clear.

# A `.yaml` workflow was invisible to every check: unchecked runner, unchecked
# ports, undocumented gate.
policy_ 1 bypass-yaml-extension runners
policy_ 1 bypass-yaml-extension docs
policy_msg_ docs-dead-table-row docs 'gone\.yml'

# `on: [pull_request]` / `on: pull_request` are the same trigger as the mapping
# form; both used to skip the runner-trust check, as did an inline
# pull_request_target.
policy_ 1 bypass-inline-events runners

# `runtime:  # comment` used to yield zero jobs, so a runtime-bearing job with
# no port band reported "no runtime-bearing jobs" and exit 0.
policy_ 1 bypass-commented-job-key ports

# A band verifier placed BELOW the first binder. Declaration, pass-through and
# uniqueness all hold, so the presence checks stay green -- this repo's own
# build-test.yml sat in exactly this shape until 2026-08-02.
policy_ 1 verify-after-bind ports

# A job whose only binder is `prove` (not ci/tools/test_runtime.py) used to be
# exempt from the "declare TEST_BASE_PORT" requirement, even though `prove` is
# already a BINDERS member and the ordering check already treats it as one.
# Found downstream as a failed negative control: deleting a prove-only job's
# band left this check green.
policy_ 1 prove-only-binder-exempt ports

# The other half of the same defect: a prove job may declare a unique band,
# satisfy every check above, and still bind 1984, because Test::Nginx reads
# TEST_NGINX_PORT and has never heard of TEST_BASE_PORT. The driver's
# pass-through guard is keyed on starts_runtime, so it never covered `prove`.
policy_ 1 prove-band-not-passed-through ports
policy_ 1 prove-band-other-name ports
policy_msg_ script-binder-exempt ports '2 finding'
policy_msg_ overlapping-port-bands ports 'claims TEST_BASE_PORT 19232'
policy_ 1 prove-randomize-off ports
policy_ 1 binder-after-quoted-hash ports
policy_ 1 binder-after-syntax-check ports

# A workflow_call member with a trigger of its own runs twice, and BOTH runs are
# green, so nothing else in the toolchain notices. The -ok fixture is the same
# file without the second trigger.
policy_ 1 member-with-push cadence
policy_ 1 member-with-schedule cadence
policy_ 0 member-with-push-ok cadence

# A manual run passes numbers as text, and the called workflow then never starts.
policy_msg_ inputs-number-as-text inputs '2 finding'
policy_ 0 inputs-number-ok inputs

# The three ways a secret goes missing between a caller and a member, none of
# which fails anything at the time it is introduced. `inherit` is green and
# merely over-broad; an untyped declaration starts the call with an empty
# string; an undeclared secret is dropped at the boundary while both halves
# read as correct in isolation. These run as a GROUP with secrets-typed-ok:
# this repo declares no secrets, so without a green fixture that DOES, the
# three reds would be equally consistent with "any mention of a secret is
# flagged" -- and the live check would be asserting green over an empty set.
policy_ 1 secrets-inherit secrets
# The same defect one repository over. The caller loop filtered to local
# members BEFORE judging `inherit`, so a call to
# `owner/repo/.github/workflows/x.yml@ref` was skipped -- the case where
# `inherit` is WORST, since the secret set crosses a repository boundary to a
# moving ref. Distinct from secrets-inherit: reordering that filter back below
# the inherit branch leaves the local fixture red and only this one green.
policy_ 1 secrets-inherit-external secrets
# The third case that filter used to swallow: an external call whose `secrets:`
# is neither a mapping nor `inherit`. `inherit` was hoisted above the filter,
# but the SHAPE check stayed below it, so `secrets: false` on an external member
# reported clean over a caller GitHub refuses to start. Exit 2, not 1 -- an
# uninterpretable `secrets:` means the check did not run over that call, so
# policy_msg_ (which hardcodes exit 1) cannot assert this one. Moving the shape
# check back below `if not local` turns this fixture green while every other
# secrets fixture stays exactly as it is.
policy_ 2 secrets-malformed-external secrets
# Message-asserted: a null spec is exactly the input that crashes `.get()` if
# the isinstance guard is removed, and a traceback also exits 1.
policy_msg_ secrets-untyped secrets 'declares secret .* untyped'
# secrets-optional is NOT redundant with secrets-untyped. Disarming the
# `required is not True` test left secrets-untyped red anyway -- it trips the
# missing-key branch -- so the value test had no control of its own. A mutant
# that survives is a branch nothing is gating.
policy_ 1 secrets-optional secrets
# ...and secrets-no-required-key is not redundant with EITHER. `NAME:` with
# nothing under it parses to null, and null `is not True`, so the value branch
# covers secrets-untyped even when the missing-key branch is deleted. Only a
# spec that is a real mapping without the key separates the two.
policy_ 1 secrets-no-required-key secrets
policy_ 1 secrets-undeclared secrets
policy_ 1 secrets-undeclared-scalar secrets
# The mirror of secrets-undeclared, and the direction the check missed when
# first written: member requires it, caller wires nothing.
policy_ 1 secrets-required-not-wired secrets
policy_ 0 secrets-typed-ok secrets

# A mistyped pool label in a schedule-only workflow. The trust half of the
# runners check does not apply to a workflow no fork can reach, and skipping it
# used to skip the LABEL membership test with it -- while actionlint, the only
# other thing that reads runner labels, stays silent on the `fromJSON(...)`
# selectors this repo uses everywhere. Six selectors in bump.yml and ci-deep.yml
# had no label checking at all. These two run as a PAIR: the -ok fixture is the
# same file spelled correctly, and without it the red below is equally
# consistent with "every non-PR-reachable workflow is now flagged".
policy_ 1 schedule-only-runner-labels runners

# The -ok fixture is checked through a TEMPORARY COPY whose selector is
# regenerated from workflow_policy.py, rather than against the tracked file's
# hardcoded selector. A hosted-only adopter, which step 13 tells to turn
# SELF_HOSTED_ALLOWED off, otherwise sees this
# POSITIVE control fail against a selector the fixture still spells the
# skeleton's way: correct behaviour, confusing symptom, and it cost the
# nginx-cache-turbo-module adoption a debugging detour on 2026-08-10.
#
# A COPY, not the tracked file: a selftest that rewrites a tracked fixture
# leaves the tree dirty on every run, and a test which mutates the repo it is
# testing is a worse problem than the stale fixture it fixes.
ok_src="ci/linter/fixtures/policy/schedule-only-runner-labels-ok"
selector_rc=0
python3 ci/linter/fixture-selector.py >/dev/null || selector_rc=$?
if [ "$selector_rc" -eq 0 ] && [ -d "$ok_src" ]; then
    ok_tmp="$(mktemp -d "${TMPDIR:-/tmp}/lint-okfix.XXXXXX")"
    cp -r "$ok_src/." "$ok_tmp/"
    python3 ci/linter/fixture-selector.py --write \
        "$ok_tmp/.github/workflows/nightly.yml"
    case_ 0 "policy runners: schedule-only-runner-labels-ok (selector from workflow_policy)" \
        env "WORKFLOW_POLICY_ROOT=$ok_tmp" \
        python3 ci/linter/workflow_policy.py runners
    rm -rf "$ok_tmp"
elif [ "$selector_rc" -ne 3 ]; then
    echo "FAIL policy runners: no positive control: selector exit $selector_rc, or $ok_src is gone" >&2
    rc=1
else
    # Hosted-only repo: SELF_HOSTED_ALLOWED is off, so there is no approved
    # self-hosted selector for a positive control to assert. Say so rather
    # than silently skipping -- a control that vanishes is the failure mode
    # this whole file exists to catch.
    echo "skip policy runners: schedule-only-runner-labels-ok (SELF_HOSTED_ALLOWED off: hosted-only)"
fi

# The selector without the fork test, in a called workflow: a fork gets the pool.
policy_ 1 fork-gets-pool runners

# WIRING CONTROLS. These assert that a checker is reachable at all, which is a
# weaker claim than "it goes red on a defect" -- the red-direction probes need
# real tools and live in each checker's header instead, so this file keeps its
# no-linter-required property. They exist because both failures below were
# silent: a checker nobody dispatches and a hook nobody runs look exactly like a
# clean tree.
#
# core.hooksPath REPLACES .git/hooks/, so `pre-commit install` writes a file git
# never reads. Measured 2026-08-02: trailing whitespace and a missing final
# newline committed clean past the hooks whose only job is those two things.
# .githooks/pre-commit therefore has to invoke pre-commit itself.
case_ 0 "the commit hook invokes the pre-commit-config hooks" \
    grep -q '^ *pre-commit run' .githooks/pre-commit

# run-all.sh dispatches by glob, so a checker that is not executable, or is
# named outside the lint-*.sh pattern, is silently not run.
# Every glob-discovered checker is named in lint.yml's LINT_ONLY.
#
# run-all.sh picks checkers up by glob, but CI narrows the run to an explicit
# allowlist, and nothing connected the two: a checker added to ci/linter/ ran
# locally and in the pre-commit hook while being silently absent from every PR.
# That is not a hypothetical -- ci-cadence shipped in 2026-08-06 and had never
# run remotely when this control was written. A gate that runs everywhere except
# the merge path is the one place it is load-bearing.
missing=""
only="$(sed -n 's/^ *LINT_ONLY: *//p' .github/workflows/lint.yml)"
for s in ci/linter/lint-*.sh; do
    n="${s#ci/linter/lint-}"; n="${n%.sh}"
    # "c" is deliberately excluded in CI (see lint.yml's header): the src/
    # scanners run in security-scanners.yml instead.
    [ "$n" = "c" ] && continue
    printf '%s\n' "$only" | tr ' ' '\n' | grep -qx "$n" || missing="$missing $n"
done
if [ -z "$missing" ]; then
    echo "ok   every checker is named in lint.yml LINT_ONLY"
else
    echo "FAIL checkers absent from lint.yml LINT_ONLY:$missing" >&2
    echo "       | they run locally and in the hook, but never on a PR" >&2
    rc=1
fi

# DISCOVERY CONTROLS. A git that cannot list files must be "could not run" (2) in
# every wrapper. The stub still answers rev-parse, which the wrappers need to
# find lib.sh.
nogit="$(mktemp -d "${TMPDIR:-/tmp}/lint-nogit.XXXXXX")" || exit 2
cat > "$nogit/git" <<'STUB'
#!/usr/bin/env bash
[ "$1" = rev-parse ] && { echo "$LINT_SELFTEST_ROOT"; exit 0; }
exit 128
STUB
chmod +x "$nogit/git"
for s in ci/linter/lint-*.sh; do
    case_ 2 "$(basename "$s"): failed file discovery is exit 2, not clean" \
        env "PATH=$nogit:$PATH" "LINT_SELFTEST_ROOT=$ROOT" LINT_MODE=all "$s"
done

# yamllint is gated on the severity it prints, so a yamllint that dies without
# printing any must not read as clean. The -ok half shows the stub itself passes.
printf '#!/bin/sh\nexit "$YAMLLINT_RC"\n' > "$nogit/yamllint"
chmod +x "$nogit/yamllint"
rm "${nogit:?}/git"
for want in 0 2; do
    case_ "$want" "lint-yaml: yamllint exiting ${want/2/1} with no output is exit $want" \
        env "PATH=$nogit:$PATH" "YAMLLINT_RC=${want/2/1}" \
        ci/linter/lint-yaml.sh .yamllint.yml .pre-commit-config.yaml
done
# ...nor one that prints a warning for the first file and dies on the second.
printf '#!/bin/sh\necho "a.yml:1:1: [warning] x (y)"\necho "cannot read b.yml" >&2\nexit 1\n' > "$nogit/yamllint"
case_ 2 "lint-yaml: yamllint dying after a warning is exit 2" \
    env "PATH=$nogit:$PATH" ci/linter/lint-yaml.sh .pre-commit-config.yaml
printf '#!/bin/sh\necho "a.yml:1:1: [warning] x (y)"\nexit 137\n' > "$nogit/yamllint"
case_ 2 "lint-yaml: yamllint killed after a warning is exit 2" \
    env "PATH=$nogit:$PATH" ci/linter/lint-yaml.sh .pre-commit-config.yaml
# A codespell that cannot run is not a spelling mistake (65).
for want in 1 2; do
    printf '#!/bin/sh\nexit %s\n' "${want/1/65}" > "$nogit/codespell"
    chmod +x "$nogit/codespell"
    case_ "$want" "lint-spelling: codespell exiting ${want/1/65} is exit $want" \
        env "PATH=$nogit:$PATH" ci/linter/lint-spelling.sh README.md
done
rm -rf "${nogit:?}"

# A wrong name beside a good one would silently drop that check.
case_ 2 "run-all: an unknown name in LINT_ONLY is exit 2" \
    env LINT_ONLY="docs-drift no-such-check" ci/linter/run-all.sh

# The commit hook without its pre-commit config: run-all.sh is stubbed green, so
# only the missing file can turn it red.
hookroot="$(mktemp -d "${TMPDIR:-/tmp}/lint-hook.XXXXXX")" || exit 2
# Run from a hook, GIT_INDEX_FILE and friends would aim the git calls below at the
# caller's index; -C does not clear them.
# shellcheck disable=SC2046  # a list of variable names
unset $(git rev-parse --local-env-vars)
git -C "$hookroot" init -q
mkdir -p "$hookroot/ci/linter" "$hookroot/bin"
printf '#!/bin/sh\nexit 0\n' | tee "$hookroot/ci/linter/run-all.sh" > "$hookroot/bin/pre-commit"
chmod +x "$hookroot/ci/linter/run-all.sh" "$hookroot/bin/pre-commit"
hook_() { (cd "$hookroot" && PATH="$hookroot/bin:$PATH" bash "$ROOT/.githooks/pre-commit"); }
case_ 2 "commit hook: a missing .pre-commit-config.yaml blocks" hook_
touch "$hookroot/.pre-commit-config.yaml"
case_ 2 "commit hook: an untracked .pre-commit-config.yaml blocks" hook_
git -C "$hookroot" add .pre-commit-config.yaml
case_ 0 "commit hook: passes once the config is there" hook_

# Git normally quotes non-ASCII and newline bytes. Verify the wrapper passes
# the original paths to ShellCheck and skips vendored shell files.
first=$'check \u00e9.sh'
second=$'second\nnewline.sh'
dash='-check.sh'
mkdir "$hookroot/vendor"
touch "$hookroot/$first" "$hookroot/$second" "$hookroot/$dash" "$hookroot/vendor/excluded.sh"
git -C "$hookroot" add -- "$dash" "$first" "$second" vendor/excluded.sh || exit 2
cp "$ROOT"/ci/linter/{lib.sh,run-all.sh,lint-sh.sh} "$hookroot/ci/linter/" || exit 2
cat > "$hookroot/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
shift 3 # -S warning -x
[[ "$#" -eq 3 && "$1" == "./$DASH" && "$2" == "$FIRST" && "$3" == "$SECOND" ]]
STUB
chmod +x "$hookroot/bin/shellcheck"
# The empty-selection path also exits 0, so require evidence the tool ran.
# shellcheck disable=SC2329 # called through case_
path_check_() {
    local mode="$1" out; shift
    out="$(cd "$hookroot" && FIRST="$first" SECOND="$second" DASH="$dash" LINT_MODE="$mode" \
        LINT_ONLY=sh PATH="$hookroot/bin:$PATH" "$@")" || return 1
    grep -qx 'lint-sh: 3 file(s)' <<<"$out"
}
case_ 0 "lint: tracked paths reach ShellCheck intact" path_check_ all ci/linter/run-all.sh
case_ 0 "lint: explicit paths reach ShellCheck intact" \
    path_check_ all ci/linter/run-all.sh "$dash" "$first" "$second"
case_ 0 "commit hook: staged paths reach ShellCheck intact" \
    path_check_ all bash "$ROOT/.githooks/pre-commit"
rm -rf "${hookroot:?}"

# --staged judges the commit, not the worktree: here the index has a second trigger.
staged="$(mktemp -d "${TMPDIR:-/tmp}/lint-staged.XXXXXX")" || exit 2
mkdir -p "$staged/ci" "$staged/.github/workflows"
cp -r ci/linter "$staged/ci/"
git -C "$staged" init -q
printf 'on: [workflow_call, push]\njobs: {}\n' > "$staged/.github/workflows/m.yml"
git -C "$staged" add -A
printf 'on: [workflow_call]\njobs: {}\n' > "$staged/.github/workflows/m.yml"
staged_() { (cd "$staged" && LINT_MODE="$1" ci/linter/lint-ci-cadence.sh); }
case_ 1 "lint-ci-cadence --staged reads the index" staged_ staged
case_ 0 "lint-ci-cadence reads the worktree otherwise" staged_ all
rm -rf "${staged:?}"

case_ 0 "lint-spelling is dispatched by run-all.sh" \
    bash -c 'ci/linter/run-all.sh --list | grep -q lint-spelling.sh'

# PROMPT.md step citations. The checker resolves "step N" against the step
# headings, so both failing directions have to be asserted from a tree where
# the defect is present. The real tree is clean, which proves nothing on its
# own: a checker that never finds anything and a checker that cannot find
# anything print the same line.
#
# Fixtures are GENERATED into a temp root rather than committed: a fixture
# PROMPT.md carrying a deliberate gap is a 2100-line near-duplicate of the real
# spec, and the next person to edit the real one would have to remember to
# leave the broken copy broken. The generated pair is small enough to read.
promptroot="$(mktemp -d "${TMPDIR:-/tmp}/lint-prompt.XXXXXX")" || exit 2
# Trapped, not merely rm'd at the end of the block: a case_ failure or a Ctrl-C
# before the cleanup line leaves the generated tree in TMPDIR forever. One trap
# covers both temp roots this file makes -- `trap ... EXIT` REPLACES any earlier
# EXIT trap rather than adding to it, so the badroot trap further down would
# otherwise silently drop this one.
badroot=""
trap 'rm -rf "$promptroot" ${badroot:+"$badroot"}' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [ -f ci/linter/lint-prompt-steps.py ]; then # only the skeleton has a PROMPT.md
mkdir -p "$promptroot/ci"
printf '## 1 — First\n## 2 — Second\n## 3 — Third\n' > "$promptroot/ci/PROMPT.md"

# Dangling: cites a step above the last one defined.
printf 'See step 9 for details.\n' > "$promptroot/README.md"
# A scratch directory can be inside another repository. Give this fixture its
# own index so the checker always discovers its README.
git -C "$promptroot" init -q || exit 2
git -C "$promptroot" add -- README.md || exit 2
case_ 1 "prompt-steps: a citation above the last step is a finding" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py

# The positive control for the pair. Without it, the red above is equally
# consistent with "every citation is now flagged".
printf 'See step 2 for details.\n' > "$promptroot/README.md"
case_ 0 "prompt-steps: a citation naming a real step is clean" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py

# The citation is pinned to step 1, which EVERY fixture below defines, so the
# two sequence controls can only go red through the branch they name. Left at
# "step 2" this was a false control: the gap fixture defines 1 and 3, so the run
# also exits 1 down the dangling-citation path, and deleting the gap check
# outright still printed ok. Verified by mutation 2026-08-13.
printf 'See step 1 for details.\n' > "$promptroot/README.md"

# A hole in the sequence -- how a half-finished renumber leaves the file.
printf '## 1 — First\n## 3 — Third\n' > "$promptroot/ci/PROMPT.md"
case_ 1 "prompt-steps: a gap in the step sequence is a finding" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py

# A lettered step sits after its number and does not stand in for it.
printf '## 1 — First\n## 2a — Extra\n## 3 — Third\n' > "$promptroot/ci/PROMPT.md"
case_ 1 "prompt-steps: 2a does not fill the gap left by 2" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py
printf '## 1 — First\n## 2 — Second\n## 2a — Extra\n## 3 — Third\n' > "$promptroot/ci/PROMPT.md"
case_ 0 "prompt-steps: 2a after 2 is clean" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py

# Two headings answering to one citation.
printf '## 1 — First\n## 2 — Second\n## 2 — Also second\n' > "$promptroot/ci/PROMPT.md"
case_ 1 "prompt-steps: a duplicate step number is a finding" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py

# The heading convention itself changing must be "could not run" (2), never a
# clean pass and never a flood of dangling-citation findings against an empty
# step set. This is the disarming case: rewrite the headings and a naive
# checker reports every citation in the repo, which reads as noise and gets the
# gate deleted.
printf '### 1 : First\n### 2 : Second\n' > "$promptroot/ci/PROMPT.md"
case_ 2 "prompt-steps: no recognisable step headings is exit 2, not clean" \
    env PROMPT_STEPS_ROOT="$promptroot" \
    python3 ci/linter/lint-prompt-steps.py
fi

# Unparsable YAML is "could not run" (2), never "clean" -- GitHub may still
# read a file this parser rejects, so a verdict over the rest of the tree would
# be unsupported. Fixture is generated: a committed broken-YAML file would trip
# yamllint on the real tree.
# Assigned into the variable the EXIT trap above already covers; a second
# `trap ... EXIT` here would replace that one and leak $promptroot.
badroot="$(mktemp -d)"
mkdir -p "$badroot/.github/workflows"
printf 'on: [pull_request\njobs: {\n' > "$badroot/.github/workflows/broken.yml"
case_ 2 "policy runners: unparsable YAML is exit 2, not clean" \
    env "WORKFLOW_POLICY_ROOT=$badroot" python3 ci/linter/workflow_policy.py runners

if [ "$rc" -eq 0 ]; then
    echo "== lint gate selftest: all controls held =="
else
    echo "== lint gate selftest: FAILED ==" >&2
fi
exit "$rc"
