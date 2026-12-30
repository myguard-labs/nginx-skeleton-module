# Contributing

Thank you for contributing — genuinely. Small modules like this live or die
on people who show up with a patch, a bug report, or an awkward question.
You are welcome here.

That said: this document is not decoration. Every rule below exists because
someone (usually us) broke something in a way that took a weekend to clean
up. Read it once before your first PR and you will save us both a round
trip. Break the rules and CI will catch you anyway — the robots are
patient, but they do not negotiate.

If anything here is unclear, **ask**. Asking early is a sign you're doing it
right, not that you're slow. Open an issue, open a draft PR, or mail
**github@myguard.nl**. We answer, and we mentor — everyone who works on
this code started by not knowing nginx internals either.

This repo is a **template** — the skeleton other modules in the org are
cloned from (see `ci/tools/rename-module.sh`). If you're improving the skeleton
itself, keep changes generic: anything specific to one module's logic
belongs in that module's own fork, not here.

## TL;DR checklist

- [ ] One feature or fix per PR — no stacked PRs, no drive-by refactors.
- [ ] Code follows nginx style and matches the code around it.
- [ ] Every new feature or bugfix ships a test in the same PR.
- [ ] README updated in the same PR if behaviour changed.
- [ ] All CI checks green. No skipping, no "it works on my machine".
- [ ] Commit messages: imperative subject, body explains *why*.
      No AI co-author trailers.

## How CI works here

A pull request runs `ci.yml`: quick checks of what you changed, on nginx mainline.
The slow checks run monthly in `ci-deep.yml`; a maintainer can start them on your
branch. The [table in .github/CI.md](.github/CI.md) says what runs where. In short:

- **Lint** — the `ci/linter/` checks. Run `ci/linter/run-all.sh` before you push and
  this one is green on arrival.
- **Build & Test** — builds the module, checks that it loads and refuses a bad
  config, then runs the unit tests (`ci/tests/unit/`: boundary values, no nginx),
  Test::Nginx (`ci/t/`) and the runtime suite (`ci/tools/test_runtime.py`:
  concurrency, chunk seams, reload under load).
- **Security scanners** — static analysis of `src/`.
- **A/UBSan** — the same tests on a server built with AddressSanitizer and
  UndefinedBehaviorSanitizer. If it complains, the bug is real: fix it, don't
  suppress it.
- **Fuzz replay** — feeds every past crash and the corpus to the parsers.

CI Deep adds Angie and nginx stable, 32-bit unit tests, long request storms under
ASan, Memcheck and Helgrind, hours of fuzzing, CodeQL and a coverage report.
Memcheck does not see a use-after-free inside a live nginx pool; ["Traps baked in"](.github/CI.md#traps-baked-in) explains why.

Your PR merges when **all** checks are green. If a gate fails and you
believe the gate is wrong, say so in the PR — with evidence, not vibes.
["Traps baked in"](.github/CI.md#traps-baked-in) documents
every non-obvious CI gotcha already discovered here — read it before
touching `.github/workflows/` or `ci/tools/ci-build.sh`.

## Coding conventions

- **nginx style.** This is an nginx module: follow the
  [nginx style guide](https://nginx.org/en/docs/dev/development_guide.html#code_style)
  — 4-space indents, `ngx_` types (`ngx_int_t`, `ngx_str_t`, …), K&R-ish
  bracing as used by nginx core, `/* comments */`.
- **Match the surrounding code.** When in doubt, the file you are editing
  is the style guide. A patch that reads like the code around it is a
  patch we can review quickly.
- **The one structural rule:** decision logic goes in `*_scan.c`, taking
  `(u_char *, size_t)` — no `ngx_http_request_t` in that file. Only nginx
  plumbing (conf, phases, body read, handler) stays in `*_module.c`. That
  split is why `ci/fuzz/fuzz_scan.c` can link and drive the *real* code path
  instead of a reimplementation that quietly drifts from production.
- **Memory comes from pools.** Allocate from the request/config pool
  (`ngx_palloc`) unless you have a documented reason not to. If you
  `malloc`, you own the cleanup handler.
- **Handle every error path.** nginx runs for months; "can't happen"
  happens. Check return values, log with `ngx_log_error`, fail closed.
- **Comments explain *why*, not *what*.** A surprising nginx-internals
  fact, a footgun, a rejected alternative — write it down at the call
  site or in the README. No undocumented behaviour ships.

## Tests

Every function and every feature gets a test **in the same PR** that adds
it. Not a follow-up PR. Not "later". Same PR.

- New parser or handler → a `ci/t/*.t` Test::Nginx test exercising it,
  including the ugly inputs (empty, oversized, malformed, truncated).
- Bug fix → a regression test that **fails before the fix and passes
  after**. That's the proof the test actually tests something.
- New match rule → a false-positive negative in `ci/t/03-fp-negative.t`, in the
  same commit. A rule with no negative is one nobody has proved is safe to
  ship.
- New input parser → a libFuzzer target in `ci/fuzz/`.
- New boundary constant, cap or seam → a case in `ci/tests/unit/test_scan.c`
  asserting the value on BOTH sides of it. One side alone also passes on an
  implementation that does nothing.
- New behaviour that only appears under concurrency, across chunk boundaries,
  or across a reload → a case in `ci/tools/test_runtime.py`. Test::Nginx cannot
  express any of the three.

**Every test states the mutation it was seen failing against.** Break the code
it claims to guard, confirm it goes red, restore, and record the mutation in a
comment (`ci/tests/unit/run.sh`'s header is the model — including the two
mutations that SURVIVE and why, because an honest limit written down beats a
claim nobody checked). A test that has never failed is not known to be a test.

Coverage is reported by `ci/tools/coverage.sh` in `ci-deep.yml` and is
deliberately **not** a gate: the cheapest way to move a percentage is to write
tests that touch lines and assert nothing, which is the opposite of the rule
above.

Look at the existing tests in `ci/t/` and put yours next to them. A PR that
adds code without a test will not be merged, and yes, we check.

## Pull requests

- **One feature or issue per PR.** The title says what it does. If a PR
  grows a second concern, split it.
- **No stacked PRs.** Every PR branches from and targets the default
  branch independently. Stacks fall over the moment PR #1 gets review
  changes, and untangling them costs more than the stacking saved.
- **Open an issue first** for anything non-trivial; the PR references it
  (`Closes #N`).
- **Keep it reviewable in one sitting.** Small PRs merge fast; 2000-line
  PRs grow moss while we find an afternoon to do them justice.
- **Update the README in the same PR** when behaviour, directives, or
  defaults change. The README must never lag the default branch.
- The default branch is protected by convention: changes land via PR with
  green CI, not direct push.

## Commits

- Imperative subject line ("add X", "fix Y"), ≤ 72 chars.
- Body explains *why* — the design choice made and what was rejected.
- No AI co-author trailers. None.

## Ask for help

Stuck on nginx internals? Not sure where a test belongs? Fuzzer output
looks like hieroglyphics? Ask. Open a draft PR with what you have and say
what you're unsure about — a draft PR full of questions is a perfectly
good contribution. We would much rather spend ten minutes pointing you in
the right direction than review a week of effort aimed at the wrong wall.

## Contact

Questions, security reports, or anything that doesn't fit an issue:
**github@myguard.nl**
