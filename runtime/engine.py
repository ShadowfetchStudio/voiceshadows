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
import threading
import time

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
    win = max(1, int(sample_rate * 0.02))
    n_frames = len(samples) // win
    if n_frames < 4:
        return samples
    frames = samples[: n_frames * win].reshape(n_frames, win)
    rms = np.sqrt(np.mean(np.square(frames), axis=1))
    # A fixed gate can delete entire words before quiet takes are leveled.
    # Track sustained speech 28 dB down from the louder frames, ignoring
    # isolated peaks. Keep the absolute setting as an upper bound.
    speech_level = float(np.percentile(rms, 95))
    thresh = min(10.0 ** (threshold_db / 20.0), speech_level * 10.0 ** (-28.0 / 20.0))
    active = np.flatnonzero(rms > thresh)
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


def quiet_reference_gain(samples, sample_rate: int, target_rms: float):
    """Allow more than 4× gain only when distinct quiet gaps support it."""
    import numpy as np

    width = max(1, round(0.02 * sample_rate))
    frames = samples[:len(samples) // width * width].reshape(-1, width)
    if not len(frames):
        return 4.0
    levels = np.sqrt(np.mean(np.square(frames), axis=1))
    floor, quiet, speech = np.percentile(levels, [5, 10, 95])
    # Require about 30 dB between quiet gaps and speech. A second check
    # against the quieter tenth keeps brief digital dropouts from deciding.
    contrast = speech / max(floor, 1e-8)
    if contrast <= 32 or speech <= max(quiet * 6, 0.001):
        return 4.0
    # A fixed sample cutoff can leave only the peaks of a quiet voice.
    active = samples[np.abs(samples) > min(0.008, speech * 0.04)]
    if active.size <= 128:
        return 4.0
    rms = float(np.sqrt(np.mean(np.square(active))))
    # Introduce extra gain gradually over the next 6 dB. Stop increasing
    # it if the projected quiet level would exceed −50 dBFS.
    cap = 4.0 + 12.0 * min(1.0, contrast / 32.0 - 1.0)
    return min(target_rms / rms, cap, max(4.0, 0.00316 / max(quiet, 1e-8)))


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
        gain = target_rms / rms
        if gain >= 4.0:
            gain = quiet_reference_gain(samples, sample_rate, target_rms)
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
    # Preserve soft onsets and endings before leveling. A single loud click
    # should not set the gate for the whole sentence. Keep 60 ms of context.
    window = max(1, sample_rate // 50)
    peaks = np.maximum.reduceat(np.abs(samples), np.arange(0, len(samples), window))
    typical = float(np.percentile(peaks, 95))
    thresh = min(10.0 ** (-44 / 20), max(0.0001, typical * 10.0 ** (-36 / 20)))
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


def scan_audio(path: Path, target: float):
    """Scan in bounded batches. Store only level and clipping per 100 ms."""
    import numpy as np
    import soundfile as sf

    with sf.SoundFile(path) as audio:
        rate = audio.samplerate
        total = len(audio) / rate
        step = max(1, rate // 10)
        levels, clips = [], []
        peak = 0.0
        sums = np.zeros(audio.channels + 1)
        squares = np.zeros_like(sums)
        frames = 0
        for batch in audio.blocks(blocksize=step * 40, dtype="float32", always_2d=True):
            if not np.isfinite(batch).all():
                raise ValueError("The recording contains invalid samples.")
            frames += len(batch)
            peak = max(peak, float(np.max(np.abs(batch))))
            mono = np.mean(batch, axis=1, dtype=np.float32)
            sums[:-1] += batch.sum(axis=0, dtype=np.float64)
            sums[-1] += mono.sum(dtype=np.float64)
            squares[:-1] += np.square(batch, dtype=np.float64).sum(axis=0)
            squares[-1] += np.square(mono, dtype=np.float64).sum()
            if total > 45 and len(batch) >= step:
                blocks = batch[:len(batch) // step * step].reshape(-1, step, audio.channels)
                power = np.var(blocks, axis=1, dtype=np.float64).max(axis=1)
                levels.extend(10 * np.log10(np.maximum(power, 1e-6)))
                clips.extend(np.max(np.abs(blocks), axis=(1, 2)) >= 0.99)
        if not frames:
            raise ValueError("The recording has no audio frames.")
        power = squares / frames - np.square(sums / frames)
        selected = fallback_channel(power[:-1], power[-1])
        rms = math.sqrt(squares[-1 if selected is None else selected] / frames)
        bounds = score_windows(np.asarray(levels), np.asarray(clips), step / rate, target, total)
        return peak, rms, bounds


def score_windows(levels, clipped, block_seconds, target, total):
    """Prefer varied, sustained signal with quieter boundaries. See ReferenceWindow.swift."""
    import numpy as np

    width = max(2, round(target / block_seconds))
    if len(levels) < width:
        return 0.0, 0.0

    def means(values, count=width):
        sums = np.concatenate(([0.0], np.cumsum(values, dtype=np.float64)))
        return (sums[count:] - sums[:-count]) / count

    active = means(levels > -48)
    movement = means(np.minimum(np.abs(np.diff(levels)) / 12, 1), width - 1)
    hot = means(levels > -9)
    clipped_ratio = means(clipped)
    quiet = (levels < -40).astype(float)
    edges = quiet[:len(active)] + quiet[width - 1:]
    # Capped activity avoids rewarding continuous, loud tones. One bad peak
    # costs less than sustained overload. Don't reward all-silent edges.
    scores = (np.minimum(active, 0.88) + 0.55 * movement - 0.4 * hot
              - 3.0 * clipped_ratio - 0.25 * (clipped_ratio > 0) + 0.05 * edges * (active > 0.4))
    # Roundoff in cumulative sums must not change which repeat wins a tie.
    first = int(np.argmax(scores >= np.max(scores) - 1e-9))
    start = round(first * block_seconds, 1)
    return start, min(round(start + target, 1), total)


def find_best_window(path: Path, target_seconds: float = 18.0) -> tuple[float, float]:
    return scan_audio(path, target_seconds)[2]


def analyze_audio(path: Path) -> None:
    import soundfile as sf

    info = sf.info(path)
    sr = info.samplerate
    peak, rms, bounds = scan_audio(path, 18.0)
    peak_db = 20.0 * math.log10(peak) if peak > 1e-7 else -96.0
    rms_db = 20.0 * math.log10(rms) if rms > 1e-7 else -96.0
    clipped = peak >= 0.99

    notes = []
    suggested_start, suggested_end = (0.0, 0.0)
    if info.duration < 3.0:
        notes.append("Too short (< 3s). Aim for 12–25 seconds.")
    elif info.duration > 45.0:
        suggested_start, suggested_end = bounds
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
    channel = fallback_channel(powers, np.var(mono, dtype=np.float64))
    return data[:, channel] if channel is not None else mono


def fallback_channel(powers, mixed_power):
    import numpy as np

    # Favor the first channel on ties within quantization noise.
    strongest = int(np.argmax(powers >= np.max(powers) * 0.99999))
    if mixed_power < 0.55 ** 2 * powers[strongest]:
        return strongest
    return None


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
        raise ValueError("VoiceShadows requires a Qwen3-TTS Base checkpoint. Run setup again (Help > Set Up Voice Engine).")

    # MLX Audio calls AutoTokenizer.from_pretrained. Without this mapping,
    # Transformers falls back to the untyped config before reading tokenizer_config.json.
    # Keep a native mapping if a later Transformers version provides one.
    if "qwen3_tts" not in CONFIG_MAPPING:
        class Qwen3TTSConfig(PretrainedConfig):
            model_type = "qwen3_tts"

        AutoConfig.register(Qwen3TTSConfig.model_type, Qwen3TTSConfig)

    model = load(model_path)
    if model.tokenizer is None:
        raise ValueError("The text tokenizer could not load. Run setup again (Help > Set Up Voice Engine).")
    if model.speech_tokenizer is None or not model.speech_tokenizer.has_encoder:
        raise ValueError("The voice model is missing its reference encoder. Run setup again (Help > Set Up Voice Engine).")
    return model


def resample_audio(samples, rate, target):
    if rate == target:
        return samples
    import numpy as np
    from scipy.signal import resample_poly

    common = math.gcd(rate, target)
    return resample_poly(samples, target // common, rate // common).astype(np.float32)


def prepare_reference(source, rate, *, clean, enhance):
    validate_reference(source, rate)
    if clean or enhance:
        source = condition_reference_audio(source, rate, mp3_optimize=enhance)
    source = resample_audio(source, rate, MODEL_SAMPLE_RATE)
    validate_reference(source, MODEL_SAMPLE_RATE)
    return source


def render_chunk(results, index, speed):
    """Use identical output checks and mastering in the app and quality comparison."""
    import numpy as np

    pieces = []
    rate = MODEL_SAMPLE_RATE
    for result in results:
        if result.token_count >= TOKEN_LIMIT:
            raise ValueError(f"Part {index} ran too long. Try breaking up that sentence.")
        rate = result.sample_rate
        pieces.append(np.asarray(result.audio, dtype=np.float32).reshape(-1))

    if not pieces:
        raise ValueError(f"Part {index} produced no audio. Check the script or try again.")
    samples = np.concatenate(pieces)
    if samples.size == 0 or not np.isfinite(samples).all() or np.max(np.abs(samples)) < 0.0001:
        raise ValueError(f"Part {index} produced silent audio. Check the reference transcript or try again.")

    samples = resample_audio(samples, rate, EXPORT_SAMPLE_RATE)
    samples = adjust_speed(samples, EXPORT_SAMPLE_RATE, speed)
    return master_output_chunk(samples, EXPORT_SAMPLE_RATE)


def synthesize(args) -> None:
    runtime_dir = args.runtime_dir.resolve()
    model_path = runtime_dir / "model"
    if not (runtime_dir / "ready.json").is_file() or not (model_path / "config.json").is_file():
        raise ValueError("Set up the local voice engine first (Help > Set Up Voice Engine, or run runtime/setup.sh).")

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
        mp3_opt = should_enhance_mp3(args.reference, args.mp3_optimize)
        source = prepare_reference(source, source_rate, clean=args.clean_audio, enhance=mp3_opt)

        import numpy as np
        import soundfile as sf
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

                    results = model.generate(text=chunk, **gen_kwargs)
                    samples = render_chunk(results, index, args.speed)
                    wav.write(samples)
                    if pause:
                        wav.write(np.zeros(round(pause * EXPORT_SAMPLE_RATE / args.speed), dtype=np.float32))

            os.replace(partial, args.output)

    emit("progress", completed=len(chunks), total=len(chunks), message="Voice clone ready.")


def handle_cancel(_signal, _frame):
    raise KeyboardInterrupt


PARENT_EXIT_GRACE_SECONDS = 15.0


def watch_parent_pipe(stream=None) -> threading.Thread:
    """Stop when the app that launched the engine goes away.

    The app holds the write end of stdin open for the engine's lifetime. A quit, crash or force
    quit closes it, so EOF means nobody will collect the output. Cancel the same way as the
    Cancel button. If the main thread is inside a long native call, exit after a grace period
    rather than keep running as an orphan with the model in memory.
    """
    # Read the raw descriptor, not sys.stdin.buffer. A daemon thread blocked inside a buffered
    # read holds the reader's lock, and interpreter shutdown then aborts with "could not acquire
    # lock for <_io.BufferedReader name='<stdin>'>". That turned every finished generation
    # into a crash exit while the app held the lifeline open.
    if stream is not None:
        read = stream.read
    else:
        descriptor = sys.stdin.fileno()

        def read(size: int) -> bytes:
            return os.read(descriptor, size)

    def wait() -> None:
        try:
            while read(4096):
                pass
        except (OSError, ValueError):
            pass
        os.kill(os.getpid(), signal.SIGTERM)
        time.sleep(PARENT_EXIT_GRACE_SECONDS)
        os._exit(130)

    watcher = threading.Thread(target=wait, name="voiceshadows-parent-pipe", daemon=True)
    watcher.start()
    return watcher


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
    parser.add_argument("--parent-pipe", action="store_true",
                        help="Exit when stdin closes. The app passes this so a quit or crash cannot orphan the engine.")
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, handle_cancel)
    if args.parent_pipe:
        watch_parent_pipe()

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
