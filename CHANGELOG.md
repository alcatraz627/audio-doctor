# Changelog

Newest first. The version is `CFBundleShortVersionString` in `Resources/Info.plist`.

## 0.5.2 (2026-12-25)

### Changed
- A desktop widget says whose it is: the app's icon in its top right corner, the app's colour behind it, and its
  name in the last line.
- A long first line on the widget takes two lines before it is cut.

## 0.5.1 (2026-12-24)

### Fixed
- Opening the panel no longer shows Audio Doctor as an app using your mic. That was its own level meter. A
  sound test still shows, as Sound test.
- The hover card names System sounds under Playing when the picture above it does.

## 0.5.0 (2026-12-24)

### Added
- Devices shows each device's place on your list, why the one in use is in use, and how much its format carries. A device that isn't on your list has Add to Priority.
- `--help` lists the flags. A mistyped flag prints them too, where it used to start the app.

### Changed
- The panel opens with what is wrong and its fix, then the route, your devices and volume, then the levels.
- A call on a headset's own mic is amber on every screen. Red is for a headset that is stuck.
- The fix for call mode names the mic it switches to. With no other mic to use, it opens Sound Settings.
- With nothing connected there is one finding and one button. A device that is there but not picked is one press away.
- Activity: press a kind of event to see only that kind, on the timeline too. Copy shown, or Copy all. The timeline stays in place while the events scroll.
- Priority: every row has a grip, its arrows and a menu for the rest. Remove is in the menu.
- "Keep headsets in stereo" is now "Prefer another mic for stereo", which is what it does.
- The hover card has the mic under the mic and the output under the output, and says the cause where it repeated the headline.
- Small labels are larger and darker, down to the smallest text size.
- Reset says what it resets.

### Fixed
- Hiding one side of a device such as BlackHole hid the other side too.
- Activity named the Mac's own mic when an app was recording from another one, and called any app that played and recorded a call.
- When macOS would not list the apps using sound, the app could say idle and Healthy. It says App activity unavailable.
- The levels said Live when the output could not be read. They say so, with Retry.
- The mic line said how far your voice was above the room, which it could not know. It gives the mic's range and an estimated noise floor.
- A headset mic in use could be called "skipped for stereo".

## 0.4.1 (2026-12-23)

### Changed
- The header names the one thing there is to know, such as "Mic pinned to Yeti", in place of "1 issue" or "Working, see notes".
- A muted mic no longer colours the icon, and a call on the headset's own mic is amber. Red is for a headset that is stuck.
- The hover card leaves out the lines that said nothing had happened.

### Fixed
- A widget button moves sound only to the device it names. If that device has gone, it does nothing.
- Pause and Resume in the widget each do one thing, so a late press cannot flip it back.
- A microphone allowed after the panel closed is no longer opened, and closing the panel stops the sound meter even while macOS is asking.
- A panel taller than the screen scrolls, and its buttons stay in view.
- A mic in use that cannot be measured says so, in place of "no app is using the mic".
- A device that reports a volume that is no number no longer ends the app.
- Opening the app a second time with `--open-settings` opens Settings in the copy that runs.

## 0.4.0 (2026-12-23)

### Added
- Search in Settings: ⌘F, then the arrows or Return. The setting found is lit.
- Five text sizes in place of three, also with ⌘+, ⌘− and ⌘0.

### Fixed
- macOS asks once about system audio, the microphone and Bluetooth, and not again after each update.
- Opening the app a second time shows its window. Before, a second copy ran beside the first.

## 0.3.2 (2026-12-23)

### Fixed
- The app froze while macOS asked whether it may record system audio. The panel opens at
  once now, and the meters start when you have answered.
- The small desktop widget shows the microphone's whole name, and what the app costs, when
  there is no other device to move to.

## 0.3.1 (2026-12-23)

### Fixed
- A click in the app's own window closes the panel too. Before, only a click in another app did.
- The panel opens with no ring round its first button.

## 0.3.0 (2026-12-23)

### Added
- A desktop widget, small and medium: where sound goes and comes from, why, and buttons
  to move to the next device or pause healing. Right-click the desktop, Edit Widgets.
- Things answer the pointer. A box in the route lights everything it is joined to; the
  meters, the spectrum and the mic strip read out the spot you point at; the timeline and
  the list of events light each other.
- Overview draws a pulse beside the state when it changes. Devices shows how much of
  hearing each format carries, and which apps use each device.
- The hover card has a five-minute strip.

### Changed
- One window. Settings and About are tabs beside the other four, with the live banner, the
  theme and the text size on top. Cmd-, opens it there; no second window opens.
- The banner and About say what the app costs, measured by sys-monitor when it is there.

### Fixed
- Once the window had been opened and closed, the app went on using about 15% of a core
  until it quit. It now uses 0.2%. The panel costs 0.3% with nothing playing (18% before)
  and about 5% with sound on both sides (22%).
- Opening Priority froze the app while macOS waited for an answer about Bluetooth.
- A test copy no longer writes into the installed app's activity log.

## 0.2.1 (2026-12-23)

### Changed
- The header in Settings shows sound leaving the headphones as rings. They reach further
  the louder the volume, come faster while an app plays or records, and the pointer leaves
  ripples. The strip of bars in 0.2.0 looked like another app's.

## 0.2.0 (2026-12-22)

### Added
- A Settings window (Cmd-, or the gear in the panel and the Doctor window), with
  pages for healing, general, look and about. The Healing page shows the live route
  and why each device is in use, above the switches that decide it.
- Theme (System, Light, Dark) and text size (small, medium, large), at the foot of
  the Settings sidebar. The panel, the hover card and both windows follow.
- The header in Settings is live: a strip of sound as tall as the volume, which dances
  while an app plays or records. The bars under the pointer jump up.
- An About page: what the app costs, what changed in each version, links, where its
  files are, and a check for updates that runs only when pressed.
- A standard menu bar while the Doctor window is open: Cmd-Q quits, Cmd-W closes
  the window, Cmd-H hides, Cmd-M minimizes, and copy and paste work in text fields.
- `AGENTS.md`, the setup guide for working on the repo.
- Settings > "Show in Dock and app switcher", which takes effect at once.

### Changed
- The Doctor window's Settings tab is now that window. Every switch moved with it.
- The menu panel and the hover card use the system's translucent backdrop, like
  other macOS menus.

### Fixed
- The hover card on the menu bar icon opens. It never had, in any version.
- Clicking the icon while the panel is open closes it, and no longer opens it again at once.

## 0.1.0

### Added
- The menu bar app: keeps sound on the devices you rank, in your order, keeps
  Bluetooth headsets in stereo, and explains every switch.
- A live Levels card in the menu panel.

### Fixed
- A crash when the Levels meters received audio.
