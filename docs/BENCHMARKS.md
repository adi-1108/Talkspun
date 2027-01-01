# Benchmarks

Talkspun is small and quick, and it mishears more than the big models do. This page shows how much, on public recordings
of real people, with everything you need to [check it yourself](../bench/speech/README.md).

In short:

- **English:** Talkspun makes fewer mistakes than Whisper tiny.en. Against base.en, a model three times its size, it is a
  little worse on clear speech and better on speech that is hard to understand. Whisper small.en, Whisper large-v3-turbo
  and Apple's transcriber are clearly more accurate.
- **Hindi:** Talkspun makes far fewer mistakes than the Whisper models we tried.
- **Size:** 46 MB for English. The Whisper models take 78 to 574 MB.
- **Wait:** the text is ready 58 ms after you stop talking (median). It works while you talk, the others here did not. Even
  starting at the end like them it takes 71 ms. Whisper tiny.en in its fast setting is quicker then, with 53 ms.
- **Memory:** 71 MB for a five second note and 189 MB for thirty seconds, less than every Whisper model here. Apple's
  transcriber needs the least.

All numbers come from one Mac (Apple M5 Pro, 24 GB, macOS 27.3.1). Brackets show the 95% interval: where the number would
probably land with other speakers.

## Update, January 2027

Two things changed after the tables below were made: Talkspun now finishes its work in the pauses while you talk, and there is a
switch for more accurate English. Same Mac and same recordings. "Before" is the previous version, measured again with the same
scoring, so a few numbers differ by a tenth from the tables below.

| Word errors, as it writes (95% interval) | Before | Now | More accurate English |
|---|---:|---:|---:|
| Clear reading | 4.1% (3.6 to 4.7) | 4.1% (3.6 to 4.6) | 1.9% (1.6 to 2.1) |
| Harder reading | 8.6% (7.4 to 10.0) | 8.6% (7.4 to 10.0) | 4.3% (3.6 to 5.2) |
| Conversation, every word wanted | 11.1% (10.3 to 11.9) | 11.0% (10.2 to 11.8) | 8.4% (7.7 to 9.1) |
| Conversation, fillers unwanted | 9.7% (8.8 to 10.6) | 9.7% (8.9 to 10.6) | 9.9% (9.1 to 10.9) |

Before and now do not differ by more than chance. The switch helps clearly in the first three rows and makes no clear difference
in the last: Apple's transcriber mishears less, but it writes down every restart, and cleanup does not catch them all. In 7 of
6,059 clips Apple's text was missing or late and TinyASR's was used. Apple also writes words for plain noise, such as "I" or
"Yeah, it's". Talkspun drops its text when TinyASR heard no words at all, which was added after this run and would have
changed one of these clips.

| From the end of the recording to the text, 60 clips | Median | 95th percentile | Longest | Peak memory |
|---|---:|---:|---:|---:|
| Before | 66 ms | 126 ms | 184 ms | 72 MB |
| Now | 0.3 ms | 70 ms | 136 ms | 85 MB |
| More accurate English | 97 ms | 194 ms | 276 ms | 73 MB, without Apple's system process |

In 44 of the 60 clips the wait was under 10 ms. That takes a pause of about an eighth of a second before the recording ends.
Without one, the last words still have to be worked out, and the wait can be as long as before.

Apple's transcriber ignores the words in your vocabulary. Talkspun still corrects the spelling afterwards.

## English

Of 100 words, how many are wrong, missing or extra? Lower is better.

<!-- english -->
| Word errors (95% interval) | Clear reading | Harder reading | Conversation |
|---|---:|---:|---:|
| **Talkspun**, as it writes | 4.2% (3.7 to 4.7) | 8.6% (7.4 to 10.1) | 11.2% (10.4 to 12.1) |
| Talkspun, words as heard | 4.1% (3.6 to 4.7) | 8.6% (7.4 to 10.0) | 9.2% (8.5 to 10.0) |
| Whisper tiny.en | 5.2% (4.6 to 5.9) | 12.9% (11.1 to 15.1) | 10.0% (9.2 to 10.7) |
| Whisper base.en | 3.8% (3.4 to 4.3) | 9.6% (8.2 to 11.2) | 8.6% (7.8 to 9.3) |
| Whisper small.en | 2.9% (2.5 to 3.3) | 6.6% (5.6 to 7.7) | 7.6% (6.9 to 8.3) |
| Whisper large-v3-turbo q5 | 2.0% (1.7 to 2.3) | 4.0% (3.4 to 4.6) | 7.4% (6.7 to 8.1) |
| Apple SpeechTranscriber | 1.8% (1.6 to 2.1) | 4.2% (3.5 to 5.1) | 4.9% (4.4 to 5.4) |
<!-- end -->

"Clear reading" and "harder reading" are LibriSpeech test-clean and test-other: audiobooks, 73 readers, 10.7 hours.
"Conversation" is DisfluencySpeech: an hour of phone talk, acted again by one speaker.

