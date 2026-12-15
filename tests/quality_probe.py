"""Optional, local comparison of synthetic voices under matched generation settings."""
import argparse
import json
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile
import time

import numpy as np
import soundfile as sf

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "runtime"))
import engine  # noqa: E402

PASSAGE = (
    "The morning sunlight filled the room as I opened the window and listened to the birds singing outside. "
    "After a quiet breakfast, I walked down the street to catch a train. A cool breeze carried the scent of fresh rain."
)
PROMPTS = (
    "The blue train crossed the bridge just before sunrise. Can you hear it in the distance?",
    "Please place the green glass beside the silver spoon. Wait a minute, is this the right kitchen?",
    "Soft rain fell all night. By noon, the winding path through the woods was dry again.",
)
MODES = ("studio", "raw", "emphasis", "higher-penalty")


def word_edits(expected, recognized):
    """Compute word edit distance for the short English probes, ignoring case and punctuation."""
    target, prediction = (re.findall(r"[a-z]+", text.lower()) for text in (expected, recognized))
    previous = list(range(len(prediction) + 1))
    for i, word in enumerate(target, 1):
        current = [i]
        for j, guess in enumerate(prediction, 1):
            current.append(min(previous[j] + 1, current[-1] + 1, previous[j - 1] + (guess != word)))
        previous = current
    return previous[-1], len(target)


def score_decodes(target, plain, timed):
    edits, words = word_edits(target, plain)
    other_edits, _ = word_edits(target, timed)
    difference, _ = word_edits(plain, timed)
    return edits, other_edits, words, difference > 0


