# Click-panel chart: decisions

## 2026-10-15: which chart goes in the click panel

Ruling: **B, live level meters** (owner answer `D1b` on the decision page
`audio-doctor-panel-chart`; recommended was A, the quality timeline).

What B is, as mocked in `v2-live-meters.html`:

- Output left and right as segmented bars with a peak-hold tick.
- The mic as a segmented bar with a noise-floor marker.
- A 30-second mic level graph with the room-noise line.
- Placed at the top of the panel, above the route graph.

Amended the same day (owner, verbatim): "B with some C sprinked in, the bars
and summary; the node graph right now is actually fine keep it, this is just
an addition if possible". The build target is `v6-meters-plus-spectrum.html`:
B's meters and mic graph plus C's spectrum bars and summary line, as one new
card under the route graph. The route graph and everything else in the panel
stay as they are.

Constraints that came with it:

- The output meter needs a macOS audio tap, which asks for the
  "System Audio Recording" permission once.
- The mic meter must never open a mic by itself. It reads levels only while
  another app already has that mic running; otherwise a Bluetooth headset mic
  would drop the headset into call mode just to be measured.
