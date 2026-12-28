# SpeakSel

A tiny macOS menu bar app: select text anywhere, press **⌥S**, and hear it read aloud by Microsoft Edge's neural voices — far more natural than the built-in macOS speech.

- English: `en-NZ-MollyNeural` (New Zealand accent)
- Chinese: `zh-CN-XiaoxiaoNeural`
- Mixed Chinese/English text is split automatically and each part read by the right voice
- Adjustable speed (0.5x–1.5x) from the menu bar, applied server-side so slow speech stays natural
- Press ⌥S again to stop
- Optional Launch at Login

## Requirements

- macOS 15+ (Apple Silicon)
- [`edge-tts`](https://github.com/rany2/edge-tts): `uv tool install edge-tts` (or `pipx install edge-tts`)

## Build & install

```sh
./build.sh   # compiles, installs to /Applications and launches
```

Then:

1. Grant **Accessibility** access: System Settings → Privacy & Security → Accessibility → SpeakSel. It's needed to read the selected text.
2. Disable the system's "Speak selection" shortcut (System Settings → Accessibility → Spoken Content) so it doesn't clash with ⌥S.

The app is ad-hoc signed, so after every rebuild you need to toggle SpeakSel off and on again in Accessibility.

## Notes

- Speech is synthesized by spawning `edge-tts`, which talks to Microsoft's online read-aloud service. Microsoft changes that protocol from time to time; if speech stops working, run `uv tool upgrade edge-tts`.
- Text is chunked by sentence and synthesized in parallel, so playback starts after the first chunk is ready.
