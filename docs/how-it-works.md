# How Audio Doctor works

Audio Doctor has one job: keep your Mac's sound on the devices you prefer, and tell you plainly when it can't. This page explains how it decides, what it will never do, and how to check it.

## The decision, step by step

```
 a device connects, disconnects, or changes      (or the 2-second poll)
                          │
                          ▼
        read every device and every app using audio      (off the main thread)
                          │
                          ▼
        did the default change? who changed it?
          · Audio Doctor did it          → nothing to do
          · it moved to a device that
            just connected, or the old
            one disappeared              → macOS did it: correct it
          · anything else                → you picked it: pin it
                          │
                          ▼
        for output, then input:
          pinned device connected?       → use it
          else first connected, unhidden device on your list
          else                           → leave it alone
                          │
          new device? wait 1.5 s for it to finish connecting
          corrected 4 times in 20 s?     → pause, report the fight, back off longer each time
```

Output is decided before input because the input choice depends on it. While a Bluetooth headset is the output, its own mic moves to the end of the input list. It is still used when no other mic on the list is connected, or when you pin it. Opening a headset mic drops it into the hands-free profile ("call mode"): mono, 16 kHz, in both directions.

## Things it will never do

- **Pick a device that isn't on your list.** An unlisted device is only used if you choose it.
- **Pick a hidden device on its own.** Hiding is for monitors and webcams you never want as audio.
- **Change anything mid-call when it starts.** If something is recording at launch, it waits for the call to end.
- **Reconnect a headset while anything records.** A running mic counts even when no app can be named, because recorders hide behind Zoom or Teams virtual devices.
- **Reconnect a headset unless a Mac app caused the call mode.** Call mode with no Mac recorder may be a phone call on the same headset.
- **Keep fighting.** After repeated corrections it pauses and tells you what kept switching the device back.
- **Disconnect a device it can't identify for certain.** Bluetooth devices are matched by hardware address; a name alone counts only when exactly one paired device has it.

## What the colours mean

| Colour | Call mode |
|---|---|
| Amber | An app is recording from the headset's mic. It ends with the call. |
| Red | The headset is stuck: it is in call mode and nothing here records. |

When macOS won't say which apps use sound, a headset in call mode stays amber and the app says "App activity unavailable".

## Fixing a stuck call mode

Sometimes a headset stays in call mode after the last app lets go of the mic. When "Unstick call mode" is on, Audio Doctor reconnects the headset, but only if:

1. a Mac app was recording from it during this call mode,
2. nothing at all has been recording for 6 seconds,
3. macOS is reporting which apps use audio, and
4. it hasn't tried twice in the last hour.

After reconnecting it checks the result. If the headset comes back still in call mode twice, it stops trying for an hour and says so. If the headset doesn't come back, it says that too and offers a Reconnect button.

## What each surface is for

| Surface | Use it to |
|---|---|
| Hover over the menu-bar icon | See the route, the devices in use, who's using audio, and the last few minutes in one sentence |
| Click the icon | Act on a problem, see the route, switch devices, step up or down your list, change volume, run a quick test, watch the levels |
| Doctor window, Overview | Health, why each device is the one in use, the full routing graph, sound tests |
| Priority | Order your output and input lists |
| Devices | See each device's place on your list, why it is in use and how much its format carries. Hide or show it, one side at a time |
| Activity | A scrubbable 10-minute timeline over its events. Press a kind to see only that one; copy what is shown, all of it, or a full diagnosis |
| Settings | Behaviour switches and shortcuts to macOS audio settings |

The full log is also written to `~/Library/Logs/Audio Doctor/activity.log`.

## Checking it

```bash
./build.sh --test                 # policy self-test (routing rules, safety rules, diagnosis wording)
./build.sh --dev --observe        # a separate copy that watches and explains but never changes devices
.build/debug/audio-doctor --dump  # print devices, formats, UIDs and which apps use audio
```

The routing and safety rules live in `Sources/audio-doctor/Policy/` as plain functions with no hardware access, so the self-test can check each rule with invented devices.
