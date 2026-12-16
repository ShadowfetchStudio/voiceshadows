#!/usr/bin/env python3
"""Real-model stress checks for the warm worker. Opt-in: needs a configured runtime with weights
and loads the model, so run it alone.

    .runtime/venv/bin/python tests/warm_stress.py --runtime-dir RUNTIME [--low-disk-folder DIR]

Renders 300, 1,500 and 3,000 characters and reports time, audio length and peak footprint;
cancels a 50,000-character render mid-synthesis; kills the worker mid-render; and loads a fresh
worker, as after the idle unload. With --low-disk-folder (a nearly full disk image you created)
it also checks that a render onto a full disk fails with a message that names the disk, leaves
no partial file and keeps the worker serving. Synthetic voice only; audio stays in a temporary
folder that is removed at the end.
"""
import argparse, os, random, signal, sys, tempfile, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from warm_endurance import Worker, Sampler, make_reference, request, check_audio, usage, mb  # noqa: E402


random.seed(7)
WORDS = ("river morning quiet garden window station letter summer orange careful gentle bright "
         "station market kitchen picture travel history music distant evening patient simple").split()


def sentences(characters: int) -> str:
    out = []
    while sum(len(s) + 1 for s in out) < characters:
        words = [random.choice(WORDS) for _ in range(random.randint(8, 16))]
        out.append(" ".join(words).capitalize() + ".")
    return " ".join(out)[:characters].rsplit(" ", 1)[0] + "."


def leftovers(folder: Path):
    return sorted(p.name for p in folder.iterdir() if p.name.startswith(".voiceshadows-"))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--runtime-dir", type=Path, required=True)
    parser.add_argument("--low-disk-folder", type=Path)
    options = parser.parse_args()
    runtime, lowdisk = options.runtime_dir, options.low_disk_folder
    ok = True
    with tempfile.TemporaryDirectory(prefix="vs-stress-") as tmp:
        folder = Path(tmp)
        reference, transcript = make_reference(folder, "Samantha")
        worker = Worker(runtime, folder, "stress")
        sampler = Sampler(worker.pid)
        sampler.start()
        ident = 0
        print(f"uptime {os.popen('uptime').read().strip()}", flush=True)
        for characters in (300, 1500, 3000):
            ident += 1
            text = sentences(characters)
            t0 = time.monotonic() - sampler.started
            started = time.monotonic()
            worker.send(request(ident, folder, reference, transcript, text, 124, f"long-{characters}"))
            done, events = worker.wait_done(ident, 1800)
            elapsed = time.monotonic() - started
            t1 = time.monotonic() - sampler.started
            if not done or done.get("status") != "ok":
                print(f"long {characters}: FAILED {done} {events[-3:]}", flush=True)
                ok = False
                continue
            duration, _ = check_audio(folder / f"long-{characters}.wav")
            parts = max((e.get("total") or 0) for e in events if e.get("type") == "progress")
            print(f"long {len(text):5d} chars {parts:2d} parts: {elapsed:7.1f} s for {duration:6.1f} s audio "
                  f"(RTF {elapsed / duration:.2f})  peak {mb(sampler.peak_between(t0, t1)):6.0f} MB  "
                  f"after {mb(usage(worker.pid)['footprint']):6.0f} MB", flush=True)

        # 50,000 characters, cancelled once it is well into synthesis.
        ident += 1
        worker.send(request(ident, folder, reference, transcript, sentences(50_000), 124, "max"))
        time.sleep(15)
        cancel_sent = time.monotonic()
        worker.send({"type": "cancel", "id": ident})
        done, events = worker.wait_done(ident, 120)
        answer = time.monotonic() - cancel_sent
        parts = max([(e.get("total") or 0) for e in events if e.get("type") == "progress"] or [0])
        print(f"50,000 characters ({parts} parts) cancelled after 15 s: answered {done and done.get('status')} in "
              f"{answer:.2f} s; partial outputs {leftovers(folder)}; max.wav exists {(folder / 'max.wav').exists()}", flush=True)
        ok &= bool(done) and done.get("status") == "cancelled" and not leftovers(folder) and not (folder / "max.wav").exists()

        # Low disk: the output folder is a small, nearly full disk image.
        if lowdisk is None:
            print("nearly full disk: skipped (no --low-disk-folder)", flush=True)
        else:
            ident += 1
            started = time.monotonic()
            message = request(ident, folder, reference, transcript, sentences(1500), 124, "lowdisk")
            message["output"] = str(lowdisk / "lowdisk.wav")
            worker.send(message)
            done, events = worker.wait_done(ident, 900)
            errors = [e.get("message") for e in events if e.get("type") == "error"]
            print(f"nearly full disk: {done and done.get('status')} after {time.monotonic() - started:.1f} s, "
                  f"error {errors[-1:]} partial outputs {leftovers(lowdisk)} "
                  f"output exists {(lowdisk / 'lowdisk.wav').exists()}", flush=True)
            ok &= bool(done) and done.get("status") == "error" and any("free disk space" in (e or "") for e in errors)
            ok &= not leftovers(lowdisk) and not (lowdisk / "lowdisk.wav").exists()
            ident += 1
            worker.send(request(ident, folder, reference, transcript, "Still working after a full disk.", 124, "after-disk"))
            done, _ = worker.wait_done(ident, 300)
            print(f"next render after the full disk: {done and done.get('status')}", flush=True)
            ok &= bool(done) and done.get("status") == "ok"

        # Kill mid-render, as a crash or a force quit would.
        ident += 1
        worker.send(request(ident, folder, reference, transcript, sentences(1500), 124, "killed"))
        time.sleep(8)
        os.kill(worker.pid, signal.SIGKILL)
        worker.process.wait()
        sampler.running = False
        left = leftovers(folder)
        print(f"killed mid-render: exit {worker.process.returncode}; partial temp folders left {len(left)} "
              f"(the app removes them at a later launch after 10 minutes); killed.wav exists {(folder / 'killed.wav').exists()}", flush=True)
        ok &= not (folder / "killed.wav").exists()
        worker.diagnostics.close()

        # Reload, as after the idle unload: a fresh worker loads the model again.
        started = time.monotonic()
        worker = Worker(runtime, folder, "reload")
        ident += 1
        worker.send(request(ident, folder, reference, transcript, "Back after the unload.", 124, "reload"))
        done, _ = worker.wait_done(ident, 600)
        print(f"reload after kill: {done and done.get('status')} in {time.monotonic() - started:.1f} s (includes model load), "
              f"footprint {mb(usage(worker.pid)['footprint']):.0f} MB", flush=True)
        ok &= bool(done) and done.get("status") == "ok"
        worker.stop()
        print(f"uptime {os.popen('uptime').read().strip()}", flush=True)
    print("ALL STRESS PROBES PASSED." if ok else "SOME STRESS PROBES FAILED.")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
