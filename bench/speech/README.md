# Speech benchmark

How often Talkspun mishears, how long you wait and how much memory it takes, next to whisper.cpp and Apple's own
transcriber on the same recordings. The results and their limits are in [docs/BENCHMARKS.md](../../docs/BENCHMARKS.md).

## Repeat it

You need a Mac with Apple silicon and macOS 26 or later (Apple's transcriber needs it), [uv](https://docs.astral.sh/uv/),
`brew install whisper-cpp` and about 6 GB of free disk space.

```sh
uv run bench/speech/prepare.py                 # recordings and whisper models, with checksums
bench/speech/build.sh                          # talkspun-cli and the workers
bench/runs/bin/talkspun-cli install en-ru-uk --models bench/data/packs
bench/runs/bin/talkspun-cli install hi-mr-ur --models bench/data/packs
uv run bench/speech/run.py accuracy            # a few hours, continues where it stopped
uv run bench/speech/run.py memory
uv run bench/speech/run.py latency             # on a quiet Mac, about half an hour
uv run bench/speech/score.py                   # results/*.json and the tables in docs/BENCHMARKS.md
```

One system or one set: `run.py accuracy --system apple --set test-clean`.

## What is here

| File | What it does |
|---|---|
| `prepare.py` | Downloads the recordings and models, turns the audio into 16 kHz mono WAV |
| `build.sh`, `workers/` | One small program per system that stays loaded: a WAV path in, time, memory and text out |
| `run.py` | Sends the recordings through the systems, raw output to `bench/runs` |
| `score.py` | Error rates, intervals and medians, to `results/` |
| `report.py` | Puts the numbers into the tables of docs/BENCHMARKS.md |
| `results/*.json` | The numbers behind every table |

Recordings, models and raw output stay out of git (`bench/data`, `bench/runs`).

## Recordings

| Set | What | Clips | Hours | Licence |
|---|---|---:|---:|---|
| [LibriSpeech](https://www.openslr.org/12) test-clean | Audiobooks, clear, 40 readers | 2,620 | 5.4 | CC BY 4.0 |
| LibriSpeech test-other | Audiobooks, harder to understand, 33 readers | 2,939 | 5.3 | CC BY 4.0 |
| [DisfluencySpeech](https://huggingface.co/datasets/amaai-lab/DisfluencySpeech) | Phone talks acted again by one speaker, with "um" and "you know" | 500 | 1.0 | Apache 2.0 |
| [FLEURS](https://huggingface.co/datasets/google/fleurs) Hindi test | Read Wikipedia sentences | 418 | 1.3 | CC BY 4.0 |

The 500 conversation clips are a random pick (seed 1) from the first training file. Half of its test and validation clips
helped to tune Talkspun's cleanup rules, so those are not used here.

The [whisper models](https://huggingface.co/ggerganov/whisper.cpp) are MIT licensed.