"As it writes" is what lands in your document. "Words as heard" is the same before cleanup. In conversation the cleanup
looks bad here, because this table expects every "you know" to be written down. The next one does not.

### Without the fillers

The conversation recordings also come with a second text, where people took out "um", "you know" and restarts. That is what
Talkspun tries to write, and the others do not try. Its gap to Whisper large-v3-turbo here is too small to call. All other
gaps to Talkspun in these two tables are larger than chance explains.

<!-- tidy -->
| Conversation, against the text without fillers | Word errors | Extra words |
|---|---:|---:|
| **Talkspun**, as it writes | 9.6% (8.8 to 10.5) | 501 |
| Talkspun, words as heard | 11.9% (10.9 to 12.9) | 736 |
| Whisper tiny.en | 14.3% (13.3 to 15.4) | 879 |
| Whisper base.en | 11.9% (10.9 to 13.0) | 801 |
| Whisper small.en | 11.3% (10.3 to 12.4) | 816 |
| Whisper large-v3-turbo q5 | 10.1% (9.2 to 11.1) | 756 |
| Apple SpeechTranscriber | 13.6% (12.6 to 14.8) | 1092 |
<!-- end -->

### What cleanup breaks

Cleanup should leave good sentences alone. Here "ten" and "10" count as different words, so every number it turns into
digits counts against it.

<!-- cleanup -->
| Cleanup, digits and words kept apart | Before | After | Change (95% interval) |
|---|---:|---:|---:|
| Clear reading, every word wanted | 4.64% | 4.73% | +0.09 (+0.05 to +0.13) |
| Harder reading, every word wanted | 9.16% | 9.25% | +0.09 (+0.07 to +0.12) |
| Conversation, every word wanted | 12.63% | 14.77% | +2.14 (+1.76 to +2.53) |
| Conversation, fillers unwanted | 13.07% | 10.83% | -2.24 (-2.71 to -1.79) |
<!-- end -->

In 5,559 audiobook clips it changed words in 66. Most are numbers ("six months" to "6 months"). In 16 it took out a "you
know" or "I mean" that the author had written, such as "She doesn't take up with anybody, you know." Once it cut half a
clause: "habits of subordination to their will, or rather of yielding to" became "habits of yielding to".

## Hindi

FLEURS, 418 Wikipedia sentences read aloud. Many Hindi words have more than one accepted spelling, which counts as an error
for everyone, so we show wrong letters too.

<!-- hindi -->
| Hindi (95% interval) | Word errors | Letter errors |
|---|---:|---:|
| **Talkspun**, Hindi pack | 12.1% (11.1 to 13.3) | 7.9% |
| Talkspun, English and Hindi packs | 12.7% (11.5 to 14.0) | 8.5% |
| Whisper small | 54.6% (52.8 to 56.4) | 26.0% |
| Whisper large-v3-turbo q5 | 31.3% (29.6 to 33.2) | 13.4% |
<!-- end -->

Whisper base is missing: it wrote most sentences in Urdu or Latin letters, so its score would say little. Apple's
transcriber supports Hindi, but its model was not on this Mac, so we did not measure it. With the English and Hindi packs
both on, Talkspun has to guess the language first. It picked the wrong pack in 5 of 418 Hindi clips and 7 of 5,559 English ones.

## The wait after you stop talking

150 clips of 2 to 15 seconds, one at a time, with every model already in memory.

<!-- wait -->
| From the end of speech to the text | Median (95% interval) | 95th percentile | Speed |
|---|---:|---:|---:|
| **Talkspun**, works while you talk | 58 ms (50 to 64) | 128 ms | with the speaker |
| Talkspun, starts when you stop | 71 ms (65 to 80) | 136 ms | 82x |
| Apple SpeechTranscriber | 122 ms (112 to 133) | 251 ms | 47x |
| Whisper tiny.en | 78 ms (72 to 86) | 146 ms | 74x |
| Whisper base.en | 107 ms (95 to 117) | 177 ms | 57x |
| Whisper small.en | 186 ms (177 to 202) | 333 ms | 32x |
| Whisper large-v3-turbo q5 | 359 ms (349 to 366) | 515 ms | 17x |
| Whisper tiny.en, greedy | 53 ms (50 to 58) | 93 ms | 111x |
| Whisper base.en, greedy | 77 ms (70 to 82) | 128 ms | 78x |
| Whisper small.en, greedy | 155 ms (148 to 164) | 263 ms | 38x |
| Whisper large-v3-turbo q5, greedy | 323 ms (319 to 329) | 465 ms | 18x |

During 37 of the 150 clips the Mac was busier than we wanted (load average above 4, at most 5.6).
Without those clips no median moves by more than 5 ms.
<!-- end -->

