# Teleprompter Studio

A teleprompter for macOS that records you from the Mac camera while you read. The text sits in a box right under the camera, so your eyes stay close to the lens, and it can scroll along with your voice.

The interface is in Brazilian Portuguese for now.

![Reading a script, with voice following](docs/reader.jpg)

![The script editor](docs/editor.jpg)

## What it does

- Keeps a library of scripts.
- Reads a script full screen with steady scrolling.
- Records video from the Mac camera and microphone while you read.
- Puts the text in a box near the camera. You can change the box's width and height.
- Follows your voice: the text moves as you speak, using macOS speech recognition.
- Lets you pick the camera, the microphone and the folder where videos are saved. The default folder is `~/Teleprompter Studio`.
- Lists your recordings in a tab inside the app.

Shortcuts: `⌘N` new script, `⌘L` read in the teleprompter, `⇧⌘R` record with the camera.

## Requirements

- macOS 14 Sonoma or later.
- Apple silicon or Intel Mac with a camera.

## Install the ready-made app

1. Download `Teleprompter-Studio-<version>.zip` from the [Releases](../../releases) page.
2. Unzip it and drag **Teleprompter Studio.app** to **Applications**.
3. Open it. The first time, macOS blocks it, because the app is not signed with an Apple Developer certificate. Click **Done**.
4. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to the Teleprompter Studio message. Confirm with your password.
5. Allow the camera, microphone and speech recognition when the app asks.

You only do steps 3 and 4 once per version.

If you prefer the terminal, this removes the download flag instead of steps 3 and 4:

```bash
xattr -dr com.apple.quarantine "/Applications/Teleprompter Studio.app"
```

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`) or Xcode.

```bash
git clone https://github.com/Petriccone/teleprompter-studio.git
cd teleprompter-studio
./build.sh --install
```

`build.sh` compiles a release build, wraps it in `build/Teleprompter Studio.app`, signs it locally, and with `--install` copies it to `/Applications`. An app you build yourself opens without the Gatekeeper warning.

To make the zip for a GitHub Release:

```bash
./release.sh
```

The zip lands in `dist/` and the script prints its SHA-256.

## Privacy

Everything stays on your Mac. Scripts and settings live in `~/Library/Application Support/Teleprompter Studio/`, and videos go to the folder you choose. The app has no account, no analytics and makes no network calls of its own. Voice following uses Apple's speech recognition: when the Mac supports on-device recognition the app requires it, otherwise macOS may send audio to Apple to transcribe. A small diagnostic log of voice following is kept at `~/Library/Application Support/Teleprompter Studio/voice.log`.

## License

MIT. See [LICENSE](LICENSE).
