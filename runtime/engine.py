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
import subprocess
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


def trim_edge_silence(samples, sample_rate: int, threshold_db: float = -42.0, pad_ms: float = 65.0):
    """Trim leading and trailing dead silence (e.g. MP3 encoder padding) while keeping natural breath pad."""
    import numpy as np

    if samples.size < int(sample_rate * 0.5):
        return samples
    thresh = 10.0 ** (threshold_db / 20.0)
    win = max(1, int(sample_rate * 0.02))
    n_frames = len(samples) // win
    if n_frames < 4:
        return samples
    frames = samples[: n_frames * win].reshape(n_frames, win)
    rms = np.sqrt(np.mean(np.square(frames), axis=1))
    active = np.where(rms > thresh)[0]
    if active.size == 0:
        return samples
    pad = int(round((pad_ms / 1000.0) * sample_rate))
    start = max(0, int(active[0] * win) - pad)
    end = min(len(samples), int((active[-1] + 1) * win) + pad)
    trimmed = samples[start:end]
    # Never trim below 3.0s if original was >= 3.0s
    if len(trimmed) < int(sample_rate * 3.0) and len(samples) >= int(sample_rate * 3.0):
        return samples
    return trimmed


def apply_high_shelf(samples, sample_rate: int, freq_hz: float = 3500.0, gain_db: float = 2.5):
    """Gentle RBJ high-shelf filter to restore consonant presence lost in lossy MP3 encoding."""
    import numpy as np
    from scipy.signal import lfilter

    if sample_rate <= freq_hz * 2.2 or abs(gain_db) < 0.05:
        return samples
    A = 10.0 ** (gain_db / 40.0)
    w0 = 2.0 * math.pi * freq_hz / float(sample_rate)
    cos_w0 = math.cos(w0)
    sin_w0 = math.sin(w0)
    alpha = sin_w0 / 2.0 * math.sqrt(2.0)  # S = 1.0 slope
    two_sqrt_a_alpha = 2.0 * math.sqrt(A) * alpha

    b0 = A * ((A + 1.0) + (A - 1.0) * cos_w0 + two_sqrt_a_alpha)
    b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cos_w0)
    b2 = A * ((A + 1.0) + (A - 1.0) * cos_w0 - two_sqrt_a_alpha)
    a0 = (A + 1.0) - (A - 1.0) * cos_w0 + two_sqrt_a_alpha
    a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cos_w0)
    a2 = (A + 1.0) - (A - 1.0) * cos_w0 - two_sqrt_a_alpha

    b = np.array([b0 / a0, b1 / a0, b2 / a0], dtype=np.float64)
    a = np.array([1.0, a1 / a0, a2 / a0], dtype=np.float64)
    return lfilter(b, a, samples.astype(np.float64)).astype(np.float32)


def should_enhance_mp3(reference: Path, override: bool | None) -> bool:
    # The app knows the original format even when it stores a WAV locally.
    return reference.suffix.lower() == ".mp3" if override is None else override


