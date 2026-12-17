#!/usr/bin/env python3
"""VoiceShadows local high-fidelity voice cloning engine (Qwen3-TTS 1.7B Base on MLX)."""

import argparse
from contextlib import contextmanager, nullcontext, redirect_stdout
import errno
import gc
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from types import SimpleNamespace
import _thread

PROTOCOL = sys.stdout
PROTOCOL_LOCK = threading.Lock()
SERVE_PROTOCOL_VERSION = 1
CHUNK_CHARACTERS = 300
MAX_SCRIPT_CHARACTERS = 50_000
MODEL_SAMPLE_RATE = 24_000
EXPORT_SAMPLE_RATE = 48_000
TOKEN_LIMIT = 1_024
SENTENCE_BOUNDARY = re.compile(r'(?<=[.!?])(?P<quote>[”’"\)\]]*)\s+')
ABBREVIATION = re.compile(r"\b(?:Mr|Mrs|Ms|Dr|Prof|St|vs|etc|e\.g|i\.e)\.$", re.I)
INITIALS = re.compile(r"\b(?:[A-Za-z]\.){1,}$")


# The request a warm worker is rendering. Its events carry this id.
REQUEST_ID = None


def emit(kind: str, **fields) -> None:
    if REQUEST_ID is not None and "id" not in fields:
        fields["id"] = REQUEST_ID
    # One write per line, so a cancel delivered between calls cannot split an event.
    line = json.dumps({"type": kind, **fields}, ensure_ascii=False) + "\n"
    with PROTOCOL_LOCK:
        PROTOCOL.write(line)
        PROTOCOL.flush()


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


LOW_DISK_BYTES = 64 * 2**20


def describe_error(error: BaseException, output: Path | None = None) -> str:
    """The message for a failed render. A full disk shows up from libsndfile only as "System
    error.", so name it whenever the write failed for lack of space or the output folder is
    nearly full. Low space is only a likely cause, so the original words follow in that case:
    an unrelated failure stays readable, and the app still recognizes a setup problem."""
    message = str(error) or type(error).__name__
    out_of_space = getattr(error, "errno", None) in (errno.ENOSPC, errno.EDQUOT)
    low_space = False
    if not out_of_space and output is not None:
        try:
            low_space = shutil.disk_usage(output.parent).free < LOW_DISK_BYTES
        except OSError:
            pass
    if not (out_of_space or low_space):
        return message
    advice = (f"There isn’t enough free disk space to save the take in “{output.parent.name if output else 'the output folder'}”. "
              "Free some space and try again.")
    return advice if out_of_space else f"{advice} ({message})"


# MLX keeps freed buffers for reuse, by default up to about the machine's whole memory (23 GB on a
# 24 GB Mac). During one bf16 render of a full 300-character part that cache took the process
# footprint from 4.6 GB to 15.2 GB. A 1 GB cache kept the peak at 8.5 GB with byte-identical takes
# and no slower renders (see docs/LEARNING.md). release_memory() still empties it after each render.
BUFFER_CACHE_BYTES = 1024 * 2**20


def limit_buffer_cache() -> None:
    try:
        import mlx.core as mx
    except ImportError:
        return
    limit = getattr(mx, "set_cache_limit", None) or getattr(getattr(mx, "metal", None), "set_cache_limit", None)
    if limit:
        limit(BUFFER_CACHE_BYTES)


def release_memory() -> None:
    """Return MLX's cached buffers to the system between renders. Weights stay loaded."""
    gc.collect()
    try:
        import mlx.core as mx
    except ImportError:
        return
    clear = getattr(mx, "clear_cache", None) or getattr(getattr(mx, "metal", None), "clear_cache", None)
    if clear:
        clear()


class ModelCache:
    """Holds the loaded model for the life of the process.

    A one-shot run uses it once. A warm worker reuses it until setup links another checkpoint.
    Loading the model draws 700+ values from MLX's global random generator, and seeded takes
    from earlier versions were drawn after that. A warm render replays the same number of draws
    after seeding, so a seed yields the same take whether or not the model was already loaded.
    """

    def __init__(self, loader=None):
        self.loader = loader or load_voice_model
        self.loading_scope = nullcontext
        self.model = None
        self.identity = None
        self.draws = 0
        self.loads = 0

    @staticmethod
    def identify(runtime_dir: Path):
        model = (runtime_dir / "model").resolve()
        marker = (runtime_dir / "ready.json").stat()
        config = (model / "config.json").stat()
        return str(model), marker.st_mtime_ns, marker.st_size, config.st_mtime_ns, config.st_size

    def get(self, runtime_dir: Path, seed=None, announce=None):
        import mlx.core as mx

        limit_buffer_cache()
        identity = self.identify(runtime_dir)
        if self.model is not None and identity == self.identity:
            if seed is not None:
                mx.random.seed(seed)
                for _ in range(self.draws):
                    mx.random.uniform(shape=(1,))
            return self.model

        # Free the previous checkpoint before loading another one.
        self.model = None
        self.identity = None
        release_memory()
        if announce:
            announce()
        if seed is not None:
            mx.random.seed(seed)
        start = mx.random.state[0]
        # This scope must never synthesize, emit request events or publish files.
        with self.loading_scope():
            model = self.loader(runtime_dir / "model")
            self.draws = count_random_draws(start, mx.random.state[0])
            self.model, self.identity = model, identity
            self.loads += 1
        return model


