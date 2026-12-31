# /// script
# requires-python = ">=3.11"
# ///
"""Runs every system over the test sets. Raw output goes to bench/runs, score.py turns it into numbers.

    uv run bench/speech/run.py accuracy [--set test-clean ...] [--system talkspun ...]   resumes where it stopped
    uv run bench/speech/run.py memory                                                   peak memory by length of the clip
    uv run bench/speech/run.py latency                                                  the wait after speaking, on a quiet Mac

Build with build.sh first. Talkspun's language packs are expected in bench/data/packs.
"""
import argparse
import json
import os
import platform
import random
import re
import shutil
import subprocess
import time
from pathlib import Path

BENCH = Path(__file__).resolve().parent.parent
DATA, RUNS = BENCH / "data", BENCH / "runs"
READ, TALK, HINDI = ["test-clean", "test-other"], ["conversation"], ["fleurs-hi"]
QUIET = 4.0  # A one-minute load average above this makes timings provisional.


def talkspun(packs: str) -> dict:
    """`talkspun-cli bench`: the app's own speech and text code, over a whole folder."""
    return {"packs": packs}


def whisper(model: str, language: str = "en", beam: int = 5) -> dict:
    return {"command": [RUNS / "bin/whisper", DATA / f"whisper/ggml-{model}.bin", language, str(beam)]}


SYSTEMS = {  # name: (how to start it, sets it runs on)
    "talkspun": (talkspun("en-ru-uk"), READ + TALK),
    "talkspun-hindi": (talkspun("hi-mr-ur"), HINDI),
    "talkspun-2packs": (talkspun("en-ru-uk,hi-mr-ur"), READ + HINDI),
    "whisper-tiny.en": (whisper("tiny.en"), READ + TALK),
    "whisper-base.en": (whisper("base.en"), READ + TALK),
    "whisper-small.en": (whisper("small.en"), READ + TALK),
    "whisper-large-v3-turbo-q5": (whisper("large-v3-turbo-q5_0"), READ + TALK),
    # Greedy decoding is faster and is not the default of whisper-cli.
    "whisper-tiny.en-greedy": (whisper("tiny.en", beam=1), ["test-clean"]),
    "whisper-base.en-greedy": (whisper("base.en", beam=1), ["test-clean"]),
    "whisper-small.en-greedy": (whisper("small.en", beam=1), ["test-clean"]),
    "whisper-large-v3-turbo-q5-greedy": (whisper("large-v3-turbo-q5_0", beam=1), ["test-clean"]),
    "whisper-base-hi": (whisper("base", "hi"), HINDI),
    "whisper-small-hi": (whisper("small", "hi"), HINDI),
    "whisper-large-v3-turbo-q5-hi": (whisper("large-v3-turbo-q5_0", "hi"), HINDI),
    "apple": ({"command": [RUNS / "bin/apple", "en_US"]}, READ + TALK),
}
APP = {"MallocLargeCache": "0"}  # The app starts with this, see packaging/Info.plist.
WAIT = {  # What the latency run compares. Only Talkspun works while the speaker is still talking.
    "talkspun-live": {"command": [RUNS / "bin/talkspun", "live"], "env": APP},
    "talkspun-whole": {"command": [RUNS / "bin/talkspun", "whole"], "env": APP},
    **{name: spec for name, (spec, sets) in SYSTEMS.items() if name.startswith("whisper") and "test-clean" in sets},
    "apple": SYSTEMS["apple"][0],
}


class Worker:
    """One warm process. `ask` sends a WAV path and waits for the text."""

    def __init__(self, name: str, spec: dict):
        (RUNS / "logs").mkdir(parents=True, exist_ok=True)
        self.name = name
        self.log = (RUNS / f"logs/{name}.txt").open("w")
        self.process = subprocess.Popen([str(part) for part in spec["command"]], env={**os.environ, "MODELS": str(DATA / "packs"), **spec.get("env", {})},
                                        text=True, errors="ignore",  # whisper.cpp can stop in the middle of a Hindi letter.
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log)

    def ask(self, clip: dict) -> dict:
        self.process.stdin.write(f"{DATA / clip['wav']}\n")
        self.process.stdin.flush()
        line = self.process.stdout.readline()
        if not line:
            raise SystemExit(f"{self.name} stopped, see {self.log.name}")
        ms, peak, text = line.rstrip("\n").split("\t", 2)
        return {"id": clip["id"], "ms": float(ms), "peak_mb": float(peak), "load": round(os.getloadavg()[0], 2), "text": text.strip()}

    def close(self) -> None:
        self.process.stdin.close()
        self.process.wait()
        self.log.close()


def manifest(name: str) -> list[dict]:
    return [json.loads(line) for line in (DATA / f"{name}.jsonl").open()]


def save(row: dict, out) -> None:
    out.write(json.dumps(row, ensure_ascii=False) + "\n")
    out.flush()


