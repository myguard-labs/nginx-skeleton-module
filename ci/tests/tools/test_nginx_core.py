#!/usr/bin/env python3
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
"""Test build-tree isolation and checker behaviour without running nginx."""

import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

TOOLS = Path(__file__).resolve().parents[2] / "nginx-core/tools"
CHECKER = TOOLS / "check_legacy_http2_order.py"


class TestSourceTree(unittest.TestCase):
    def test_patch_helpers_refuse_linked_source_directories(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            shared = root / "shared"
            shared.mkdir()
            (root / "src").symlink_to(shared, target_is_directory=True)
            for source in (
                "event/ngx_event_openssl.c",
                "http/v2/ngx_http_v2.c",
                "http/v2/ngx_http_v2.h",
                "os/unix/ngx_process_cycle.c",
                "os/unix/ngx_process_cycle.h",
                "event/modules/ngx_epoll_module.c",
            ):
                target = shared / source
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(b"fixture")
            for script in (
                "legacy_tls_errors.py",
                "legacy_http2_order.py",
                "single_process_sigmask.py",
            ):
                with self.subTest(script=script):
                    apply = runpy.run_path(str(TOOLS / script))["apply"]
                    with self.assertRaisesRegex(ValueError, "regular file"):
                        apply(root)


class TestSignalMask(unittest.TestCase):
    def setUp(self):
        with (
            patch.dict(sys.modules),
            patch.object(sys, "path", [str(TOOLS), *sys.path]),
        ):
            self.checker = runpy.run_path(
                str(TOOLS / "check_single_process_sigmask.py")
            )

    def test_epoll_must_only_read_the_flag(self):
        wait = self.checker["EPOLL_START"] + self.checker["helper"].WAIT_REPLACEMENT
        check = self.checker["_check_wait"]
        self.assertEqual(check(wait + "}\n"), [])
        problems = check(wait + "    ngx_single_wait_masked = 0;\n}\n")
        self.assertIn("epoll must not assign ngx_single_wait_masked", problems)

    def test_flag_reset_after_first_wait_is_rejected(self):
        helper = self.checker["helper"]
        loop = self.checker["SINGLE_START"] + helper.LOOP_BLOCK + helper.LOOP_ANCHOR
        loop += "            return;\n        }\n"
        end = "    }\n}\n"
        check = self.checker["_check_loop"]
        self.assertEqual(check(loop + end), [])
        extra = "void reset(void) { ngx_single_wait_masked = 0; }\n"
        self.assertIn(
            "not set only in the sigprocmask() success branch",
            " ".join(check(loop + end + extra)),
        )
        self.assertEqual(
            check(loop + "        if (ngx_single_wait_masked == 1) {}\n" + end), []
        )
        for reset in ("=0", "&= ~1U", "<<= 1"):
            with self.subTest(reset=reset):
                problems = check(
                    loop + f"        ngx_single_wait_masked{reset};\n" + end
                )
                self.assertIn(
                    "not set only in the sigprocmask() success branch",
                    " ".join(problems),
                )


class TestCheckerLifecycle(unittest.TestCase):
    def test_optimised_python_refused_before_startup(self):
        probe = (
            "import runpy, sys; from unittest.mock import Mock; "
            "sys.modules['areas'] = Mock(); runpy.run_path(sys.argv[1])"
        )
        result = subprocess.run(
            [sys.executable, "-O", "-c", probe, str(CHECKER)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("requires Python assertions", result.stderr)

    def test_only_the_managed_process_can_own_the_listener(self):
        with patch.dict(sys.modules, {"areas": Mock()}):
            checker = runpy.run_path(str(CHECKER))

        def inspect_config(args, **_kwargs):
            config = Path(args[args.index("-c") + 1]).read_text(encoding="utf-8")
            self.assertIn("master_process off;", config.splitlines())
            self.assertEqual(args[args.index("-g") + 1], "daemon off;")
            raise FileNotFoundError("test stops before launching nginx")

        with patch("subprocess.Popen", side_effect=inspect_config) as launch:
            with self.assertRaisesRegex(FileNotFoundError, "test stops"):
                checker["run"](Path("nginx"), 0)
            launch.assert_called_once()


if __name__ == "__main__":
    unittest.main()
