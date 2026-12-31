#!/usr/bin/env python3
"""Measures Talkspun's cleanup on written notes. Needs Python 3.10+ and the Command Line Tools, nothing else.

    python3 bench/cleanup/run.py                      the two note sets of this folder
    python3 bench/cleanup/run.py --show 20            also prints the first 20 notes that came out differently
    python3 bench/cleanup/run.py my-notes.tsv         your own notes: heard <tab> what it should become
    python3 bench/cleanup/run.py --fluent book.txt    fluent text, one passage per line: counts the words that cleanup changed
"""
import argparse
import json
import re
import statistics
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / ".build/bench-cleanup"
NUMBERS = "zero one two three four five six seven eight nine ten eleven twelve".split()
CURRENCIES = {"$": "dollar", "€": "euro", "£": "pound"}


def build() -> Path:
    """Compiles only the text layer, so the benchmark does not need the app or the speech models."""
    sources, program = ROOT / "Sources", BUILD / "cleanup"
    bundle = BUILD / "Talkspun_TalkspunCore.bundle"
    bundle.mkdir(parents=True, exist_ok=True)
    for name in ("student.bin", "spoken-emoji.json"):
        (bundle / name).write_bytes((sources / "TalkspunCore/Resources" / name).read_bytes())
    # swiftc wants top-level code in a file of this name.
    (BUILD / "main.swift").write_text((HERE / "run.swift").read_text())
    include, model = sources / "TalkspunStudent/include", sources / "TalkspunModel"
    swift = ["swiftc", "-O", "-wmo", "-swift-version", "5"]

    def run(*command):
        subprocess.run([str(part) for part in command], check=True, cwd=BUILD)

    run(*swift, "-parse-as-library", "-module-name", "TalkspunModel", "-emit-module", "-emit-object", *model.glob("*.swift"), "-o", "model.o")
    for source in ("engine", "negation"):
        run("clang++", "-std=c++20", "-O3", "-I", include, "-c", sources / f"TalkspunStudent/{source}.cpp", "-o", f"{source}.o")
    run(*swift, "-module-name", "CleanupBench", "-I", ".", "-I", include, *(sources / "TalkspunCore/Text").glob("*.swift"), "main.swift",
        "model.o", "engine.o", "negation.o", "-lc++", "-framework", "Accelerate", "-o", program)
    return program


def finish(program: Path, notes: list[str], rounds: int) -> tuple[list[str], list[float]]:
    data = "".join(note + "\n" for note in notes * rounds)
    lines = subprocess.run([program], input=data, capture_output=True, text=True, check=True).stdout.splitlines()
    assert len(lines) == len(notes) * rounds, "every note must give one line"
    times, texts = zip(*(line.split("\t", 1) for line in lines))
    assert texts == texts[:len(notes)] * rounds, "the same note must give the same text every time"
    return list(texts[:len(notes)]), [float(time) for time in times]


def plain(text: str) -> str:
    """Writes numbers and amounts one way. "Three", "3", "$3" and "3 dollars" are all fine, and not what this measures."""
    def amount(match):
        number = match[2].replace(",", "")
        return f"{number} {CURRENCIES[match[1]]}{'' if number == '1' else 's'}"
    text = re.sub(r"([$€£])(\d[\d,]*(?:\.\d+)?)", amount, text)
    return re.sub(rf"\b({'|'.join(NUMBERS)})\b", lambda match: str(NUMBERS.index(match[1].lower())), text, flags=re.I)


def words(text: str) -> list[str]:
    return re.findall(r"\w+(?:['’]\w+)*", plain(text).casefold())


def distance(a: list[str], b: list[str]) -> int:
    if a == b:
        return 0
    costs = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        row = [i]
        for j, y in enumerate(b, 1):
            row.append(min(costs[j] + 1, row[-1] + 1, costs[j - 1] + (x != y)))
        costs = row
    return costs[-1]


def speed(times: list[float]) -> str:
    cuts = statistics.quantiles(times, n=100, method="inclusive")
    return f"time per note: median {statistics.median(times):.1f} µs, 95% under {cuts[94]:.1f} µs, 99% under {cuts[98]:.1f} µs"


def notes(program: Path, path: Path, rounds: int, show: int):
    rows = [line.split("\t") for line in path.read_text().splitlines() if line.strip()]
    heard, wanted = [row[0] for row in rows], [row[1] for row in rows]
    texts, times = finish(program, heard, rounds)
    total = sum(len(words(text)) for text in wanted)
    before, after = (sum(distance(words(w), words(t)) for w, t in zip(wanted, side)) for side in (heard, texts))
    right = sum(words(w) == words(t) for w, t in zip(wanted, texts))
    exact = sum(plain(w).casefold() == plain(t).casefold() for w, t in zip(wanted, texts))
    print(f"\n{path.name}: {len(rows)} notes, {total} words")
    print(f"  word error rate: {100 * before / total:.2f}% as heard, {100 * after / total:.2f}% finished")
    print(f"  all words right: {right}, also all punctuation: {exact}")
    print(f"  {speed(times)}")
    wrong = [row for row in zip(heard, wanted, texts) if words(row[1]) != words(row[2])]
    for before, want, text in wrong[:show]:
        print(f"\n  heard    {before}\n  wanted   {want}\n  finished {text}")


def fluent(program: Path, path: Path, show: int):
    """Nothing in fluent text needs cleaning, so every changed word is a mistake. Amounts and numbers in digits count as changed."""
    lines = path.read_text().splitlines()
    texts = [json.loads(line)["text"] if path.suffix == ".jsonl" else line for line in lines if line.strip()]
    texts = [text.lower() if text.isupper() else text for text in texts]  # The LibriSpeech references shout.
    results, times = finish(program, texts, 1)
    total = sum(len(words(text)) for text in texts)
    changed = [(distance(words(a), words(b)), a, b) for a, b in zip(texts, results)]
    count = sum(row[0] for row in changed)
    print(f"\n{path.name}: {len(texts)} passages, {total} words")
    print(f"  {count} words changed or removed ({100 * count / total:.3f}%) in {sum(row[0] > 0 for row in changed)} passages")
    print(f"  {speed(times)}")
    for _, before, text in [row for row in changed if row[0]][:show]:
        print(f"\n  before {before}\n  after  {text}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("files", nargs="*", type=Path, default=[HERE / "held-out.tsv", HERE / "unseen.tsv"])
    parser.add_argument("--fluent", action="append", type=Path, default=[], help="fluent text, .txt or a .jsonl of bench/data")
    parser.add_argument("--rounds", type=int, default=5, help="how often each note is timed")
    parser.add_argument("--show", type=int, default=0, help="print this many notes that came out differently")
    options = parser.parse_args()
    program = build()
    for path in options.files:
        notes(program, path, options.rounds, options.show)
    for path in options.fluent:
        fluent(program, path, options.show)


if __name__ == "__main__":
    main()
