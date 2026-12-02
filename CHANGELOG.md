# Changelog

Newest first. The version is `CFBundleShortVersionString` in `Resources/Info.plist`.

## Unreleased

### Added
- A standard menu bar while the Doctor window is open: Cmd-Q quits, Cmd-W closes
  the window, Cmd-H hides, Cmd-M minimizes, and copy and paste work in text fields.
- `AGENTS.md`, the setup guide for working on the repo.
- Settings > "Show in Dock and app switcher", which takes effect at once.

### Changed
- The menu panel and the hover card use the system's translucent backdrop, like
  other macOS menus.

## 0.1.0

### Added
- The menu bar app: keeps sound on the devices you rank, in your order, keeps
  Bluetooth headsets in stereo, and explains every switch.
- A live Levels card in the menu panel.

### Fixed
- A crash when the Levels meters received audio.
