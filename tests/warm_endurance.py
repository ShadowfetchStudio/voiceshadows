#!/usr/bin/env python3
"""Warm worker endurance and cancellation checks against the real model. Opt-in: needs a
configured runtime with weights, and loads the model, so run it alone.

    .runtime/venv/bin/python tests/warm_endurance.py --runtime-dir RUNTIME --renders 100
    .runtime/venv/bin/python tests/warm_endurance.py --runtime-dir RUNTIME --cancel-matrix
    .runtime/venv/bin/python tests/warm_endurance.py --runtime-dir RUNTIME --minutes 480   # 8 h soak

It speaks the same protocol as the app (`engine.py --serve`) with a synthetic macOS voice as the
reference. Every render is checked for 48 kHz mono PCM24 audio, every stdout line must be a JSON
event, and repeated seeded renders must stay byte-identical. It reports latency, CPU time and
memory (current and lifetime peak footprint) per render, and the slope of memory over the run.
The standalone cancellation matrix fails if a reply exceeds two seconds. It does not reproduce
the Swift app’s escalation during model loading. Generated audio stays in a temporary folder that is removed at the end.
"""

import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import select
import signal
import statistics
import subprocess
import sys
import tempfile
import threading
import time

import numpy as np
import soundfile as sf

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "runtime/engine.py"
TRANSCRIPT = "The morning sunlight filled the room as I opened the window and listened to the birds singing outside."
SCRIPTS = [
    ("This is a local audio test.", 124),
    ("Every render should sound the same when the seed stays the same.", 7),
    ("A warm engine keeps the voice model loaded between takes.", 2026),
]


class RusageInfoV4(ctypes.Structure):
    _fields_ = [("ri_uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        "ri_user_time", "ri_system_time", "ri_pkg_idle_wkups", "ri_interrupt_wkups", "ri_pageins",
        "ri_wired_size", "ri_resident_size", "ri_phys_footprint", "ri_proc_start_abstime",
        "ri_proc_exit_abstime", "ri_child_user_time", "ri_child_system_time", "ri_child_pkg_idle_wkups",
        "ri_child_interrupt_wkups", "ri_child_pageins", "ri_child_elapsed_abstime", "ri_diskio_bytesread",
        "ri_diskio_byteswritten", "ri_cpu_time_qos_default", "ri_cpu_time_qos_maintenance",
        "ri_cpu_time_qos_background", "ri_cpu_time_qos_utility", "ri_cpu_time_qos_legacy",
        "ri_cpu_time_qos_user_initiated", "ri_cpu_time_qos_user_interactive", "ri_billed_system_time",
        "ri_serviced_system_time", "ri_logical_writes", "ri_lifetime_max_phys_footprint", "ri_instructions",
        "ri_cycles", "ri_billed_energy", "ri_serviced_energy", "ri_interval_max_phys_footprint",
        "ri_runnable_time")]


