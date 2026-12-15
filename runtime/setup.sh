#!/bin/bash
set -euo pipefail

usage() {
    echo "Usage: $0 [auto|bf16|8bit] [--runtime-dir DIR]" >&2
    exit 2
}

runtime_sources=$(cd "$(dirname "$0")" && pwd)
# A checkout keeps its runtime beside the code. A copy inside an app bundle installs into
# the per-user folder the app looks in by default.
case "$runtime_sources" in
    *.app/Contents/Resources/runtime) runtime_dir="$HOME/Library/Application Support/VoiceShadows/Runtime" ;;
    *) runtime_dir="$(dirname "$runtime_sources")/.runtime" ;;
esac
precision=auto
while (( $# > 0 )); do
    case "$1" in
        auto|bf16|8bit) precision="$1" ;;
        --runtime-dir)
            [[ $# -ge 2 && -n "$2" ]] || usage
            runtime_dir="$2"
            shift ;;
        --runtime-dir=*) runtime_dir="${1#--runtime-dir=}" ;;
        -h|--help) usage ;;
        *) usage ;;
    esac
    shift
done
[[ -n "$runtime_dir" ]] || usage
mkdir -p "$runtime_dir"
runtime_dir=$(cd "$runtime_dir" && pwd)
echo "Installing the VoiceShadows voice engine into $runtime_dir"

if [[ $(uname -m) != arm64 ]]; then
    echo "VoiceShadows requires an Apple silicon Mac." >&2
    exit 1
fi

if ! command -v uv >/dev/null 2>&1; then
    export PATH="/opt/homebrew/bin:$PATH"
fi

if ! command -v uv >/dev/null 2>&1; then
    echo "Install uv from https://docs.astral.sh/uv/ to set up the local voice engine." >&2
    exit 1
fi

if [[ "$precision" == auto ]]; then
    memory_bytes=$(/usr/sbin/sysctl -n hw.memsize 2>/dev/null || echo 0)
    if (( memory_bytes >= 16 * 1024 * 1024 * 1024 )); then
        precision=bf16
    else
        precision=8bit
    fi
fi

case "$precision" in
    bf16) revision=a6eb4f68e4b056f1215157bb696209bc82a6db48 ;;
    8bit) revision=e7dd0585652209fa0d7783659aad4e8a324de11c ;;
    *) usage ;;
esac

model="mlx-community/Qwen3-TTS-12Hz-1.7B-Base-$precision"
mkdir -p "$runtime_dir"
export UV_CACHE_DIR="$runtime_dir/uv-cache"
export UV_PYTHON_INSTALL_DIR="$runtime_dir/python"
export UV_NO_MODIFY_PATH=1
export UV_NO_PROGRESS=1
export HF_HOME="$runtime_dir/huggingface"
export HF_HUB_DISABLE_IMPLICIT_TOKEN=1
export HF_HUB_DISABLE_TELEMETRY=1
export HF_HUB_DISABLE_XET=1
export HF_HUB_DOWNLOAD_TIMEOUT=60
export PYTHONNOUSERSITE=1
export PYTHONDONTWRITEBYTECODE=1
export TMPDIR="$runtime_dir/tmp"
mkdir -p "$TMPDIR"

python="$runtime_dir/venv/bin/python"
if [[ ! -x "$python" ]]; then
    uv venv --python 3.12 --managed-python "$runtime_dir/venv"
fi
uv pip install --python "$python" --index-url https://pypi.org/simple -r "$runtime_sources/requirements.txt"

echo "Downloading Qwen3-TTS 1.7B Base ($precision)..."
"$python" - "$runtime_dir" "$model" "$revision" "$precision" <<'PYTHON'
import json
import os
import sys
import tempfile
from pathlib import Path

from huggingface_hub import snapshot_download

runtime_dir, repo, revision, precision = sys.argv[1:]
runtime = Path(runtime_dir)
model = runtime / "models" / precision
snapshot_download(
    repo_id=repo,
    repo_type="model",
    revision=revision,
    token=False,
    local_dir=model,
    allow_patterns=["*.json", "*.txt", "*.safetensors"],
)
for filename in ("config.json", "model.safetensors", "speech_tokenizer/model.safetensors"):
    file = model / filename
    if not file.is_file() or file.stat().st_size == 0:
        raise RuntimeError(f"The model download is missing {filename}.")

with tempfile.TemporaryDirectory(prefix=".setup-", dir=runtime) as temporary:
    link = Path(temporary) / "model"
    link.symlink_to(model.relative_to(runtime), target_is_directory=True)
    os.replace(link, runtime / "model")
    marker = Path(temporary) / "ready.json"
    marker.write_text(json.dumps({"model": repo, "precision": precision, "revision": revision}) + "\n")
    os.replace(marker, runtime / "ready.json")
PYTHON
echo "VoiceShadows local voice engine is ready in $runtime_dir."
echo "Return to VoiceShadows and click Check Again."
