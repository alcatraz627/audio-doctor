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
python3 ~/.claude/scripts/suites/suites.py changed   # core, and what your files call for; `breaks` tests the tests (tests/suites.json)
"Audio Doctor.app/Contents/MacOS/audio-doctor" --observe --capture <dir>   # every screen to pictures; add -textSize large
"<dev copy>/Contents/MacOS/audio-doctor-dev" --observe --probe-cost panel 30   # what one state costs; states in CostProbe.swift
.build/debug/audio-doctor --dump    # devices, formats, and which apps use audio
.build/debug/audio-doctor --help    # every flag; a new one goes in Flags.swift or the app won't start with it
```

## Before calling a change done

1. `./build.sh --test` passes.
2. For a policy change, run the observe-only copy against real devices and read
   its explanations.
3. For a UI change, open the panel and the window on the real screen, in
   dark and light. The panel's translucent backdrop only shows there. `--capture` also
   draws a made-up call, an empty desk and everything the pointer can light (`lit-*`);
   `--probe-cost <state> 5 --solid --desk` puts a real window up without taking the keyboard.
4. After any change that moves or redraws, compare with the baseline below.
5. `--capture`, `--rehearse` and `--probe-cost` run as `.prohibited`, so they never come to the front and
   take the owner's keyboard. A new mode that draws does the same.

## Measured baseline

2026-12-23, M5 Max under a load of 45 to 85, percent of one core, 25 s each, 0.2.1 and this version in turns.

| State (`--probe-cost`) | 0.2.1 | Now |
|---|---|---|
| Nothing open | 0.18% | 0.17% |
| Panel, nothing playing | 17.8%, 170 MB | 0.25%, 43 MB |
| Panel, made-up output and mic sound | 21.6%, 170 MB | 4.9%, 44 MB |
| Overview | 14.3%, 135 MB | 0.18%, 35 MB |
| Activity | 1.2%, 131 MB | 0.23%, 29 MB |
| A window that was opened and closed | 17.1%, 135 MB | 0.20%, 35 MB |

What keeps it there:

- `DoctorModel.set` publishes only a real change. A read every two seconds rarely finds one.
- What moves is a layer on the kit's `BannerView`, which stops when its window is covered or closed.
  Never `TimelineView(.animation)` or `repeatForever`: both ran on in a closed window.
- No SwiftUI `Canvas`: the first one loads the graphics renderer, about 80 MB, for good.
- Meter readings go to `LevelMonitor.ticks`; only words go through `facts`.

## Release

Bump `VERSION` (`build.sh` stamps it into the app), add the
`CHANGELOG.md` entry, run the self-test, commit and push, then
`gh release create vX.Y.Z --notes-file <notes>`.

## Constraints

- Never fight forever: when something keeps switching a device back, pause and
  say what.
- Every device shows why it is the one in use.
- Amber is a headset in a call, red one that is stuck: `AudioSnapshot.callState` decides, for every screen.
- What could not be read is called unavailable, never idle, silent or healthy.
- Every measurement in `UI/` is written `12.pt`, so the text size reaches it. The
  self-test fails on a bare one.
- The flair stays: the rings of sound behind the app's name, which reach as far as the volume is
  high and ripple under the pointer. No other app uses it. Also: sound moving along the route,
  which lights end to end under the pointer; meters that read out what is pointed at; the
  pulse trace beside the overall state; the timeline and the events pointing at each other.
- Every animation comes from `UI/Motion.swift`, so Reduce Motion reaches it.
- The app follows the shared Mac app standard: `~/.claude/features/mac-apps/`.