def count_random_draws(start, end, limit: int = 1_000_000) -> int:
    import mlx.core as mx

    key, target = start, end.tolist()
    for count in range(limit):
        if key.tolist() == target:
            return count
        key = mx.random.split(key)[0]
    print("VoiceShadows: model loading used an unknown random sequence; seeds may differ after a reload.",
          file=sys.stderr)
    return 0


def synthesize(args, models: ModelCache | None = None) -> None:
    models = models or ModelCache()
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
        # Interrupting a first import can leave native audio modules only partly
        # initialized. Finish this read-only step before accepting another render.
        with models.loading_scope():
            source, source_rate = read_segment(args.reference, args.trim_start, args.trim_end)
            mp3_opt = should_enhance_mp3(args.reference, args.mp3_optimize)
            source = prepare_reference(source, source_rate, clean=args.clean_audio, enhance=mp3_opt)

            import numpy as np
            import soundfile as sf

        def announce_loading():
            emit("progress", phase="loading", completed=0, total=len(chunks), message="Loading Qwen3-TTS 1.7B Base…")

        previous_loads = models.loads
        loading = models.model is None
        if loading:
            announce_loading()  # before the slow MLX import
        with models.loading_scope():
            import mlx.core as mx

        model = models.get(runtime_dir, seed=args.seed, announce=None if loading else announce_loading)
        if loading or models.loads != previous_loads:
            emit("progress", phase="ready", completed=0, total=len(chunks), message="Preparing speech…")
        reference = mx.array(source)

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


class EngineShutdown(BaseException):
    """SIGTERM or a closed lifeline in a warm worker. Unlike a cancel, it ends the process."""


def handle_shutdown(_signal, _frame):
    raise EngineShutdown


PARENT_EXIT_GRACE_SECONDS = 15.0


def stop_after_parent_exit() -> None:
    os.kill(os.getpid(), signal.SIGTERM)
    time.sleep(PARENT_EXIT_GRACE_SECONDS)
    os._exit(130)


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
        stop_after_parent_exit()

    watcher = threading.Thread(target=wait, name="voiceshadows-parent-pipe", daemon=True)
    watcher.start()
    return watcher


def request_arguments(message: dict, runtime_dir: Path) -> SimpleNamespace:
    """Map a render request to the options the command line accepts, with the same defaults."""

    def path(key: str) -> Path:
        value = message.get(key)
        if not isinstance(value, str) or not value:
            raise ValueError(f"The render request is missing {key}.")
        return Path(value)

    def number(key: str, default):
        value = message.get(key, default)
        if value is None or isinstance(value, bool) or not isinstance(value, (int, float)):
            raise ValueError(f"The render request has an invalid {key}.")
        return float(value)

    optimize = message.get("mp3Optimize")
    seed = message.get("seed")
    if optimize is not None and not isinstance(optimize, bool):
        raise ValueError("The render request has an invalid mp3Optimize.")
    if seed is not None and (isinstance(seed, bool) or not isinstance(seed, int)):
        raise ValueError("The render request has an invalid seed.")
    return SimpleNamespace(
        runtime_dir=runtime_dir,
        reference=path("reference"),
        transcript_file=path("transcriptFile"),
        script_file=path("scriptFile"),
        output=path("output"),
        trim_start=number("trimStart", 0.0),
        trim_end=number("trimEnd", 0.0),
        clean_audio=message.get("cleanAudio") is True,
        mp3_optimize=optimize,
        temperature=number("temperature", 0.65),
        top_p=number("topP", 0.90),
        repetition_penalty=number("repetitionPenalty", 1.5),
        speed=number("speed", 1.0),
        seed=seed,
    )


WAITING_FOR_PREPARATION = "Finishing the voice engine’s preparation…"


class DetachedRender(BaseException):
    """The reader already terminated this request while its shared model loaded."""


