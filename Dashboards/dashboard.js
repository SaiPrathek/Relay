// Shared scenario engine for the simulated dashboards.
//
// Each page defines variants (matched sequences for study conditions), six key steps
// that happen at fixed intervals, and background noise that keeps the page busy the
// way real dashboards are. Every page uses the same noise rate and a seeded random
// generator, so a variant looks the same for every participant.
//
// Each key step returns what changed ({field, value, importance}). The engine sends
// it to Relay's study log (http://127.0.0.1:47518/event, loopback only) as ground
// truth, and keeps a copy that "Download events" saves if Relay was not reachable.
//
// Parameters: ?variant=A|B|C&step=20&autostart=1&p=P04&tag=run7
const Scenario = (() => {
  const params = new URLSearchParams(location.search);
  const $ = (sel) => document.querySelector(sel);
  const pad = (n) => String(n).padStart(2, "0");
  const now = () => {
    const d = new Date();
    return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  };
  const page = (location.pathname.split("/").pop() || "page").replace(/\.html$/, "");
  const NOISE_EVERY = 5; // seconds, the same on every page

  // Seeded generator (mulberry32), keyed on page, variant and participant.
  let seed = 1;
  function reseed(variant) {
    const key = `${page}|${variant}|${params.get("p") || ""}`;
    seed = [...key].reduce((h, c) => Math.imul(h ^ c.charCodeAt(0), 2654435761) >>> 0, 2166136261);
  }
  function random() {
    seed = (seed + 0x6d2b79f5) >>> 0;
    let t = seed;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  }

  // Ground truth for the study log.
  const events = [];
  function report(kind, data) {
    const event = { kind, page, t: new Date().toISOString(), ...data };
    events.push(event);
    fetch("http://127.0.0.1:47518/event", {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(event),
    }).then(() => { event.sent = true; }).catch(() => { event.sent = false; });
  }
  function download() {
    const blob = new Blob([JSON.stringify(events, null, 2)], { type: "application/json" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `scenario-${page}-${new Date().toISOString().replace(/[:.]/g, "-")}.json`;
    a.click();
  }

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

  // ?tag=run7 adds the tag to the window title, so a test or study session can pick
  // exactly this window (e.g. `open -a Relay --args --watch run7`). Pages set their
  // title through `title()`, which keeps the tag.
  function title(text) {
    document.title = params.get("tag") ? `${text} · ${params.get("tag")}` : text;
  }
  title(document.title);

  function start({ variants, setup, steps, noise }) {
    let variant = params.get("variant") || "A";
    let stepSeconds = Number(params.get("step")) || 20;
    let timers = [];
    let index = 0;

    // The strip's wording is deliberately neutral ("Ended", not "Finished") so Relay
    // does not report the strip itself as news.
    const bar = document.createElement("div");
    bar.className = "scenario";
    bar.innerHTML = `
      <span>Scenario</span>
      <select id="sc-variant">${Object.keys(variants).map((v) => `<option>${v}</option>`).join("")}</select>
      <label>every <input id="sc-step" type="number" min="3" max="120"> s</label>
      <button id="sc-start">Start</button>
      <button id="sc-reset">Reset</button>
      <button id="sc-download" title="Save the key events, in case Relay was not running">Download events</button>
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
      reseed(variant);
      setup(variants[variant]);
      state(`Ready · variant ${variant} · ${steps.length} key events, one every ${stepSeconds}s`);
    }

    function run() {
      reset();
      const v = variants[variant];
      report("scenario-start", { variant, step: stepSeconds, events: steps.length, participant: params.get("p") || "" });
      state(`Running · variant ${variant}`);
      timers.push(setInterval(() => noise(v), NOISE_EVERY * 1000));
      const next = () => {
        if (index >= steps.length) {
          report("scenario-end", { variant });
          state(`Ended · variant ${variant}`);
          return;
        }
        const what = steps[index](v) || {};
        index += 1;
        report("scenario-event", { variant, index, ...what });
        // The strip does not change with each key event: a change there would give
        // the key event away (and Relay would report the strip).
        timers.push(setTimeout(next, stepSeconds * 1000));
      };
      timers.push(setTimeout(next, stepSeconds * 1000));
    }

    $("#sc-variant").onchange = (e) => { variant = e.target.value; reset(); };
    $("#sc-step").onchange = (e) => { stepSeconds = Math.max(3, Number(e.target.value) || 20); reset(); };
    $("#sc-start").onclick = run;
    $("#sc-reset").onclick = reset;
    $("#sc-download").onclick = download;
    reset();
    // ?jump=N applies the first N key events at once, e.g. to show a later state.
    const jump = Math.min(Number(params.get("jump")) || 0, steps.length);
    for (let i = 0; i < jump; i++) steps[i](variants[variant]);
    if (jump) { index = jump; state(`Showing key event ${jump}/${steps.length} · variant ${variant}`); }
    else if (params.get("autostart") === "1") run();
    return { clock };
  }

  return { start, $, flash, feed, now, random, title };
})();
