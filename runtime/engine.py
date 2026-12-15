#!/usr/bin/env python3
"""VoiceShadows local high-fidelity voice cloning engine (Qwen3-TTS 1.7B Base on MLX)."""

import argparse
from contextlib import redirect_stdout
import json
import math
import os
from pathlib import Path
import re
import signal
import sys
import tempfile

PROTOCOL = sys.stdout
CHUNK_CHARACTERS = 300
MAX_SCRIPT_CHARACTERS = 50_000
MODEL_SAMPLE_RATE = 24_000
EXPORT_SAMPLE_RATE = 48_000
TOKEN_LIMIT = 1_024
SENTENCE_BOUNDARY = re.compile(r'(?<=[.!?])(?P<quote>[”’"\)\]]*)\s+')
ABBREVIATION = re.compile(r"\b(?:Mr|Mrs|Ms|Dr|Prof|St|vs|etc|e\.g|i\.e)\.$", re.I)
INITIALS = re.compile(r"\b(?:[A-Za-z]\.){1,}$")


def emit(kind: str, **fields) -> None:
    print(json.dumps({"type": kind, **fields}, ensure_ascii=False), file=PROTOCOL, flush=True)


def sentence_pieces(paragraph: str) -> list[str]:
    pieces = []
    start = 0
    for boundary in SENTENCE_BOUNDARY.finditer(paragraph):
        end = boundary.end("quote")
        sentence = paragraph[start:end]
        if ABBREVIATION.search(sentence) or INITIALS.search(sentence):
            continue
        pieces.append(sentence)
        start = boundary.end()
    if start < len(paragraph):
        pieces.append(paragraph[start:])
    return pieces


def chunk_script(script: str) -> list[tuple[str, float]]:
    chunks = []
    normalized = script.replace("\r\n", "\n").replace("\r", "\n")
    for paragraph in re.split(r"\n\s*\n", normalized):
        paragraph = " ".join(paragraph.split())
        if not paragraph:
            continue

        current = ""
        for sentence in sentence_pieces(paragraph):
            if len(sentence) > CHUNK_CHARACTERS:
                if current:
                    chunks.append((current, 0.14))
                    current = ""
                while len(sentence) > CHUNK_CHARACTERS:
                    prefix = sentence[: CHUNK_CHARACTERS + 1]
                    clause = max(prefix.rfind(", "), prefix.rfind("; "), prefix.rfind(": ")) + 1
                    cut = clause if clause >= CHUNK_CHARACTERS // 2 else prefix.rfind(" ")
                    if cut <= 0:
                        raise ValueError("The script contains a very long word or URL. Spell it out as you would speak it.")
                    chunks.append((sentence[:cut].strip(), 0.10))
                    sentence = sentence[cut:].strip()
            combined = f"{current} {sentence}".strip()
            if len(combined) > CHUNK_CHARACTERS:
                chunks.append((current, 0.14))
                current = sentence
            else:
                current = combined
        if current:
            chunks.append((current, 0.34))
        elif chunks:
            last, _ = chunks[-1]
            chunks[-1] = (last, 0.34)

    if chunks:
        last, _ = chunks[-1]
        chunks[-1] = (last, 0.0)
    return chunks


def set_offline_environment(runtime_dir: Path) -> None:
    os.environ.update(
        HF_HOME=str(runtime_dir / "huggingface"),
        HF_HUB_OFFLINE="1",
        HF_HUB_DISABLE_TELEMETRY="1",
        HF_HUB_DISABLE_IMPLICIT_TOKEN="1",
        TRANSFORMERS_OFFLINE="1",
        TOKENIZERS_PARALLELISM="false",
    )


def read_text(path: Path, label: str) -> str:
    text = path.read_text(encoding="utf-8-sig").strip()
    if not text:
        raise ValueError(f"Enter {label} before generating speech.")
    return text


def clean_reference_audio(samples, sample_rate: int):
    """Remove DC offset, apply a gentle 75 Hz rumble high-pass filter, and normalize peak."""
    import numpy as np
    from scipy.signal import butter, sosfiltfilt

    samples = samples - np.mean(samples, dtype=np.float32)
    if sample_rate >= 8000 and len(samples) > 128:
        sos = butter(2, 75.0 / (0.5 * sample_rate), btype="highpass", output="sos")
        samples = sosfiltfilt(sos, samples).astype(np.float32)

    peak = float(np.max(np.abs(samples)))
    if peak > 0.002:
        target_peak = 0.891  # -1.0 dBFS
        if peak < 0.35 or peak > 0.95:
            samples = (samples * (target_peak / peak)).astype(np.float32)
    return samples