**These do not start at the same moment.** Talkspun works while you talk, so little is left to do when you stop. The other
systems got the whole recording at the end, as a simple dictation app would do it. The row "starts when you stop" treats
Talkspun the same way. Whisper and Apple's transcriber can also work on speech as it comes in. We did not measure that.

Talkspun's time includes cleanup. No row includes pasting the text into another app. "Greedy" is a faster setting of
whisper.cpp. Its normal setting is the row without that word. On clear reading, greedy raises the word errors of tiny.en
from 5.2% to 5.7%, of base.en from 3.8% to 4.0% and of small.en by less than 0.1 points. It changes nothing for turbo.

## Memory

<!-- memory -->
| Peak memory after clips of | 5 s | 15 s | 30 s |
|---|---:|---:|---:|
| **Talkspun**, works while you talk | 71 MB | 119 MB | 189 MB |
| Talkspun, starts when you stop | 75 MB | 121 MB | 185 MB |
| Whisper tiny.en | 280 MB | 286 MB | 298 MB |
| Whisper base.en | 396 MB | 401 MB | 429 MB |
| Whisper small.en | 894 MB | 896 MB | 915 MB |
| Whisper large-v3-turbo q5 | 888 MB | 893 MB | 909 MB |
| Apple SpeechTranscriber | 45 MB | 78 MB | 79 MB |
<!-- end -->

This is the highest "memory footprint" in three runs, each with a fresh process and nine clips. It is the number Activity
Monitor shows. For Apple it includes the system process that does the work. The Talkspun rows are the speech and text engine
without the app's windows.

The Talkspun app starts with the macOS setting `MallocLargeCache=0`, and so did these rows. It tells macOS to take freed memory
back at once instead of keeping it for later, and it cuts Talkspun's peak to between a third and 60% at the same speed. Any app can do
that: with it, Whisper base.en falls from 399 to 329 MB. Our command line tool does not set it. Over all of LibriSpeech, with
clips of up to 35 seconds, it peaked at 596 MB and Whisper base.en at 447 MB, both without the setting.

## How we measured

**Systems.** Talkspun with the app's own code and the pack `en-ru-uk` or `hi-mr-ur`. whisper.cpp 1.9.4 on the GPU with the
settings its command line tool starts with (beam 5, best of 5), and told the language. Apple's SpeechTranscriber with the
`transcription` preset for US English. We did not test closed apps, so we say nothing about them.

**Word error rate.** Wrong, missing and extra words, divided by the words in the reference, over the whole set. Before that,
all English text goes through [Whisper's normalizer](https://github.com/openai/whisper/blob/main/whisper/normalizers/english.py),
which evens out case, punctuation, spelling and numbers and drops "um" and "uh". For Hindi we remove only case, punctuation
and joiners.

**One change to that normalizer.** It turns a closing "..." into a word of its own, a lone ".", and counts it as a mistake.
We drop such dots, for every system. This helps Talkspun's words as heard most, because the model likes to end on "...". The
text Talkspun writes has almost none, so its score hardly moves:

<!-- normalizer -->
| Ours / unchanged normalizer | Clear reading | Harder reading | Conversation |
|---|---:|---:|---:|
| **Talkspun**, as it writes | 4.17% / 4.17% | 8.61% / 8.62% | 11.24% / 11.33% |
| Talkspun, words as heard | 4.14% / 5.22% | 8.57% / 9.70% | 9.24% / 10.98% |
| Whisper tiny.en | 5.24% / 5.25% | 12.94% / 12.95% | 9.96% / 10.03% |
| Whisper base.en | 3.83% / 3.85% | 9.60% / 9.63% | 8.55% / 8.64% |
| Whisper small.en | 2.87% / 2.88% | 6.57% / 6.59% | 7.63% / 7.69% |
| Whisper large-v3-turbo q5 | 1.96% / 1.97% | 3.96% / 3.96% | 7.42% / 7.53% |
| Apple SpeechTranscriber | 1.82% / 1.82% | 4.22% / 4.23% | 4.88% / 4.97% |
<!-- end -->

**Intervals.** 10,000 bootstrap draws of whole speakers (LibriSpeech), sentences (FLEURS) or clips (conversation).

## Limits

- One Mac, and recordings instead of a live microphone. Your voice and your room will give other numbers.
- Audiobooks and Wikipedia sentences are read, not spoken freely. The conversation set has one speaker.
- We measured 2 of 73 languages.
- The recordings are public and old. Any of these models may have seen them in training. TinyASR's authors name
  [YODAS](https://huggingface.co/datasets/espnet/yodas3), a collection of YouTube audio, as its main source.
- LibriSpeech transcripts were also used to look for mistakes while the cleanup was made. The conversation clips were not, until January 2027: the
  step that removes phrases started twice was written after looking at what was left over in them.
- Vocabulary, spoken punctuation and self-corrections are not part of this page. See [Cleanup](CLEANUP.md).
