# Audio Doctor agent guide

Reader: an agent about to change this repo.

Audio Doctor keeps macOS sound on the devices the owner ranked, in that order,
and explains each choice. It changes the system's default devices, so a bug
here moves the owner's audio somewhere they did not ask for.

## Layout

| Part | Code | Job |
|---|---|---|
| Core | `Sources/audio-doctor/Core/` | CoreAudio and Bluetooth reads, the tester, level meters |
| Policy | `Sources/audio-doctor/Policy/` | Pure decisions: diagnosis, healing, settings |
| Model | `Sources/audio-doctor/DoctorModel.swift` | Runs the policy and holds what the UI shows |
| UI | `Sources/audio-doctor/UI/` | Menu bar icon, panel, hover card, and the one window: Overview, Priority, Devices, Activity, Settings, About |
| Desktop widget | `Widget/`, `Vendor/ClaudeMacWidget` (the kit's half) | Reads the file `UI/DesktopWidget.swift` writes; its buttons are heard there. Only the installed copy has it |
| App menu | `Vendor/ClaudeMacKit` (copy of `../claude-mac-kit`; edit the kit, run its `scripts/kit-sync.sh`) | The shared menu bar, Dock presence and translucent backdrop |
| Packaging | `build.sh`, `Resources/Info.plist` | Wraps the SwiftPM binary into a signed `.app` |

## Build, run, test

```bash
./build.sh                 # build Audio Doctor.app
./build.sh --install       # build, copy to ~/Applications, launch
./build.sh --test          # the policy self-test (no XCTest: it needs full Xcode)
./build.sh --dev --observe # a separate copy that explains but never changes devices
./build.sh --dev-stop      # stop that copy
"Audio Doctor.app/Contents/MacOS/audio-doctor" --observe --capture <dir>   # every screen to pictures; add -textSize large
.build/debug/audio-doctor --dump    # devices, formats, and which apps use audio
```

## Before calling a change done

1. `./build.sh --test` passes.
2. For a policy change, run the observe-only copy against real devices and read
   its explanations.
3. For a UI change, open the panel and the window on the real screen, in
   dark and light. The panel's translucent backdrop only shows there.

## Release

Bump `CFBundleShortVersionString` in `Resources/Info.plist`, add the
`CHANGELOG.md` entry, run the self-test, commit and push, then
`gh release create vX.Y.Z --notes-file <notes>`.

## Constraints

- Never fight forever: when something keeps switching a device back, pause and
  say what.
- Every device shows why it is the one in use.
- Every measurement in `UI/` is written `12.pt`, so the text size reaches it. The
  self-test fails on a bare one.
- The flair stays: the rings of sound behind the app's name, which reach as far as the volume is
  high and ripple under the pointer. No other app uses it.
- The app follows the shared Mac app standard: `~/.claude/features/mac-apps/`.
