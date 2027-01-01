# How cleanup works

Cleanup turns the words you said into the words you meant. It takes out "um" and doubled words, applies "at four, no, five", writes "five euros" as €5 and adds missing punctuation. It runs inside the app, in well under a millisecond, and sends nothing anywhere.

Most of it is plain rules. One step is a very small neural network.

## The steps

The order is in [TextFinisher.swift](../Sources/TalkspunCore/Text/TextFinisher.swift):

1. **Language.** Cleanup only knows English. When the text looks like another language, steps 2, 5 and 6 are skipped, because "er" and "um" are words in German.
2. **Fillers and asides.** "Um", "uh" and "hmm" go. So do "you know" and "I mean" where commas show that they are only said while thinking. A phrase started twice, "in a, in a room", is kept once. A correction that was heard as two sentences, "at four? No, five.", is put back into one, for times and weekdays.
3. **Your vocabulary.** Your own spellings replace what was heard. There are no built-in names.
4. **Symbols and emoji.** "Literal comma", "literal new line", "fire emoji".
5. **The cleanup model.** Repeated words, corrected mistakes, capitals and punctuation.
6. **Checks.** See below. If one fails, the words from before step 5 are used.
7. **Amounts, commands and spacing.** "$5", `/compact` in a terminal, a space and the right first letter after the text that is already in the field.

"Clean up what I say" in the settings switches off 1, 2, 5 and 6. "Write symbols I name" switches off 4, the amounts and the commands.

## The model

The model is an edit model, not a language model. For every word it picks one of a few actions: keep it, drop it, change its first letter, write a number in digits, add a comma, period, question mark or exclamation mark. It looks at the word, four words before and five after it, the last word it kept and its last two actions.

It has 41,308 parameters in a file of about 170 KB. The engine in [engine.cpp](../Sources/TalkspunStudent/engine.cpp) adds fixed rules around the network, for example which words may be dropped as a repeat and what counts as a correction. These rules do a large part of the work.

Because it can only choose from these actions, it cannot write a new sentence. Ask it a question and you get your question back with a question mark, never an answer.

## What protects your words

- When a "no", "not", "never" or "without" is missing after cleanup, the text as heard is used. The only exception is the "no" of a correction, like "Monday, no, Tuesday".
- Everything in brackets, links, addresses and code must come out unchanged.
- Small numbers stay words in sentences ("the second one", "two of them") and become digits next to a unit, a time, a date or an amount.
- Long notes are cleaned paragraph by paragraph, in pieces that end at a sentence. Short lines such as greetings and list items stay as heard, and so does what the engine cannot take.
- When the file with the weights is missing or damaged, the model is skipped and the app works on.

## How it was trained

The model learned from another model. The teacher was [Umless Lite 0.8B](https://huggingface.co/jatinbishla/Umless-Lite-0.8B-r3-GGUF) (Apache 2.0), which cleaned 1,100 synthetic notes, short invented sentences like "Call me at four no sorry five". 297 of them were held back for testing. Where the teacher's words did not match the written solution, the written solution was used: 683 of the 803 notes used for training kept the teacher's text. About 9,200 more synthetic examples came straight from templates.

Talkspun contains none of the teacher's weights, and no recordings or dictations of real people were used for training.

The training scripts are not part of this repository. The rules around the network were tuned on another 10,000 synthetic notes.

## How well it works

### Synthetic notes

`python3 bench/cleanup/run.py` measures 3,500 notes that were not used for training. Small numbers and amounts count as right in words and in digits.

| Notes | Word error as heard | Word error after cleanup | All words right |
|---|---:|---:|---:|
| `held-out.tsv`, 1,000 | 11.94% | 2.35% | 900 |
| `unseen.tsv`, 2,500 | 17.24% | 2.56% | 2,301 |

A note takes 0.04 ms (median). 99% are done within 1 ms. The slow ones are short notes without a common English word, where macOS is asked for the language.

**This is a regression check, not a promise.** Training and test notes come from the same kind of generator, so similar sentence shapes occur in both. The model is much better on them than on real speech. Most of the notes it gets wrong here are corrections with a bare "no" and no commas, like "Going to Seattle no Milan". Talkspun leaves them alone on purpose, because "We have Slack no Teams" looks the same and means the opposite.

### Real speech

Real speech is a different story. We used 500 recordings of [DisfluencySpeech](https://huggingface.co/datasets/amaai-lab/DisfluencySpeech), which come with a transcript where fillers and restarts are taken out. TinyASR, the speech model, already leaves out "um" and "uh" on its own, so there is less left to clean. The rules were tuned on one half of the recordings. The other half was measured once, at the end:

| 249 recordings, 4,788 words | Word error against the cleaned transcript |
|---|---:|
| As heard | 13.72% |
| After cleanup | 11.53% |

Cleanup took out 107 of the 284 filler words that the speech model had left in, and 2 words it should have kept. Nearly all of this is "you know" and "I mean", which plain rules find. The neural network adds almost nothing here: it handles repeats and spoken corrections, and these recordings contain few of them after speech recognition. Most of the remaining error is misheard words, which cleanup cannot fix.

### Fluent text

Text that is already fine should stay as it is. In the transcripts of LibriSpeech (test-clean and test-other, 104,919 words), cleanup changed or removed 43 words, about 4 in 10,000. Most of them are numbers and amounts written in digits.

## Limits

- English only. The language is guessed from the text, so a short sentence full of names or a mix of languages can be guessed wrong. Then it is either not cleaned or gets a stray capital or period.
- "Well", "oh", "like" and "so" stay in. They are fillers in one sentence and carry the meaning in the next, and a wrongly removed word is worse than an extra one.
- Longer restarts stay in: "We should, I think we could go".
- "You know" goes even in the rare case where you meant it, as in "They are cousins, you know."
- It does not correct words the speech model misheard. Your vocabulary can do that for names.
