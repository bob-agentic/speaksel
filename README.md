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

macOS ties the Accessibility grant to the code signature. With ad-hoc signing you must re-grant after every rebuild. To avoid that, create a self-signed code signing certificate named `SpeakSel Local Signing` in your login keychain (or set `SIGN_ID` to any identity you have); `build.sh` uses it automatically:

```sh
printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=SpeakSel Local Signing\n[ext]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\nbasicConstraints=critical,CA:false\n' > /tmp/cert.cnf
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config /tmp/cert.cnf -keyout /tmp/k.pem -out /tmp/c.pem
openssl pkcs12 -export -legacy -inkey /tmp/k.pem -in /tmp/c.pem -out /tmp/s.p12 -passout pass:x
security import /tmp/s.p12 -k ~/Library/Keychains/login.keychain-db -P x -T /usr/bin/codesign
rm /tmp/k.pem /tmp/s.p12
```

## Notes

- Speech is synthesized by spawning `edge-tts`, which talks to Microsoft's online read-aloud service. Microsoft changes that protocol from time to time; if speech stops working, run `uv tool upgrade edge-tts`.
- Text is chunked by sentence and synthesized in parallel, so playback starts after the first chunk is ready.
