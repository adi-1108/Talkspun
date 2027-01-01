# TinyASR, prebuilt

[tinyasr](https://github.com/dkaraush/tinyasr) by Denis Karaush (Telegram) turns speech into text on the device, with small
quantized models for 73 languages. Talkspun uses its C API as a static library for Apple silicon, in
`Artifacts/TinyASR.xcframework`. The Swift package around it only makes the headers importable as `TinyASRBridge`.

Built from commit `c2e03f26442ab2e4b9e14c3919a85eede2f86d84` (2026-12-29, library version 10), with
`BridgeSources/apple_sme2_accelerate.patch` applied (Apple Silicon SME2 `smopa`/`fmopa` for int8/QuantF/f32 with
runtime `FEAT_SME2` detection for M1–M3 fallback, Accelerate `cblas_sgemm` attention, 16-wide NEON `sigmoid`/`tanh`,
zero-allocation Silero VAD, and lock-free `chunks_mut`). To build it yourself, or after changing the commit in the script:

```bash
bash BridgeSources/rebuild_xcframework.sh
```

That needs [Rust](https://rustup.rs) and Apple's Command Line Tools, but not Xcode, and takes under a minute.

Two things to know before moving to another commit:

- A recognition takes exactly one language since version 10. `LanguageCheck.swift` chooses it.
- The model files are not here. The app downloads them; their commit and checksums are in `PackCatalog.swift`.

## Licences

| What | Licence |
|---|---|
| tinyasr, the library and its model files | Apache 2.0, see `Notices/TINYASR-LICENSE`. Up to 2026-12-28 it was GPL-3.0. |
| [Silero VAD](https://github.com/snakers4/silero-vad), the model that finds the pauses | MIT, see `Notices/SILERO-VAD-LICENSE` |
| [Rust's standard library](https://github.com/rust-lang/rust), inside the static library | MIT or Apache 2.0 |

The speech models were trained mainly on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) by ESPnet, a collection of
Creative Commons videos, under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). Its page lists the sources. The Uzbek model
was trained together with [kotib.ai](https://kotib.ai/).