class Worker:
    """Serve render requests one at a time with the model kept in memory.

    The app writes newline-delimited JSON to stdin: {"type": "render", "id": n, ...} with the
    command-line options in camel case, and {"type": "cancel", "id": n}. Every event for a
    request carries its id, and each request ends with {"type": "done", "id": n, "status": ...},
    where status is ok, error or cancelled. A cancel interrupts the render between Python steps,
    the same way SIGTERM interrupts a one-shot run. The model itself is never modified by a
    render, so the worker stays usable. During audio preparation or checkpoint loading, a
    cancellation irrevocably detaches the render. Native initialization may still finish
    before the next queued request starts; a request queued meanwhile is told so at once. The app can stop an unresponsive worker. EOF on stdin is the lifeline: the worker exits.
    """

    def __init__(self, runtime_dir: Path, models: ModelCache | None = None, render=None):
        self.runtime_dir = runtime_dir
        self.models = models or ModelCache()
        self.render = render or synthesize
        self.lock = threading.Lock()
        self.arrived = threading.Condition(self.lock)
        self.current = None
        # The queue itself, in arrival order. Cancelling a queued request removes it here at once,
        # so nothing it carried, not even its ID, waits for a main thread blocked in native
        # model preparation.
        self.queued = {}
        self.loading = False
        self.detached_id = None
        self.models.loading_scope = self.loading_scope

    @contextmanager
    def loading_scope(self):
        # Loading is shared work. The cancellation decision and the transition
        # to synthesis must be mutually exclusive, even if the loader fails.
        with self.lock:
            self.loading = True
        try:
            yield
        finally:
            with self.lock:
                self.loading = False
                detached = self.detached_id is not None
                self.detached_id = None
            if detached and not isinstance(sys.exc_info()[1], EngineShutdown):
                raise DetachedRender() from None

    def receive(self, line: bytes) -> None:
        """Runs on the reader thread."""
        try:
            message = json.loads(line)
        except ValueError:
            print("VoiceShadows: ignored a request that is not JSON.", file=sys.stderr)
            return
        if not isinstance(message, dict):
            return
        kind, ident = message.get("type"), message.get("id")
        if not isinstance(ident, int) or isinstance(ident, bool):
            print("VoiceShadows: ignored a request with an invalid id.", file=sys.stderr)
            return
        if kind == "render":
            with self.lock:
                # One request owns the ID until the main thread drains it.
                if ident in (self.current, self.detached_id) or ident in self.queued:
                    return
                self.queued[ident] = message
                self.arrived.notify()
                if self.detached_id is not None:
                    # The main thread is still finishing a cancelled request's native preparation.
                    # Say so now. This request's own events follow once that preparation ends.
                    emit("progress", id=ident, completed=0, total=1, message=WAITING_FOR_PREPARATION)
        elif kind == "cancel":
            with self.lock:
                if ident == self.current:
                    if self.loading:
                        self.detached_id = ident
                        self.current = None
                        emit("done", id=ident, status="cancelled")
                    else:
                        _thread.interrupt_main()
                elif ident in self.queued:
                    # Answer at once. The main thread may be busy loading the model.
                    del self.queued[ident]
                    emit("done", id=ident, status="cancelled")

    def read(self, descriptor: int) -> None:
        pending = b""
        try:
            while True:
                data = os.read(descriptor, 65536)
                if not data:
                    break
                pending += data
                while b"\n" in pending:
                    line, pending = pending.split(b"\n", 1)
                    if line.strip():
                        self.receive(line)
        except (OSError, ValueError):
            pass
        finally:
            stop_after_parent_exit()

    def next_request(self) -> tuple[int, dict]:
        """Waits for the oldest queued request and makes it current in one step under the lock.

        An interrupt raised while waiting leaves the queue unchanged."""
        with self.arrived:
            while not self.queued:
                self.arrived.wait()
            ident = next(iter(self.queued))
            self.current = ident
            return ident, self.queued.pop(ident)

    def run(self) -> None:
        while True:
            try:
                ident, message = self.next_request()
            except KeyboardInterrupt:
                continue  # a cancel that arrived after its request finished
            self.handle(ident, message)

    def handle(self, ident: int, message: dict) -> None:
        global REQUEST_ID
        finished = False
        try:
            REQUEST_ID = ident
            request = None
            try:
                status = "error"
                request = request_arguments(message, self.runtime_dir)
                self.render(request, self.models)
                status = "ok"
            except DetachedRender:
                REQUEST_ID = None
                release_memory()
                return
            except KeyboardInterrupt:
                status = "cancelled"
            except Exception as error:
                emit("error", message=describe_error(error, getattr(request, "output", None)))
            with self.lock:
                self.current = None
            REQUEST_ID = None
            emit("done", id=ident, status=status)
            finished = True
            release_memory()
        except KeyboardInterrupt:
            with self.lock:
                self.current = None
            REQUEST_ID = None
            if not finished:
                emit("done", id=ident, status="cancelled")


def serve(args) -> int:
    # A background launcher can pass SIG_IGN through exec. interrupt_main()
    # needs Python’s normal SIGINT handler to cancel an active request.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    signal.signal(signal.SIGTERM, handle_shutdown)
    worker = Worker(args.runtime_dir.resolve())
    reader = threading.Thread(target=worker.read, args=(sys.stdin.fileno(),), name="voiceshadows-requests", daemon=True)
    reader.start()
    emit("ready", protocol=SERVE_PROTOCOL_VERSION, pid=os.getpid())
    try:
        worker.run()
    except EngineShutdown:
        return 130
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--analyze", type=Path, default=None, help="Analyze an audio file (WAV/MP3) and exit")
    parser.add_argument("--serve", action="store_true",
                        help="Keep the model loaded and render requests from stdin. EOF on stdin stops the worker.")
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
    if args.serve:
        return serve(args)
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
        emit("error", message=describe_error(error, args.output))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
