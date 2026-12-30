# Privacy

Your voice and your words stay on your Mac.

- **Audio** is held in memory while you talk and dropped when the text is ready. It is never written to disk.
- **Transcripts** are saved in one file, `~/Library/Application Support/Liltpad/Transcripts.sqlite`, readable only by your
  user account. Turn history off or delete everything in Settings.
- **Network**: the app downloads language packs from `huggingface.co` when you ask for one, and nothing else. No account,
  no analytics, no update check, no crash reports. All network code is in one file,
  [PackStore.swift](Sources/LiltpadCore/Speech/PackStore.swift), and [a check](scripts/check_network.sh) fails the build if it
  appears anywhere else.
- **Accessibility access** lets Liltpad notice your shortcut in any app, read a little text before the cursor to get spacing
  and capitals right, and paste the result. That text is used once and not stored.
- **Clipboard**: to insert text, Liltpad puts it on the clipboard for a moment, marked so clipboard managers skip it, then puts
  back what was there.
