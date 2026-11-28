/* BRV32P site: every figure below is drawn from window.BRV, which site/build.py
   builds from the repo's docs and from real pipeline traces (scripts/pipeview.py).
   Frames are pure functions of the model state and the time t; nothing is keyframed. */
(function () {
  "use strict";
  var B = window.BRV, NS = "http://www.w3.org/2000/svg";
  var RM = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var $ = function (s, r) { return (r || document).querySelector(s); };

  function h(tag, attrs, kids) {
    var e = document.createElement(tag);
    for (var k in (attrs || {})) { if (k === "html") e.innerHTML = attrs[k]; else if (k === "text") e.textContent = attrs[k]; else e.setAttribute(k, attrs[k]); }
    (kids || []).forEach(function (c) { e.appendChild(c); });
    return e;
  }
  function s(tag, attrs, parent) {
    var e = document.createElementNS(NS, tag);
    for (var k in (attrs || {})) { if (k === "text") e.textContent = attrs[k]; else e.setAttribute(k, attrs[k]); }
    if (parent) parent.appendChild(e);
    return e;
  }
  function esc(x) { return String(x).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
  function onVisible(node, fn, margin) {
    if (!("IntersectionObserver" in window)) { fn(); return; }
    var io = new IntersectionObserver(function (es) { if (es[0].isIntersecting) { io.disconnect(); fn(); } }, { rootMargin: margin || "400px" });
    io.observe(node);
  }
  function onResize(node, fn) {
    var w = node.clientWidth, t = 0;
    if ("ResizeObserver" in window) new ResizeObserver(function () { if (node.clientWidth !== w) { w = node.clientWidth; clearTimeout(t); t = setTimeout(fn, 120); } }).observe(node);
  }

  /* ---------- theme ---------- */
  var themeBtn = $("#theme");
  function applyTheme(t) { if (t) document.documentElement.setAttribute("data-theme", t); }
  try { applyTheme(localStorage.getItem("theme")); } catch (e) { /* storage blocked */ }
  if (themeBtn) themeBtn.addEventListener("click", function () {
    var dark = document.documentElement.getAttribute("data-theme") === "dark" ||
      (!document.documentElement.getAttribute("data-theme") && window.matchMedia("(prefers-color-scheme: dark)").matches);
    var t = dark ? "light" : "dark"; applyTheme(t);
    try { localStorage.setItem("theme", t); } catch (e) { /* ignore */ }
  });

  /* ---------- the shared player: play/pause, step, scrub, speed, reset, keys, live caption ---------- */
  function Player(host, o) {
    var self = this, t = 0, playing = false, last = 0, speed = 1, visible = true, raf = 0, shown = -1;
    var cap = h("div", { "class": "cap", "aria-live": "polite", "aria-atomic": "true" });
    var bPlay = h("button", { type: "button", "aria-label": "Play", text: "Play" });
    var bBack = h("button", { type: "button", "aria-label": "Step back", text: "◀" });
    var bFwd = h("button", { type: "button", "aria-label": "Step forward", text: "▶" });
    var bRst = h("button", { type: "button", "aria-label": "Reset", text: "Reset" });
    var rng = h("input", { type: "range", min: 0, max: o.max, step: 1, value: 0, "aria-label": (o.label || "Position") });
    var spd = h("select", { "aria-label": "Speed" });
    [0.25, 0.5, 1, 2, 4].forEach(function (v) { spd.appendChild(h("option", { value: v, text: v + "×" })); });
    spd.value = "1";
    var pos = h("span", { "class": "pos", "aria-hidden": "true" });
    var ctl = h("div", { "class": "ctl", role: "group", "aria-label": (o.label || "Animation") + " controls" }, [bPlay, bBack, bFwd, bRst, rng, spd, pos]);
    host.appendChild(ctl); host.appendChild(cap);
    host.setAttribute("tabindex", "0");
    host.setAttribute("aria-label", (o.label || "Animation") + ". Space plays or pauses; arrow keys step; Home resets.");

    function snap(v) { return RM || !playing ? Math.round(v) : v; }
    function draw() {
      var v = Math.max(0, Math.min(o.max, t));
      o.render(RM ? Math.round(v) : v);
      var i = Math.round(v);
      rng.value = i; pos.textContent = (o.unit || "") + i + " / " + o.max;
      if (i !== shown) { shown = i; cap.innerHTML = o.caption(i); }
    }
    function tick(ts) {
      raf = 0;
      if (!playing) return;
      if (!last) last = ts;
      var dt = Math.min(0.1, (ts - last) / 1000); last = ts;
      if (visible) {
        t += dt * (o.rate || 1.5) * speed;
        if (t >= o.max) {
          if (o.onEnd) { t = 0; o.onEnd(); } else if (o.loop) { t = 0; } else { t = o.max; pause(); }
        }
        draw();
      }
      if (playing) raf = requestAnimationFrame(tick);
    }
    function play() { if (t >= o.max) t = 0; playing = true; last = 0; bPlay.textContent = "Pause"; bPlay.setAttribute("aria-label", "Pause"); bPlay.setAttribute("aria-pressed", "true"); if (!raf) raf = requestAnimationFrame(tick); }
    function pause() { playing = false; bPlay.textContent = "Play"; bPlay.setAttribute("aria-label", "Play"); bPlay.setAttribute("aria-pressed", "false"); t = snap(t); draw(); }
    function toggle() { playing ? pause() : play(); }
    function step(d) { if (playing) pause(); t = Math.max(0, Math.min(o.max, Math.round(t) + d)); draw(); }
    bPlay.addEventListener("click", toggle);
    bBack.addEventListener("click", function () { step(-1); });
    bFwd.addEventListener("click", function () { step(1); });
    bRst.addEventListener("click", function () { if (playing) pause(); t = 0; draw(); });
    rng.addEventListener("input", function () { if (playing) pause(); t = +rng.value; draw(); });
    spd.addEventListener("change", function () { speed = +spd.value; });
    host.addEventListener("keydown", function (e) {
      var tg = e.target.tagName; if (tg === "INPUT" || tg === "SELECT" || tg === "BUTTON" && e.key === " ") return;
      if (e.key === " ") { e.preventDefault(); toggle(); }
      else if (e.key === "ArrowRight") { e.preventDefault(); step(1); }
      else if (e.key === "ArrowLeft") { e.preventDefault(); step(-1); }
      else if (e.key === "Home") { e.preventDefault(); if (playing) pause(); t = 0; draw(); }
    });
    if ("IntersectionObserver" in window) new IntersectionObserver(function (es) { visible = es[0].isIntersecting; if (visible && playing) { last = 0; } }).observe(host);
    document.addEventListener("visibilitychange", function () { last = 0; });
    this.set = function (v) { t = v; draw(); };
    this.setMax = function (m) { o.max = m; rng.max = m; shown = -1; };
    this.reset = function () { if (playing) pause(); t = 0; shown = -1; draw(); };
    this.play = play; this.redraw = function () { shown = -1; draw(); };
    this.get = function () { return t; };
    draw();
    if (o.auto && !RM) play();
  }

  /* ---------- the pipeline viewer, driven by a pipeview.py JSON trace ---------- */
  var STAGES = ["IF", "ID", "EX", "MEM", "WB"];
  var EVT = {
    "icache-miss": ["I-cache miss", "#56B4E9", "Instruction fetch is waiting for a 16-byte line fill, so nothing new enters the pipeline."],
    "dcache-miss": ["D-cache miss", "#009E73", "MEM is held on a data-cache line fill; the whole pipeline freezes behind it."],
    "load-use": ["load-use", "#E69F00", "The instruction in ID needs a register the load in EX only has after MEM. ID holds for one cycle and a bubble goes into EX."],
    "mul-use": ["mul-use", "#D55E00", "The product is ready after MEM, not before: the dependent instruction waits one cycle."],
    "csr-use": ["csr-use", "#F0E442", "A CSR value is read in MEM and is not forwarded from there: the dependent instruction waits one cycle."],
    "muldiv": ["divide busy", "#CC79A7", "The divider holds EX for its 32 iterations."],
    "mispredict": ["mispredict", "#0072B2", "The branch in EX went the other way from its prediction. The two younger instructions, in ID and IF, are squashed and fetch restarts at the right address next cycle."],
    "trap": ["trap", "#D55E00", "An exception: the pipeline is flushed and fetch jumps to the trap vector."],
    "irq": ["interrupt", "#D55E00", "An interrupt is taken between instructions."],
    "mret": ["mret", "#56B4E9", "MRET flushes the pipeline and fetch resumes at mepc."],
    "fence.i": ["fence.i", "#56B4E9", "FENCE.I flushes the pipeline so patched code is fetched again."],
    "forward": ["forwarding", "#009E73", "EX takes an operand from a later stage's result, not from the register file."]
  };

  function PipeView(host, traces, opt) {
    opt = opt || {};
    var cur = 0, T, idx, player;
    var svgHost = h("div", { "class": "fig" });
    var pills = h("div", { "class": "pills", "aria-hidden": "true" });
    var gridHost = opt.grid ? h("div", { "class": "tw" }) : null;
    var ctlHost = h("div");
    if (opt.select) {
      var sel = h("select", { "aria-label": "Trace" });
      traces.forEach(function (tr, i) { sel.appendChild(h("option", { value: i, text: tr.title })); });
      sel.addEventListener("change", function () { load(+sel.value); });
      host.appendChild(h("div", { "class": "ctl" }, [sel, h("span", { "class": "src", id: "teach-" + opt.id, text: "" })]));
    }
    host.appendChild(svgHost); host.appendChild(ctlHost); host.appendChild(pills);
    if (gridHost) { host.appendChild(h("div", { "class": "legend", html: '<span><i style="background:var(--c-c)"></i>F D X M W: IF, ID, EX, MEM, WB</span><span><i style="background:repeating-linear-gradient(135deg,var(--hold) 0 3px,var(--bg) 3px 6px)"></i>lower case: held in that stage</span><span><i style="background:var(--c-warn)"></i>*: squashed</span>' })); host.appendChild(gridHost); }

    var W = 760, bw = 124, gap = 24, X0 = 12, BY = 70, BH = 88;
    var root = s("svg", { viewBox: "0 0 " + W + " 250", role: "img", "aria-label": "Five pipeline stages with the instruction in each" }, svgHost);
    var defs = s("defs", {}, root);
    var pat = s("pattern", { id: "hatch" + opt.id, width: 6, height: 6, patternUnits: "userSpaceOnUse", patternTransform: "rotate(45)" }, defs);
    s("rect", { width: 6, height: 6, fill: "none" }, pat); s("line", { x1: 0, y1: 0, x2: 0, y2: 6, stroke: "var(--mut)", "stroke-width": 2, opacity: 0.5 }, pat);
    var boxes = [], bubbleT = [], flushR = [];
    STAGES.forEach(function (n, i) {
      var x = X0 + i * (bw + gap);
      s("text", { x: x + bw / 2, y: BY - 12, "text-anchor": "middle", "class": "svgt mono", text: n, style: "font-weight:600" }, root);
      var r = s("rect", { x: x, y: BY, width: bw, height: BH, rx: 8, fill: "none", stroke: "var(--line)", "stroke-width": 1.5 }, root);
      boxes.push(r);
      if (i < 4) s("path", { d: "M" + (x + bw + 4) + " " + (BY + BH / 2) + "h" + (gap - 8) + "m-5 -4l5 4l-5 4", fill: "none", stroke: "var(--mut)", "stroke-width": 1.2 }, root);
      bubbleT.push(s("text", { x: x + bw / 2, y: BY + BH / 2 + 4, "text-anchor": "middle", "class": "svgm", text: "" }, root));
      flushR.push(s("rect", { x: x, y: BY, width: bw, height: BH, rx: 8, fill: "url(#hatch" + opt.id + ")", stroke: "var(--c-warn)", "stroke-width": 2, opacity: 0 }, root));
    });
    var arcs = s("g", {}, root);
    var chipLayer = s("g", {}, root);
    var legendT = s("text", { x: W / 2, y: 238, "text-anchor": "middle", "class": "svgm", text: "" }, root);
    function sx(i) { return X0 + i * (bw + gap); }

    function load(i) {
      cur = i; T = traces[i].data;
      var n0 = T.cycles[0].n, N = T.cycles.length;
      idx = {};
      T.insns.forEach(function (ins) { ins.at = {}; ins.stages.forEach(function (p) { ins.at[p[1]] = STAGES.indexOf(p[0]); }); ins.first = Math.min.apply(null, ins.stages.map(function (p) { return p[1]; })); ins.lastc = Math.max.apply(null, ins.stages.map(function (p) { return p[1]; })); idx[ins.id] = ins; });
      while (chipLayer.firstChild) chipLayer.removeChild(chipLayer.firstChild);
      T.insns.forEach(function (ins) {
        var g = s("g", { opacity: 0 }, chipLayer);
        var sq = ins.fate && ins.fate !== "retired";
        s("rect", { x: 0, y: 0, width: bw - 14, height: 56, rx: 6, fill: "var(--chip)", stroke: sq ? "var(--c-warn)" : "var(--chip-line)", "stroke-width": 1.5, "stroke-dasharray": sq ? "4 3" : "" }, g);
        var a = ins.asm || ins.raw || "?"; if (a.length > 15) a = a.slice(0, 14) + "…";
        s("text", { x: 8, y: 23, "class": "svgt mono", text: a }, g);
        s("text", { x: 8, y: 43, "class": "svgm mono", text: "@" + ins.pc.slice(-4) + (sq ? " squashed" : "") }, g);
        ins.g = g;
      });
      T.n0 = n0; T.N = N;
      if (opt.select) { var te = $("#teach-" + opt.id); if (te) te.textContent = traces[i].teach; }
      if (gridHost) buildGrid();
      if (player) { player.setMax(N - 1); player.reset(); }
    }

    function bubbleReason(i, st) {
      var ev = [];
      for (var k = Math.max(0, i - 2); k <= i; k++) ev = ev.concat(T.cycles[k].events.map(function (e) { return k + ":" + e; }));
      var has = function (e) { return ev.some(function (x) { return x.split(":")[1] === e; }); };
      if (st === 2 && (has("load-use") || has("mul-use") || has("csr-use"))) return has("load-use") ? "bubble: load-use" : has("mul-use") ? "bubble: mul-use" : "bubble: csr-use";
      if (st <= 2 && has("mispredict")) return "bubble: squashed";
      if (st <= 2 && has("icache-miss")) return "waiting: I-cache";
      if (has("dcache-miss")) return "held: D-cache";
      return "bubble";
    }
    function pos(ins, st, i, f) {
      var a = ins.at[T.cycles[i].n], b = ins.at[T.cycles[i].n + 1];
      var x, al = 1;
      if (b === undefined) {
        x = a;
        if (i + 1 < T.N) {
          var sq = ins.fate && ins.fate !== "retired";
          if (sq) al = 1 - f; else { x = a + f * 0.6; al = 1 - f; }
        }
      } else x = a + (b - a) * (f < .5 ? 2 * f * f : 1 - 2 * (1 - f) * (1 - f));
      return { x: x, al: al };
    }
    function render(t) {
      var i = Math.min(T.N - 1, Math.floor(t + 1e-6)), f = Math.max(0, t - i);
      if (i >= T.N - 1) f = 0;
      var c = T.cycles[i], occ = {}, ev = c.events;
      T.insns.forEach(function (ins) {
        var n = c.n, a = ins.at[n], g = ins.g;
        if (a === undefined) {
          if (n + 1 === ins.first && i + 1 < T.N && f > 0) { g.setAttribute("opacity", f); g.setAttribute("transform", "translate(" + (sx(0) + 7 - (1 - f) * 30) + "," + (BY + 16) + ")"); }
          else g.setAttribute("opacity", 0);
          return;
        }
        var p = pos(ins, a, i, f);
        g.setAttribute("opacity", p.al);
        g.setAttribute("transform", "translate(" + (sx(p.x) + 7) + "," + (BY + 16) + ")");
        occ[a] = ins;
      });
      STAGES.forEach(function (n, k) {
        bubbleT[k].textContent = occ[k] ? "" : bubbleReason(i, k);
        boxes[k].setAttribute("stroke", occ[k] ? "var(--mut)" : "var(--line)");
        boxes[k].setAttribute("fill", occ[k] ? "none" : "url(#hatch" + opt.id + ")");
        boxes[k].setAttribute("fill-opacity", occ[k] ? 0 : .5);
        flushR[k].setAttribute("opacity", (ev.indexOf("mispredict") >= 0 && k < 2) ? 0.8 : 0);
      });
      while (arcs.firstChild) arcs.removeChild(arcs.firstChild);
      if (c.fwd) ["rs1", "rs2"].forEach(function (r, j) {
        var q = c.fwd[r]; if (!q || !q[1]) return;
        var from = q[1] === "MEM" ? 3 : 4, x1 = sx(from) + bw / 2, x2 = sx(2) + bw / 2 + (j ? 14 : -14), y = BY + BH + 4, d = 36 + (from - 2) * 18;
        s("path", { d: "M" + x1 + " " + y + "C" + x1 + " " + (y + d) + " " + x2 + " " + (y + d) + " " + x2 + " " + y + "l-5 8m5 -8l5 8", fill: "none", stroke: "var(--c-ok)", "stroke-width": 2.2 }, arcs);
        s("text", { x: (x1 + x2) / 2, y: y + d * .75 + 14, "text-anchor": "middle", "class": "svgt mono", text: "x" + q[0] + " ← " + q[1] }, arcs);
      });
      legendT.textContent = "cycle " + c.n + (c.retire ? "  ·  one instruction retires" : "");
      pills.innerHTML = ev.map(function (e) { var m = EVT[e]; return m ? '<span class="pill"><i style="background:' + m[1] + '"></i>' + m[0] + "</span>" : ""; }).join("");
      if (gridHost) {
        var cols = gridHost.querySelectorAll(".cur"); for (var z = 0; z < cols.length; z++) cols[z].classList.remove("cur");
        var nodes = gridHost.querySelectorAll('[data-i="' + i + '"]'); for (z = 0; z < nodes.length; z++) nodes[z].classList.add("cur");
      }
    }
    function name(ins) { return ins ? "<code>" + esc(ins.asm || ins.raw) + "</code>" : "a bubble"; }
    function caption(i) {
      var c = T.cycles[i], at = {};
      STAGES.forEach(function (n, k) { at[n] = c.stages[n] != null ? idx[c.stages[n]] : null; });
      var out = ["<b>Cycle " + c.n + ".</b> "];
      var told = false;
      c.events.forEach(function (e) {
        if (e === "forward" || !EVT[e]) return;
        told = true;
        var who = e === "load-use" ? " ID holds " + name(at.ID) + "; the load is " + name(at.EX) + "." : e === "mispredict" ? " The branch is " + name(at.EX) + "." : "";
        out.push("<b>" + EVT[e][0] + ":</b> " + EVT[e][2] + who + " ");
      });
      if (c.fwd) ["rs1", "rs2"].forEach(function (r) { var q = c.fwd[r]; if (q && q[1]) { told = true; out.push("<b>Forwarding:</b> " + name(at.EX) + " takes x" + q[0] + " from " + q[1] + ", not the register file. "); } });
      if (!told) out.push("IF " + name(at.IF) + ", ID " + name(at.ID) + ", EX " + name(at.EX) + ", MEM " + name(at.MEM) + ", WB " + name(at.WB) + ".");
      return out.join("");
    }
    function buildGrid() {
      var N = T.N, n0 = T.n0, ins = T.insns.filter(function (x) { return x.stages.length; });
      var html = ['<table class="pg" role="table" aria-label="Pipeline diagram: one row per instruction, one column per cycle"><thead><tr><th></th>'];
      for (var k = 0; k < N; k++) html.push('<th data-i="' + k + '">' + ((n0 + k) % 100) + "</th>");
      html.push("</tr></thead><tbody>");
      ins.forEach(function (x) {
        html.push('<tr><td class="rowl">' + esc(x.asm || x.raw) + "</td>");
        for (var k = 0; k < N; k++) {
          var n = n0 + k, a = x.at[n], ch = "", cl = "";
          if (a !== undefined) { var held = x.at[n - 1] === a; ch = "FDXMW"[a]; cl = held ? ch.toLowerCase() : ch; if (held) ch = ch.toLowerCase(); }
          else if (x.fate && x.fate !== "retired" && n === x.lastc + 1) { ch = "*"; cl = "sq"; }
          html.push('<td data-i="' + k + '" class="' + cl + '">' + ch + "</td>");
        }
        html.push("</tr>");
      });
      html.push("</tbody></table>");
      gridHost.innerHTML = html.join("");
    }
    load(0);
    player = new Player(ctlHost, {
      max: T.N - 1, rate: opt.rate || 1.6, label: opt.label || "Pipeline", unit: "cycle ", render: render, caption: caption,
      auto: opt.auto, loop: !opt.chain, onEnd: opt.chain ? function () { var n = (cur + 1) % traces.length; if (opt.select) sel.value = n; load(n); } : null
    });
    host.pv = { load: load };
  }

  /* ---------- chart helpers ---------- */
  var CAUSE_COL = { "load-use": "#E69F00", "mul-use": "#D55E00", "mul/div busy": "#CC79A7", "mispredict": "#0072B2", "I-cache miss": "#56B4E9", "D-cache miss": "#009E73", "straddle": "#F0E442" };
  function fmt(v, d) { return v.toFixed(d == null ? 3 : d); }

  function CpiStack(host) {
    var C = B.cpi, nz = [];
    C.causes.forEach(function (c, j) { var tot = C.rows.reduce(function (a, r) { return a + r.stall[j]; }, 0); if (tot > 0) nz.push({ name: c, j: j, tot: tot }); });
    nz.sort(function (a, b) { return b.tot - a.tot; });
    var fig = h("div", { "class": "fig" }), legend = h("div", { "class": "legend" });
    nz.forEach(function (c) { legend.appendChild(h("span", { html: '<i style="background:' + (CAUSE_COL[c.name] || "#888") + '"></i>' + esc(c.name) })); });
    host.appendChild(legend); host.appendChild(fig);
    var ctl = h("div"); host.appendChild(ctl);
    var rows = C.rows, rh = 19, svgEl;
    function draw(t) {
      var W = Math.max(300, fig.clientWidth - 24), lab = W < 520 ? 118 : 190, pr = W < 520 ? 44 : 70, pw = W - lab - pr, xmax = 0.8;
      if (!svgEl) { svgEl = s("svg", { role: "img", "aria-label": "Stacked bars of stall cycles per instruction, one bar per benchmark" }); fig.appendChild(svgEl); }
      while (svgEl.firstChild) svgEl.removeChild(svgEl.firstChild);
      var H = rows.length * rh + 40; svgEl.setAttribute("viewBox", "0 0 " + W + " " + H); svgEl.setAttribute("height", H);
      [0, .2, .4, .6, .8].forEach(function (v) {
        var x = lab + v / xmax * pw;
        s("line", { x1: x, x2: x, y1: 16, y2: H - 18, stroke: "var(--line)" }, svgEl);
        s("text", { x: x, y: H - 4, "text-anchor": "middle", "class": "svgm", text: v.toFixed(1) }, svgEl);
      });
      s("text", { x: lab, y: 10, "class": "svgm", text: "stall cycles per instruction (CPI = 1 + this)" }, svgEl);
      rows.forEach(function (r, i) {
        var y = 20 + i * rh;
        if (i && rows[i - 1].group !== r.group) s("line", { x1: 0, x2: W, y1: y - 1, y2: y - 1, stroke: "var(--mut)", "stroke-dasharray": "2 3" }, svgEl);
        var nm = r.name.replace("ML-KEM-512 ", "KEM "); if (W < 520 && nm.length > 17) nm = nm.slice(0, 16) + "…";
        s("text", { x: lab - 6, y: y + 12, "text-anchor": "end", "class": "svgt", text: nm }, svgEl);
        var x = lab, tot = 0;
        nz.forEach(function (c, k) {
          var f = Math.max(0, Math.min(1, t - k)), w = r.stall[c.j] / xmax * pw * f;
          if (w > 0) { var rc = s("rect", { x: x, y: y + 2, width: Math.max(w, .5), height: rh - 5, fill: CAUSE_COL[c.name] || "#888", stroke: "var(--bg)", "stroke-width": .6 }, svgEl); s("title", { text: r.name + ": " + c.name + " " + fmt(r.stall[c.j]) + " per instruction" }, rc); }
          x += w; tot += r.stall[c.j] * f;
        });
        if (t >= nz.length) s("text", { x: x + 5, y: y + 12, "class": "svgm", text: "CPI " + fmt(r.cpi) }, svgEl);
      });
    }
    var pl = new Player(ctl, {
      max: nz.length, rate: 0.7, unit: "cause ", label: "CPI stack", render: draw,
      caption: function (k) {
        if (k === 0) return "Press play or step. Each step adds one cause of lost cycles to every benchmark's bar. <b>CPI = 1 + the sum of the causes</b>, as in H&amp;P App. C.";
        var c = nz[k - 1], best = rows.slice().sort(function (a, b) { return b.stall[c.j] - a.stall[c.j]; })[0], n = rows.filter(function (r) { return r.stall[c.j] > 0; }).length;
        return "<b>Adding " + esc(c.name) + ".</b> Largest in <code>" + esc(best.name) + "</code>: " + fmt(best.stall[c.j]) + " cycles per instruction. Present in " + n + " of " + rows.length + " benchmarks.";
      }
    });
    onResize(fig, function () { pl.redraw(); });
    // table of the same numbers
    var d = host.parentNode.querySelector("[data-cpi-table]");
    if (d) {
      var t = ["<table><thead><tr><th>benchmark</th><th class=r>instrs</th><th class=r>cycles</th><th class=r>CPI</th>"];
      nz.forEach(function (c) { t.push("<th class=r>" + esc(c.name) + "</th>"); });
      t.push("</tr></thead><tbody>");
      rows.forEach(function (r) { t.push("<tr><td>" + esc(r.name) + "</td><td class=r>" + r.instrs.toLocaleString("en") + "</td><td class=r>" + r.cycles.toLocaleString("en") + "</td><td class=r>" + fmt(r.cpi) + "</td>" + nz.map(function (c) { return "<td class=r>" + (r.stall[c.j] ? fmt(r.stall[c.j]) : "-") + "</td>"; }).join("") + "</tr>"); });
      t.push("</tbody></table>"); d.innerHTML = t.join("");
    }
  }

  function FmaxChart(host) {
    var hist = B.fmax.map(function (r) { return { change: r.change, mhz: r.mhz, path: r.path, ip: false }; });
    B.inprogress.forEach(function (r) { hist.push({ change: r.change, mhz: r.mhz, path: r.path, ip: true, verdict: r.verdict, pr: r.pr }); });
    var fig = h("div", { "class": "fig" }); host.appendChild(fig); var ctl = h("div"); host.appendChild(ctl);
    var svgEl, N = hist.length;
    function draw(t) {
      var W = Math.max(300, fig.clientWidth - 24), H = 270, L = 40, R = 14, T0 = 14, Bm = 30, lo = 44, hi = 70;
      if (!svgEl) { svgEl = s("svg", { role: "img", "aria-label": "Fmax after each change, in MHz" }); fig.appendChild(svgEl); }
      while (svgEl.firstChild) svgEl.removeChild(svgEl.firstChild);
      svgEl.setAttribute("viewBox", "0 0 " + W + " " + H); svgEl.setAttribute("height", H);
      var X = function (i) { return L + (W - L - R) * i / (N - 1); }, Y = function (v) { return T0 + (H - T0 - Bm) * (1 - (v - lo) / (hi - lo)); };
      [45, 50, 55, 60, 65, 70].forEach(function (v) { s("line", { x1: L, x2: W - R, y1: Y(v), y2: Y(v), stroke: "var(--line)" }, svgEl); s("text", { x: L - 6, y: Y(v) + 4, "text-anchor": "end", "class": "svgm", text: v }, svgEl); });
      s("text", { x: L, y: H - 6, "class": "svgm", text: "← earlier   (one point per change in the README's table)   later →" }, svgEl);
      var upto = Math.floor(t), f = t - upto, d = "";
      for (var i = 0; i < N; i++) {
        if (i > upto) break;
        var x = X(i), y = Y(hist[i].mhz), xp = i ? X(i - 1) : x;
        if (i === 0) d = "M" + x + " " + y; else if (i < upto || f >= 1) d += "H" + x + "V" + y; else d += "H" + (xp + (x - xp) * f);
      }
      s("path", { d: d, fill: "none", stroke: "var(--acc)", "stroke-width": 2 }, svgEl);
      hist.forEach(function (r, i) {
        if (i > upto) return;
        var cur = i === upto;
        s("circle", { cx: X(i), cy: Y(r.mhz), r: cur ? 6 : 3.5, fill: r.ip ? "var(--bg)" : "var(--acc)", stroke: r.verdict === "negative" ? "var(--c-warn)" : "var(--acc)", "stroke-width": 2 }, svgEl);
      });
      var c = hist[Math.min(upto, N - 1)];
      s("text", { x: Math.min(W - R, Math.max(L + 30, X(Math.min(upto, N - 1)))), y: Y(c.mhz) - 12, "text-anchor": "middle", "class": "svgt mono", text: c.mhz.toFixed(1) }, svgEl);
    }
    var pl = new Player(ctl, {
      max: N - 1, rate: 0.9, unit: "step ", label: "Fmax history", render: draw,
      caption: function (i) {
        var r = hist[i];
        return "<b>" + esc(r.change) + "</b>" + (r.ip ? ' <span class="badge' + (r.verdict === "negative" ? " neg" : "") + '">in progress, PR #' + r.pr + "</span>" : "") + "<br><b>" + r.mhz.toFixed(1) + " MHz.</b> Critical path after it: " + esc(r.path.replace(/\s+/g, " "));
      }
    });
    onResize(fig, function () { pl.redraw(); });
    pl.set(0);
  }

  function BpChart(host) {
    var o = B.bp.overall, mx = Math.max.apply(null, o.map(function (r) { return r.mis / r.branches; }));
    var fig = h("div", { "class": "fig" }); host.appendChild(fig);
    function draw() {
      fig.innerHTML = "";
      var W = Math.max(300, fig.clientWidth - 24), lab = W < 520 ? 130 : 210, pr = 60, rh = 30, H = o.length * rh + 24;
      var sv = s("svg", { viewBox: "0 0 " + W + " " + H, height: H, role: "img", "aria-label": "Share of conditional branches mispredicted, by predictor" }); fig.appendChild(sv);
      s("text", { x: lab, y: 10, "class": "svgm", text: "conditional branches mispredicted, 22 kernels + ML-KEM-512 (6 runs)" }, sv);
      o.forEach(function (r, i) {
        var y = 20 + i * rh, w = (r.mis / r.branches) / mx * (W - lab - pr);
        s("text", { x: lab - 8, y: y + 17, "text-anchor": "end", "class": "svgt", text: r.name.replace(", 256 entries", "").replace(" (default)", " (default)") }, sv);
        s("rect", { x: lab, y: y + 3, width: w, height: rh - 8, fill: i === 2 ? "var(--acc)" : "var(--mut)", opacity: i === 2 ? 1 : .65 }, sv);
        s("text", { x: lab + w + 6, y: y + 17, "class": "svgt mono", text: (100 * r.mis / r.branches).toFixed(1) + "%" }, sv);
      });
    }
    draw(); onResize(fig, draw);
    var d = host.parentNode.querySelector("[data-bp-table]");
    if (d) {
      var k = B.bp.kinds, t = ["<table><thead><tr><th>benchmark</th><th class=r>branches /1000 instr</th>" + k.map(function (x) { return "<th class=r>" + esc(x) + "<br>mispred. per 1000 / CPI</th>"; }).join("") + "</tr></thead><tbody>"];
      B.bp.per.forEach(function (r) { t.push("<tr><td>" + esc(r.name) + "</td><td class=r>" + r.bpk + "</td>" + r.cells.map(function (c) { return "<td class=r>" + c[0] + " / " + c[1].toFixed(3) + "</td>"; }).join("") + "</tr>"); });
      d.innerHTML = t.join("") + "</tbody></table>";
    }
  }

  function CacheChart(host) {
    var C = B.cache, sel = h("select", { "aria-label": "Cache and program" });
    C.forEach(function (c, i) { sel.appendChild(h("option", { value: i, text: c.title })); });
    var def = 0; C.forEach(function (c, i) { if (/ML-KEM-512, reference arithmetic: instruction/.test(c.title)) def = i; }); sel.value = def;
    host.appendChild(h("div", { "class": "ctl" }, [sel]));
    var fig = h("div", { "class": "fig" }), fig2 = h("div", { "class": "fig" }); host.appendChild(fig); host.appendChild(fig2);
    var COL = ["#56B4E9", "#0072B2", "#E69F00", "#CC79A7"], WN = ["1-way", "2-way", "4-way", "2-way, 32 B lines"];
    function draw() {
      var c = C[+sel.value]; fig.innerHTML = ""; fig2.innerHTML = "";
      var sizes = c.sizes, W = Math.max(300, fig.clientWidth - 24), H = 250, L = 44, Bm = 44, R = 8, T0 = 16;
      var all = []; sizes.forEach(function (z) { (c.ways[z] || []).forEach(function (v) { all.push(Math.max(v, .05)); }); });
      var lo = Math.log10(Math.min.apply(null, all)) - .1, hi = Math.log10(Math.max.apply(null, all)) + .1;
      var Y = function (v) { return T0 + (H - T0 - Bm) * (1 - (Math.log10(Math.max(v, .05)) - lo) / (hi - lo)); };
      var sv = s("svg", { viewBox: "0 0 " + W + " " + H, height: H, role: "img", "aria-label": "Misses per 1000 instructions by cache size and associativity, log scale" }, fig);
      for (var e = Math.ceil(lo); e <= Math.floor(hi); e++) { var v = Math.pow(10, e); s("line", { x1: L, x2: W - R, y1: Y(v), y2: Y(v), stroke: "var(--line)" }, sv); s("text", { x: L - 6, y: Y(v) + 4, "text-anchor": "end", "class": "svgm", text: v }, sv); }
      s("text", { x: L, y: 10, "class": "svgm", text: "misses per 1,000 instructions (log scale)" }, sv);
      var gw = (W - L - R) / sizes.length, bw2 = Math.min(22, (gw - 10) / 4);
      sizes.forEach(function (z, i) {
        var gx = L + i * gw + (gw - bw2 * 4) / 2;
        s("text", { x: L + i * gw + gw / 2, y: H - Bm + 16, "text-anchor": "middle", "class": "svgt", text: z }, sv);
        (c.ways[z] || []).forEach(function (val, k) {
          var y = Y(val), r = s("rect", { x: gx + k * bw2, y: y, width: bw2 - 2, height: Math.max(1, H - Bm - y), fill: COL[k] }, sv);
          s("title", { text: z + ", " + WN[k] + ": " + val + " per 1,000 instructions" }, r);
          if (k < 3 && bw2 > 14) s("text", { x: gx + k * bw2 + (bw2 - 2) / 2, y: y - 3, "text-anchor": "middle", "class": "svgm", style: "font-size:9px", text: val < 10 ? val : Math.round(val) }, sv);
        });
      });
      var lg = ""; WN.forEach(function (n, k) { lg += '<span><i style="background:' + COL[k] + '"></i>' + n + "</span>"; });
      fig.appendChild(h("div", { "class": "legend", html: lg }));
      // 3 Cs, 2-way, 16-byte lines
      var H2 = 200, sv2 = s("svg", { viewBox: "0 0 " + W + " " + H2, height: H2, role: "img", "aria-label": "Misses split into compulsory, capacity and conflict, by size" }, fig2);
      s("text", { x: L, y: 10, "class": "svgm", text: "this cache, 2 ways, 16-byte lines: share of misses by class (the 3 Cs)" }, sv2);
      var K = [["compulsory", "comp", "#009E73"], ["capacity", "cap", "#E69F00"], ["conflict", "conf", "#CC79A7"]];
      sizes.forEach(function (z, i) {
        var tot = c.comp[i] + c.cap[i] + c.conf[i], y = H2 - 34, x = L + i * gw + (gw - 34) / 2;
        K.forEach(function (kk) { var hh = (H2 - 34 - 20) * c[kk[1]][i] / tot; y -= hh; var r = s("rect", { x: x, y: y, width: 34, height: hh, fill: kk[2], stroke: "var(--bg)" }, sv2); s("title", { text: z + " " + kk[0] + ": " + c[kk[1]][i].toLocaleString("en") + " of " + tot.toLocaleString("en") }, r); });
        s("text", { x: x + 17, y: H2 - 18, "text-anchor": "middle", "class": "svgt", text: z }, sv2);
      });
      var lg2 = ""; K.forEach(function (kk) { lg2 += '<span><i style="background:' + kk[2] + '"></i>' + kk[0] + "</span>"; });
      fig2.appendChild(h("div", { "class": "legend", html: lg2 }));
    }
    sel.addEventListener("change", draw); draw(); onResize(fig, draw);
  }

  /* ---------- boot ---------- */
  var hero = $("#hero-pipe");
  if (hero) new PipeView(hero, B.traces, { id: "hero", auto: true, chain: true, rate: 1.2, label: "Pipeline, from a real trace" });
  var v = $("#viewer");
  if (v) onVisible(v, function () { new PipeView(v, B.traces, { id: "view", select: true, grid: true, label: "Pipeline viewer" }); });
  var cp = $("#cpi-fig"); if (cp) onVisible(cp, function () { new CpiStack(cp); });
  var fm = $("#fmax-fig"); if (fm) onVisible(fm, function () { new FmaxChart(fm); });
  var bp = $("#bp-fig"); if (bp) onVisible(bp, function () { new BpChart(bp); });
  var ca = $("#cache-fig"); if (ca) onVisible(ca, function () { new CacheChart(ca); });
  window.BRV_READY = true;
})();
