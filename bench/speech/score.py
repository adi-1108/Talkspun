# /// script
# requires-python = ">=3.11"
# dependencies = ["whisper-normalizer==0.1.12", "rapidfuzz>=3.9", "numpy>=2"]
# ///
"""Turns the raw runs into bench/speech/results/*.json and the tables of docs/BENCHMARKS.md.

    uv run bench/speech/score.py

Word error rate = (substitutions + deletions + insertions) / reference words, over the whole set. The 95% intervals
come from 10,000 bootstrap draws of whole groups (see prepare.py), because clips of one speaker are not independent.
All systems share the same draws, so the interval of a difference between two systems is a paired one.
"""
import json
import re
import unicodedata
from pathlib import Path

import numpy as np
import report
from rapidfuzz.distance import Levenshtein
from whisper_normalizer.english import EnglishTextNormalizer

BENCH = Path(__file__).resolve().parent.parent
DATA, RUNS, RESULTS = BENCH / "data", BENCH / "runs", BENCH / "speech/results"
DRAWS = 10_000
QUIET = 4.0

stock = EnglishTextNormalizer()
stock_with_fillers = EnglishTextNormalizer()
stock_with_fillers.ignore_patterns = r"(?!)"  # The standard one drops um, uh, hmm and mm, which hides what cleanup does.


def spoken(text: str) -> str:
    """The standard normalizer turns "home..." into "home .", and the dot then counts as a wrong word. Nobody says a dot."""
    return " ".join(word for word in text.split() if any(c.isalnum() for c in word))


def english(text: str) -> str:
    return spoken(stock(text))


def with_fillers(text: str) -> str:
    return spoken(stock_with_fillers(text))


def as_written(text: str) -> str:
    """Only case, punctuation and hyphens go. "one" and "1" stay different, which the standard normalizer hides."""
    text = unicodedata.normalize("NFKC", text).lower().replace("\u2019", "'")
    return " ".join("".join(c if c.isalnum() or c == "'" else " " for c in text).split())


def hindi(text: str) -> str:
    """Case, punctuation (with the danda), joiners and Devanagari digits. Spelling variants and number words stay."""
    text = unicodedata.normalize("NFKC", text).lower()
    text = "".join(str(unicodedata.digit(c)) if c.isdigit() else c for c in text if c not in "\u200b\u200c\u200d\ufeff")
    text = "".join(" " if unicodedata.category(c)[0] in "PSZC" else c for c in text)
    return " ".join(text.split())


def read(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.open()]


def errors(reference: str, heard: str, characters: bool = False) -> tuple[int, int, int, int]:
    """substitutions, deletions, insertions, reference length"""
    a, b = (reference.replace(" ", ""), heard.replace(" ", "")) if characters else (reference.split(), heard.split())
    ops = [op.tag for op in Levenshtein.editops(a, b)]
    return ops.count("replace"), ops.count("delete"), ops.count("insert"), len(a)


class Draws:
    """The shared bootstrap for one set."""

    def __init__(self, groups: list[str]):
        names = sorted(set(groups))
        self.index = np.array([names.index(g) for g in groups])
        self.count = len(names)
        rng = np.random.default_rng(2026)
        self.weights = np.stack([np.bincount(rng.integers(0, self.count, self.count), minlength=self.count) for _ in range(DRAWS)])

    def rates(self, wrong: np.ndarray, words: np.ndarray) -> np.ndarray:
        return self.weights @ np.bincount(self.index, wrong, self.count) / (self.weights @ np.bincount(self.index, words, self.count))


def interval(values: np.ndarray) -> list[float]:
    return [round(float(v) * 100, 3) for v in np.percentile(values, [2.5, 97.5])]


