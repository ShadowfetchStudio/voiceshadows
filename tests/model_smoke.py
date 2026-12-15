"""Optional offline integration check using synthetic macOS speech."""
import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

import numpy as np
import soundfile as sf

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--runtime-dir", type=Path, default=root / ".runtime")
parser.add_argument("--stereo", action="store_true", help="Use a polarity-inverted stereo reference.")
args = parser.parse_args()

with tempfile.TemporaryDirectory(prefix="vs-model-") as tmp:
    folder = Path(tmp)
    reference = folder / "reference.aiff"
    transcript = folder / "reference.txt"
    script = folder / "script.txt"
    output = folder / "output.wav"
    transcript.write_text("The morning sunlight filled the room as I opened the window and listened to the birds singing outside.")
    script.write_text("This is a local audio test.")
    subprocess.run(["say", "-f", transcript, "-o", reference], check=True)
    if args.stereo:
        speech, rate = sf.read(reference, dtype="float32", always_2d=True)
        reference = folder / "stereo.wav"
        sf.write(reference, np.column_stack((speech[:, 0], -speech[:, 0])), rate, subtype="PCM_24")
    process = subprocess.run([
        sys.executable, root / "runtime/engine.py", "--runtime-dir", args.runtime_dir, "--reference", reference,
        "--transcript-file", transcript, "--script-file", script, "--output", output,
        "--speed", "1.15", "--seed", "124", "--clean-audio",
    ], stderr=subprocess.PIPE, text=True, timeout=300)
    # Preserve diagnostics, including failures from the model loader.
    sys.stderr.write(process.stderr)
    process.check_returncode()
    assert "you are using a model of type" not in process.stderr.lower(), "Mismatched tokenizer configuration"
    assert "could not load tokenizer" not in process.stderr.lower()
    info = sf.info(output)
    assert (info.channels, info.samplerate, info.subtype) == (1, 48000, "PCM_24"), info
    samples, _ = sf.read(output)
    assert np.isfinite(samples).all() and 0.001 < np.max(np.abs(samples)) <= 0.8911
    print(f"[PASS] Local synthesis produced {info.duration:.3f}s of 48 kHz mono PCM24 audio.")
