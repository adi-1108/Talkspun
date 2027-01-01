<p align="center"><img src="docs/images/app-icon.png" width="128" alt="Talkspun icon: a coral thread on a dark tile"></p>

<h1 align="center">Talkspun</h1>

<p align="center"><b>Talk, and it writes.</b><br>Free, open source dictation for the Mac. Your voice never leaves it.</p>

<p align="center"><img src="docs/images/dictate-listening-dark.png" width="820" alt="Talkspun listening: the voice is drawn as a thread and the words appear under it"></p>

Hold a key, say what you want to write, let go. The text lands where your cursor is, in any app.

> You say: *"Um, call Rohan at four, no, five."*<br>
> You get: **Call Rohan at 5.**

## Why another dictation app

- **Small.** English is a 40 MB download and 46 MB on disk. Whisper base.en, which is about as accurate, takes 148 MB.
- **Quick.** It works while you talk. In 44 of 60 test clips the text was ready within 10 ms of the end, and in all of
  them within 140 ms (on an M5 Pro). A short pause before you let go is what makes it quick.
- **Good at Hindi.** 12% of the words come out wrong in our test. With Whisper large-v3-turbo it is 31%.
- **Light.** About 26 MB of memory at rest and no processor time. Writing down a five second note takes about 70 MB, a
  thirty second one about 190 MB, and it gives that back after 20 seconds. Whisper base.en takes 400 MB.
- **Private.** Speech recognition and cleanup run on your Mac. No account, no analytics, no cloud. The only network use is
  downloading a language when you ask for it, and [a check](scripts/check_network.sh) keeps it that way.
- **More accurate English, if you want it.** On macOS 26 a switch in Settings lets Apple's on-device transcriber write the final
  text. It makes about half the mistakes in clear speech (1.9% instead of 4.1%) and takes about a tenth of a second longer. It is off by default.
- **Tidy.** It applies your corrections, takes out repeats and "you know", writes numbers and amounts, and knows
  "literal new line" and "fire emoji". It can only drop, keep and punctuate your words. It cannot make up new ones.
- **Lists and new lines.** Say “bullet point” before each item, or “number one”, “number two” and so on.
  Say “new line” or “new paragraph” after a pause. In terminals, Talkspun copies multiline text for you to review.
- **Knows your names.** Add them to the vocabulary and it listens for them. With 20 names on
  the list, our test got 80% of them right instead of 62%.
- **73 languages.** Download the ones you speak. Cleanup is English only for now: [help is welcome](CONTRIBUTING.md).
- **Yours.** GPL-3.0, 16,000 lines of Swift and C++, builds with one command and without Xcode.

## Benchmarks

<!-- readme -->
|  | Word errors, clear / harder reading | Model on disk | Peak memory, 15 s clip | Languages |
|---|---:|---:|---:|---:|
| **Talkspun** | 4.2% / 8.6% | 46 MB | 119 MB | 73, in packs |
| Whisper tiny.en | 5.2% / 12.9% | 78 MB | 286 MB | 1 |
| Whisper base.en | 3.8% / 9.6% | 148 MB | 401 MB | 1 |
| Whisper small.en | 2.9% / 6.6% | 488 MB | 896 MB | 1 |
| Whisper large-v3-turbo q5 | 2.0% / 4.0% | 574 MB | 893 MB | 100 |
| Apple SpeechTranscriber | 1.8% / 4.2% | 368 MB, kept by macOS | 78 MB | 24 |
<!-- end -->

Of 100 words, how many come out wrong, missing or extra, on 10.7 hours of audiobooks (LibriSpeech), on one M5 Pro Mac.
Talkspun is the smallest here, not the most accurate. In Hindi it gets 12.1% of the words wrong and Whisper large-v3-turbo 31.3%.

[All results, how we measured, the limits](docs/BENCHMARKS.md) and [the commands to repeat it](bench/speech/README.md).

## Install

You need a Mac with Apple silicon, macOS 15 or later, and Apple's free Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/adi-1108/Talkspun && cd Talkspun
scripts/build.sh --install
```

Then open Talkspun. It asks for two permissions, the microphone and Accessibility access for typing into other apps, and
downloads your language. The default shortcut is the right Option key: hold it to talk, or tap it once to start and once to stop.

There is no ready-made download yet, because Apple only lets notarized apps open without a warning. Building it yourself
takes a minute or two and avoids that.

## What it looks like

| | |
|---|---|
| ![Your transcripts, with search](docs/images/transcripts-open-dark.png) | ![The same in light mode](docs/images/transcripts-open-light.png) |
| ![Finished text](docs/images/dictate-finished-dark.png) | ![Settings](docs/images/settings-light.png) |

While you talk in another app, all you see is this:

<p align="center"><img src="docs/images/overlay-listening.png" width="420" alt="A small dark capsule with the voice thread"></p>

## Use it from the Terminal

```sh
swift run -c release talkspun-cli install en-ru-uk
swift run -c release talkspun-cli transcribe --clean interview.m4a
```

## Contribute

Everyone can. You need no Xcode, no developer account and no experience with speech models:

```sh
swift run TalkspunPreview   # every screen with demo data, no permissions needed
swift test                 # all tests, no microphone needed
```

A sentence that came out wrong is the most useful thing you can send.
[CONTRIBUTING.md](CONTRIBUTING.md) shows where things are, and [good first issues](https://github.com/adi-1108/Talkspun/labels/good%20first%20issue) are a place to start.

## How it works

1. The microphone is read as 16 kHz samples in memory. Nothing is written to disk.
2. [TinyASR](https://github.com/dkaraush/tinyasr) turns speech into words while you are still talking. With "More accurate English" on, Apple's
   transcriber listens too, and TinyASR's words are used whenever Apple's are missing or late.
3. Our own tokenizer splits them, 64 bytes at a time. Links, file names and version numbers stay whole.
4. [Rules and a 170 KB model](docs/CLEANUP.md) turn the words you said into the words you meant, in 0.04 ms for a typical note.
5. The text is pasted at your cursor, and your clipboard is put back.

## What it does not do

- On its own it is not the most accurate in English. Apple's transcriber and the big Whisper models mishear less, see the
  benchmarks. You can switch Apple's on for English. It does not listen for your vocabulary, so names can come out worse.
- It does not rewrite, summarise or answer. It writes down what you say.
- It writes one language per recording. If you switch in the middle, words can get lost.
- It does not record meetings.
- It does not run on Intel Macs.

## Thanks

Talkspun began as a fork of [FluidVoice](https://github.com/altic-dev/FluidVoice) and stands on
[TinyASR](https://github.com/dkaraush/tinyasr) by Denis Karaush. [NOTICE.md](NOTICE.md) lists everyone.

[GPL-3.0](LICENSE) · [Privacy](PRIVACY.md) · [Cleanup](docs/CLEANUP.md)
