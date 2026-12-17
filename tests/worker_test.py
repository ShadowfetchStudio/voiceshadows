#!/usr/bin/env python3
"""Warm engine worker protocol checks. No model, weights or GPU needed.

The worker runs the real `engine.py --serve` loop with a synthetic render function, so the
request framing, ids, cancellation and lifeline are the ones the app uses.
"""

import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "runtime"))
import engine  # noqa: E402

# A render that behaves like synthesize: progress, then an output file, an error or a long,
# interruptible stall depending on the script text.
WORKER_HARNESS = """
import sys, time
from pathlib import Path
sys.path.insert(0, sys.argv.pop(1))
import engine
LOADS = []
def fake_loader(path):
    LOADS.append(path)
    engine.emit("progress", message="native load")
    time.sleep(1.5)  # native checkpoint loading the reader thread cannot interrupt
    return object()
def render(args, models):
    text = args.script_file.read_text()
    engine.emit("progress", completed=0, total=1, message="rendering " + text)
    if text.startswith("cached"):
        models.loader = fake_loader
        models.get(args.runtime_dir)
        args.output.write_bytes(b"audio")
        engine.emit("progress", message=f"loads {len(LOADS)}")
        return
    if text in ("load", "load-fail"):
        with models.loading_scope():
            engine.emit("progress", message="native load")
            time.sleep(1.5)
            if text == "load-fail":
                raise RuntimeError("late loader failure")
    if text == "fail":
        raise ValueError("Synthetic failure")
    if text == "stall":
        for _ in range(3000):
            time.sleep(0.01)
    if text == "stuck":
        time.sleep(30)
    args.output.write_bytes(b"audio")
    engine.emit("progress", completed=1, total=1, message="Voice clone ready.")
engine.synthesize = render
sys.exit(engine.main())
"""


