# CI

CI, CI Deep and the weekly version bump can start independently. They invoke
reusable members through `workflow_call`.

- **`ci.yml`, on a pull request:** quick checks of what the change touches, on nginx
  mainline. A documentation change selects the lint job, including tooling
  self-tests. Manual dispatch selects all PR checks.
- **`ci-deep.yml`, monthly and by hand:** timed fuzzing, soaks, reports, and the
  nginx mainline, nginx stable and Angie build matrix. To run it on a branch:
  `gh workflow run ci-deep.yml --ref BRANCH`, with `-f part=fuzz` for one part.

| Workflow | Pull request | CI Deep |
|---|---|---|
| `lint.yml` | always: the `ci/linter/` checks and the tests of the CI tooling | |
| `build-test.yml` | nginx mainline: build, the module loads, bad config is refused, strict `-Werror` compile, unit tests, Test::Nginx, runtime suite (concurrency, chunk seams, reload under load) | also nginx stable and Angie, and 32-bit unit tests |
| `security-scanners.yml` | cppcheck, flawfinder (4 and up), clang-tidy (`.clang-tidy`), `gcc -fanalyzer`, semgrep (WARNING and up); all block | the same, with newer rules |
| `asan.yml` | source changes: the test suite under ASan and UBSan | and a 600s request storm |
| `fuzzing.yml` | source changes: replay past crashes and the corpus, seconds | and 4 hours per target |
| `valgrind.yml` | | the Test::Nginx suite and a 600s request storm, under Memcheck and under Helgrind |
| `codeql.yml` | | CodeQL, the module's own sources only; a finding is red |
| in `ci-deep.yml` | | coverage report (never a gate), rename smoke |
| `bump.yml` | | weekly instead: opens a pull request with newer pins, in a commit that GitHub signed |

`ci/tools/ci-changes.sh` decides what a change touches; a path it does not know runs
everything. Require only the check `gate` in branch protection: it is red when a
selected job did not pass or did not run, and its name stays when jobs change.

Look in the failed job's log for the assertion. Runtime jobs upload hang
evidence when they capture it. Fuzz jobs upload crash inputs on failure and
retain any minimized corpus produced by completed targets during timed runs.
See the [test guide](../ci/README.md) for the layer each result covers.

## Caching

Every build goes through `ci/tools/ci-build.sh`, which is the single chokepoint
where caching lives — so every workflow inherits it and none of them duplicate
cache logic. `.github/actions/build-cache` is the composite action that restores
the caches for one mode.

Four layers, cheapest first:

| Layer | What it saves | Keyed on |
|---|---|---|
| **ccache** | recompilation | content (`CCACHE_COMPILERCHECK=content`) |
| **mold** | link time | — (used when present; skipped under ASan) |
| **build tree** (`.build/nginx-<ver>-<mode>`) | `./configure` | mode + version + `hashFiles(ci-build.sh, config, src/**)` |
| **source tarball** | the download | version |

ccache tolerates a `restore-keys` fallback ladder (content-hashed, so a partial
hit can never serve a wrong object). The build-tree cache deliberately does not —
exact-match only, see `.github/actions/build-cache/action.yml` — don't "fix" that
for consistency, it's intentional.

On the skeleton itself the win is small and honestly stated: a cold build is ~7s
(≈5s of *serial* `configure`, ≈2s of compile across 127 objects on 32 cores), and
a warm one is ~0s.

It is here because this is a **template**. A real module's scan core is far
heavier than the skeleton's, and the layer that costs nothing today is the one
that pays as soon as you drop real code into `src/`. Note which cache does the
work: on this codebase `configure` dominates compilation, and ccache *cannot*
touch `configure` — the build-tree cache is what actually matters.

`NO_CACHE=1 bash ci/tools/ci-build.sh …` forces a from-scratch build (release
verification) without editing anything.

