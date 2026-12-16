#!/usr/bin/env python3
"""Repeatable synthetic stress-test suite for VoiceShadows (WAV/MP3 analysis, chunking, and conditioning)."""

import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]
PYTHON = ROOT / ".runtime/venv/bin/python"
ENGINE = ROOT / "runtime/engine.py"
FIXTURE_MP3 = ROOT / "tests/fixtures/librivox_sample_128kb.mp3"

sys.path.insert(0, str(ROOT / "runtime"))
import engine  # noqa: E402
from quality_probe import score_decodes, simulate_input, word_edits  # noqa: E402
import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402


def run_analyze(path: Path) -> dict:
    proc = subprocess.run([str(PYTHON), str(ENGINE), "--analyze", str(path)], capture_output=True, text=True, check=True)
    return json.loads(proc.stdout.strip().splitlines()[-1])


def test_mp3_fixture_and_autowindow() -> None:
    assert FIXTURE_MP3.is_file(), f"Missing MP3 fixture at {FIXTURE_MP3}"
    info = run_analyze(FIXTURE_MP3)
    assert info["duration"] > 90.0, info
    assert info["suggestedEnd"] - info["suggestedStart"] >= 15.0, info
    print(f"[PASS] MP3 fixture analysis & auto-window: {info['suggestedStart']}s–{info['suggestedEnd']}s")


def test_mp3_conditioning_dsp() -> None:
    y, sr = sf.read(FIXTURE_MP3, dtype="float32", always_2d=True)
    seg = y[int(11.5 * sr) : int(30.5 * sr)].mean(axis=1)
    # Add synthetic leading dead silence + 50Hz rumble
    t = np.arange(len(seg), dtype=np.float32) / sr
    noisy = np.concatenate([np.zeros(int(sr * 0.8), dtype=np.float32), seg + 0.05 * np.sin(2 * math.pi * 50 * t)])
    out = engine.condition_reference_audio(noisy, sr, mp3_optimize=True)
    assert np.isfinite(out).all()
    rms_db = 20 * math.log10(float(np.sqrt(np.mean(out**2))) + 1e-9)
    peak_db = 20 * math.log10(float(np.max(np.abs(out))) + 1e-9)
    assert -25.0 <= rms_db <= -16.0, f"Unexpected conditioned RMS: {rms_db:.1f} dB"
    assert peak_db <= -1.0, f"Peak exceeded ceiling: {peak_db:.1f} dB"
    # Verify clean trailing silence pad (~150ms) prevents trailing phoneme bleed
    tail_rms = float(np.sqrt(np.mean(out[-int(sr * 0.12) :] ** 2)))
    assert tail_rms < 1e-4, f"Expected clean trailing silence pad, got rms={tail_rms}"
    print(f"[PASS] MP3 conditioning DSP: rms={rms_db:.1f} dB, peak={peak_db:.1f} dB, clean 150ms boundary")


def test_soft_reference_edges():
    # A quiet first and last word with a stronger middle and one loud click.
    # Scaling the whole take should not cut words away from its transcript.
    rate = 24000
    wave = np.zeros(8 * rate, np.float32)
    tone = 0.18 * np.sin(2 * np.pi * 220 * np.arange(rate) / rate)
    wave[rate:-rate] = np.tile(tone, 6)
    wave[rate:2 * rate] *= 0.05
    wave[-2 * rate:-rate] *= 0.05
    for gain_db in [0, -12, -24, -30, -36]:
        take = wave * (10 ** (gain_db / 20))
        take[3 * rate] = 0.98
        trimmed = engine.trim_edge_silence(take, rate)
        pad = round(0.065 * rate)
        assert len(trimmed) == 6 * rate + 2 * pad, (gain_db, len(trimmed) / rate)
        assert np.array_equal(trimmed[pad:-pad], take[rate:-rate])
    assert np.array_equal(wave, engine.trim_edge_silence(wave, rate, pad_ms=1100))
    print("[PASS] Reference trim preserves soft speech at five input levels and ignores a peak")


