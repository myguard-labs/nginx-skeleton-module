# Disposable nginx CI builds

Use this directory from a pinned revision of the skeleton. Preserve the
relative paths of `tools/` and `patches/`. These helpers are opt-in. The
skeleton's own builds and shipped nginx binaries do not use them.

For the exact nginx 1.22.1 source tree, run `legacy_tls_errors.py`,
`check_legacy_tls_errors.py` and `legacy_http2_order.py` in order with the
extracted source directory as their argument. The helpers reject an unexpected
source revision. After building, run `check_legacy_http2_order.py` with
`--nginx-binary` and a private `--port` before loading a consumer module.
That check uses the consumer's existing HTTP/2 fixture. Put its directory
(containing `areas/hostile_http2.py`) on `PYTHONPATH`.

For single-process ASan builds run `single_process_sigmask.py SOURCE_ROOT`
and then `check_single_process_sigmask.py --expect patched SOURCE_ROOT`.
Keep these builds in a separate build directory. Use
`check_single_process_sigmask.py --expect pristine SOURCE_ROOT` to check a
reused tree for the ASan change.

The Cache Turbo consumer runs the helper regression tests, including
idempotence, drift rejection, build selection and the legacy binary check.