Runners are **persistent** incus containers today, so the on-disk caches are
already warm and `actions/cache` is close to a no-op. It is wired anyway, as the
fallback for hosted runners (`codeql.yml` uses `ubuntu-latest`) and for the day
the [ephemeral conversion](https://github.com/myguard-labs) lands. Deleting it
"because the runners are persistent" is how this silently degrades to a cold
build per job.

## Traps baked in

Each of these is a bug that shipped, or a red that wasted a session, in a real
module here. Change them only on purpose.

**`TEST_NGINX_TIMEOUT: "20"`** — Test::Nginx's client read timeout defaults to
~2s. On a shared self-hosted LXC runner a live request under normal build-host load
routinely takes longer, and the suite then fails as a *contiguous sweep of
`client socket timed out` with zero assertion failures*. That shape means the
harness, not the module. Export it locally too, or clean tests "fail".

**ASan mode is a static build** (`--add-module`, not `--add-dynamic-module`). A
sanitizer runtime has to be linked into the executable. A `.so` loaded by a plain
nginx has no ASan runtime, and the job passes while checking nothing.

**A cached build tree can silently disarm the sanitizer job — one tree per
mode, and no `restore-keys` on it.** `debug`, `asan` and `module` compile the
same sources with *incompatible* flags. They used to share one `.build/nginx-<ver>`
tree and got away with it only because `./configure` re-ran unconditionally every
time — i.e. correctness was an accident of *not* caching. Cache that tree and the
accident becomes a bug: a restored debug `objs/` in the ASan job links
non-instrumented objects, the tests still pass (tests pass on an uninstrumented
binary too), and you get a **green sanitizer job that verified nothing** — strictly
worse than a slow build. Hence: mode is in the tree path *and* in the cache key,
the build-tree cache is **exact-match only** (a prefix match could hand you a tree
built from other flags; worst case must be a cold build, never a wrong one), and
`asan.yml` asserts with `nm` that the ASan/UBSan runtimes are actually linked
into the binary under test. That assert is the only thing that fails *loudly* when
the plumbing lies — do not delete it, and do not add `restore-keys` to the tree
cache to "improve the hit rate".

**ccache must be wired via `--with-cc`, not `CC=`.** nginx's `configure` ignores a
bare `CC=` env var, so the usual `CC="ccache cc"` incantation silently does
nothing and you get a cache that never records a single hit — all of the
complexity, none of the benefit.

**A cache miss on a PR is usually not a bug — GitHub scopes caches by ref.** A PR
run reads/writes `refs/pull/N/merge`; a branch run uses `refs/heads/<branch>`.
Neither can see the other, and only caches on the **default branch** are inherited
by every ref. So the *first* run of a new PR always misses (correct and expected),
and comparing a PR run against a branch-dispatch run compares two different scopes
and shows a phantom miss. Confirmed here: two runs with a byte-identical
`buildtree` key missed each other purely because of ref scope; re-running on the
same ref hit and the build step went **8s → 0s**. Check the ref before you
"fix" the key.

**CodeQL builds `module` mode only.** For compiled languages CodeQL builds its DB
from what the traced build *compiles* — `paths-ignore` is silently ignored.
Tracing a full nginx build floods the Security tab with alerts against upstream
code. `make modules` alone keeps the DB to our translation unit.

**Valgrind/Memcheck is not redundant with ASan, but it doesn't see INTO pools
either without help.** nginx hand-suballocates from pools; Memcheck sits under
malloc/mmap and tracks the underlying block, so it catches a use-after-free of
the pool's own backing allocation (freed after `ngx_destroy_pool()`). A logical
use-after-free of one sub-allocation *within* a still-live pool block is a
different case: the backing malloc'd block is still addressable, so Memcheck
has nothing to flag unless the code emits Valgrind client-request annotations
describing the pool sub-allocations (`VALGRIND_MEMPOOL_ALLOC`/`_FREE`), which
this module does not do. Treat Memcheck here as covering pool-lifetime bugs,
not sub-allocation-lifetime bugs inside a live pool.

**Helgrind runs a single nginx process.** Run the soak with `USE_HELGRIND=1`
and pass the nginx binary as its first argument. The soak sets
`master_process off`, so concurrent HTTP requests share one worker's event
loop. For a threaded module, exercise the actual threads and the shared state
they touch. For state shared across worker processes, use a separate
multi-worker runtime test that asserts the state invariant.

**The soak asserts both branches ran.** `soak.sh` fails unless it observed ≥1
block *and* ≥1 pass. A soak that only checks "didn't crash" keeps passing after
the module stops being reached at all — which is how a gate rots into a no-op.

**Handlers run at PRECONTENT, so tests need `empty_gif`.** `return 200` finalizes
in REWRITE, *before* PRECONTENT — the handler never runs and every test passes
vacuously.

**Never suppress a valgrind stack through your own code.** `ci/tools/valgrind.supp`
is nginx-core noise only. A suppression over module frames turns the gate green
permanently.
