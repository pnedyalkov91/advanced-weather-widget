#!/bin/bash
cd "$(dirname "$0")"
for s in "$@"; do echo "== $s"; python3 test_core.py $s 2>&1 | grep -v "^PASS"; done
