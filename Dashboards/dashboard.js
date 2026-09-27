// Shared scenario engine for the simulated dashboards.
//
// Each page defines variants (matched sequences for study conditions), a list of
// key steps that happen at fixed intervals, and background noise that keeps the
// page busy the way real dashboards are. Parameters: ?variant=A|B|C&step=20&autostart=1
const Scenario = (() => {
  const params = new URLSearchParams(location.search);
  const $ = (sel) => document.querySelector(sel);
  const pad = (n) => String(n).padStart(2, "0");
  const now = () => {
    const d = new Date();
    return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  };
  function flash(el) {
    if (!el) return;
    el.classList.remove("flash");
    void el.offsetWidth;
    el.classList.add("flash");
  }
  function feed(selector, text) {
    const box = $(selector);
    if (!box) return;
    const row = document.createElement("div");
    row.innerHTML = `<time>${now()}</time>${text}`;
    box.prepend(row);
    while (box.children.length > 14) box.lastChild.remove();
  }

  // ?tag=run7 adds the tag to the window title, so a test or study session can
  // pick exactly this window (e.g. `open -a Relay --args --watch run7`).
  if (params.get("tag")) document.title += ` · ${params.get("tag")}`;

  function start({ variants, setup, steps, noise, noiseEvery = 4 }) {
    let variant = params.get("variant") || "A";
    let stepSeconds = Number(params.get("step")) || 20;
    let timers = [];
    let index = 0;

    const bar = document.createElement("div");
    bar.className = "scenario";
    bar.innerHTML = `
      <span>Scenario</span>
      <select id="sc-variant">${Object.keys(variants).map((v) => `<option>${v}</option>`).join("")}</select>
      <label>every <input id="sc-step" type="number" min="3" max="120"> s</label>
      <button id="sc-start">Start</button>
      <button id="sc-reset">Reset</button>
      <span class="state" id="sc-state">Ready</span>`;
    document.body.append(bar);
    $("#sc-variant").value = variant;
    $("#sc-step").value = stepSeconds;

    const clock = setInterval(() => document.querySelectorAll(".clock").forEach((c) => (c.textContent = now())), 1000);
    const state = (t) => ($("#sc-state").textContent = t);

    function reset() {
      timers.forEach(clearInterval);
      timers.forEach(clearTimeout);
      timers = [];
      index = 0;
      setup(variants[variant]);
      state(`Ready · variant ${variant} · ${steps.length} key events, one every ${stepSeconds}s`);
    }

    function run() {
      reset();
      const v = variants[variant];
      state(`Running · variant ${variant} · started ${now()}`);
      timers.push(setInterval(() => noise(v), noiseEvery * 1000));
      const next = () => {
        if (index >= steps.length) {
          state(`Finished · variant ${variant} · ${now()}`);
          return;
        }
        steps[index](v);
        index += 1;
        state(`Running · variant ${variant} · key event ${index}/${steps.length} at ${now()}`);
        timers.push(setTimeout(next, stepSeconds * 1000));
      };
      timers.push(setTimeout(next, stepSeconds * 1000));
    }

    $("#sc-variant").onchange = (e) => { variant = e.target.value; reset(); };
    $("#sc-step").onchange = (e) => { stepSeconds = Math.max(3, Number(e.target.value) || 20); reset(); };
    $("#sc-start").onclick = run;
    $("#sc-reset").onclick = reset;
    reset();
    // ?jump=N applies the first N key events at once, e.g. to show a later state.
    const jump = Math.min(Number(params.get("jump")) || 0, steps.length);
    for (let i = 0; i < jump; i++) steps[i](variants[variant]);
    if (jump) { index = jump; state(`Showing key event ${jump}/${steps.length} · variant ${variant}`); }
    else if (params.get("autostart") === "1") run();
    return { clock };
  }

  return { start, $, flash, feed, now };
})();