def analyze_audio(path: Path) -> None:
    import numpy as np
    import soundfile as sf

    info = sf.info(path)
    data, sr = sf.read(path, dtype="float32", always_2d=True)
    mono = data.mean(axis=1, dtype=np.float32)
    peak = float(np.max(np.abs(mono))) if mono.size else 0.0
    rms = float(np.sqrt(np.mean(np.square(mono)))) if mono.size else 0.0
    peak_db = 20.0 * math.log10(peak) if peak > 1e-7 else -96.0
    rms_db = 20.0 * math.log10(rms) if rms > 1e-7 else -96.0
    clipped = peak >= 0.99

    notes = []
    if info.duration < 3.0:
        notes.append("Too short (< 3s). Aim for 12–25 seconds.")
    elif info.duration > 45.0:
        notes.append("Longer than 45s. Set trim start/end to pick the cleanest 12–25s window.")
    elif 10.0 <= info.duration <= 28.0:
        notes.append("Ideal reference duration for Qwen3-TTS cloning.")

    if clipped:
        notes.append("Audio clips near 0 dBFS; re-record slightly quieter for best clarity.")
    elif peak_db < -28.0:
        notes.append("Level is quite low; enable Studio Clean or move closer to the mic.")

    emit(
        "analysis",
        duration=round(info.duration, 2),
        sampleRate=int(sr),
        channels=int(info.channels),
        peakDb=round(peak_db, 1),
        rmsDb=round(rms_db, 1),
        clipped=clipped,
        notes=notes,
    )


