"""Writes the measured numbers into docs/BENCHMARKS.md and README.md, between their <!-- name --> marks.

score.py calls this, so the tables always match bench/speech/results. The sentences around them are written by hand.
"""
import json
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
RESULTS, PAGE, README = ROOT / "bench/speech/results", ROOT / "docs/BENCHMARKS.md", ROOT / "README.md"
QUIET = 4.0  # The same limit as in run.py and score.py.
NAMES = {
    "talkspun-cleanup": "**Talkspun**, as it writes", "talkspun": "Talkspun, words as heard", "talkspun-hindi": "**Talkspun**, Hindi pack",
    "talkspun-2packs": "Talkspun, English and Hindi packs", "talkspun-live": "**Talkspun**, works while you talk",
    "talkspun-whole": "Talkspun, starts when you stop", "apple": "Apple SpeechTranscriber", "whisper-tiny.en": "Whisper tiny.en",
    "whisper-base.en": "Whisper base.en", "whisper-small.en": "Whisper small.en", "whisper-large-v3-turbo-q5": "Whisper large-v3-turbo q5",
    "whisper-base-hi": "Whisper base", "whisper-small-hi": "Whisper small", "whisper-large-v3-turbo-q5-hi": "Whisper large-v3-turbo q5",
}
ENGLISH = ["talkspun-cleanup", "talkspun", "whisper-tiny.en", "whisper-base.en", "whisper-small.en", "whisper-large-v3-turbo-q5", "apple"]
# Millions of bytes on disk, from `stat`. Talkspun: English pack 38.3, voice detector 2.2, short-word model 0.8, language guesser 4.4.
SIZE = {"talkspun-cleanup": "46 MB", "whisper-tiny.en": "78 MB", "whisper-base.en": "148 MB", "whisper-small.en": "488 MB",
        "whisper-large-v3-turbo-q5": "574 MB", "apple": "368 MB, kept by macOS"}
LANGUAGES = {"talkspun-cleanup": "73, in packs", "whisper-tiny.en": "1", "whisper-base.en": "1", "whisper-small.en": "1",
             "whisper-large-v3-turbo-q5": "100", "apple": "24"}


def load(name: str) -> list[dict]:
    path = RESULTS / f"{name}.json"
    return json.loads(path.read_text()) if path.exists() else []


def markdown(head: list[str], rows: list[list[str]]) -> str:
    lines = ["| " + " | ".join(head) + " |", "|---|" + "---:|" * (len(head) - 1)]
    return "\n".join(lines + ["| " + " | ".join(row) + " |" for row in rows])


