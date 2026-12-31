# Cleanup benchmark

Measures the text that comes out of cleanup, without audio. It needs Python 3.10 or newer and the Command Line Tools.

```sh
python3 bench/cleanup/run.py
```

The script compiles the text layer of this repository into `.build/bench-cleanup`, sends every note through it with the app's standard settings and prints:

- **word error rate**: words that are wrong, missing or extra, divided by the words of the reference, before and after cleanup. Case and punctuation do not count here.
- **all words right**: notes without a single wrong word, and how many of these also have the right punctuation.
- **time per note**: median, 95th and 99th percentile over five rounds.

"3", "three", "$3" and "3 dollars" count as the same, because Talkspun's number style differs from the references on purpose.

Results on a Mac with an M5 Pro that was busy with other work, December 31, 2026:

| Notes | Word error as heard | After cleanup | All words right | Median | 95% | 99% |
|---|---:|---:|---:|---:|---:|---:|
| `held-out.tsv`, 1,000 | 11.94% | 2.35% | 900 | 37 µs | 768 µs | 952 µs |
| `unseen.tsv`, 2,500 | 17.24% | 2.56% | 2,301 | 36 µs | 695 µs | 877 µs |

## The notes

| File | Notes | What it is |
|---|---:|---|
| `held-out.tsv` | 1,000 | 40 sentence patterns with 25 variations, made after the model and its engine were frozen. The rules in Swift have changed since |
| `unseen.tsv` | 2,500 | 50 patterns with 50 variations, not used for training. Some rules were fixed after a first look at the results |

Each line is `what was heard <tab> what it should become`. All notes are invented by a generator.

The model was trained on notes of the same kind, so similar sentence shapes occur in training and test. **Read the score as a regression check, not as a promise for real speech.** For that, see [docs/CLEANUP.md](../../docs/CLEANUP.md).

## Other text

```sh
python3 bench/cleanup/run.py --show 20                               # prints notes that came out wrong
python3 bench/cleanup/run.py my-notes.tsv                            # your own notes
python3 bench/cleanup/run.py --fluent bench/data/test-clean.jsonl    # counts changed words in fluent text
```

Fluent text needs no cleaning, so every changed word there is a mistake. `bench/data` comes from `bench/speech/prepare.py`.