def synthesize(args) -> None:
    runtime_dir = args.runtime_dir.resolve()
    model_path = runtime_dir / "model"
    if not (runtime_dir / "ready.json").is_file() or not (model_path / "config.json").is_file():
        raise ValueError("Set up the local voice engine first by running runtime/setup.sh.")

    if args.output.resolve() in {
        args.reference.resolve(),
        args.transcript_file.resolve(),
        args.script_file.resolve(),
    }:
        raise ValueError("Choose a different output path to preserve your reference and scripts.")

    transcript = read_text(args.transcript_file, "the exact reference transcript")
    script = read_text(args.script_file, "a script")
    if len(script) > MAX_SCRIPT_CHARACTERS:
        raise ValueError(f"Use a script with no more than {MAX_SCRIPT_CHARACTERS:,} characters.")
    chunks = chunk_script(script)
    if not chunks:
        raise ValueError("Enter a script before generating speech.")

    emit("progress", completed=0, total=len(chunks), message="Loading Qwen3-TTS 1.7B Base (bf16)…")
    set_offline_environment(runtime_dir)

    with redirect_stdout(sys.stderr):
        import mlx.core as mx
        import numpy as np
        import soundfile as sf
        from mlx_audio.tts.utils import load
        from scipy.signal import resample_poly

        if args.seed is not None:
            mx.random.seed(args.seed)

        source, source_rate = sf.read(args.reference, dtype="float32", always_2d=True)
        source = source.mean(axis=1, dtype=np.float32)

        total_duration = len(source) / float(source_rate)
        trim_start = max(0.0, float(args.trim_start or 0.0))
        trim_end = float(args.trim_end) if args.trim_end and args.trim_end > 0 else total_duration
        trim_end = min(total_duration, trim_end)
        if trim_end <= trim_start:
            raise ValueError("Trim end must be greater than trim start.")

        start_idx = int(round(trim_start * source_rate))
        end_idx = int(round(trim_end * source_rate))
        source = source[start_idx:end_idx]

        duration = len(source) / float(source_rate)
        if not 3.0 <= duration <= 45.0:
            raise ValueError(
                f"Reference audio segment is {duration:.1f}s. Keep it between 3 and 45 seconds (12–25s is ideal)."
            )
        if len(transcript) > 2_500:
            raise ValueError("Use a reference transcript under 2,500 characters.")

        if not np.isfinite(source).all() or np.max(np.abs(source)) < 0.002:
            raise ValueError("The reference audio is too quiet to clone. Record or import a clearer sample.")

        if args.clean_audio:
            source = clean_reference_audio(source, source_rate)

        if source_rate != MODEL_SAMPLE_RATE:
            common = math.gcd(source_rate, MODEL_SAMPLE_RATE)
            source = resample_poly(source, MODEL_SAMPLE_RATE // common, source_rate // common).astype(np.float32)
        reference = mx.array(source)

        model = load(model_path)
        if model.speech_tokenizer is None or not model.speech_tokenizer.has_encoder:
            raise ValueError("The voice model is missing its reference encoder. Run runtime/setup.sh again.")

        gen_kwargs = {
            "ref_audio": reference,
            "ref_text": transcript,
            "lang_code": "english",
            "max_tokens": TOKEN_LIMIT,
            "verbose": False,
        }
        if args.temperature is not None:
            gen_kwargs["temperature"] = float(args.temperature)
        if args.top_p is not None:
            gen_kwargs["top_p"] = float(args.top_p)
        if args.repetition_penalty is not None:
            gen_kwargs["repetition_penalty"] = float(args.repetition_penalty)
        if args.speed is not None:
            gen_kwargs["speed"] = float(args.speed)

        with tempfile.TemporaryDirectory(prefix=".voiceshadows-", dir=args.output.parent) as temporary:
            partial = Path(temporary) / "cloned.wav"
            with sf.SoundFile(partial, "w", EXPORT_SAMPLE_RATE, 1, "PCM_24") as wav:
                for index, (chunk, pause) in enumerate(chunks, start=1):
                    emit(
                        "progress",
                        completed=index - 1,
                        total=len(chunks),
                        message=f"Synthesizing part {index} of {len(chunks)}…",
                    )

                    pieces = []
                    rate = MODEL_SAMPLE_RATE
                    for result in model.generate(text=chunk, **gen_kwargs):
                        if result.token_count >= TOKEN_LIMIT:
                            raise ValueError(f"Part {index} ran too long. Try breaking up that sentence.")
                        rate = result.sample_rate
                        pieces.append(np.asarray(result.audio, dtype=np.float32).reshape(-1))

                    if not pieces:
                        raise ValueError(f"Part {index} produced no audio. Check the script or try again.")
                    samples = np.concatenate(pieces)
                    if samples.size == 0 or not np.isfinite(samples).all() or np.max(np.abs(samples)) < 0.0001:
                        raise ValueError(f"Part {index} produced silent audio. Check the reference transcript or try again.")

                    if rate != EXPORT_SAMPLE_RATE:
                        common = math.gcd(rate, EXPORT_SAMPLE_RATE)
                        samples = resample_poly(samples, EXPORT_SAMPLE_RATE // common, rate // common).astype(np.float32)

                    peak = float(np.max(np.abs(samples)))
                    if peak > 0.89:
                        samples *= 0.89 / peak

                    fade = min(len(samples) // 2, EXPORT_SAMPLE_RATE // 125)
                    if fade:
                        ramp = np.linspace(0, 1, fade, dtype=np.float32)
                        samples[:fade] *= ramp
                        samples[-fade:] *= ramp[::-1]

                    wav.write(samples)
                    if pause:
                        wav.write(np.zeros(round(pause * EXPORT_SAMPLE_RATE), dtype=np.float32))

            os.replace(partial, args.output)

    emit("progress", completed=len(chunks), total=len(chunks), message="Voice clone ready.")


def handle_cancel(_signal, _frame):
    raise KeyboardInterrupt


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--analyze", type=Path, default=None, help="Analyze a WAV file and exit")
    parser.add_argument("--reference", type=Path)
    parser.add_argument("--transcript-file", type=Path)
    parser.add_argument("--script-file", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--runtime-dir", type=Path, default=Path(__file__).resolve().parents[1] / ".runtime")
    parser.add_argument("--trim-start", type=float, default=0.0)
    parser.add_argument("--trim-end", type=float, default=0.0)
    parser.add_argument("--clean-audio", action="store_true")
    parser.add_argument("--temperature", type=float, default=0.65)
    parser.add_argument("--top-p", type=float, default=0.90)
    parser.add_argument("--repetition-penalty", type=float, default=1.05)
    parser.add_argument("--speed", type=float, default=1.0)
    parser.add_argument("--seed", type=int, default=None)
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, handle_cancel)

    try:
        if args.analyze is not None:
            analyze_audio(args.analyze)
        else:
            if not all([args.reference, args.transcript_file, args.script_file, args.output]):
                raise ValueError("Missing required arguments: --reference, --transcript-file, --script-file, --output.")
            synthesize(args)
    except KeyboardInterrupt:
        return 130
    except Exception as error:
        emit("error", message=str(error) or type(error).__name__)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
