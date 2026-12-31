# Testing an nginx module

Use the [workflow map](../.github/CI.md) to see what runs on a pull request.
Use the [adoption guide](PROMPT.md) to bring an existing module onto this setup.

## What to test

- Unit tests in `ci/tests/unit/` exercise accepted input, boundaries and errors.
  Link the same implementation that the module calls.
- Configuration and load checks in `ci/tools/` validate the built module and
  verify invalid configurations fail for the expected reason. Pair the server
  and module from the same build. When a project has separate production and
  test builds, explicitly select both artifacts for the production check.
- Test::Nginx cases in `ci/t/` drive the module's hook and check the response,
  headers or logs. Cover omitted values, explicit overrides and inheritance
  where the module declares configuration at multiple levels.
- Runtime tests in `ci/tools/` exercise worker reload and drain, cancellation,
  concurrent requests and streaming boundaries where the feature depends on
  them. Check ownership or cleanup directly when that is the contract.
- [Fuzz targets](fuzz/regressions/README.md) drive real parser or state-machine
  code. CI replays seeds and known failures and CI Deep runs timed fuzzing.

Pick inputs that distinguish the intended result from a bypass. For example, an
nginx rewrite-phase `return` finishes before the skeleton's PRECONTENT handler.
The live tests use a content handler that can only run after that hook. For a
filter or an asynchronous callback, exercise the phase or completion path that
actually owns the result. Confirm the test fails when that behavior is removed.

Keep nginx request, connection, configuration and shared-memory ownership
explicit. Borrow data only for its owner's lifetime. Bound per-request work and
allocation, and handle allocation failure. Include reload, disconnect, or
partial-failure cases when data survives the current callback. Test
cross-worker state with multiple workers and an observable invariant.

## Run a focused check

Run these commands from the module root in an isolated test environment.

```sh
bash ci/tests/tools/run.sh test-load-versions.sh
LINT_ONLY="sh docs-drift prompt-steps sync-stamp" ci/linter/run-all.sh
bash ci/tools/ci-build.sh nginx
bash ci/tests/unit/run.sh
```

See the [linter guide](linter/README.md) for tool setup and the
[workflow map](../.github/CI.md) for the full server matrix and diagnostic jobs.

## Modules with a Rust engine or FFI

Keep pure decision logic in the engine crate and nginx lifecycle code in the
adapter. Reuse the target's existing Cargo entry points. Run locked unit tests,
format checks and Clippy on the real workspace, and fuzz the engine where its
parsers are reachable. Give FFI tests the actual exported signatures and cover
ownership, buffer lengths, error conversion, and the panic boundary.

Build the adapter against each nginx or Angie ABI the target supports. Verify
the expected exports and load that artifact with the corresponding server.
Keep an explicit record of which code each sanitizer instruments. An
instrumented C shim provides evidence for the C path it executes. Instrumenting
and exercising the Rust engine requires its own setup.

The [nginx Rust WAF CI driver][rust-waf-ci] has separate engine, lint,
adapter-build, symbol and module-load checks.

[rust-waf-ci]: https://github.com/myguard-labs/nginx-rust-waf/blob/master/ci/run.sh
