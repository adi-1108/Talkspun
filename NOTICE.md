# Credits and licences

Liltpad is free software under the [GNU General Public License, version 3](LICENSE).
Copyright 2026 Liltpad contributors.

It stands on this work:

| Part | Where | Licence |
|---|---|---|
| [FluidVoice](https://github.com/altic-dev/FluidVoice) by Altic and contributors | Liltpad began as a fork of FluidVoice 1.6.15. Audio capture, shortcuts, typing into other apps and text formatting are adapted from it. Files say so at the top. | GPL-3.0 |
| [TinyASR support for FluidVoice](https://github.com/altic-dev/FluidVoice/pull/1636) by Nikolai Vysotskyi | The first Swift integration of TinyASR, adapted in `Sources/LiltpadCore/Speech` | GPL-3.0 |
| [TinyASR](https://github.com/dkaraush/tinyasr) by Denis Karaush, Telegram | `Vendor/TinyASR`, a prebuilt library, and the speech models the app downloads. The models learned mainly from [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) by ESPnet, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). | Apache 2.0, see `Vendor/TinyASR/Notices` |
| [Silero VAD](https://github.com/snakers4/silero-vad) | Finds the pauses, downloaded with the first language | MIT, see `Vendor/TinyASR/Notices` |
| [Umless Lite 0.8B](https://huggingface.co/jatinbishla/Umless-Lite-0.8B-r3-GGUF) by Jatin Bishla | The teacher of the cleanup model. None of its weights are here. | Apache 2.0 |
| [BloodUI](Vendor/BloodUI/README.md) by Denish Navadiya | Button sizes and colour roles | MIT, see `Vendor/BloodUI/LICENSE` |

The cleanup model in `Sources/LiltpadCore/Resources/student.bin` and its engine were made for Liltpad and are covered by
the same GPL-3.0 licence. [docs/CLEANUP.md](docs/CLEANUP.md) says how it was trained.

Liltpad is not made or endorsed by FluidVoice, Altic or Telegram.
