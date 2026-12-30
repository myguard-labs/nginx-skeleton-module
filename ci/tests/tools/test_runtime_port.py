#!/usr/bin/env python3
# Copyright (C) 2026 Thijs Eilander
# SPDX-License-Identifier: BSD-2-Clause
"""test_runtime.py: a server that already has the port must not be tested instead."""

import pathlib
import socket
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "ci" / "tools"))

import test_runtime


class Start(unittest.TestCase):
    def test_taken_port(self):
        with socket.create_server(("127.0.0.1", 0)) as other:
            server = test_runtime.Server("/bin/sleep", "x.so", other.getsockname()[1])
            with self.assertRaisesRegex(SystemExit, "in use by another server"):
                server.start()
            self.assertIsNone(server.proc)


if __name__ == "__main__":
    unittest.main()
