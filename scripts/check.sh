#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test
.runtime/venv/bin/python tests/stress_test.py
swift build -c release
if [[ "${1:-}" == --model ]]; then .runtime/venv/bin/python tests/model_smoke.py; fi
