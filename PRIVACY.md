# Privacy

Your voice and your words stay on your Mac.

## What is stored

Everything is in `~/Library/Application Support/Talkspun`, in files that only your user account can read.

- **Transcripts.sqlite**: the finished text, the words as they were heard, the time, the language, the length, and the name of
  the app you dictated into or of the file you imported. Turn history off or delete everything in Settings. Deleted words are
  removed from the file, not only hidden.
- **Vocabulary.json** and **Preferences.json**: your own words and your settings.
- **Models**: the language packs you downloaded.
- If one of these files is ever damaged, Talkspun sets it aside with "damaged" in its name and starts a new one. "Delete all"
  removes damaged transcript files too.

**Audio** is held in memory while you talk and dropped when the text is ready. It is never written to disk.

## What it reads

- **Accessibility access** lets Talkspun notice your shortcut in any app, find the text field you are in, read up to 200
  characters before the cursor so spacing and capitals fit, and paste the result. Some apps only hand out the whole text of a
  field; then Talkspun reads that, up to 60,000 characters, and uses the same 200. It also reads the title of the window. None of
  this is stored, and password fields are not read.
- **Clipboard**: to insert text, Talkspun puts it on the clipboard for a moment, marked so clipboard managers skip it, then puts
  back what was there. If the paste fails, your text stays on the clipboard so you can paste it yourself, and Talkspun says so.
  Dictated text is never offered to your other devices through Universal Clipboard.

## Network

The app downloads language packs from `huggingface.co` when you ask for one. Hugging Face may answer from its own file
servers; every file is checked against a SHA-256 in the source before it is used.

If you switch on "More accurate English" and your Mac does not have Apple's English speech model yet, Talkspun asks macOS to
download it from Apple. The model runs on your Mac, and your voice is not sent to Apple. The switch is off until you turn it on.

Nothing else uses the network. There is no account, no
analytics, no update check and no crash report.

All network code is in one file, [PackStore.swift](Sources/TalkspunCore/Speech/PackStore.swift), and the request to macOS is in
[AppleSpeech.swift](Sources/TalkspunCore/Speech/AppleSpeech.swift). [A check](scripts/check_network.sh) stops the build if either
appears anywhere else. If you inspect the finished app you will also
find names like `connect` and `getaddrinfo` in it. They come with the standard library of Rust, which the speech engine
TinyASR is written in. The engine does not use them.