class TimebaseInfo(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


LIBC = ctypes.CDLL("libc.dylib", use_errno=True)
TIMEBASE = TimebaseInfo()
LIBC.mach_timebase_info(ctypes.byref(TIMEBASE))


def usage(pid: int) -> dict:
    info = RusageInfoV4()
    if LIBC.proc_pid_rusage(pid, 4, ctypes.byref(info)) != 0:
        return {}
    ticks = info.ri_user_time + info.ri_system_time
    return {
        "cpu_s": ticks * TIMEBASE.numer / TIMEBASE.denom / 1e9,
        "footprint": info.ri_phys_footprint,
        "peak_footprint": info.ri_lifetime_max_phys_footprint,
        "resident": info.ri_resident_size,
    }


def mb(value: int) -> float:
    return value / 1_048_576


class Worker:
    def __init__(self, runtime: Path, folder: Path, label: str):
        self.diagnostics = open(folder / f"{label}-stderr.log", "wb")
        self.process = subprocess.Popen(
            [sys.executable, str(ENGINE), "--serve", "--runtime-dir", str(runtime)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.diagnostics)
        self.buffer = b""
        self.bad_lines = []
        ready = self.event(60)
        assert ready and ready["type"] == "ready", ready
        self.pid = self.process.pid

    def send(self, message: dict) -> None:
        self.process.stdin.write((json.dumps(message) + "\n").encode())
        self.process.stdin.flush()

    def event(self, timeout: float):
        deadline = time.monotonic() + timeout
        while b"\n" not in self.buffer:
            left = deadline - time.monotonic()
            if left <= 0:
                return None
            ready, _, _ = select.select([self.process.stdout], [], [], left)
            if not ready:
                return None
            chunk = os.read(self.process.stdout.fileno(), 65536)
            if not chunk:
                return None
            self.buffer += chunk
        line, self.buffer = self.buffer.split(b"\n", 1)
        try:
            event = json.loads(line)
            if not isinstance(event, dict) or "type" not in event:
                raise ValueError
            return event
        except ValueError:
            # The app skips such lines. A `done` hidden inside one would leave it waiting.
            self.bad_lines.append(line[:200])
            return self.event(max(0.0, deadline - time.monotonic()))

    def wait_done(self, ident: int, timeout: float):
        deadline = time.monotonic() + timeout
        events = []
        while True:
            event = self.event(max(0.0, deadline - time.monotonic()))
            if event is None:
                return None, events
            events.append(event)
            if event.get("type") == "done" and event.get("id") == ident:
                return event, events

    def stop(self) -> None:
        if self.process.poll() is None:
            self.process.stdin.close()
            try:
                self.process.wait(10)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.diagnostics.close()


def make_reference(folder: Path, voice: str) -> tuple[Path, Path]:
    transcript = folder / "reference.txt"
    transcript.write_text(TRANSCRIPT)
    reference = folder / "reference.aiff"
    subprocess.run(["say", "-v", voice, "-f", str(transcript), "-o", str(reference)], check=True)
    return reference, transcript


def request(ident: int, folder: Path, reference: Path, transcript: Path, text: str, seed, name: str) -> dict:
    script = folder / f"script-{name}.txt"
    script.write_text(text)
    return {"type": "render", "id": ident, "reference": str(reference), "transcriptFile": str(transcript),
            "scriptFile": str(script), "output": str(folder / f"{name}.wav"), "trimStart": 0.0, "trimEnd": 0.0,
            "cleanAudio": True, "mp3Optimize": False, "temperature": 0.65, "topP": 0.9,
            "repetitionPenalty": 1.5, "speed": 1.0, "seed": seed}


def check_audio(path: Path) -> tuple[float, str]:
    info = sf.info(path)
    assert (info.channels, info.samplerate, info.subtype) == (1, 48000, "PCM_24"), info
    samples, _ = sf.read(path, dtype="float32")
    assert np.isfinite(samples).all() and 0.001 < np.max(np.abs(samples)) <= 0.8911
    return info.duration, hashlib.sha256(path.read_bytes()).hexdigest()


class Sampler(threading.Thread):
    """Samples the worker's footprint every `interval` seconds for a memory timeline."""

    def __init__(self, pid: int, interval: float = 0.1):
        super().__init__(daemon=True)
        self.pid, self.interval, self.samples, self.running = pid, interval, [], True
        self.started = time.monotonic()

    def run(self) -> None:
        while self.running:
            value = usage(self.pid).get("footprint")
            if value is None:
                break
            self.samples.append((time.monotonic() - self.started, value))
            time.sleep(self.interval)

    def peak_between(self, start: float, end: float) -> int:
        values = [v for t, v in self.samples if start <= t <= end]
        return max(values) if values else 0


def slope_per_hour(times, values) -> float:
    if len(times) < 3:
        return 0.0
    t = np.asarray(times) / 3600
    return float(np.polyfit(t - t[0], np.asarray(values, dtype=float), 1)[0])


def endurance(args, folder, reference, transcript) -> bool:
    worker = Worker(args.runtime_dir, folder, "endurance")
    sampler = Sampler(worker.pid)
    sampler.start()
    print(f"worker ready, footprint {mb(usage(worker.pid).get('footprint', 0)):.0f} MB before the first render")
    hashes = {}
    rows = []
    ok = True
    started = time.monotonic()
    index = 0
    try:
        while True:
            if args.minutes and time.monotonic() - started > args.minutes * 60:
                break
            if not args.minutes and index >= args.renders:
                break
            index += 1
            text, seed = SCRIPTS[(index - 1) % len(SCRIPTS)]
            output = folder / f"render-{index}.wav"
            before = usage(worker.pid)
            sent = time.monotonic()
            window_start = sent - sampler.started
            worker.send(request(index, folder, reference, transcript, text, seed, f"render-{index}"))
            done, events = worker.wait_done(index, args.timeout)
            elapsed = time.monotonic() - sent
            # The worker frees MLX's buffer cache just after it answers. Measure what it keeps.
            time.sleep(args.settle)
            after = usage(worker.pid)
            render_peak = sampler.peak_between(window_start, time.monotonic() - sampler.started)
            if done is None or done.get("status") != "ok":
                print(f"[FAIL] render {index}: {done} {events[-3:]}")
                ok = False
                break
            duration, digest = check_audio(output)
            output.unlink()
            key = (text, seed)
            if key in hashes and hashes[key] != digest:
                print(f"[FAIL] render {index} changed for seed {seed}: the warm worker drifted")
                ok = False
            hashes.setdefault(key, digest)
            row = {"index": index, "t": time.monotonic() - started, "seconds": elapsed, "audio": duration,
                   "cpu": after.get("cpu_s", 0) - before.get("cpu_s", 0), "footprint": after.get("footprint", 0),
                   "peak": after.get("peak_footprint", 0), "render_peak": render_peak}
            rows.append(row)
            if index == 1 or index % args.report_every == 0:
                print(f"render {index:4d}  {elapsed:6.2f} s for {duration:.2f} s audio  cpu {row['cpu']:6.2f} s  "
                      f"settled {mb(row['footprint']):7.0f} MB  peak in render {mb(render_peak):7.0f} MB  "
                      f"lifetime peak {mb(row['peak']):7.0f} MB", flush=True)
    finally:
        idle = usage(worker.pid)
        sampler.running = False
        worker.stop()
        if args.keep:
            args.keep.mkdir(parents=True, exist_ok=True)
            with open(args.keep / "footprint.csv", "w") as timeline:
                timeline.write("seconds,footprint_bytes\n")
                timeline.writelines(f"{t:.2f},{v}\n" for t, v in sampler.samples)
            with open(args.keep / "renders.csv", "w") as table:
                table.write("index,t,seconds,audio,cpu,footprint,render_peak,lifetime_peak\n")
                table.writelines(f"{r['index']},{r['t']:.2f},{r['seconds']:.3f},{r['audio']:.3f},{r['cpu']:.3f},"
                                 f"{r['footprint']},{r['render_peak']},{r['peak']}\n" for r in rows)
    if worker.bad_lines:
        print(f"[FAIL] {len(worker.bad_lines)} stdout lines were not JSON events: {worker.bad_lines[:3]}")
        ok = False
    warm = rows[1:] if len(rows) > 1 else rows
    if warm:
        latencies = [r["seconds"] for r in warm]
        half = len(warm) // 2 or 1
        print(f"renders {len(rows)}  first (load) {rows[0]['seconds']:.2f} s  warm median {statistics.median(latencies):.2f} s  "
              f"p95 {np.percentile(latencies, 95):.2f} s  max {max(latencies):.2f} s")
        print(f"warm median first half {statistics.median(latencies[:half]):.2f} s  "
              f"second half {statistics.median(latencies[half:]):.2f} s")
        print(f"cpu per warm render median {statistics.median(r['cpu'] for r in warm):.2f} s")
        footprints = [r["footprint"] for r in warm]
        print(f"peak during a warm render: median {mb(statistics.median(r['render_peak'] for r in warm)):.0f} MB  "
              f"max {mb(max(r['render_peak'] for r in warm)):.0f} MB  first render (load) {mb(rows[0]['render_peak']):.0f} MB")
        print(f"settled footprint after render: min {mb(min(footprints)):.0f} MB  max {mb(max(footprints)):.0f} MB  "
              f"slope {mb(slope_per_hour([r['t'] for r in warm], footprints)):.1f} MB/h  "
              f"lifetime peak {mb(rows[-1]['peak']):.0f} MB  idle at end {mb(idle.get('footprint', 0)):.0f} MB")
        print(f"distinct outputs per seeded script: {len(hashes)} scripts, all byte-identical across repeats: {ok}")
    return ok


def cancellation_passed(status, seconds, alive, matching_retry, leftover):
    return status == "cancelled" and seconds <= 2.0 and alive and matching_retry and not leftover


def cancel_matrix(args, folder, reference, transcript) -> bool:
    """Cancel at increasing delays on a fresh worker (the first render also loads the model), then
    render again on the same worker. The take after a cancel must match a fresh process's take."""
    ok = True
    text, seed = SCRIPTS[0]
    baseline_worker = Worker(args.runtime_dir, folder, "cancel-baseline")
    baseline_worker.send(request(1, folder, reference, transcript, text, seed, "baseline"))
    done, _ = baseline_worker.wait_done(1, args.timeout)
    baseline_worker.stop()
    assert done and done["status"] == "ok", done
    _, expected = check_audio(folder / "baseline.wav")
    for delay in args.delays:
        worker = Worker(args.runtime_dir, folder, f"cancel-{delay}")
        worker.send(request(1, folder, reference, transcript, "Cancel me. " * 12, seed, f"cancel-{delay}"))
        time.sleep(delay)
        cancelled_at = time.monotonic()
        worker.send({"type": "cancel", "id": 1})
        done, events = worker.wait_done(1, 30)
        answer = time.monotonic() - cancelled_at
        stage = next((e.get("message") for e in reversed(events) if e.get("type") == "progress"), "before progress")
        if done is None:
            print(f"[FAIL] cancel after {delay:.2f} s: no answer in 30 s (stage: {stage})")
            worker.stop()
            ok = False
            continue
        leftover = folder / f"cancel-{delay}.wav"
        if done["status"] == "cancelled" and leftover.exists():
            print(f"[FAIL] cancel after {delay:.2f} s left an output file")
            ok = False
        retry_start = time.monotonic()
        worker.send(request(2, folder, reference, transcript, text, seed, f"after-{delay}"))
        again, later = worker.wait_done(2, args.timeout)
        retry_time = time.monotonic() - retry_start
        late = sum(event.get("id") == 1 for event in later)
        alive = worker.process.poll() is None
        worker.stop()
        if again is None or again.get("status") != "ok":
            errors = [e.get("message") for e in later if e.get("type") == "error"]
            print(f"[FAIL] render after cancel at {delay:.2f} s ({stage}): {again} {errors}")
            ok = False
            continue
        _, digest = check_audio(folder / f"after-{delay}.wav")
        same = digest == expected
        # A matching retry alone could hide a failed or late cancellation.
        passed = cancellation_passed(done["status"], answer, alive, same, leftover.exists())
        passed = passed and late == 0
        ok = ok and passed
        grace = "within" if answer <= 2.0 else "OUTSIDE"
        print(f"[{'PASS' if passed else 'FAIL'}] cancel after {delay:4.2f} s during '{stage}': {done['status']} in "
              f"{answer:.2f} s ({grace} the standalone 2 s target), next render {'matches' if same else 'DIFFERS from'} "
              f"a fresh process, worker alive {alive}, retry {retry_time:.2f} s, late events {late}")
    return ok


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--runtime-dir", type=Path, required=True)
    parser.add_argument("--renders", type=int, default=50)
    parser.add_argument("--minutes", type=float, default=0, help="Run for this long instead of a fixed count.")
    parser.add_argument("--report-every", type=int, default=10)
    parser.add_argument("--settle", type=float, default=0.5, help="Wait before measuring retained memory.")
    parser.add_argument("--timeout", type=float, default=300)
    parser.add_argument("--voice", default="Samantha")
    parser.add_argument("--cancel-matrix", action="store_true")
    parser.add_argument("--delays", type=float, nargs="*", default=[0.0, 0.1, 0.3, 0.6, 1.0, 2.0, 4.0, 8.0])
    parser.add_argument("--keep", type=Path, help="Copy worker diagnostics here before cleaning up.")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="vs-endurance-") as tmp:
        folder = Path(tmp)
        reference, transcript = make_reference(folder, args.voice)
        ok = cancel_matrix(args, folder, reference, transcript) if args.cancel_matrix \
            else endurance(args, folder, reference, transcript)
        if args.keep:
            args.keep.mkdir(parents=True, exist_ok=True)
            for log in folder.glob("*-stderr.log"):
                (args.keep / log.name).write_bytes(log.read_bytes())
    print("ALL ENDURANCE CHECKS PASSED." if ok else "ENDURANCE CHECKS FAILED.")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
