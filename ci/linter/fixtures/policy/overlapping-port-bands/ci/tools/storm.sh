#!/usr/bin/env bash
port="${TEST_BASE_PORT:-18000}"
echo "server { listen 127.0.0.1:$port; }" >nginx.conf