def test_quiet_reference_leveling():
    rate = 24000
    t = np.arange(6 * rate) / rate
    voice = np.where(t % 0.5 < 0.32, np.sin(2 * np.pi * 240 * t), 0.0)
    noise = np.random.default_rng(23).standard_normal(len(t))

    def level(samples):
        return 10 * np.log10(np.mean(np.square(samples)))

    def cleaned(samples):
        audio = engine.condition_reference_audio(samples.astype("float32"), rate)
        assert np.isfinite(audio).all() and np.max(np.abs(audio)) < 0.842
        return audio

    quiet = 0.008 * voice + 0.000005 * noise
    result = cleaned(quiet)
    assert -25 < level(result) < -20, level(result)
    assert level(result) - level(quiet) <= 24.1
    mixed = simulate_input(0.01 * voice, rate, 0, 20)
    for x in (0.002 * noise, 0.015 * voice + 0.002 * noise, mixed):
        lift = level(cleaned(x)) - level(x)
        assert lift <= 12.1, lift
    assert abs(level(cleaned(0.2 * voice)) - level(cleaned(0.016 * voice))) < 1
    quiet[3 * rate] = 0.98
    cleaned(quiet)
    print("[PASS] Quiet speech lift, stationary noise, noisy speech and peak limits")


def test_limiter():
    rate = 48000
    tone = (0.1 * np.sin(2 * np.pi * 440 * np.arange(3 * rate) / rate)).astype("float32")
    tone[6000] = 0.99
    tone[-2000] = -0.99
    result = engine.master_output_chunk(tone, rate)
    assert result.dtype == np.float32 and len(result) == len(tone)
    assert result[0] == result[-1] == 0
    assert np.isfinite(result).all() and 0.88 < np.max(np.abs(result)) <= 0.8911
    # A peak elsewhere in the sentence must not distort quiet, sustained vowels.
    spectrum = np.abs(np.fft.rfft(result[rate:2 * rate]))
    thd = np.linalg.norm(spectrum[880::440]) / spectrum[440] * 100
    assert thd < 0.001, f"Unexpected harmonic distortion {thd:.6f}%"
    print(f"[PASS] Transient limiting, quiet tone THD {thd:.8f}%")

    for rate in (24000, 48000):
        rng = np.random.default_rng(291)
        for length in (3, 250, rate):
            signal = rng.normal(0, 0.075, length).astype("float32")
            signal[::2021] += 2.0
            out = engine.master_output_chunk(signal, rate)
            assert np.isfinite(out).all() and np.max(np.abs(out)) <= 0.8911
    for invalid in (np.zeros(10000), np.full(10000, 0.3), np.array([1, np.nan, 0]), np.array([])):
        try:
            engine.master_output_chunk(invalid, rate)
        except ValueError:
            continue
        raise AssertionError("Invalid output should not be exported")
    print("[PASS] Bounded peaks and invalid output rejection")


def test_mp3_override():
    assert engine.should_enhance_mp3(Path("voice.MP3"), None)
    assert not engine.should_enhance_mp3(Path("voice.wav"), None)
    assert engine.should_enhance_mp3(Path("voice.wav"), True)
    assert not engine.should_enhance_mp3(Path("voice.mp3"), False)
    print("[PASS] MP3 enhancement source detection and explicit override")


def test_chunking_edge_cases() -> None:
    cases = [
        ("Dr. Smith met Mr. Jones at St. Louis, e.g. in the U.S.A. Next sentence!", 1),
        (" ".join(["enunciation"] * 40), 2),
        ("Hello.", 1),
        ("Para one.\n\nPara two with—em-dash and \"quotes\"!", 2),
    ]
    for text, expected_min in cases:
        chunks = engine.chunk_script(text)
        assert len(chunks) >= expected_min, (text, chunks)
        assert chunks[-1][1] == 0.0
    print("[PASS] Script chunker edge cases")


def test_edge_wavs() -> None:
    with tempfile.TemporaryDirectory(prefix="vs-stress-") as tmp:
        tmp_dir = Path(tmp)
        silent = tmp_dir / "silent.wav"
        sf.write(silent, np.zeros(48_000 * 6, dtype=np.float32), 48_000)
        info = run_analyze(silent)
        assert info["peakDb"] <= -90.0

        clipped = tmp_dir / "clipped.wav"
        sf.write(clipped, np.ones(48_000 * 6, dtype=np.float32), 48_000)
        info_c = run_analyze(clipped)
        assert info_c["clipped"] is True
    print("[PASS] Synthetic edge WAV analysis (silent & clipped)")