def condition_reference_audio(samples, sample_rate: int, mp3_optimize: bool = False):
    """Studio-clean reference audio: DC removal, 75 Hz de-rumble, MP3 presence restoration, silence trim, RMS leveling."""
    import numpy as np
    from scipy.signal import butter, sosfiltfilt

    samples = samples - np.mean(samples, dtype=np.float32)
    if sample_rate >= 8000 and len(samples) > 128:
        sos = butter(2, 75.0 / (0.5 * sample_rate), btype="highpass", output="sos")
        samples = sosfiltfilt(sos, samples).astype(np.float32)

    # Trim dead leading/trailing silence (especially MP3 encoder padding)
    samples = trim_edge_silence(samples, sample_rate, threshold_db=-42.0, pad_ms=65.0)

    if mp3_optimize:
        # Restore subtle consonant/sibilant presence lost in 64-192k MP3 compression
        samples = apply_high_shelf(samples, sample_rate, freq_hz=3500.0, gain_db=2.2)

    # Active-speech RMS leveling to -20 dBFS (peak-capped at -1.5 dBFS) so encoder sees consistent studio energy
    abs_s = np.abs(samples)
    active = samples[abs_s > 0.008]
    rms = float(np.sqrt(np.mean(np.square(active)))) if active.size > 128 else float(np.sqrt(np.mean(np.square(samples))))
    if rms > 1e-4:
        target_rms = 10.0 ** (-20.0 / 20.0)  # 0.10
        gain = min(target_rms / rms, 4.0)
        peak_after = float(np.max(abs_s)) * gain
        max_peak = 10.0 ** (-1.5 / 20.0)  # 0.841
        if peak_after > max_peak:
            gain = max_peak / max(float(np.max(abs_s)), 1e-6)
        samples = (samples * gain).astype(np.float32)

    # Smooth 15ms edge fades + clean 150ms silence boundary so trailing reference phonemes
    # (like 's' or 't') never bleed into the first generated word.
    fade = min(len(samples) // 4, int(sample_rate * 0.015))
    if fade > 0:
        ramp = np.linspace(0.0, 1.0, fade, dtype=np.float32)
        samples[:fade] *= ramp
        samples[-fade:] *= ramp[::-1]
    lead_pad = np.zeros(int(sample_rate * 0.06), dtype=np.float32)
    tail_pad = np.zeros(int(sample_rate * 0.15), dtype=np.float32)
    samples = np.concatenate([lead_pad, samples, tail_pad])

    return samples


def master_output_chunk(samples, sample_rate: int):
    """Level speech toward -18 dBFS RMS and limit only the neighborhood of peaks."""
    import numpy as np

    if not samples.size or not np.isfinite(samples).all():
        raise ValueError("The voice engine produced invalid audio. Try another seed.")
    samples = samples - np.mean(samples, dtype=np.float64).astype(np.float32)
    if np.max(np.abs(samples)) < 1e-4:
        raise ValueError("The voice engine produced silence. Check the transcript and reference.")
    # Trim excessive leading/trailing dead silence from generated chunk (> 80ms)
    thresh = 10.0 ** (-44.0 / 20.0)
    nz = np.where(np.abs(samples) > thresh)[0]
    if nz.size > 0:
        pad = int(sample_rate * 0.06)
        start = max(0, int(nz[0]) - pad)
        end = min(len(samples), int(nz[-1]) + pad)
        if end - start > int(sample_rate * 0.15):
            samples = samples[start:end]

    active = samples[np.abs(samples) > 0.006]
    rms = float(np.sqrt(np.mean(np.square(active)))) if active.size > 128 else float(np.sqrt(np.mean(np.square(samples))))
    if rms > 1e-4:
        target_rms = 10.0 ** (-18.0 / 20.0)  # 0.1259
        gain = min(target_rms / rms, 5.0)
        samples = (samples * gain).astype(np.float32)

    # A 10 ms lookahead and release keep isolated peaks from saturating the
    # whole sentence. Every gain in the smoothing window includes the current
    # sample's ceiling, so smoothing cannot push a peak back over the limit.
    ceiling = 0.891
    magnitude = np.abs(samples)
    if np.max(magnitude) > ceiling:
        from scipy.ndimage import minimum_filter1d, uniform_filter1d

        width = 2 * round(sample_rate * 0.005) + 1
        gains = ceiling / np.maximum(magnitude, ceiling)
        held = minimum_filter1d(gains, width, mode="nearest")
        samples *= uniform_filter1d(held, width, mode="nearest")

    fade = min(len(samples) // 2, sample_rate // 125)
    if fade:
        ramp = np.linspace(0, 1, fade, dtype=np.float32)
        samples[:fade] *= ramp
        samples[-fade:] *= ramp[::-1]
    if not np.isfinite(samples).all() or np.max(np.abs(samples)) < 1e-4:
        raise ValueError("No audible speech remained after mastering. Try a different reference.")
    return samples


def find_best_window(path: Path, target_seconds: float = 18.0) -> tuple[float, float]:
    """Scan a long audio file (>45s) and find the cleanest, highest-speech-continuity window."""
    import numpy as np
    import soundfile as sf

    data, sr = sf.read(path, dtype="float32", always_2d=True)
    mono = reference_mono(data)
    total = len(mono) / float(sr)
    if total <= 45.0:
        return (0.0, 0.0)

    win_s = min(target_seconds, total - 1.0)
    step = int(sr * 0.5)
    win_len = int(sr * win_s)
    best_score = -1e9
    best_start = 0.0
    # Skip first 3s if file is > 60s to avoid typical MP3 intro jingles/announcements when scanning
    scan_start = int(sr * 3.0) if total > 60.0 else 0
    for idx in range(scan_start, max(scan_start + 1, len(mono) - win_len), step):
        seg = mono[idx : idx + win_len]
        peak = float(np.max(np.abs(seg)))
        rms = float(np.sqrt(np.mean(np.square(seg))))
        active_ratio = float(np.mean(np.abs(seg) > 0.01))
        clipped_penalty = 2.0 if peak >= 0.99 else 0.0
        # Favor 55-85% speech density with healthy RMS and no clipping
        score = rms * 10.0 + active_ratio * 2.0 - clipped_penalty
        if score > best_score:
            best_score = score
            best_start = idx / float(sr)

    return (round(best_start, 1), round(min(total, best_start + win_s), 1))


def analyze_audio(path: Path) -> None:
    import numpy as np
    import soundfile as sf

    info = sf.info(path)
    data, sr = sf.read(path, dtype="float32", always_2d=True)
    mono = reference_mono(data)
    peak = float(np.max(np.abs(data))) if data.size else 0.0
    rms = float(np.sqrt(np.mean(np.square(mono)))) if mono.size else 0.0
    peak_db = 20.0 * math.log10(peak) if peak > 1e-7 else -96.0
    rms_db = 20.0 * math.log10(rms) if rms > 1e-7 else -96.0
    clipped = peak >= 0.99

    notes = []
    suggested_start, suggested_end = (0.0, 0.0)
    if info.duration < 3.0:
        notes.append("Too short (< 3s). Aim for 12–25 seconds.")
    elif info.duration > 45.0:
        suggested_start, suggested_end = find_best_window(path, 18.0)
        notes.append(f"Longer than 45s. Suggested clean window: {suggested_start:.1f}s – {suggested_end:.1f}s.")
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
        suggestedStart=suggested_start,
        suggestedEnd=suggested_end,
        notes=notes,
    )


def adjust_speed(samples, rate: int, speed: float):
    """Qwen ignores speed. Change tempo locally before final mastering."""
    if speed == 1.0:
        return samples
    import imageio_ffmpeg
    import numpy as np

    result = subprocess.run(
        [imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-f", "f32le",
         "-ar", str(rate), "-ac", "1", "-i", "pipe:0", "-af", f"atempo={speed}",
         "-f", "f32le", "pipe:1"],
        input=samples.astype("<f4", copy=False).tobytes(), capture_output=True, check=True,
    )
    output = np.frombuffer(result.stdout, dtype="<f4")
    if not output.size or not np.isfinite(output).all():
        raise ValueError("Tempo adjustment failed. Try speed 1.0.")
    return output.copy()


def reference_mono(data):
    """Use a single mix for the selection. Preserve normal aligned stereo."""
    import numpy as np

    if not np.isfinite(data).all():
        raise ValueError("The recording contains invalid samples. Import a different file.")
    if data.shape[1] == 1 or len(data) == 0:
        return data[:, 0]
    mono = np.mean(data, axis=1, dtype=np.float32)
    # Compare AC power, excluding DC offsets. A silent side halves the
    # amplitude and inverted channels can cancel it completely.
    powers = np.var(data, axis=0, dtype=np.float64)
    # Prefer the first channel on ties within quantization noise to avoid
    # flipping the waveform when a trim moves by a few frames.
    strongest = int(np.argmax(powers >= np.max(powers) * 0.99999))
    if np.var(mono, dtype=np.float64) < 0.55 ** 2 * powers[strongest]:
        return data[:, strongest]
    return mono


def validate_reference(samples, rate):
    """Require sustained signal, not just a DC offset or a stray click."""
    import numpy as np

    if not samples.size or not np.isfinite(samples).all() or np.max(np.abs(samples)) < 0.002:
        raise ValueError("The reference audio is too quiet to clone. Record or import a clearer sample.")
    block = max(1, round(rate * 0.02))
    frames = samples[: len(samples) // block * block].reshape(-1, block)
    active = np.count_nonzero(np.var(frames, axis=1, dtype=np.float64) >= 0.0005 ** 2)
    if active * block < rate * 0.24:
        raise ValueError("Too little audio in the selected segment. Check the trim or record a clearer take.")


def read_segment(path, start, end):
    import soundfile as sf

    with sf.SoundFile(path) as audio:
        rate = audio.samplerate
        first = round(max(0.0, start) * rate)
        last = min(len(audio), round(end * rate)) if end > 0 else len(audio)
        if last <= first:
            raise ValueError("Trim end must be greater than trim start.")
        duration = (last - first) / rate
        if not 3.0 <= duration <= 45.0:
            raise ValueError(f"Reference audio segment is {duration:.1f}s. Keep it between 3 and 45 seconds (12–25s is ideal).")
        audio.seek(first)
        data = audio.read(last - first, dtype="float32", always_2d=True)
        if len(data) != last - first:
            raise ValueError("Could not read the complete reference segment.")
        return reference_mono(data), rate


def load_voice_model(model_path: Path):
    """Let MLX load the model and Transformers resolve only its text tokenizer."""
    from mlx_audio.tts.utils import load
    from transformers import AutoConfig, PretrainedConfig
    from transformers.models.auto.configuration_auto import CONFIG_MAPPING

    metadata = json.loads((model_path / "config.json").read_text(encoding="utf-8"))
    if metadata.get("model_type") != "qwen3_tts" or metadata.get("tts_model_type") != "base":
        raise ValueError("VoiceShadows requires a Qwen3-TTS Base checkpoint. Run runtime/setup.sh again.")

    # MLX Audio calls AutoTokenizer.from_pretrained. Without this mapping,
    # Transformers falls back to the untyped config before reading tokenizer_config.json.
    # Keep a native mapping if a later Transformers version provides one.
    if "qwen3_tts" not in CONFIG_MAPPING:
        class Qwen3TTSConfig(PretrainedConfig):
            model_type = "qwen3_tts"

        AutoConfig.register(Qwen3TTSConfig.model_type, Qwen3TTSConfig)

    model = load(model_path)
    if model.tokenizer is None:
        raise ValueError("The text tokenizer could not load. Check the local model and run runtime/setup.sh.")
    if model.speech_tokenizer is None or not model.speech_tokenizer.has_encoder:
        raise ValueError("The voice model is missing its reference encoder. Run runtime/setup.sh again.")
    return model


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

    if not 0.5 <= args.speed <= 2.0:
        raise ValueError("Choose a speed between 0.5 and 2.0.")
    transcript = read_text(args.transcript_file, "the exact reference transcript")
    script = read_text(args.script_file, "a script")
    if len(script) > MAX_SCRIPT_CHARACTERS:
        raise ValueError(f"Use a script with no more than {MAX_SCRIPT_CHARACTERS:,} characters.")
    chunks = chunk_script(script)
    if not chunks:
        raise ValueError("Enter a script before generating speech.")

    emit("progress", completed=0, total=len(chunks), message="Checking selected audio…")
    set_offline_environment(runtime_dir)

    with redirect_stdout(sys.stderr):
        if len(transcript) > 2_500:
            raise ValueError("Keep the reference transcript to 2,500 characters or fewer.")
        source, source_rate = read_segment(args.reference, args.trim_start, args.trim_end)
        validate_reference(source, source_rate)

        import numpy as np
        import soundfile as sf
        from scipy.signal import resample_poly

        mp3_opt = should_enhance_mp3(args.reference, args.mp3_optimize)
        if args.clean_audio or mp3_opt:
            source = condition_reference_audio(source, source_rate, mp3_optimize=mp3_opt)

        if source_rate != MODEL_SAMPLE_RATE:
            common = math.gcd(source_rate, MODEL_SAMPLE_RATE)
            source = resample_poly(source, MODEL_SAMPLE_RATE // common, source_rate // common).astype(np.float32)
        validate_reference(source, MODEL_SAMPLE_RATE)
        emit("progress", completed=0, total=len(chunks), message="Loading Qwen3-TTS 1.7B Base…")
        import mlx.core as mx

        if args.seed is not None:
            mx.random.seed(args.seed)
        reference = mx.array(source)
        model = load_voice_model(model_path)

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

                    samples = adjust_speed(samples, EXPORT_SAMPLE_RATE, args.speed)
                    samples = master_output_chunk(samples, EXPORT_SAMPLE_RATE)
                    wav.write(samples)
                    if pause:
                        wav.write(np.zeros(round(pause * EXPORT_SAMPLE_RATE / args.speed), dtype=np.float32))

            os.replace(partial, args.output)

    emit("progress", completed=len(chunks), total=len(chunks), message="Voice clone ready.")


def handle_cancel(_signal, _frame):
    raise KeyboardInterrupt


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--analyze", type=Path, default=None, help="Analyze an audio file (WAV/MP3) and exit")
    parser.add_argument("--reference", type=Path)
    parser.add_argument("--transcript-file", type=Path)
    parser.add_argument("--script-file", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--runtime-dir", type=Path, default=Path(__file__).resolve().parents[1] / ".runtime")
    parser.add_argument("--trim-start", type=float, default=0.0)
    parser.add_argument("--trim-end", type=float, default=0.0)
    parser.add_argument("--clean-audio", action="store_true")
    parser.add_argument("--mp3-optimize", action=argparse.BooleanOptionalAction, help="Apply MP3 consonant presence & silence conditioning")
    parser.add_argument("--temperature", type=float, default=0.65)
    parser.add_argument("--top-p", type=float, default=0.90)
    parser.add_argument("--repetition-penalty", type=float, default=1.5)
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