def rate(rows: list[tuple[int, int, int, int]], draws: Draws) -> tuple[dict, np.ndarray]:
    table = np.array(rows, dtype=float)
    wrong, words = table[:, :3].sum(1), table[:, 3]
    drawn = draws.rates(wrong, words)
    total = words.sum()
    return {"wer": round(100 * wrong.sum() / total, 3), "ci95": interval(drawn),
            "substitutions": int(table[:, 0].sum()), "deletions": int(table[:, 1].sum()), "insertions": int(table[:, 2].sum()),
            "reference_words": int(total)}, drawn


def runs(which: str) -> dict[str, tuple[Path, str]]:
    """{system: (file, field with its text)}. Talkspun counts twice: the words as heard, and after cleanup."""
    found = {}
    for path in sorted((RUNS / "accuracy" / which).glob("*.jsonl")):
        found[path.stem] = (path, "text")
        if path.stem == "talkspun":
            found["talkspun-cleanup"] = (path, "cleaned")
    return found


def accuracy() -> list[dict]:
    out = []
    for which, field in [("test-clean", "text"), ("test-other", "text"), ("fleurs-hi", "text"), ("conversation", "text"),
                         ("conversation", "text_clean")]:
        clips, normal = read(DATA / f"{which}.jsonl"), hindi if which == "fleurs-hi" else english
        draws, scored = Draws([clip["group"] for clip in clips]), {}
        references = [normal(clip[field]) for clip in clips]
        for system, (path, heard_field) in runs(which).items():
            heard = {row["id"]: row for row in read(path)}
            if set(heard) != {clip["id"] for clip in clips}:
                print(f"skipped {which}/{system}: {len(heard)} of {len(clips)} clips done")
                continue
            texts = [normal(heard[clip["id"]][heard_field]) for clip in clips]
            result, drawn = rate([errors(r, t) for r, t in zip(references, texts)], draws)
            row = {"set": which, "reference": field, "system": system, "clips": len(clips), **result,
                   "empty": sum(not t for t in texts), "peak_mb": max(r["peak_mb"] for r in heard.values())}
            if which != "fleurs-hi":  # Published next to ours, so nobody has to trust our change to the normalizer.
                pairs = [(stock(clip[field]), stock(heard[clip["id"]][heard_field])) for clip in clips]
                row["wer_stock_normalizer"] = rate([errors(r, t) for r, t in pairs], draws)[0]["wer"]
            else:
                row["cer"] = rate([errors(r, t, characters=True) for r, t in zip(references, texts)], draws)[0]["wer"]
            if "2packs" in system:
                right = "hi-mr-ur" if which == "fleurs-hi" else "en-ru-uk"
                row["wrong_pack"] = sum(r["pack"] != right for r in heard.values())
            scored[system] = (row, drawn)
        for system, (row, drawn) in scored.items():
            base = "talkspun-hindi" if which == "fleurs-hi" else "talkspun" if "2packs" in system else "talkspun-cleanup"
            if base in scored and base != system:
                row["compared_with"] = base
                row["difference"] = round(row["wer"] - scored[base][0]["wer"], 3)
                row["difference_ci95"] = interval(drawn - scored[base][1])
            out.append(row)
    return out


def latency() -> list[dict]:
    out, rng = [], np.random.default_rng(2026)
    runs = {path.stem: read(path) for path in sorted((RUNS / "latency").glob("*.jsonl"))}
    busy = {row["id"] for rows in runs.values() for row in rows if row["load"] > QUIET}  # Left out for every system alike.
    for system, rows in runs.items():
        ms = np.array([row["ms"] for row in rows])
        medians = np.median(rng.choice(ms, (DRAWS, len(ms))), axis=1)
        out.append({"system": system, "clips": len(ms), "median_ms": round(float(np.median(ms)), 1),
                    "median_ci95": [round(float(v), 1) for v in np.percentile(medians, [2.5, 97.5])],
                    "p95_ms": round(float(np.percentile(ms, 95)), 1), "max_ms": round(float(ms.max()), 1),
                    "times_real_time": None if system == "talkspun-live" else round(sum(r["seconds"] for r in rows) / ms.sum() * 1000, 1),
                    "peak_mb": max(row["peak_mb"] for row in rows),
                    "load_median": float(np.median([row["load"] for row in rows])), "load_max": max(row["load"] for row in rows),
                    "busy_clips": len(busy),
                    "quiet_median_ms": round(float(np.median([row["ms"] for row in rows if row["id"] not in busy] or ms)), 1)})
    return out