def test_tempo():
    rate = 48000
    tone = np.sin(2 * math.pi * 440 * np.arange(rate * 3) / rate).astype("float32")
    assert engine.adjust_speed(tone, rate, 1) is tone
    for speed in (0.85, 1.15):
        out = engine.adjust_speed(tone, rate, speed)
        pitch = np.argmax(abs(np.fft.rfft(out))) * rate / len(out)
        assert abs(pitch - 440) < 1, pitch
        assert abs(len(out) / rate - 3 / speed) < 0.04
        print(f"[PASS] {speed}x tempo: {len(out)/rate:.3f}s, {pitch:.2f} Hz")


def test_stereo_and_signal():
    rate = 24000
    t = np.arange(5 * rate) / rate
    wave = (0.25 * np.sin(2 * np.pi * 440 * t)).astype("float32")
    center = slice(rate, 4 * rate)
    with tempfile.TemporaryDirectory(prefix="vs-stereo-") as tmp:
        source = Path(tmp) / "test.wav"
        for scale in (-1, 0, 0.5, 1):
            audio = np.column_stack([wave, wave])
            audio[center, 1] *= scale
            sf.write(source, audio, rate, subtype="PCM_24")
            mono, actual_rate = engine.read_segment(source, 1, 4)
            expected = wave[center] * (0.75 if scale == 0.5 else 1)
            assert actual_rate == rate and np.allclose(mono, expected, atol=2e-7), scale
            engine.validate_reference(mono, rate)
        sf.write(source, np.column_stack([-wave, wave]), rate, subtype="PCM_24")
        report = run_analyze(source)
        assert abs(report["peakDb"] + 12) < 0.1, report
    silent = np.zeros(3 * rate, dtype="float32")
    click = silent.copy()
    click[rate] = 0.9
    for bad in [silent, silent + 0.3, silent + np.nan, click, wave * 0.001]:
        try:
            engine.validate_reference(bad, rate)
        except ValueError:
            continue
        raise AssertionError("invalid reference accepted")
    print("[PASS] Stereo cancellation, quiet channels, silence, DC and isolated clicks")


def test_quality_scoring():
    source = np.sin(np.arange(24000) * 2 * np.pi * 220 / 24000).astype("float32") * 0.2
    assert np.array_equal(source, simulate_input(source, 24000, 0, None))
    quiet = simulate_input(source, 24000, -30, None)
    assert abs(20 * np.log10(np.std(quiet) / np.std(source)) + 30) < 0.01
    noisy = simulate_input(source, 24000, 0, 20)
    assert np.array_equal(noisy, simulate_input(source, 24000, 0, 20))
    assert abs(20 * np.log10(np.std(source) / np.std(noisy - source)) - 20) < 0.01
    assert word_edits("One, two!", "one TWO") == (0, 2)
    assert word_edits("one two", "one three two") == (1, 2)
    assert word_edits("one two", "other") == (2, 2)
    assert word_edits("one two", "") == (2, 2)
    assert score_decodes("red boat", "red boat", "red boat" + " go" * 126) == (0, 126, 2, True)
    assert score_decodes("red boat", "red coat", "red coat") == (1, 1, 2, False)
    assert score_decodes("red boat", "red coat", "red moat") == (1, 1, 2, True)
    print("[PASS] Synthetic word scoring tracks both decodes and flags disagreements")


def test_render_path():
    rate = 22050
    signal = (0.1 * np.sin(2 * np.pi * 440 * np.arange(rate * 5) / rate)).astype("float32")
    prepared = engine.prepare_reference(signal, rate, clean=True, enhance=False)
    assert len(prepared) == round(5.21 * engine.MODEL_SAMPLE_RATE)
    assert np.isfinite(prepared).all()
    piece = SimpleNamespace(token_count=32, sample_rate=engine.MODEL_SAMPLE_RATE, audio=prepared)
    result = engine.render_chunk([piece], index=2, speed=1.0)
    assert np.isfinite(result).all() and result.dtype == np.float32
    assert 5.0 < len(result) / engine.EXPORT_SAMPLE_RATE < 5.2
    for failed in ([], [SimpleNamespace(token_count=engine.TOKEN_LIMIT)],
                   [SimpleNamespace(token_count=2, sample_rate=24000, audio=np.zeros(500))]):
        try:
            engine.render_chunk(failed, index=2, speed=1.0)
        except ValueError as error:
            assert "Part 2" in str(error)
            continue
        raise AssertionError("invalid model result accepted")
    print("[PASS] Shared render path checks token limits, empty output and audio format")


