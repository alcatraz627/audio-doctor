<div align="center">
  <img src="assets/cover.svg" alt="Audio Doctor" width="640">
</div>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.2%2B-black?logo=apple" alt="macOS 14.2+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license">
</p>

Audio Doctor is a small macOS menu-bar app with one job: keep your sound on the devices you prefer, in the order you prefer, and tell you plainly when it can't.

macOS switches to whatever connected last. Open an earbud case and your headphones lose the call. Let an app use a Bluetooth headset's mic and both directions drop to muffled mono. Audio Doctor puts things back, keeps headsets in stereo, and explains every decision it makes.

<p align="center">
  <img src="assets/screenshots/menu-dark.png" alt="The menu-bar panel" width="320">
  &nbsp;
  <img src="assets/screenshots/hover-dark.png" alt="The hover card" width="300">
</p>

## What it does

- **Keeps your order.** You rank output and input devices. The first one connected wins, and when it comes back it wins again.
- **Undoes macOS hijacks** when a device connects and grabs the audio, and **keeps your own picks** from Control Center or the menu until that device disconnects.
- **Keeps Bluetooth headsets in stereo** by using another mic from your list when one is connected, and, when it's clearly safe, reconnects a headset stuck in call mode.
- **Never fights forever.** If something keeps switching a device back, it pauses and tells you what.
- **Explains itself.** Every device shows why it's the one in use ("Automatic. Big Bose isn't connected."). A live routing graph shows which apps play to or record from which device, and an activity timeline shows the last ten minutes.
- **Tests your setup** with a left/right note check and a mic level and echo test.
- **Sits on your desktop** if you like: a widget with both devices and a button to move each on.
- **Hides devices** you never use for audio, like a monitor or a webcam.

<p align="center">
  <img src="assets/screenshots/tab-overview-dark.png" alt="The Doctor window" width="620">
</p>

## Install

Needs macOS 14.2 or later and Xcode's Command Line Tools (full Xcode isn't required).

```bash
git clone https://github.com/alcatraz627/audio-doctor.git
cd audio-doctor
./build.sh --install     # builds, copies to ~/Applications, and launches it
```

Then set your order under **Doctor → Priority**. The first Bluetooth reconnect may ask for Bluetooth access, and the first mic test asks for microphone access.

## Develop

```bash
./build.sh --test                       # policy self-test
./build.sh --dev --observe              # a separate copy that never changes devices
./build.sh --dev-stop
.build/debug/audio-doctor --dump        # print devices, formats and which apps use audio
.build/debug/audio-doctor --help        # every flag
```

## Docs

| Document | What's in it |
|---|---|
| [How it works](docs/how-it-works.md) | How it decides, what it will never do, the stuck-call-mode rules, and what each surface is for |
| [AGENTS.md](AGENTS.md) | Layout, every build and test command, and what to check before a change is done |
| [CHANGELOG.md](CHANGELOG.md) | What changed in each version |

## License

[MIT](LICENSE)