def run_folder(packs: str, which: str, path: Path) -> None:
    """A whole folder with `talkspun-cli bench --clean`. macOS reports the peak memory when the process ends."""
    part = path.with_suffix(".part")
    command = ["/usr/bin/time", "-l", RUNS / "bin/talkspun-cli", "bench", "--clean", "--models", DATA / "packs", "--packs", packs,
               DATA / "wav" / which]
    with part.open("w") as out, subprocess.Popen([str(c) for c in command], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
        for line in process.stdout:
            row = json.loads(line)
            save({"id": Path(row["file"]).stem, "ms": row["milliseconds"], "cleanup_ms": row["cleanupMilliseconds"], "pack": row["pack"],
                  "load": round(os.getloadavg()[0], 2), "text": row["text"], "cleaned": row["cleaned"]}, out)
        report = process.stderr.read()
    if process.returncode:
        raise SystemExit(report)
    peak = int(re.search(r"(\d+)\s+peak memory footprint", report)[1]) / 1e6
    rows = [json.loads(line) | {"peak_mb": round(peak, 1)} for line in part.open()]
    path.write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))
    part.unlink()


def accuracy(sets: list[str], names: list[str]) -> None:
    for which in sets:
        for name in names:
            spec, own_sets = SYSTEMS[name]
            path = RUNS / "accuracy" / which / f"{name}.jsonl"
            path.parent.mkdir(parents=True, exist_ok=True)
            done = {json.loads(line)["id"] for line in path.open()} if path.exists() else set()
            todo = [clip for clip in manifest(which) if clip["id"] not in done]
            if which not in own_sets or not todo:
                continue
            start = time.time()
            if "packs" in spec:
                run_folder(spec["packs"], which, path)
            else:
                worker = Worker(name, spec)
                with path.open("a") as out:
                    for clip in todo:
                        save(worker.ask(clip), out)
                worker.close()
            speed = sum(clip["seconds"] for clip in todo) / (time.time() - start)
            print(f"{which} {name}: {len(todo)} clips, {speed:.0f}x real time, load {os.getloadavg()[0]:.1f}", flush=True)


def latency(count: int) -> None:
    """The wait between the end of a recording and its text, for the same short clips on every warm system.

    Each clip goes through all systems before the next one, in a rotating order. A short pause lets the chip settle.
    """
    clips = [clip for clip in manifest("test-clean") if 2 <= clip["seconds"] <= 15]
    random.Random(1).shuffle(clips)
    folder, names = RUNS / "latency-running", list(WAIT)  # Becomes "latency" when complete, so score.py never sees half a run.
    folder.mkdir(parents=True, exist_ok=True)
    workers = {name: Worker(name, spec) for name, spec in WAIT.items()}
    for name, worker in workers.items():
        for clip in clips[-3:]:
            worker.ask(clip)  # Loads and warms up. Not counted.
        (folder / f"{name}.jsonl").write_text("")
    for i, clip in enumerate(clips[:count]):
        for name in names[i % len(names):] + names[:i % len(names)]:
            time.sleep(0.1)
            with (folder / f"{name}.jsonl").open("a") as out:
                save(workers[name].ask(clip) | {"seconds": clip["seconds"]}, out)
        if i % 20 == 19:
            print(f"{i + 1} of {count} clips, load {os.getloadavg()[0]:.1f}", flush=True)
    for worker in workers.values():
        worker.close()
    shutil.rmtree(RUNS / "latency", ignore_errors=True)
    folder.rename(RUNS / "latency")


def memory(names: list[str], rounds: int = 3) -> None:
    """Peak memory of a fresh process after clips of about 5, then 15, then 30 seconds. The highest of three runs counts.

    Runs agree closely, but with Talkspun the clip matters too: it cuts long speech at pauses, and longer pieces cost more.
    """
    clips, path = manifest("test-clean"), RUNS / "memory.json"
    rows = {row["system"]: row for row in json.loads(path.read_text())} if path.exists() else {}
    for name in names:
        spec = WAIT[name]
        row = {"system": name, **{f"peak_mb_{seconds}s": [] for seconds in (5, 15, 30)}}
        for _ in range(rounds):
            worker = Worker(name, spec)
            for seconds in (5, 15, 30):
                near = sorted(clips, key=lambda clip: abs(clip["seconds"] - seconds))[:3]
                row[f"peak_mb_{seconds}s"].append([worker.ask(clip)["peak_mb"] for clip in near][-1])
            worker.close()
        rows[name] = row
        print(json.dumps(row), flush=True)
    path.write_text(json.dumps([rows[name] for name in WAIT if name in rows]) + "\n")


def machine() -> None:
    def ask(*command: str) -> str:
        return subprocess.run(command, capture_output=True, text=True, check=False).stdout.strip()
    RUNS.mkdir(parents=True, exist_ok=True)
    (RUNS / "machine.json").write_text(json.dumps({
        "chip": ask("sysctl", "-n", "machdep.cpu.brand_string"), "memory_gb": int(ask("sysctl", "-n", "hw.memsize")) // 2**30,
        "macos": platform.mac_ver()[0], "whisper_cpp": ask("whisper-cli", "--version").split()[-1],
    }) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("what", choices=["accuracy", "memory", "latency"])
    parser.add_argument("--set", nargs="*", default=READ + HINDI + TALK)
    parser.add_argument("--system", nargs="*", default=list(SYSTEMS))
    parser.add_argument("--clips", type=int, default=150)
    options = parser.parse_args()
    machine()
    if options.what == "accuracy":
        accuracy(options.set, options.system)
    elif options.what == "memory":
        memory([name for name in options.system if name in WAIT] if options.system != list(SYSTEMS) else list(WAIT))
    else:
        load = os.getloadavg()[0]
        print(f"load average {load:.1f}" + (": too busy, these timings are provisional" if load > QUIET else ""), flush=True)
        latency(options.clips)