def cleanup() -> list[dict]:
    """The same transcripts before and after cleanup, with three ways to compare words."""
    out = []
    for which, field in [("test-clean", "text"), ("test-other", "text"), ("conversation", "text"), ("conversation", "text_clean")]:
        path, clips = RUNS / "accuracy" / which / "talkspun.jsonl", read(DATA / f"{which}.jsonl")
        if not path.exists() or len(rows := {r["id"]: r for r in read(path)}) != len(clips):
            continue
        heard, cleaned = ([rows[clip["id"]][f] for clip in clips] for f in ("text", "cleaned"))
        draws = Draws([clip["group"] for clip in clips])
        for name, normal in [("standard", english), ("fillers count", with_fillers), ("as written", as_written)]:
            references = [normal(clip[field]) for clip in clips]
            counts = [[errors(r, normal(t)) for r, t in zip(references, texts)] for texts in (heard, cleaned)]
            (old, a), (new, b) = (rate(rows_, draws) for rows_ in counts)
            wrong = [np.array(rows_)[:, :3].sum(1) for rows_ in counts]
            out.append({"set": which, "reference": field, "normalizer": name, "clips": len(clips), "wer_before": old["wer"],
                        "ci95_before": old["ci95"], "wer_after": new["wer"], "ci95_after": new["ci95"],
                        "change": round(new["wer"] - old["wer"], 3), "change_ci95": interval(b - a),
                        "clips_better": int((wrong[1] < wrong[0]).sum()), "clips_worse": int((wrong[1] > wrong[0]).sum()),
                        "clips_text_changed": sum(x != y for x, y in zip(heard, cleaned))})
            if name == "as written":
                with (RUNS / f"cleanup-{which}-{field}.txt").open("w") as file:
                    for clip, x, y, w0, w1 in zip(clips, heard, cleaned, *wrong):
                        if normal(x) != normal(y):
                            file.write(f"{int(w1 - w0):+d} {clip['id']}\nREF {clip[field]}\nOLD {x}\nNEW {y}\n\n")
    return out


def table(rows: list[dict], columns: list[str]) -> None:
    print("\n| " + " | ".join(columns) + " |\n|" + "---|" * len(columns))
    for row in rows:
        print("| " + " | ".join(re.sub(r"[\[\]']", "", str(row.get(c, ""))) for c in columns) + " |")


if __name__ == "__main__":
    RESULTS.mkdir(exist_ok=True)
    results = {"accuracy": accuracy(), "latency": latency(), "cleanup": cleanup()}
    for name, rows in results.items():
        if rows:
            (RESULTS / f"{name}.json").write_text("[\n" + ",\n".join(json.dumps(row) for row in rows) + "\n]\n")
    for name in ("machine", "memory"):
        if (RUNS / f"{name}.json").exists():
            (RESULTS / f"{name}.json").write_text((RUNS / f"{name}.json").read_text())
    table(results["accuracy"], ["set", "reference", "system", "wer", "ci95", "compared_with", "difference", "difference_ci95", "substitutions",
                                "deletions", "insertions", "empty", "cer", "wrong_pack", "peak_mb"])
    table(results["latency"], ["system", "clips", "median_ms", "median_ci95", "p95_ms", "max_ms", "times_real_time", "peak_mb",
                               "load_median", "load_max", "busy_clips", "quiet_median_ms"])
    table(results["cleanup"], ["set", "reference", "normalizer", "wer_before", "wer_after", "change", "change_ci95", "clips_better",
                               "clips_worse", "clips_text_changed"])
    report.write()
