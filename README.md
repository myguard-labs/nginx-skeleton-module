# nginx-skeleton-module

[![CI](https://github.com/myguard-labs/nginx-skeleton-module/actions/workflows/ci.yml/badge.svg)](https://github.com/myguard-labs/nginx-skeleton-module/actions/workflows/ci.yml)
[![CI Deep](https://github.com/myguard-labs/nginx-skeleton-module/actions/workflows/ci-deep.yml/badge.svg)](https://github.com/myguard-labs/nginx-skeleton-module/actions/workflows/ci-deep.yml)

Skeleton from [deb.myguard.nl](https://deb.myguard.nl). Free to use. As shipped
it does nothing but burn CI minutes — clone it, rename it, and replace the scan
logic with your own before it's useful for anything.

It's a working nginx dynamic HTTP module plus the CI harness that the modules
in this org converged on — the build, the tests, the fuzzer and the workflows
are already wired.

The point of the skeleton is not the ~1000 lines of C. It is that the *gates* are
already correct: the traps below took several modules and several red-herring CI
reds to discover, and they are baked in here so the next module starts past them.

See [CHANGES](CHANGES) for what shipped in this skeleton over time. Tag a release
(`vN`) when the scan/module API changes in a way a cloned-and-renamed downstream
module would need to know about — not on every commit.

## Use it

```bash
git clone git@github.com:myguard-labs/nginx-skeleton-module.git nginx-foo-module
cd nginx-foo-module
rm -rf .git && git init

ci/tools/rename-module.sh foo      # skel -> foo everywhere, then delete the script

bash ci/tools/ci-build.sh nginx          # the version in .github/versions.env
TEST_NGINX_TIMEOUT=20 prove -v ci/t/
```

Then replace the rule table in `src/ngx_http_foo_scan.c` with whatever the
module actually does, and keep `ci/t/03-fp-negative.t` honest as you go.

## What's here

```text
config                     nginx addon config (both .c files + the header dep)
src/
  ngx_http_skel_module.c   nginx plumbing: conf, phases, body read, handler
  ngx_http_skel_scan.{c,h} the DECISION LOGIC — no nginx request state
ci/                        everything that only exists to test/build the module
  t/                       Test::Nginx: modes, scan, false-positive negatives
  tests/unit/              C unit tests of the scan core — no nginx, no network
    test_scan.c            boundary values: the cap, the seam, the hold window
    run.sh                 build (-Werror) + run; CC="gcc -m32" for a 32-bit check
  tests/tools/             tests of the CI tooling itself: bumpers, download checks
  fuzz/                    libFuzzer targets (scan, body) + dict + corpus + regressions/
  vendor/nginx-tests/      upstream nginx/nginx-tests submodule (lib/Test/Nginx.pm)
  tools/
    ci-build.sh            build nginx|angie × debug|asan|module|coverage
    nginx-tree.sh          locate a built tree (one parser, three consumers)
    test_runtime.py        live-server cases Test::Nginx cannot express
    coverage.sh            gcov/gcovr report over src/ only
    max-port.sh            prove a job's test port band is free and non-ephemeral
    ci-hang-guard.sh       capture backtraces before a job timeout kills the box
    soak.sh                sustained matching/benign storm under valgrind/ASan
    valgrind.supp          nginx-core-only suppressions
    rename-module.sh       skel -> your name (delete after use)
    sync-stamp.sh          content-hash the .github/ files an adopter copies
    versions-env.sh        validate-then-source .github/versions.env
    bump-versions.sh       refresh every upstream pin; what bump.yml runs
    open-bump-pr.sh        signed commit and pull request with what it changed
    bump-actions.sh        move `uses:` sha pins to the tag's newest release
    bump-actions.hold      actions the bumper must leave alone, with the reason
    bump-tools.sh          move the pinned PyPI linter versions, in every file
    fanalyzer.sh           gcc -fanalyzer over src/, on the build's own flags
  linter/                  local lint gate, mirrors the CI thresholds
    run-all.sh             every checker; what the pre-commit hook runs
    install-linters.sh     apt-get -> pipx -> cpan -> upstream binary
    fetch-actionlint.sh    the pinned actionlint, digest checked
    workflow_policy.py     repo-policy checks over .github/workflows/
    selftest.sh            negative controls for the gate itself
    fixtures/policy/       trees the policy checks must go RED on
  PROMPT.md                     adopt this standard in another module:
                                43 steps in eight phases (read one phase at a
                                time: ci/tools/prompt-section.sh <phase>)
.githooks/pre-commit       tracked commit gate (opt in: core.hooksPath)
.github/
  versions.env             version + sha256 pins, single source of truth
  scripts/                 load/compute/verify the pins; release-keys/ holds the
                           nginx and Angie signing keys a bump is checked against
  actions/build-cache/     composite action: restore the caches for one mode
  workflows/               the CI workflows, see below
```

### Four test layers, and why each exists

| Layer | Runs | Answers |
|---|---|---|
| `ci/tests/unit/` | no nginx, <1s | *what VALUE* does the scan core return at a named boundary — the cap, a piece seam, an open escape |
| `ci/t/` (Test::Nginx) | live nginx, one request at a time | does the module wire into the request correctly — modes, statuses, inheritance |
| `ci/tools/test_runtime.py` | live nginx, driven from outside | concurrency, the chunk seam through the real body handler, reload under load |
| `ci/fuzz/` | libFuzzer, two targets | does it CRASH, and does split input agree with whole input, on bytes nobody wrote by hand |

A fuzzer asserts invariants, not values; Test::Nginx cannot address a buffer
boundary; the unit tests cannot see nginx's chain buffers. Each layer covers what
the one above it structurally cannot.

`ci/t/` uses the same `Test::Nginx::Socket` framework as upstream nginx's own
[nginx-tests](https://github.com/nginx/nginx-tests) suite (vendored read-only
as a submodule at `ci/vendor/nginx-tests/` — `git submodule update --init` after
clone). If you've debugged upstream nginx tests before, the same env vars work
here: `TEST_NGINX_VERBOSE=1` for verbose Test::Nginx output, `TEST_NGINX_LEAVE=1`
to keep the temp server root around after a failing test for inspection.

### The one structural rule

**Decision logic goes in `*_scan.c`, taking `(u_char *, size_t)`. Only
`ngx_http_request_t` plumbing stays in `*_module.c`.**

That split is why `ci/fuzz/fuzz_scan.c` can link and drive the *real* code path
rather than a reimplementation of it. A fuzzer that tests a copy of the parser
tests nothing; it just drifts from production quietly and reports green.

## Linting

`ci/linter/` is the local half of CI: nginx source conventions, C, shell,
Python, Perl and workflow YAML, at the same thresholds the remote scanners
gate on. It runs from a tracked pre-commit hook so a finding costs two seconds
locally instead of a red PR.

```sh
ci/linter/install-linters.sh      # apt-get, then pipx/cpan for what apt lacks
git config core.hooksPath .githooks
ci/linter/run-all.sh              # or --staged, what the hook runs
```

Full setup (per-tool apt/pip/cpan commands, hook install, how the gate was
verified red, how to extend it): **[ci/linter/README.md](ci/linter/README.md)**.

`.githooks/pre-commit` replaces the `pre-commit`-framework hook if you enable
it — `core.hooksPath` makes git ignore `.git/hooks/` entirely. Pick one; the
linter README explains what each covers.

## CI

What runs on a pull request and what runs monthly: [.github/CI.md](.github/CI.md).
See [ci/README.md](ci/README.md) for the test layers, local commands and Rust
adapter guidance.

## Adopting this standard in another module

**[ci/PROMPT.md](ci/PROMPT.md).** Point a fresh session at it and a module path
— nothing else:

```text
Read /opt/myguard/labs/nginx-skeleton-module/ci/PROMPT.md and apply it to
/path/to/nginx-<name>-module.
```

42 flat-numbered steps in eight phases cover inventory, the linter toolchain, the
decision seam, the `ci/` layout, runner identity, long-runner demotion, workflows,
badges, one PR entry point, test layers, fuzzing, caching, PR speed, and proof that
each green gate bites. A step is a **unit of work, never a PR boundary**: the
whole job lands through **three target PRs** (6–16, 17–29, 30–42) plus one
feedback PR against this repo. Sonnet or a stronger model works one step at a time
on the current PR's shared branch. Two hard barriers sit inside the first PR —
runner identity (step 13) completes before the long-runner demotion, and step 15's
double-run proof completes before step 16 removes the last `pull_request:`
trigger. Every run starts at **phase 0**, which reads the target's `ci/.adopted`
stamp and routes to a full migration, a narrow re-alignment against a changed
prompt, or the drift probes alone — so a module that already adopted does not
re-run 43 steps. The mandatory aftermath runs after migration, forwarding, or a
no-op.

**Read one phase, not the file.** `ci/PROMPT.md` is ~2100 lines; a worker loads
the front matter plus its own phase via `ci/tools/prompt-section.sh <phase>`,
roughly a quarter of the whole. `--list` shows the phases, `--hash` computes the
`prompt_version` that phase 0 compares against.

It is a **merge into whatever CI the target already has**, not a greenfield
install — the target's tests, thresholds and extra gates survive; the layout,
ordering, naming and entry points become the standard's. A final section covers
the inverse job once a module is fully adopted: forwarding one later skeleton
change into it.

**Settle the runner question first** (step 13 of the prompt). No machine
myguard owns is named anywhere in these workflows: every `runs-on` reads the
`POOL` repo variable, falling back to `ubuntu-latest` when it is unset. An
adopter that owns no self-hosted pool therefore needs no workflow edit at all —
leave `POOL` unset and every job runs GitHub-hosted. An adopter that owns
one sets `POOL` to its own label set in the repo's Actions variables, and turns
`SELF_HOSTED_ALLOWED` on in `workflow_policy.py` so the runner check accepts the
self-hosted selector.

Everything else — the drift classes, the probe shapes, anchor resolution, what
to record in the target's memory mirror — is in
**[ci/PROMPT.md](ci/PROMPT.md)**. It is deliberately the only copy; a summary
here would be a second thing to keep in sync.

## Requirements

Build: `build-essential curl libpcre2-dev zlib1g-dev`
Tests: `cpanminus` + `cpanm Test::Nginx`
Fuzz: `clang` (needs `-fsanitize=fuzzer`)
Soak: `valgrind`
Lint: `ci/linter/install-linters.sh` (shellcheck, cppcheck, flawfinder,
yamllint, clang-tidy, perlcritic, ruff, semgrep, codespell, actionlint,
zizmor, Test::Nginx)

## See also

- [Introduction article on deb.myguard.nl](https://deb.myguard.nl/articles/nginx-skeleton-module/)
  — the tour: the structural rule, the four test layers, and the green-gates-that-
  verify-nothing list, written for someone who has not read this README.
- [nginx-test-harness](https://github.com/myguard-labs/nginx-test-harness) — fd and
  cycle-pool leak testing in C, for the leak class the sanitizers here cannot see.
- [Where to find us](https://deb.myguard.nl/where-to-find-us/) — all our repos,
  packages and Docker images in one place.

## Contributing

Bugs, feature requests, PRs: see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

BSD-2-Clause (same terms as nginx and Angie) — see [LICENSE](LICENSE).

Vendored third-party code keeps its own license: `ci/vendor/nginx-tests/` is the
upstream nginx test suite, BSD-2-Clause (Copyright (C) 2008-2011 Maxim Dounin,
Copyright (C) Nginx, Inc.).
