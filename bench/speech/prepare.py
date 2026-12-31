# /// script
# requires-python = ">=3.11"
# dependencies = ["pyarrow==27.0.0"]
# ///
"""Downloads the open test sets and whisper models into bench/data (about 6 GB) and writes one manifest per set.

    uv run bench/speech/prepare.py

A manifest line is {"id", "wav", "seconds", "group", "text"}. `group` is the speaker (LibriSpeech), the sentence
(FLEURS, where up to three people read the same one) or the clip, and decides what the bootstrap draws.
Every clip becomes a 16 kHz mono 16-bit WAV, so all systems read the same samples.
"""
import csv
import hashlib
import json
import random
import subprocess
import tarfile
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent / "data"
HF = "https://huggingface.co"
FILES = {  # path: (URL, checksum)
    "dl/test-clean.tar.gz": ("https://www.openslr.org/resources/12/test-clean.tar.gz", "md5:32fa31d27d2e1cad72775fee3f4849a9"),
    "dl/test-other.tar.gz": ("https://www.openslr.org/resources/12/test-other.tar.gz", "md5:fb5a50374b501bb3bac4815ee91d3135"),
    "dl/fleurs-hi-test.tsv": (f"{HF}/datasets/google/fleurs/resolve/main/data/hi_in/test.tsv",
                              "sha256:889e82e2875490f9533ff59ab67326fcfa01cf828fc4412758aaaa1f442a729f"),
    "dl/fleurs-hi-test.tar.gz": (f"{HF}/datasets/google/fleurs/resolve/main/data/hi_in/audio/test.tar.gz",
                                 "sha256:47c238b9cf7016ba596639bb3038b0c89dc6e85759f16d09c4f58c6dfa25c65f"),
    "dl/disfluency-train-0.parquet": (f"{HF}/datasets/amaai-lab/DisfluencySpeech/resolve/main/data/train-00000-of-00003.parquet",
                                      "sha256:6285da585435e76adefe43c3142852fd92a6be0c8c820486d941421a8638b4ae"),
    **{f"whisper/ggml-{m}.bin": (f"{HF}/ggerganov/whisper.cpp/resolve/main/ggml-{m}.bin", f"sha256:{sha}")
       for m, sha in {
           "tiny.en": "921e4cf8686fdd993dcd081a5da5b6c365bfde1162e72b08d75ac75289920b1f",
           "base.en": "a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002",
           "small.en": "c6138d6d58ecc8322097e0f987c32f1be8bb0a18532a3f88f734d1bbf9c41e5d",
           "base": "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe",
           "small": "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b",
           "large-v3-turbo-q5_0": "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"}.items()},
}


def fetch(name: str) -> None:
    url, checksum = FILES[name]
    path = DATA / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        part = path.with_suffix(path.suffix + ".part")
        subprocess.run(["curl", "-fL", "--retry", "5", "-C", "-", "-o", part, url], check=True)
        part.rename(path)
    kind, want = checksum.split(":")
    with path.open("rb") as file:
        got = hashlib.file_digest(file, kind).hexdigest()
    assert got == want, f"{name} is damaged: {got}"


def unpack(archive: str, folder: str) -> Path:
    out = DATA / "raw" / folder
    if not out.exists():
        with tarfile.open(DATA / archive) as tar:
            tar.extractall(out, filter="data")
    return out


def convert(source: Path, target: Path) -> float:
    if not target.exists():
        target.parent.mkdir(parents=True, exist_ok=True)
        part = target.with_suffix(".part.wav")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", source, "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
                        "-fflags", "+bitexact", "-map_metadata", "-1", part], check=True)
        part.rename(target)
    with wave.open(str(target)) as file:
        return file.getnframes() / file.getframerate()


def write(name: str, clips: list[dict]) -> None:
    """clips: {"id", "source", "group", "text"}"""
    clips.sort(key=lambda clip: clip["id"])
    assert len({clip["id"] for clip in clips}) == len(clips)
    targets = [DATA / "wav" / name / f"{clip['id']}.wav" for clip in clips]
    with ThreadPoolExecutor(6) as pool:
        seconds = list(pool.map(convert, [clip.pop("source") for clip in clips], targets))
    with (DATA / f"{name}.jsonl").open("w") as out:
        for clip, target, length in zip(clips, targets, seconds):
            row = {"id": clip["id"], "wav": str(target.relative_to(DATA)), "seconds": round(length, 3), "group": clip["group"]}
            row |= {k: v for k, v in clip.items() if k.startswith("text")}
            out.write(json.dumps(row, ensure_ascii=False) + "\n")
    # The list that `talkspun-cli bench` reads.
    (DATA / "wav" / name / "clips.tsv").write_text("".join(f"{t.name}\t{' '.join(c['text'].split())}\n" for c, t in zip(clips, targets)))
    print(f"{name}: {len(clips)} clips, {sum(seconds) / 3600:.2f} h, {len({c['group'] for c in clips})} groups")


def librispeech(split: str) -> None:
    root = unpack(f"dl/{split}.tar.gz", split) / "LibriSpeech" / split
    clips = []
    for listing in root.glob("*/*/*.trans.txt"):
        for line in listing.read_text().splitlines():
            clip, text = line.split(" ", 1)
            clips.append({"id": clip, "source": listing.parent / f"{clip}.flac", "group": clip.split("-")[0], "text": text})
    write(split, clips)


def fleurs() -> None:
    root = unpack("dl/fleurs-hi-test.tar.gz", "fleurs-hi")
    clips = []
    with (DATA / "dl/fleurs-hi-test.tsv").open() as file:
        for sentence, name, raw, _, _, _, _ in csv.reader(file, delimiter="\t", quoting=csv.QUOTE_NONE):
            clips.append({"id": name.removesuffix(".wav"), "source": root / "test" / name, "group": sentence, "text": raw})
    write("fleurs-hi", clips)


def conversation() -> None:
    """500 clips of DisfluencySpeech with fillers. `text` is every word said, `text_clean` has fillers and restarts removed.

    They come from the training split on purpose: Talkspun's cleanup rules were tuned on clips of the test and validation splits.
    """
    import pyarrow.parquet as pq
    root = DATA / "raw/conversation"
    root.mkdir(parents=True, exist_ok=True)
    rows = pq.read_table(DATA / "dl/disfluency-train-0.parquet").to_pylist()
    clips = []
    for i in random.Random(1).sample(range(len(rows)), 500):
        source = root / f"train-{i:04d}.wav"
        source.write_bytes(rows[i]["audio"]["bytes"])
        clips.append({"id": source.stem, "source": source, "group": source.stem, "text": rows[i]["transcript_a"],
                      "text_clean": rows[i]["transcript_c"]})
    write("conversation", clips)


if __name__ == "__main__":
    for name in FILES:
        fetch(name)
    librispeech("test-clean")
    librispeech("test-other")
    fleurs()
    conversation()