def test_bad_reference_fails_before_model_load():
    with tempfile.TemporaryDirectory(prefix="vs-invalid-") as tmp:
        folder = Path(tmp)
        (folder / "model").mkdir()
        (folder / "model/config.json").write_text("{}")
        (folder / "ready.json").write_text("{}")
        text = folder / "words.txt"
        text.write_text("Testing local validation.")
        audio = folder / "dc.wav"
        sf.write(audio, np.full(4 * 24000, 0.2, dtype="float32"), 24000)
        output = folder / "existing.wav"
        output.write_bytes(b"preserve")
        process = subprocess.run([
            str(PYTHON), str(ENGINE), "--reference", str(audio), "--runtime-dir", tmp,
            "--script-file", str(text), "--transcript-file", str(text), "--output", str(output),
            "--no-mp3-optimize",
        ], text=True, capture_output=True, timeout=30)
        assert process.returncode == 1
        events = [json.loads(line) for line in process.stdout.splitlines()]
        assert events[-1]["type"] == "error" and "Too little audio" in events[-1]["message"]
        assert all("Loading Qwen" not in event["message"] for event in events)
        assert output.read_bytes() == b"preserve"
    print("[PASS] Input rejection before model loading preserves the destination")


def test_window_prioritizes_clean_dynamic_audio():
    rate = 16000
    tone = np.sin(2 * np.pi * 440 * np.arange(rate // 10) / rate)
    level = np.zeros(620)
    level[:190] = 0.66
    level[190:370] = 2.0
    level[400:580] = np.tile([0.08, 0.19] * 4 + [0, 0], 18)
    signal = np.clip((level[:, None] * tone).ravel(), -1, 1)
    with tempfile.TemporaryDirectory(prefix="vs-window-") as tmp:
        source = Path(tmp) / "long.wav"
        for left in (signal, np.zeros_like(signal), -signal):
            sf.write(source, np.column_stack([left, signal]), rate)
            start, end = engine.find_best_window(source)
            assert 39.5 <= start <= 40.5, start
            assert abs(end - start - 18) < 0.01
        report = run_analyze(source)
        assert (report["suggestedStart"], report["suggestedEnd"]) == (start, end)
        sf.write(source, np.tile(signal, 3), rate)
        repeated, _ = engine.find_best_window(source)
        assert repeated == start, "Prefer the earliest equivalent window"
        sf.write(source, signal[:rate * 45], rate)
        assert engine.find_best_window(source) == (0, 0)
    print(f"[PASS] Dynamic unclipped audio selected in stereo at {start}s–{end}s")


def test_reference_bounds():
    for start, end in [(0, 3), (10, 55)]:
        segment, rate = engine.read_segment(FIXTURE_MP3, start, end)
        assert len(segment) == rate * (end - start)
    for start, end in [(4, 3), (0, 2.99), (0, 45.01), (0, 0)]:
        try:
            engine.read_segment(FIXTURE_MP3, start, end)
        except ValueError:
            continue
        raise AssertionError((start, end))
    print("[PASS] Reference selection bounds on long MP3")


ENGINE_HARNESS = """
import sys, time
sys.path.insert(0, sys.argv.pop(1))
import engine
def stalled(args):
    engine.emit("progress", completed=0, total=1, message="synthesizing")
    time.sleep(30)
engine.synthesize = stalled
sys.exit(engine.main())
"""


def test_engine_exits_when_app_disappears():
    """An app quit, crash or force quit closes the lifeline pipe. The engine must not keep running."""
    import time
    with tempfile.TemporaryDirectory(prefix="vs-lifeline-") as tmp:
        text = Path(tmp) / "words.txt"
        text.write_text("Testing.")
        base = [str(PYTHON), "-c", ENGINE_HARNESS, str(ROOT / "runtime"), "--reference", str(text),
                "--transcript-file", str(text), "--script-file", str(text), "--output", str(Path(tmp) / "out.wav")]
        for lifeline in (True, False):
            process = subprocess.Popen(base + (["--parent-pipe"] if lifeline else []), stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                assert json.loads(process.stdout.readline())["type"] == "progress", process.stderr.read()
                started = time.monotonic()
                process.stdin.close()
                if lifeline:
                    assert process.wait(timeout=5) == 130, process.stderr.read()
                    assert time.monotonic() - started < 2
                else:
                    # Command-line runs keep working when stdin is closed or redirected.
                    try:
                        process.wait(timeout=1.5)
                        raise AssertionError(f"Engine exited without a lifeline: {process.returncode}")
                    except subprocess.TimeoutExpired:
                        pass
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                process.stdout.close()
                process.stderr.close()
    print("[PASS] Engine stops within 2 s when the app's lifeline pipe closes")


FINISHING_HARNESS = """
import sys
sys.path.insert(0, sys.argv.pop(1))
import engine
def finished(args):
    engine.emit("progress", completed=1, total=1, message="done")
engine.synthesize = finished
sys.exit(engine.main())
"""


def test_engine_finishes_cleanly_while_app_holds_lifeline():
    """The app keeps the lifeline open while waiting for the exit code. A finished engine must
    exit 0 rather than abort at shutdown with the watcher thread inside a stdin read."""
    with tempfile.TemporaryDirectory(prefix="vs-lifeline-") as tmp:
        text = Path(tmp) / "words.txt"
        text.write_text("Testing.")
        command = [str(PYTHON), "-c", FINISHING_HARNESS, str(ROOT / "runtime"), "--reference", str(text),
                   "--transcript-file", str(text), "--script-file", str(text), "--output", str(Path(tmp) / "out.wav"),
                   "--parent-pipe"]
        for attempt in range(5):
            process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                code = process.wait(timeout=20)
                errors = process.stderr.read().decode()
                assert code == 0 and "Fatal Python error" not in errors, (attempt, code, errors[-400:])
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                process.stdin.close()
                process.stdout.close()
                process.stderr.close()
    print("[PASS] Engine exits 0 after finishing while the app holds its lifeline")


def test_soft_output_edges():
    rate = 24000
    wave = np.sin(2 * np.pi * 220 * np.arange(rate * 3) / rate).astype(np.float32)
    wave *= 0.002
    wave[rate:2 * rate] *= 25
    output = engine.master_output_chunk(wave, rate)
    assert len(output) == len(wave), len(output)
    assert np.max(np.abs(output[-rate // 2:])) > 0.001
    padded = np.pad(wave, rate)
    assert 3 * rate <= len(engine.master_output_chunk(padded, rate)) < 3.2 * rate
    print("[PASS] Soft generated onsets and endings with and without padding")


def test_full_disk_is_named():
    """libsndfile reports a full disk as "System error.". The render error must say what to do."""
    with tempfile.TemporaryDirectory() as tmp:
        output = Path(tmp) / "take.wav"
        assert "free disk space" in engine.describe_error(OSError(28, "No space left on device"), output)
        assert engine.describe_error(RuntimeError("System error."), output) == "System error."
        real = engine.shutil.disk_usage
        engine.shutil.disk_usage = lambda path: SimpleNamespace(total=2**30, used=2**30 - 2**20, free=2**20)
        try:
            message = engine.describe_error(RuntimeError("System error."), output)
        finally:
            engine.shutil.disk_usage = real
        assert "free disk space" in message and Path(tmp).name in message, message
        # Low space is only a guess about the cause, so the engine's own words stay in the
        # message: an unrelated failure on a nearly full disk must still be readable, and the
        # app still recognizes a setup problem by its text.
        engine.shutil.disk_usage = lambda path: SimpleNamespace(total=2**30, used=2**30 - 2**20, free=2**20)
        try:
            setup = engine.describe_error(RuntimeError("Run setup.sh to install the tokenizer."), output)
        finally:
            engine.shutil.disk_usage = real
        assert "free disk space" in setup and "Run setup.sh to install the tokenizer." in setup, setup
        assert "System error." in message, message
        assert engine.describe_error(ValueError("Bad request."), None) == "Bad request."
    print("PASS: a full output disk is named in the render error")


if __name__ == "__main__":
    test_full_disk_is_named()
    test_engine_finishes_cleanly_while_app_holds_lifeline()
    test_engine_exits_when_app_disappears()
    test_tempo()
    test_stereo_and_signal()
    test_quality_scoring()
    test_render_path()
    test_bad_reference_fails_before_model_load()
    test_window_prioritizes_clean_dynamic_audio()
    test_reference_bounds()
    test_mp3_fixture_and_autowindow()
    test_mp3_conditioning_dsp()
    test_soft_reference_edges()
    test_soft_output_edges()
    test_quiet_reference_leveling()
    test_limiter()
    test_mp3_override()
    test_chunking_edge_cases()
    test_edge_wavs()
    print("ALL STRESS TESTS PASSED.")
