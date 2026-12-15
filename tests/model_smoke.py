"""Optional offline integration check using synthetic macOS speech."""
from pathlib import Path
import subprocess
import sys
import tempfile

import numpy as np
import soundfile as sf

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="vs-model-") as tmp:
    folder = Path(tmp)
    reference = folder / "reference.aiff"
    transcript = folder / "reference.txt"
    script = folder / "script.txt"
    output = folder / "output.wav"
    transcript.write_text("The morning sunlight filled the room as I opened the window and listened to the birds singing outside.")
    script.write_text("This is a local audio test.")
    subprocess.run(["say", "-f", transcript, "-o", reference], check=True)
    subprocess.run([
        sys.executable, root / "runtime/engine.py", "--reference", reference,
        "--transcript-file", transcript, "--script-file", script, "--output", output,
        "--speed", "1.15", "--seed", "124", "--clean-audio",
    ], check=True, timeout=300)
    info = sf.info(output)
    assert (info.channels, info.samplerate, info.subtype) == (1, 48000, "PCM_24"), info
    samples, _ = sf.read(output)
    assert np.isfinite(samples).all() and 0.001 < np.max(np.abs(samples)) < 1
    print(f"[PASS] Local synthesis produced {info.duration:.3f}s of 48 kHz mono PCM24 audio.")