class WorkerProcess:
    def __init__(self, folder: Path, *extra: str):
        self.folder = folder
        self.process = subprocess.Popen(
            [sys.executable, "-c", WORKER_HARNESS, str(ROOT / "runtime"), "--serve", "--runtime-dir", str(folder), *extra],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.buffer = b""
        ready = self.next_event(5)
        assert ready["type"] == "ready" and ready["protocol"] == engine.SERVE_PROTOCOL_VERSION, ready
        self.pid = ready["pid"]

    def send(self, message: dict) -> None:
        self.process.stdin.write((json.dumps(message) + "\n").encode())
        self.process.stdin.flush()

    def render(self, ident: int, text: str) -> None:
        script = self.folder / f"script-{ident}.txt"
        script.write_text(text)
        self.send({"type": "render", "id": ident, "reference": str(self.folder / "ref.wav"),
                   "transcriptFile": str(script), "scriptFile": str(script),
                   "output": str(self.folder / f"out-{ident}.wav"), "cleanAudio": True,
                   "mp3Optimize": False, "temperature": 0.55, "seed": 7})

    def next_event(self, timeout: float) -> dict:
        deadline = time.monotonic() + timeout
        descriptor = self.process.stdout.fileno()
        while b"\n" not in self.buffer:
            remaining = deadline - time.monotonic()
            assert remaining > 0, f"No event within {timeout} s"
            readable, _, _ = select.select([descriptor], [], [], remaining)
            if readable:
                data = os.read(descriptor, 65536)
                assert data, f"Worker exited: {self.process.wait()} {self.process.stderr.read().decode()[-400:]}"
                self.buffer += data
        line, self.buffer = self.buffer.split(b"\n", 1)
        return json.loads(line)

    def until_done(self, ident: int, timeout: float = 5) -> tuple[list[dict], dict]:
        events = []
        while True:
            event = self.next_event(timeout)
            if event["type"] == "done" and event["id"] == ident:
                return events, event
            events.append(event)

    def close(self) -> int:
        self.process.stdin.close()
        try:
            return self.process.wait(timeout=5)
        finally:
            if self.process.poll() is None:
                self.process.kill()
                self.process.wait()
            self.process.stdout.close()
            self.process.stderr.close()


def test_worker_serves_requests_in_order_with_ids():
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        worker = WorkerProcess(Path(tmp))
        try:
            worker.render(1, "first")
            worker.render(2, "second")
            events, done = worker.until_done(1)
            assert done["status"] == "ok", done
            assert events and all(event["id"] == 1 for event in events), events
            assert events[0]["message"] == "rendering first"
            events, done = worker.until_done(2)
            assert done["status"] == "ok" and events[0]["message"] == "rendering second", (events, done)
            assert (Path(tmp) / "out-2.wav").read_bytes() == b"audio"
        finally:
            assert worker.close() == 130
    print("[PASS] Warm worker answers two queued renders in order with their ids")


def test_worker_reports_errors_and_keeps_serving():
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        worker = WorkerProcess(Path(tmp))
        try:
            worker.render(1, "fail")
            events, done = worker.until_done(1)
            assert done["status"] == "error", done
            assert {"type": "error", "id": 1, "message": "Synthetic failure"} in events, events
            # A malformed request, an unhashable id, and a request without paths must not stop the worker.
            worker.process.stdin.write(b"not json\n")
            worker.send({"type": "render", "id": []})
            worker.send({"type": "cancel", "id": {"bad": 1}})
            worker.send({"type": "render", "id": 2})
            events, done = worker.until_done(2)
            assert done["status"] == "error" and "missing" in events[-1]["message"], (events, done)
            worker.send({"type": "render", "id": 3, "reference": "r", "transcriptFile": "t", "scriptFile": "s",
                         "output": "o", "speed": "fast"})
            events, done = worker.until_done(3)
            assert done["status"] == "error" and "speed" in events[-1]["message"], (events, done)
            worker.render(4, "after")
            _, done = worker.until_done(4)
            assert done["status"] == "ok", done
        finally:
            worker.close()
    print("[PASS] Warm worker reports render and request errors, then keeps serving")


def test_worker_cancels_in_process_and_stays_warm():
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        worker = WorkerProcess(Path(tmp))
        try:
            worker.render(1, "stall")
            assert worker.next_event(5)["message"] == "rendering stall"
            started = time.monotonic()
            worker.send({"type": "cancel", "id": 1})
            _, done = worker.until_done(1)
            assert done["status"] == "cancelled", done
            assert time.monotonic() - started < 1, "Cancel took too long"
            assert not (Path(tmp) / "out-1.wav").exists()
            # A cancel for a finished request is ignored and cannot interrupt the next one.
            worker.send({"type": "cancel", "id": 1})
            worker.render(2, "next")
            _, done = worker.until_done(2)
            assert done["status"] == "ok", done
            assert worker.process.poll() is None and worker.pid == worker.process.pid
        finally:
            worker.close()
    print("[PASS] Cancel stops one render in under a second and the same worker serves the next")


def test_cancel_during_native_load_cannot_publish_or_answer_twice():
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        worker = WorkerProcess(Path(tmp))
        try:
            for ident, text in [(0, "load"), (3, "load-fail")]:
                worker.render(ident, text)
                worker.next_event(5)
                assert worker.next_event(5)["message"] == "native load"
                worker.send({"type": "cancel", "id": ident})
                worker.send({"type": "cancel", "id": ident})
                _, done = worker.until_done(ident, timeout=0.9)
                assert done["status"] == "cancelled"
                worker.render(ident, "duplicate after cancel")
                worker.render(ident + 1, "next")
                events, retry = worker.until_done(ident + 1)
                assert retry["status"] == "ok"
                assert all(e.get("id") == ident + 1 for e in events), events
                assert not (Path(tmp) / f"out-{ident}.wav").exists()
        finally:
            worker.close()
    print("[PASS] Cancel detaches a render from native loading and suppresses late output")


def test_consecutive_cancellations_share_one_native_load():
    # Round 10: cancel during the shared load, cancel the queued retry, then retry again.
    # The leftover preparation must serve the final retry rather than run a second time.
    # The real ModelCache bounds MLX's buffer cache before loading, so this needs MLX.
    try:
        import mlx.core  # noqa: F401
    except ImportError:
        print("[SKIP] Consecutive cancellation check needs MLX")
        return
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        runtime = Path(tmp)
        (runtime / "weights").mkdir()
        (runtime / "weights" / "config.json").write_text("{}")
        (runtime / "model").symlink_to("weights")
        (runtime / "ready.json").write_text("{}")
        worker = WorkerProcess(runtime)
        try:
            worker.render(1, "cached first")
            assert worker.next_event(5)["message"] == "rendering cached first"
            assert worker.next_event(5)["message"] == "native load"
            started = time.monotonic()
            worker.send({"type": "cancel", "id": 1})
            _, done = worker.until_done(1, timeout=0.5)
            assert done["status"] == "cancelled", done
            worker.render(2, "cached second")
            worker.send({"type": "cancel", "id": 2})
            events, done = worker.until_done(2, timeout=0.5)
            assert done["status"] == "cancelled", (events, done)
            worker.render(3, "cached retry")
            events, done = worker.until_done(3)
            elapsed = time.monotonic() - started
            assert done["status"] == "ok", (events, done)
            assert all(event.get("id") == 3 for event in events), events
            assert events[-1]["message"] == "loads 1", events
            assert elapsed < 2.5, f"The retry waited {elapsed:.2f} s for a 1.5 s load"
            for ident in (1, 2):
                assert not (runtime / f"out-{ident}.wav").exists()
        finally:
            worker.close()
    print("[PASS] Consecutive cancellations reuse one native load and the retry follows it at once")


def test_retry_queued_behind_detached_preparation_is_acknowledged():
    # Round 10: a retry sent while a cancelled request's native preparation drains used to get
    # no event until that preparation ended. It now learns at once what it is waiting for.
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        worker = WorkerProcess(Path(tmp))
        try:
            worker.render(1, "load")
            worker.next_event(5)
            assert worker.next_event(5)["message"] == "native load"
            worker.send({"type": "cancel", "id": 1})
            _, done = worker.until_done(1, timeout=0.5)
            assert done["status"] == "cancelled", done
            sent = time.monotonic()
            worker.render(2, "next")
            first = worker.next_event(0.5)
            assert first["id"] == 2 and first["type"] == "progress", first
            assert "phase" not in first, "Waiting must keep the normal cancellation grace"
            assert first["message"] == engine.WAITING_FOR_PREPARATION, first
            assert time.monotonic() - sent < 0.5
            events, done = worker.until_done(2)
            assert done["status"] == "ok", (events, done)
            assert events[0]["message"] == "rendering next", events
            # Nothing is draining now, so a later request gets no waiting event.
            worker.render(3, "after")
            events, done = worker.until_done(3)
            assert done["status"] == "ok" and events[0]["message"] == "rendering after", events
        finally:
            worker.close()
    print("[PASS] A retry queued behind a cancelled native preparation is acknowledged at once")


def test_background_worker_cancellation():
    # Background shells may ignore SIGINT. exec preserves that disposition.
    previous = signal.signal(signal.SIGINT, signal.SIG_IGN)
    try:
        test_worker_cancels_in_process_and_stays_warm()
    finally:
        signal.signal(signal.SIGINT, previous)


def test_worker_cancels_a_queued_request_immediately():
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        worker = WorkerProcess(Path(tmp))
        try:
            worker.render(1, "stall")
            assert worker.next_event(5)["message"] == "rendering stall"
            worker.render(2, "queued")
            worker.render(2, "duplicate")
            worker.send({"type": "cancel", "id": 2})
            done = worker.next_event(1)
            assert done == {"type": "done", "id": 2, "status": "cancelled"}, done
            worker.send({"type": "cancel", "id": 1})
            _, done = worker.until_done(1)
            assert done["status"] == "cancelled"
            worker.render(3, "after")
            events, done = worker.until_done(3)
            assert done["status"] == "ok" and all(event["id"] == 3 for event in events), events
            assert not (Path(tmp) / "out-2.wav").exists()
        finally:
            worker.close()
    print("[PASS] Cancelling a queued render answers at once and never runs it")


def test_worker_exits_when_lifeline_closes():
    with tempfile.TemporaryDirectory(prefix="vs-worker-") as tmp:
        for text in (None, "stuck"):
            worker = WorkerProcess(Path(tmp))
            if text:
                worker.render(1, text)
                assert worker.next_event(5)["message"] == "rendering stuck"
            started = time.monotonic()
            code = worker.close()
            elapsed = time.monotonic() - started
            assert code == 130, code
            assert elapsed < 2, elapsed
    print("[PASS] Warm worker exits within 2 s of the app closing its lifeline, idle or rendering")


def test_request_arguments_match_command_line_defaults():
    folder = Path("/tmp")
    args = engine.request_arguments({"reference": "r", "transcriptFile": "t", "scriptFile": "s", "output": "o"}, folder)
    assert (args.temperature, args.top_p, args.repetition_penalty, args.speed) == (0.65, 0.90, 1.5, 1.0)
    assert (args.trim_start, args.trim_end, args.clean_audio, args.mp3_optimize, args.seed) == (0, 0, False, None, None)
    for bad in ({"seed": "1"}, {"seed": True}, {"mp3Optimize": "yes"}, {"trimStart": None}):
        try:
            engine.request_arguments({"reference": "r", "transcriptFile": "t", "scriptFile": "s", "output": "o", **bad}, folder)
        except ValueError:
            continue
        raise AssertionError(bad)
    print("[PASS] Render requests use the command line's defaults and reject invalid values")


def test_model_cache_reloads_only_when_setup_changes_and_keeps_seeds():
    try:
        import mlx.core as mx
    except ImportError:
        print("[SKIP] Model cache seed check needs MLX")
        return

    loads = []

    def loader(path):
        # Like the real model, construction draws from the global generator.
        for _ in range(5):
            mx.random.uniform(shape=(2,))
        loads.append(path)
        return object()

    with tempfile.TemporaryDirectory(prefix="vs-cache-") as tmp:
        runtime = Path(tmp)
        for name in ("a", "b"):
            (runtime / name).mkdir()
            (runtime / name / "config.json").write_text("{}")
        (runtime / "model").symlink_to("a")
        (runtime / "ready.json").write_text("{}")

        def sample():
            return mx.random.uniform(shape=(4,)).tolist()

        cold = engine.ModelCache(loader)
        cold.get(runtime, seed=124)
        one_shot = sample()
        # The buffer cache is bounded before the model loads (it otherwise grows to nearly all memory).
        assert mx.set_cache_limit(engine.BUFFER_CACHE_BYTES) == engine.BUFFER_CACHE_BYTES
        assert cold.loads == 1 and cold.draws == 5
        assert cold.get(runtime, seed=124) is cold.model
        assert sample() == one_shot, "A warm seeded render must match a freshly loaded one"
        (runtime / "model").unlink()
        (runtime / "model").symlink_to("b")
        cold.get(runtime)
        assert cold.loads == 2 and loads[-1] == runtime / "model"
        os.utime(runtime / "ready.json", ns=(1, 1))
        cold.get(runtime)
        assert cold.loads == 3
    print("[PASS] Model cache reloads after setup changes, replays load draws for seeds and bounds MLX's buffer cache")


def test_cancellation_matrix_rejects_false_success():
    from warm_endurance import cancellation_passed

    assert cancellation_passed("cancelled", 2.0, True, True, False)
    assert not cancellation_passed("cancelled", 2.001, True, True, False)
    assert not cancellation_passed("ok", 0.1, True, True, False)
    assert not cancellation_passed("error", 0.1, True, True, False)
    assert not cancellation_passed("cancelled", 0.1, False, True, False)
    assert not cancellation_passed("cancelled", 0.1, True, False, False)
    assert not cancellation_passed("cancelled", 0.1, True, True, True)


def test_cancel_releases_queued_payload_before_native_load_finishes():
    from contextlib import redirect_stdout
    import io
    import tracemalloc

    with tempfile.TemporaryDirectory(prefix="vs-backlog-") as tmp, redirect_stdout(io.StringIO()):
        worker = engine.Worker(Path(tmp))
        tracemalloc.start()
        try:
            for ident in range(64):
                worker.receive(json.dumps({"type": "render", "id": ident, "reference": "x" * 65536}).encode())
                worker.receive(json.dumps({"type": "cancel", "id": ident}).encode())
            retained, _ = tracemalloc.get_traced_memory()
            assert retained < 512 * 1024, retained
        finally:
            tracemalloc.stop()
    print(f"[PASS] Cancelled backlog retained {retained} Python bytes before draining")


def test_cancelled_backlog_stays_bounded_while_native_load_blocks():
    # Round 12: a person who keeps pressing Generate and Cancel while the model loads sent one
    # render and one cancel each time. Every cancelled ID stayed in the queue and in a reserved
    # set until the blocked main thread drained it, so the backlog grew with every press.
    import tracemalloc

    protocol = engine.PROTOCOL
    with tempfile.TemporaryDirectory(prefix="vs-backlog-") as tmp, open(os.devnull, "w") as discard:
        worker = engine.Worker(Path(tmp))
        engine.PROTOCOL = discard  # 20,000 acknowledgements, none of them retained
        tracemalloc.start()
        try:
            samples = []
            for ident in range(1000, 21000):
                worker.receive(json.dumps({"type": "render", "id": ident}).encode())
                worker.receive(json.dumps({"type": "cancel", "id": ident}).encode())
                if ident in (1999, 20999):
                    samples.append(tracemalloc.get_traced_memory()[0])
        finally:
            tracemalloc.stop()
            engine.PROTOCOL = protocol
    growth = samples[1] - samples[0]
    assert growth < 16 * 1024, f"19,000 cancelled requests left {growth} bytes queued before draining"
    print(f"[PASS] 19,000 more cancelled requests grew the blocked worker's backlog by {growth} bytes")


if __name__ == "__main__":
    test_cancelled_backlog_stays_bounded_while_native_load_blocks()
    test_cancel_releases_queued_payload_before_native_load_finishes()
    test_cancellation_matrix_rejects_false_success()
    test_request_arguments_match_command_line_defaults()
    test_model_cache_reloads_only_when_setup_changes_and_keeps_seeds()
    test_worker_serves_requests_in_order_with_ids()
    test_worker_reports_errors_and_keeps_serving()
    test_worker_cancels_in_process_and_stays_warm()
    test_background_worker_cancellation()
    test_cancel_during_native_load_cannot_publish_or_answer_twice()
    test_consecutive_cancellations_share_one_native_load()
    test_retry_queued_behind_detached_preparation_is_acknowledged()
    test_worker_cancels_a_queued_request_immediately()
    test_worker_exits_when_lifeline_closes()
    print("ALL WORKER TESTS PASSED.")
