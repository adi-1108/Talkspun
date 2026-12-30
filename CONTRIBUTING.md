# Contributing

Bug reports, ideas, code, words in your language: all welcome. You do not need Xcode, an Apple developer account or experience
with speech models.

## Your first ten minutes

```sh
xcode-select --install          # once, if you do not have Apple's Command Line Tools
git clone https://github.com/adi-1108/Liltpad && cd Liltpad
swift run LiltpadPreview        # every screen with demo data, no permissions needed
swift test                      # all tests, no microphone needed
scripts/build.sh                # the real app, in build/Liltpad.app
```

You need a Mac with Apple silicon and macOS 15 or later.

## Where things are

| Folder | What it does | Good to know |
|---|---|---|
| `Sources/LiltpadModel` | Value types and the contracts between the layers | Start here. It is short. |
| `Sources/LiltpadUI` | Every screen | Knows only `LiltpadModel`. Change it with `swift run LiltpadPreview`. |
| `Sources/LiltpadCore/Audio`, `Speech` | Microphone, speech model, downloads | |
| `Sources/LiltpadCore/Text` | From heard words to clean text | Pure functions, the easiest place to add a rule and a test |
| `Sources/LiltpadCore/System` | Shortcut, typing, permissions, sounds | |
| `Sources/LiltpadCore/Store` | History, vocabulary, preferences | |
| `Sources/LiltpadStudent` | The cleanup model's engine in C++ | Must give the same text for the same input |
| `Sources/Liltpad` | The app: connects Core and UI | `Dictation.swift` is the whole flow in one file |
| `bench` | Benchmarks anyone can repeat | |

## Good places to start

- **Wrong text?** Open an issue with what you said and what you got. A sentence that fails is the most useful report there is.
- **Your language.** TinyASR covers 75 languages, but cleanup, spoken punctuation and numbers are English only today.
- **An app where typing fails.** Tell us which one, or look at `TextInserter.swift`.
- Issues marked [`good first issue`](https://github.com/adi-1108/Liltpad/labels/good%20first%20issue).

## Before you send a pull request

- `swift test` passes. New behaviour has a test. Do not put real people's dictations in a test: invent the sentence.
- Visible change? Add a before and after picture from `LiltpadPreview --render <folder>`.
- No new dependency and no new network use without talking about it first in an issue. Being small and private is the point.
- Changing the cleanup model or its engine? Run `bench/cleanup` and paste the numbers.
- Small pull requests get merged faster. By sending one you agree to license it under GPL-3.0.

Be kind. We follow the [Contributor Covenant](https://www.contributor-covenant.org/version/2/1/code_of_conduct/).
