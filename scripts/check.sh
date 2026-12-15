#!/bin/bash
# Swift tests, Python audio checks and a warnings-as-errors release build.
# --model adds a synthesis test with the local engine. SWIFT_SCRATCH_PATH moves build products.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=()
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then scratch=(--scratch-path "$SWIFT_SCRATCH_PATH"); fi
swift test ${scratch[@]+"${scratch[@]}"}
.runtime/venv/bin/python tests/stress_test.py
swift build -c release ${scratch[@]+"${scratch[@]}"} -Xswiftc -warnings-as-errors
if [[ "${1:-}" == --model ]]; then .runtime/venv/bin/python tests/model_smoke.py; fi
