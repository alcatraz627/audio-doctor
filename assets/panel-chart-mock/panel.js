// Draws the click panel around one chart variant. The state is the owner's
// real call this morning: Big Bose in call mode, Meet in Chrome recording.
// ?theme=dark|light picks the theme (default follows the system).
(function () {
  const q = new URLSearchParams(location.search).get("theme");
  const dark = q ? q === "dark" : matchMedia("(prefers-color-scheme: dark)").matches;
  document.documentElement.dataset.theme = dark ? "dark" : "light";
})();

function renderPanel({ chart = "", chartFirst = false, tag = "" }) {
  const route = `
    <div class="card tight" style="display:flex;align-items:center;justify-content:space-between;padding:10px 10px">
      <div style="border:1.5px solid var(--red);border-radius:8px;padding:6px 8px;font-size:10px;color:var(--red)"><b>mono</b><br>16 kHz</div>
      <div style="display:flex;flex-direction:column;gap:5px;font-size:10px">
        <div class="chip">Factorio: Space Age</div><div class="chip">Google Chrome</div></div>
      <div style="border:1.5px solid var(--red);border-radius:8px;padding:6px 8px;font-size:10px;color:var(--red)"><b>mono</b><br>16 kHz</div>
    </div>`;
  const devices = `
    <div class="card">
      <div class="row"><div class="glyph">🎧</div><div style="flex:1">
        <div><span class="label">Output</span><span class="pill">CALL MODE · mono · 16 kHz</span></div>
        <div class="devname">Big Bose</div><div class="why">Automatic: top of your list.</div></div></div>
      <div class="divider"></div>
      <div class="row"><div class="glyph">🎧</div><div style="flex:1">
        <div><span class="label">Input</span><span class="pill">CALL MODE · mono · 16 kHz</span></div>
        <div class="devname">Big Bose</div><div class="why">Pinned by you. Back to automatic when it disconnects.</div></div></div>
    </div>`;
  const finding = `
    <div class="card"><div class="finding"><b>Big Bose is in call mode (mono · 16 kHz)</b>
      <p>Bluetooth headsets drop to low-quality mono in both directions while their mic is open. Google Chrome is recording from it.</p>
      <span class="btn">Use another mic</span></div></div>`;
  const chartCard = chart ? `<div class="card">${chart}</div>` : "";
  document.body.innerHTML = `
    <div class="panel">
      <div class="hdr"><div class="icon"></div><div><div class="title">Audio Doctor</div>
        <div class="health"><span class="dot"></span>1 issue</div></div>
        <div class="toggle"><div class="sw"></div>Auto-heal</div></div>
      ${chartFirst ? chartCard + route : route + chartCard}
      ${devices}${finding}
      <div class="foot"><span class="chip">🩺 Doctor</span><span style="margin-left:auto">🔈 ⦿ 🎹 ✋ ⏻</span></div>
    </div>
    <div class="tag">${tag}<p><span class="ghost" id="theme">Switch dark / light</span></p></div>`;
  document.getElementById("theme").onclick = () => {
    const r = document.documentElement;
    r.dataset.theme = r.dataset.theme === "dark" ? "light" : "dark";
  };
}

// Ten minutes of history, one sample per 10 s: Factorio in stereo, then the
// Meet call from minute 6 on pulls the Bose into call mode.
const HISTORY = Array.from({ length: 60 }, (_, i) => ({
  t: i, call: i >= 36, factorio: i < 40 || i > 52, meet: i >= 35, granola: i >= 37,
}));