def simulate_input(samples, rate, gain_db, snr_db):
    """Attenuate a synthetic reference or add repeatable hiss and mains hum."""
    source = samples.astype(np.float32, copy=True)
    if snr_db is not None:
        t = np.arange(len(source)) / rate
        noise = np.random.default_rng(9187).standard_normal(len(source)) + np.sin(2 * np.pi * 60 * t)
        source += noise * (np.std(source) / np.std(noise)) * 10 ** (-snr_db / 20)
        source /= max(1.0, float(np.max(np.abs(source))))
    return source * 10 ** (gain_db / 20)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime-dir", type=Path, default=ROOT / ".runtime")
    parser.add_argument("--whisper-dir", type=Path, help="Optional local Whisper base.en directory for word comparisons")
    parser.add_argument("--voices", nargs="+", default=["Samantha", "Daniel"], help="Installed English macOS voices")
    parser.add_argument("--modes", nargs="+", choices=MODES, default=["studio"])
    parser.add_argument("--input-gain-db", type=float, default=0, help="Reference gain from -36 to 0 dB")
    parser.add_argument("--noise-snr-db", type=float, help="Add synthetic background at a 10–60 dB signal-to-noise ratio")
    args = parser.parse_args()
    if not -36 <= args.input_gain_db <= 0:
        parser.error("--input-gain-db must be between -36 and 0.")
    if args.noise_snr_db is not None and not 10 <= args.noise_snr_db <= 60:
        parser.error("--noise-snr-db must be between 10 and 60.")
    if args.whisper_dir and not (args.whisper_dir / "config.json").is_file():
        parser.error("Supply an already downloaded Whisper model directory or omit --whisper-dir.")
    runtime = args.runtime_dir.resolve()
    if not (runtime / "model/config.json").is_file():
        parser.error("Run runtime/setup.sh or supply a configured local runtime directory.")
    engine.set_offline_environment(runtime)
    import mlx.core as mx

    mx.random.seed(124)
    model = engine.load_voice_model(runtime / "model")
    recognizer = None
    if args.whisper_dir:
        from mlx_audio.stt import load
        recognizer = load(args.whisper_dir.resolve())
        # Whisper uses byte-pair encoding. WordPiece cleanup would change spacing
        # before punctuation and is rejected by recent Transformers builds.
        recognizer.get_tokenizer().hf_tokenizer.clean_up_tokenization_spaces = False

    def embedding(wave):
        vector = np.asarray(model.extract_speaker_embedding(mx.array(wave)), dtype=np.float32).ravel()
        norm = np.linalg.norm(vector)
        if not np.isfinite(norm) or norm <= 0:
            raise ValueError("Could not measure the synthetic speaker embedding.")
        return vector / norm

    results = {mode: [] for mode in args.modes}
    durations = {mode: [] for mode in args.modes}
    references = {mode: [] for mode in args.modes}
    with tempfile.TemporaryDirectory(prefix="vs-probe-") as tmp:
        reference = Path(tmp) / "reference.aiff"
        output = Path(tmp) / "output.wav"
        for voice in args.voices:
            subprocess.run(["say", "-v", voice, "-r", "155", "-o", reference, PASSAGE], check=True)
            raw, rate = engine.read_segment(reference, 0, 0)
            speaker = embedding(engine.resample_audio(raw, rate, engine.MODEL_SAMPLE_RATE))
            # Always compare output identity with the original clean reference.
            source = simulate_input(raw, rate, args.input_gain_db, args.noise_snr_db)
            for mode, scores in results.items():
                cleaned = engine.prepare_reference(source, rate, clean=mode != "raw", enhance=mode == "emphasis")
                if recognizer:
                    sf.write(output, cleaned, engine.MODEL_SAMPLE_RATE, subtype="PCM_24")
                    decoded = recognizer.generate(str(output), return_timestamps=False, temperature=0.0).text
                    references[mode].append(word_edits(PASSAGE, decoded))
                for i, prompt in enumerate(PROMPTS):
                    mx.random.seed(124 + 11 * i)
                    started = time.monotonic()
                    pieces = model.generate(
                        text=prompt, ref_audio=mx.array(cleaned), ref_text=PASSAGE, lang_code="english",
                        max_tokens=engine.TOKEN_LIMIT, verbose=False, temperature=0.55, top_p=0.90,
                        repetition_penalty=1.7 if mode == "higher-penalty" else 1.5,
                    )
                    wave = engine.render_chunk(pieces, i + 1, 1.0)
                    durations[mode].append((len(wave) / engine.EXPORT_SAMPLE_RATE, time.monotonic() - started))
                    sf.write(output, wave, engine.EXPORT_SAMPLE_RATE, subtype="PCM_24")
                    pcm, output_rate = sf.read(output, dtype="float32")
                    similarity = float(speaker @ embedding(engine.resample_audio(pcm, output_rate, engine.MODEL_SAMPLE_RATE)))
                    peak = float(np.max(np.abs(pcm)))
                    if not 0.001 < peak <= 0.8911:
                        raise ValueError("Output outside the expected peak range.")
                    recognition = (0, 0, 0, False)
                    if recognizer:
                        # Timestamps can cause a greedy decoder to repeat a phrase.
                        # Score the whole utterance and the default fallback decoder
                        # separately. Never choose between them by reference accuracy.
                        plain = recognizer.generate(str(output), return_timestamps=False, temperature=0.0).text
                        mx.random.seed(42)
                        timed = recognizer.generate(str(output)).text
                        recognition = score_decodes(prompt, plain, timed)
                    scores.append((similarity, peak, *recognition))
                print(f"Completed {mode}, {len(scores)} renders.", file=sys.stderr, flush=True)

    for mode, scores in results.items():
        similarity, peak, errors, timed_errors, words, disagreements = zip(*scores)
        seconds, elapsed = zip(*durations[mode])
        report = dict(mode=mode, audio_seconds=round(sum(seconds), 3),
                      render_seconds=round(sum(elapsed), 3), real_time_factor=round(sum(elapsed) / sum(seconds), 3),
                      input_gain_db=args.input_gain_db, noise_snr_db=args.noise_snr_db,
                      renders=len(scores), mean_speaker_cosine=round(statistics.mean(similarity), 6),
                      max_peak=round(max(peak), 6))
        if recognizer:
            ref_errors, ref_words = zip(*references[mode])
            report.update(reference_edits=sum(ref_errors), reference_words=sum(ref_words),
                          word_edits=sum(errors), timed_word_edits=sum(timed_errors),
                          target_words=sum(words), disagreeing_renders=sum(disagreements))
        print(json.dumps(report))


if __name__ == "__main__":
    main()