def tables() -> dict[str, str]:
    wer = {(row["set"], row["reference"], row["system"]): row for row in load("accuracy")}
    memory = {row["system"]: row for row in load("memory")}
    waits = {row["system"]: row for row in load("latency")}

    def cell(which: str, system: str, field: str = "text") -> str:
        row = wer.get((which, field, system))
        return "not run" if row is None else f"{row['wer']:.1f}% ({row['ci95'][0]:.1f} to {row['ci95'][1]:.1f})"

    def name(system: str) -> str:
        return NAMES.get(system) or NAMES[system.removesuffix("-greedy")] + ", greedy"

    out = {}
    out["english"] = markdown(["Word errors (95% interval)", "Clear reading", "Harder reading", "Conversation"], [
        [name(s), cell("test-clean", s), cell("test-other", s), cell("conversation", s)] for s in ENGLISH])
    stock = [[name(s)] + [f"{row['wer']:.2f}% / {row['wer_stock_normalizer']:.2f}%" for which in ("test-clean", "test-other", "conversation")
                          if (row := wer.get((which, "text", s)))] for s in ENGLISH]
    out["normalizer"] = markdown(["Ours / unchanged normalizer", "Clear reading", "Harder reading", "Conversation"], stock)
    out["hindi"] = markdown(["Hindi (95% interval)", "Word errors", "Letter errors"], [
        [name(s), cell("fleurs-hi", s), f"{row['cer']:.1f}%"] for s in ("talkspun-hindi", "talkspun-2packs", "whisper-small-hi",  # The page says why base is missing.
                                                                      "whisper-large-v3-turbo-q5-hi") if (row := wer.get(("fleurs-hi", "text", s)))])
    out["tidy"] = markdown(["Conversation, against the text without fillers", "Word errors", "Extra words"], [
        [name(s), cell("conversation", s, "text_clean"), str(row["insertions"])] for s in ENGLISH if (row := wer.get(("conversation", "text_clean", s)))])
    names = {"test-clean": "Clear reading", "test-other": "Harder reading", "conversation": "Conversation"}
    out["cleanup"] = markdown(["Cleanup, digits and words kept apart", "Before", "After", "Change (95% interval)"], [
        [names[r["set"]] + (", fillers unwanted" if r["reference"] == "text_clean" else ", every word wanted"), f"{r['wer_before']:.2f}%",
         f"{r['wer_after']:.2f}%", f"{r['change']:+.2f} ({r['change_ci95'][0]:+.2f} to {r['change_ci95'][1]:+.2f})"]
        for r in load("cleanup") if r["normalizer"] == "as written"])
    out["memory"] = markdown(["Peak memory after clips of", "5 s", "15 s", "30 s"], [
        [name(s)] + [f"{max(row[f'peak_mb_{n}s']):.0f} MB" for n in (5, 15, 30)] for s, row in memory.items() if not s.endswith("greedy")])
    order = ["talkspun-live", "talkspun-whole", "apple"] + [f"whisper-{m}{g}" for g in ("", "-greedy") for m in ("tiny.en", "base.en", "small.en", "large-v3-turbo-q5")]
    if waits:
        first, moved = next(iter(waits.values())), max(abs(r["median_ms"] - r["quiet_median_ms"]) for r in waits.values())
        busy = (f"\n\nDuring {first['busy_clips']} of the {first['clips']} clips the Mac was busier than we wanted (load average above {QUIET:.0f}, "
                f"at most {max(r['load_max'] for r in waits.values()):.1f}).\nWithout those clips no median moves by more than {math.ceil(moved)} ms.") if first["busy_clips"] else ""
        out["wait"] = markdown(["From the end of speech to the text", "Median (95% interval)", "95th percentile", "Speed"], [
            [name(s), f"{r['median_ms']:.0f} ms ({r['median_ci95'][0]:.0f} to {r['median_ci95'][1]:.0f})", f"{r['p95_ms']:.0f} ms",
             f"{r['times_real_time']:.0f}x" if r["times_real_time"] else "with the speaker"] for s in order if (r := waits.get(s))]) + busy
    else:
        out["wait"] = "Not measured yet: `uv run bench/speech/run.py latency && uv run bench/speech/score.py`"
    live = {"talkspun-cleanup": "talkspun-live"}
    out["readme"] = markdown(["", "Word errors, clear / harder reading", "Model on disk", "Peak memory, 15 s clip", "Languages"], [
        [name(s).replace(", as it writes", ""), " / ".join(f"{wer[(w, 'text', s)]['wer']:.1f}%" for w in ("test-clean", "test-other")), SIZE[s],
         f"{max(memory[live.get(s, s)]['peak_mb_15s']):.0f} MB" if memory else "", LANGUAGES[s]] for s in SIZE])
    return out


def write() -> None:
    made = tables()
    for page in (PAGE, README):
        text = page.read_text()
        for key, table in made.items():
            text = re.sub(rf"(<!-- {key} -->\n).*?(<!-- end -->)", lambda m, table=table: m[1] + table + "\n" + m[2], text, flags=re.DOTALL)
        page.write_text(text)
    print(f"\nTables written to {PAGE.relative_to(ROOT)} and {README.name}")
