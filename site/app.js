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
  var pendingVisible = [];
  function onVisible(node, fn, margin) {
    if (!("IntersectionObserver" in window)) { fn(); return; }
    var rec = { fn: fn, io: null, done: false };
    function run() { if (rec.done) return; rec.done = true; rec.io.disconnect(); fn(); }
    rec.run = run;
    rec.io = new IntersectionObserver(function (es) { if (es[0].isIntersecting) run(); }, { rootMargin: margin || "400px" });
    rec.io.observe(node);
    pendingVisible.push(rec);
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

  var mbtn = $("#menu"), nv = $("#nav");
  if (mbtn && nv) {
    mbtn.addEventListener("click", function () { var o = nv.classList.toggle("open"); mbtn.setAttribute("aria-expanded", o); });
    nv.addEventListener("click", function (e) { if (e.target.tagName === "A") { nv.classList.remove("open"); mbtn.setAttribute("aria-expanded", "false"); } });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape") { nv.classList.remove("open"); mbtn.setAttribute("aria-expanded", "false"); } });
  }

  /* ---------- the shared player: play/pause, step, scrub, speed, reset, keys, live caption ---------- */
  var ICON = {
    play: "M7 4.5v15l12-7.5z", pause: "M6 4h4v16H6zM14 4h4v16h-4z",
    back: "M6 5h2v14H6zM20 5v14L9 12z", fwd: "M16 5h2v14h-2zM4 5v14l11-7z", rst: "M12 5a7 7 0 1 1-6.6 4.7M5 3v6.5h6.5"
  };
  function icon(n) {
    var sv = document.createElementNS(NS, "svg"); sv.setAttribute("viewBox", "0 0 24 24"); sv.setAttribute("width", "18"); sv.setAttribute("height", "18"); sv.setAttribute("aria-hidden", "true");
    var p = document.createElementNS(NS, "path"); p.setAttribute("d", ICON[n]);
    if (n === "rst") { p.setAttribute("fill", "none"); p.setAttribute("stroke", "currentColor"); p.setAttribute("stroke-width", "2"); p.setAttribute("stroke-linecap", "round"); p.setAttribute("stroke-linejoin", "round"); } else p.setAttribute("fill", "currentColor");
    sv.appendChild(p); return sv;
  }
  function setIcon(b, n) { while (b.firstChild) b.removeChild(b.firstChild); b.appendChild(icon(n)); }
  function Player(host, o) {
    var self = this, t = 0, playing = false, last = 0, speed = 1, visible = true, raf = 0, shown = -1;
    var cap = h("div", { "class": "cap", "aria-live": "polite", "aria-atomic": "true" });
    var bPlay = h("button", { type: "button", "aria-label": "Play", title: "Play / pause (Space)", "class": "ic" });
    var bBack = h("button", { type: "button", "aria-label": "Step back", title: "Step back (Left arrow)", "class": "ic" });
    var bFwd = h("button", { type: "button", "aria-label": "Step forward", title: "Step forward (Right arrow)", "class": "ic" });
    var bRst = h("button", { type: "button", "aria-label": "Reset", title: "Reset (Home)", "class": "ic" });
    setIcon(bPlay, "play"); setIcon(bBack, "back"); setIcon(bFwd, "fwd"); setIcon(bRst, "rst");
    var rng = h("input", { type: "range", min: 0, max: o.max, step: 1, value: 0, "aria-label": (o.label || "Position") });
    var spd = h("select", { "aria-label": "Speed" });
    [0.25, 0.5, 1, 2, 4].forEach(function (v) { spd.appendChild(h("option", { value: v, text: v + "×" })); });
    spd.value = "1";
    var pos = h("span", { "class": "pos", "aria-hidden": "true" });
    var tb = h("div", { "class": "tb" }, [bPlay, bBack, bFwd, bRst]);
    var ctl = h("div", { "class": "ctl", role: "group", "aria-label": (o.label || "Animation") + " controls" }, [tb, rng, spd, pos]);
    host.appendChild(ctl); host.appendChild(cap);
    host.setAttribute("tabindex", "0");
    host.setAttribute("aria-label", (o.label || "Animation") + ". Space plays or pauses; arrow keys step; Home resets.");

    function snap(v) { return RM || !playing ? Math.round(v) : v; }
    function draw() {
      var v = Math.max(0, Math.min(o.max, t));
      o.render(RM ? Math.round(v) : v);
      var i = Math.round(v);
      rng.value = i; pos.textContent = (o.unit || "") + i + " / " + o.max;
      if (i !== shown) { shown = i; cap.innerHTML = o.caption(i); if (o.onShow) o.onShow(i); }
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
    function play() { if (t >= o.max) t = 0; playing = true; last = 0; setIcon(bPlay, "pause"); bPlay.setAttribute("aria-label", "Pause"); bPlay.setAttribute("aria-pressed", "true"); if (!raf) raf = requestAnimationFrame(tick); }
    function pause() { playing = false; setIcon(bPlay, "play"); bPlay.setAttribute("aria-label", "Play"); bPlay.setAttribute("aria-pressed", "false"); t = snap(t); draw(); }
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
    this.get = function () { return t; }; this.isPlaying = function () { return playing; };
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
    "mispredict": ["mispredict", "#0072B2", "The branch in EX went the other way from its prediction. The two younger instructions, in ID and IF, are squashed, fetch restarts at the right address, and one more cycle passes before the cache's word is the target's: three bubbles in all."],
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
    var gridHost = opt.grid ? h("div", { "class": "tw", tabindex: "0", role: "region", "aria-label": "Pipeline diagram table for " + (opt.id || "trace") + ", scrolls sideways" }) : null;
    var ctlHost = h("div");
    if (opt.select) {
      var sel = h("select", { "aria-label": "Trace" });
      traces.forEach(function (tr, i) { sel.appendChild(h("option", { value: i, text: tr.title })); });
      sel.addEventListener("change", function () { load(+sel.value); });
      host.appendChild(h("div", { "class": "ctl" }, [sel, h("span", { "class": "src", id: "teach-" + opt.id, text: "" })]));
    }
    host.appendChild(svgHost); host.appendChild(ctlHost); host.appendChild(pills);
    if (gridHost) { host.appendChild(h("div", { "class": "legend", html: '<span><i style="background:var(--c-c)"></i>F D X M W: fetch (IF1+IF2), ID, EX, MEM, WB</span><span><i style="background:repeating-linear-gradient(135deg,var(--hold) 0 3px,var(--bg) 3px 6px)"></i>lower case: held in that stage</span><span><i style="background:var(--c-warn)"></i>*: squashed</span>' })); host.appendChild(gridHost); }

    var V = window.matchMedia("(max-width: 640px)").matches;   // phones: stages stacked, instructions fall downwards
    var W = V ? 360 : 760, bw = V ? 290 : 124, gap = V ? 16 : 24, X0 = 12, BY = V ? 12 : 70, BH = V ? 62 : 88, CW = V ? 190 : bw - 14, CH = V ? 46 : 56, VH = V ? BY + 5 * (BH + gap) + 24 : 250;
    function bxy(i) { return V ? [X0, BY + i * (BH + gap)] : [X0 + i * (bw + gap), BY]; }
    function cxy(p) { return V ? [X0 + 84, BY + p * (BH + gap) + (BH - CH) / 2] : [X0 + p * (bw + gap) + 7, BY + 16]; }
    var root = s("svg", { viewBox: "0 0 " + W + " " + VH, role: "img", "aria-label": "The pipeline: two fetch stages drawn as one box, then ID, EX, MEM and WB, with the instruction in each", "class": "pipesvg" }, svgHost);
    var defs = s("defs", {}, root);
    var pat = s("pattern", { id: "hatch" + opt.id, width: 6, height: 6, patternUnits: "userSpaceOnUse", patternTransform: "rotate(45)" }, defs);
    s("rect", { width: 6, height: 6, fill: "none" }, pat); s("line", { x1: 0, y1: 0, x2: 0, y2: 6, stroke: "var(--mut)", "stroke-width": 2, opacity: 0.5 }, pat);
    var boxes = [], bubbleT = [], flushR = [];
    STAGES.forEach(function (n, i) {
      var bp = bxy(i), x = bp[0], y = bp[1];
      if (V) s("text", { x: x + 14, y: y + BH / 2 + 6, "class": "svgt mono", text: i === 0 ? "IF1+IF2" : n, style: "font-weight:700;font-size:17px" }, root);
      else s("text", { x: x + bw / 2, y: y - 12, "text-anchor": "middle", "class": "svgt mono", text: i === 0 ? "IF1 + IF2" : n, style: "font-weight:700;font-size:15px" }, root);
      var r = s("rect", { x: x, y: y, width: bw, height: BH, rx: 8, fill: "none", stroke: "var(--line)", "stroke-width": 1.5 }, root);
      boxes.push(r);
      if (i < 4) s("path", { d: V ? "M" + (x + 40) + " " + (y + BH + 3) + "v" + (gap - 6) + "m-4 -5l4 5l4 -5" : "M" + (x + bw + 4) + " " + (y + BH / 2) + "h" + (gap - 8) + "m-5 -4l5 4l-5 4", fill: "none", stroke: "var(--mut)", "stroke-width": 1.2 }, root);
      bubbleT.push(s("text", { x: V ? x + 84 : x + bw / 2, y: y + BH / 2 + 4, "text-anchor": V ? "start" : "middle", "class": "svgm", text: "" }, root));
      flushR.push(s("rect", { x: x, y: y, width: bw, height: BH, rx: 8, fill: "url(#hatch" + opt.id + ")", stroke: "var(--c-warn)", "stroke-width": 2, opacity: 0 }, root));
    });
    var arcs = s("g", {}, root);
    var chipLayer = s("g", {}, root);
    var legendT = s("text", { x: W / 2, y: VH - 8, "text-anchor": "middle", "class": "svgm", text: "" }, root);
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
        s("rect", { x: 0, y: 0, width: CW, height: CH, rx: 6, fill: "var(--chip)", stroke: sq ? "var(--c-warn)" : "var(--chip-line)", "stroke-width": 1.5, "stroke-dasharray": sq ? "4 3" : "" }, g);
        var a = ins.asm || ins.raw || "?", lim = V ? 20 : 12; if (a.length > lim) a = a.slice(0, lim - 1) + "…";
        s("text", { x: 8, y: V ? 20 : 23, "class": "svgt mono", text: a, style: "font-size:" + (V ? 14 : 13) + "px;font-weight:600" }, g);
        s("text", { x: 8, y: V ? 38 : 43, "class": "svgm mono", text: "@" + ins.pc.slice(-4) + (sq ? " squashed" : "") }, g);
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
          if (n + 1 === ins.first && i + 1 < T.N && f > 0) { g.setAttribute("opacity", f); var c0 = cxy(0); g.setAttribute("transform", "translate(" + (V ? c0[0] : c0[0] - (1 - f) * 30) + "," + (V ? c0[1] - (1 - f) * 30 : c0[1]) + ")"); }
          else g.setAttribute("opacity", 0);
          return;
        }
        var p = pos(ins, a, i, f);
        g.setAttribute("opacity", p.al);
        var cp0 = cxy(p.x); g.setAttribute("transform", "translate(" + cp0[0] + "," + cp0[1] + ")");
        occ[a] = ins;
      });
      STAGES.forEach(function (n, k) {
        bubbleT[k].textContent = occ[k] ? "" : bubbleReason(i, k);
        boxes[k].setAttribute("stroke", occ[k] ? "var(--mut)" : "var(--line)");
        boxes[k].setAttribute("fill", occ[k] ? "none" : "url(#hatch" + opt.id + ")");
        boxes[k].setAttribute("fill-opacity", occ[k] ? 0 : .5);
        flushR[k].setAttribute("opacity", (ev.indexOf("mispredict") >= 0 && k < 2) ? 0.8 * (1 - f * 0.6) : 0);
      });
      while (arcs.firstChild) arcs.removeChild(arcs.firstChild);
      if (c.fwd) ["rs1", "rs2"].forEach(function (r, j) {
        var q = c.fwd[r]; if (!q || !q[1]) return;
        var from = q[1] === "MEM" ? 3 : 4, dr = Math.min(1, f * 2.2 + (playingNow() ? 0 : 1)), d;
        if (V) {
          var xr = X0 + bw - (j ? 26 : 12), ya = bxy(from)[1] + BH / 2, yb = bxy(2)[1] + BH / 2, bow = 40 + (from - 2) * 14 + j * 10;
          d = "M" + xr + " " + ya + "C" + (xr + bow) + " " + ya + " " + (xr + bow) + " " + yb + " " + xr + " " + yb + "l-8 -4m8 4l-3 9";
        } else {
          var x1 = sx(from) + bw / 2, x2 = sx(2) + bw / 2 + (j ? 14 : -14), y = BY + BH + 4; d = 36 + (from - 2) * 18;
          s("text", { x: (x1 + x2) / 2, y: y + d * .75 + 14, "text-anchor": "middle", "class": "svgt mono", text: "x" + q[0] + " ← " + q[1] }, arcs);
          d = "M" + x1 + " " + y + "C" + x1 + " " + (y + d) + " " + x2 + " " + (y + d) + " " + x2 + " " + y + "l-5 8m5 -8l5 8";
        }
        s("path", { d: d, fill: "none", stroke: "var(--c-ok)", "stroke-width": 2.6, "stroke-linecap": "round", pathLength: 1, "stroke-dasharray": 1, "stroke-dashoffset": 1 - dr }, arcs);
      });
      legendT.textContent = "cycle " + c.n + (c.retire ? "  ·  one instruction retires" : "");
      pills.innerHTML = ev.map(function (e) { var m = EVT[e]; return m ? '<span class="pill"><i style="background:' + m[1] + '"></i>' + m[0] + "</span>" : ""; }).join("");
      if (gridHost) {
        var cols = gridHost.querySelectorAll(".cur"); for (var z = 0; z < cols.length; z++) cols[z].classList.remove("cur");
        var nodes = gridHost.querySelectorAll('[data-i="' + i + '"]'); for (z = 0; z < nodes.length; z++) nodes[z].classList.add("cur");
      }
    }
    function playingNow() { return player && player.isPlaying && player.isPlaying(); }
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
      var html = ['<table class="pg" role="table" aria-label="Pipeline diagram: one row per instruction, one column per cycle"><thead><tr><th><span class="sr">instruction</span></th>'];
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
    var fig = h("div", { "class": "fig" }), legend = h("div", { "class": "legend sticky" });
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
          var f = Math.max(0, Math.min(1, t - k)), w = r.stall[c.j] / xmax * pw * f, act = Math.round(t) === k + 1;
          if (w > 0) { var rc = s("rect", { x: x, y: y + 2, width: Math.max(w, .5), height: rh - 5, fill: CAUSE_COL[c.name] || "#888", stroke: act ? "var(--fg)" : "var(--bg)", "stroke-width": act ? 1.6 : .6, opacity: Math.round(t) > 0 && !act && t < nz.length ? .55 : 1 }, svgEl); s("title", { text: r.name + ": " + c.name + " " + fmt(r.stall[c.j]) + " per instruction" }, rc); }
          x += w; tot += r.stall[c.j] * f;
        });
        if (t >= nz.length) s("text", { x: x + 5, y: y + 12, "class": "svgm", text: "CPI " + fmt(r.cpi) }, svgEl);
      });
    }
    var pl = new Player(ctl, {
      max: nz.length, rate: 0.7, unit: "cause ", label: "CPI stack", render: draw,
      onShow: function (k) { var sp = legend.children; for (var q = 0; q < sp.length; q++) sp[q].className = (k > 0 && q === k - 1) ? "on" : ""; },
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
    var hist = B.fmax.map(function (r) { return { change: r.change, mhz: r.mhz, path: r.path, ip: !!r.rejected, verdict: r.rejected ? "negative" : "", rejected: !!r.rejected }; });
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
        return "<b>" + esc(r.change) + "</b>" + (r.ip ? ' <span class="badge' + (r.verdict === "negative" ? " neg" : "") + '">' + (r.rejected ? "tried, not merged" : "in progress, PR #" + r.pr) + "</span>" : "") + "<br><b>" + r.mhz.toFixed(1) + " MHz.</b> Critical path after it: " + esc(r.path.replace(/\s+/g, " "));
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


  /* ---------- the predictor race: five BP_KIND predictors over one real branch stream ---------- */
  function BpRace(host) {
    var R = B.race, S = R.branches, N = S.length, NAMES = R.kinds, GH = 8, M = 256;
    var b1 = [], b2 = [], gc = [], ch = [], ghr = 0, k, i;
    for (i = 0; i < M; i++) { b1.push(0); b2.push(1); gc.push(1); ch.push(1); }
    var pred = [], cnt = [], mis = [[0, 0, 0, 0, 0]];
    for (k = 0; k < N; k++) {
      var pc = S[k][0], t = S[k][1], ix = (pc >> 1) & (M - 1), gi = ix ^ (ghr & ((1 << GH) - 1));
      var loc = b2[ix] >> 1, glb = gc[gi] >> 1, p = [0, b1[ix], loc, glb, (ch[ix] >> 1) ? glb : loc];
      pred.push(p); cnt.push([null, b1[ix], b2[ix], gc[gi], ch[ix]]);
      var m = mis[k].slice(); for (i = 0; i < 5; i++) if (p[i] !== t) m[i]++; mis.push(m);
      b1[ix] = t; b2[ix] = t ? Math.min(3, b2[ix] + 1) : Math.max(0, b2[ix] - 1); gc[gi] = t ? Math.min(3, gc[gi] + 1) : Math.max(0, gc[gi] - 1);
      if (loc !== glb) ch[ix] = glb === t ? Math.min(3, ch[ix] + 1) : Math.max(0, ch[ix] - 1);
      ghr = ((ghr << 1) | t) & ((1 << GH) - 1);
    }
    for (i = 0; i < 5; i++) if (mis[N][i] !== R.mis[i]) { console.error("predictor model disagrees with build.py for " + NAMES[i]); }
    var fig = h("div", { "class": "fig" }), ctl = h("div"); host.appendChild(fig); host.appendChild(ctl);
    var svgEl, COL = ["#999999", "#E69F00", "#0072B2", "#009E73", "#CC79A7"], WIN = 48;
    function draw(tt) {
      var n = Math.min(N, Math.round(tt)), W = Math.max(300, fig.clientWidth - 24), lab = W < 520 ? 96 : 140, rh = 50, H = 5 * rh + 34;
      if (!svgEl) { svgEl = s("svg", { role: "img", "aria-label": "Mispredict tally of five predictors on the same branch stream" }); fig.appendChild(svgEl); }
      while (svgEl.firstChild) svgEl.removeChild(svgEl.firstChild);
      svgEl.setAttribute("viewBox", "0 0 " + W + " " + H); svgEl.setAttribute("height", H);
      s("text", { x: 0, y: 12, "class": "svgm", text: n ? "branch " + n + " of " + N + ": pc 0x" + S[n - 1][0].toString(16) + (S[n - 1][1] ? " taken" : " not taken") : "no branch yet" }, svgEl);
      var cw = (W - lab - 70) / WIN;
      for (i = 0; i < 5; i++) {
        var y = 22 + i * rh;
        s("text", { x: lab - 8, y: y + 16, "text-anchor": "end", "class": "svgt", text: NAMES[i] }, svgEl);
        s("text", { x: lab - 8, y: y + 32, "text-anchor": "end", "class": "svgm mono", text: mis[n][i] + " wrong" }, svgEl);
        for (var j = 0; j < WIN; j++) {
          var q = n - WIN + j; if (q < 0) continue;
          var ok = pred[q][i] === S[q][1];
          s("rect", { x: lab + j * cw, y: y + 4, width: Math.max(1, cw - 1.5), height: 20, fill: ok ? "var(--line)" : COL[i], opacity: ok ? .6 : 1 }, svgEl);
        }
        var f = n ? mis[n][i] / n : 0;
        s("rect", { x: lab, y: y + 30, width: (W - lab - 70) * f, height: 8, fill: COL[i] }, svgEl);
        s("text", { x: W - 66, y: y + 38, "class": "svgt mono", text: (100 * f).toFixed(1) + "%" }, svgEl);
      }
    }
    var pl = new Player(ctl, {
      max: N, rate: 40, unit: "branch ", label: "Predictor race", render: draw,
      caption: function (n) {
        if (!n) return "Press play. The strip shows the last " + WIN + " branches for each predictor: a coloured cell is a mispredict, a grey one a hit. The bar is the running mispredict rate.";
        var t = S[n - 1][1], p = pred[n - 1], w = [];
        for (var q = 0; q < 5; q++) if (p[q] !== t) w.push(NAMES[q]);
        return "<b>Branch " + n + ".</b> Outcome: " + (t ? "taken" : "not taken") + ". " + (w.length ? "Wrong: " + esc(w.join(", ")) + "." : "All five were right.");
      }
    });
    onResize(fig, function () { pl.redraw(); });
    pl.set(120);
  }

  function Coverage(host) {
    var C = B.coverage, t = ["<table><caption class=sr>Forwarding source and operand against the other cause active in the cycle, in cycles</caption><thead><tr><th>EX takes from</th><th>operand</th>"];
    C.cols.forEach(function (c) { t.push("<th class=r>" + esc(c) + "</th>"); });
    t.push("</tr></thead><tbody>");
    C.rows.forEach(function (r) {
      t.push("<tr><td>" + r.src + "</td><td>" + r.operand + "</td>");
      r.n.forEach(function (v) { t.push(v ? "<td class=r>" + v.toLocaleString("en") + "</td>" : '<td class="r zero" title="never exercised in these traces">0</td>'); });
      t.push("</tr>");
    });
    t.push("</tbody></table>"); host.innerHTML = t.join("");
  }


  /* ---------- cache lines filling and evicting: a window of the DSP benchmark's instruction fetches ---------- */
  function CacheAnim(host) {
    var D = B.cstream, A = D.addrs, N = A.length, sel = h("select", { "aria-label": "Associativity" });
    [1, 2, 4].forEach(function (w) { sel.appendChild(h("option", { value: w, text: w + (w === 1 ? " way (direct-mapped)" : " ways") })); });
    sel.value = "2";
    host.appendChild(h("div", { "class": "ctl" }, [sel, h("span", { "class": "src", text: D.size + " B, " + D.line + " B lines, LRU. Cells are lines; the line fetched now is filled." })]));
    var fig = h("div", { "class": "fig" }), ctl = h("div"); host.appendChild(fig); host.appendChild(ctl);
    var NM = ["hit", "compulsory miss", "capacity miss", "conflict miss"], CL = ["#009E73", "#56B4E9", "#E69F00", "#CC79A7"], ways = 2, steps, pl, svgEl;
    function model() {
      ways = +sel.value; var sets = D.size / D.line / ways, st = D.init[ways].map(function (x) { return x.slice(); });
      var seq = [], cnt = [0, 0, 0, 0], codes = D.ways[ways];
      for (var k = 0; k < N; k++) {
        var ln = A[k], q = st[ln % sets], hit = q.indexOf(ln) >= 0, ev = null;
        if (hit) { q.splice(q.indexOf(ln), 1); q.push(ln); } else { if (q.length >= ways) ev = q.shift(); q.push(ln); }
        if ((codes[k] === 0) !== hit) console.error("cache model disagrees with cache_stream.py at access " + k);
        cnt[codes[k]]++;
        seq.push({ sets: st.map(function (x) { return x.slice(); }), set: ln % sets, ln: ln, code: codes[k], ev: ev, cnt: cnt.slice() });
      }
      steps = seq; return sets;
    }
    function draw(t) {
      var n = Math.max(0, Math.min(N, Math.round(t))), sets = D.size / D.line / ways, W = Math.max(300, fig.clientWidth - 24), per = sets > 16 ? 2 : 1, rows = Math.ceil(sets / per);
      var cw = Math.min(70, (W - 90) / (per * ways)), rh = 17, H = rows * rh + 34;
      if (!svgEl) { svgEl = s("svg", { role: "img", "aria-label": "Contents of each cache set, updated per instruction fetch" }); fig.appendChild(svgEl); }
      while (svgEl.firstChild) svgEl.removeChild(svgEl.firstChild);
      svgEl.setAttribute("viewBox", "0 0 " + W + " " + H); svgEl.setAttribute("height", H);
      var S = n ? steps[n - 1] : { sets: D.init[ways], set: -1, ln: -1, code: 0, cnt: [0, 0, 0, 0] };
      for (var i = 0; i < sets; i++) {
        var col = Math.floor(i / rows), row = i % rows, x0 = col * (per === 2 ? (W / 2) : 0) + 34, y = 22 + row * rh;
        s("text", { x: x0 - 6, y: y + 12, "text-anchor": "end", "class": "svgm mono", text: i }, svgEl);
        for (var w = 0; w < ways; w++) {
          var lnv = S.sets[i][w], cur = n && i === S.set && lnv === S.ln;
          var r = s("rect", { x: x0 + w * (cw + 2), y: y, width: cw, height: rh - 3, rx: 3, fill: lnv === undefined ? "none" : (cur ? CL[S.code] : "var(--chip)"), stroke: cur ? "var(--fg)" : "var(--line)", "stroke-width": cur ? 2 : 1, opacity: lnv === undefined ? .5 : 1 }, svgEl);
          if (lnv !== undefined) s("text", { x: x0 + w * (cw + 2) + cw / 2, y: y + 11, "text-anchor": "middle", "class": "svgm mono", style: "font-size:10px;" + (cur ? "fill:#000" : ""), text: ("000" + lnv.toString(16)).slice(-3) }, svgEl);
        }
      }
      var c = S ? S.cnt : [0, 0, 0, 0];
      s("text", { x: 0, y: 12, "class": "svgm", text: "set (rows)  ·  line number, low 12 bits in hex  ·  hits " + c[0] + "   compulsory " + c[1] + "   capacity " + c[2] + "   conflict " + c[3] }, svgEl);
    }
    model();
    pl = new Player(ctl, {
      max: N, rate: 12, unit: "fetch ", label: "Cache lines", render: draw,
      caption: function (n) {
        if (!n) return "Press play. Each step is one instruction fetch from the DSP benchmark's real log. The fetched line is filled green for a hit, or in a colour named by the cause of the miss (H&amp;P App. B.3). Change the ways and replay: the conflict misses are the ones that go away.";
        var S = steps[n - 1];
        return "<b>Fetch " + n + ".</b> Line 0x" + S.ln.toString(16) + " into set " + S.set + ": <b>" + NM[S.code] + "</b>." + (S.ev !== null ? " It evicts line 0x" + S.ev.toString(16) + " (least recently used)." : "");
      }
    });
    sel.addEventListener("change", function () { model(); pl.reset(); });
    onResize(fig, function () { pl.redraw(); });
    pl.set(70);
  }


  /* ---------- the AXI write counterexample: one write, as the slave sees it, before and after the fix ---------- */
  function AxiWave(host) {
    var D = B.bugs.axi, W = 760, LM = 150, rows = [["s_awvalid", "AW valid at the slave"], ["s_wvalid", "W valid at the slave"], ["s_bvalid", "B valid from the slave"]];
    var cols = D.before.length - 1, cw = (W - LM - 10) / cols, PH = 120, RH = 28;
    var svgHost = h("div", { "class": "fig" }), ctl = h("div");
    host.appendChild(svgHost); host.appendChild(ctl);
    var root = s("svg", { viewBox: "0 0 " + W + " " + (2 * PH + 40), role: "img", "aria-label": "Valid signals at the slave for one write, before and after the fix", "class": "pipesvg" }, svgHost);
    function panel(tag, y0, title, t) {
      var g = s("g", {}, root), d = D[tag];
      s("text", { x: 4, y: y0 + 14, "class": "wl b", text: title }, g);
      rows.forEach(function (r, k) {
        var y = y0 + 30 + k * RH;
        s("text", { x: 4, y: y + 4, "class": "wl", text: r[1] }, g);
        s("line", { x1: LM, x2: W - 10, y1: y + 10, y2: y + 10, "class": "wgrid" }, g);
        var pts = "";
        for (var i = 1; i <= t && i < d.length; i++) {
          var v = d[i][r[0]], x0 = LM + (i - 1) * cw, x1 = x0 + cw, yy = v ? y - 10 : y + 10;
          pts += (i === 1 ? "M" : "L") + x0 + " " + (d[i - 1][r[0]] ? y - 10 : y + 10) + "L" + x0 + " " + yy + "L" + x1 + " " + yy;
        }
        if (pts) s("path", { d: pts, "class": "wsig" + (r[0] === "s_bvalid" ? " wb" : ""), fill: "none" }, g);
      });
      var n = d[Math.min(t, d.length - 1)];
      s("text", { x: W - 12, y: y0 + 14, "text-anchor": "end", "class": "wl b" + (tag === "before" && n.aw_beats > 1 ? " bad" : ""), text: "AW beats accepted: " + n.aw_beats + ", W beats: " + n.w_beats }, g);
    }
    function render(t) {
      t = Math.round(t); while (root.lastChild) root.removeChild(root.lastChild);
      panel("before", 0, "Before the fix (rtl/bus/axi_interconnect.v at cb56933^)", t);
      panel("after", PH + 20, "After the fix", t);
      var x = LM + Math.min(t, cols) * cw; s("line", { x1: x, x2: x, y1: 0, y2: 2 * PH + 30, "class": "wcur" }, root);
    }
    function caption(t) {
      var b = D.before[Math.min(t, cols)], a = D.after[Math.min(t, cols)];
      if (t < 2) return "A write reaches the fabric. The slave is always ready on AW and W, which is the easiest slave there is.";
      if (b.aw_beats > 1) return "Cycle " + b.n + ": the fabric before the fix is still offering the address and data, so the slave has now accepted the same write <b>" + b.aw_beats + "</b> times. The fixed fabric has offered it " + a.aw_beats + ".";
      return "Cycle " + b.n + ": " + (b.s_bvalid ? "the slave answers with B; the write is over." : "the slave has accepted the write once so far.");
    }
    new Player(ctl, { max: cols, rate: 1.4, label: "AXI write, before and after", unit: "cycle ", render: render, caption: caption });
  }


  /* ---------- ML-KEM polynomial product: reference C against the extensions, same clock ---------- */
  function MlkemRace(host) {
    var M = B.mlkem, COL = ["#0072B2", "#56B4E9", "#E69F00", "#009E73"], W = 760, H = 330, STEP = 1000;
    var lanes = [{ k: "ref", name: "Reference C", y: 30 }, { k: "ext", name: "With the extensions", y: 190 }];
    lanes.forEach(function (L, i) {
      var raw = M[L.k], sum = raw.reduce(function (a, b) { return a + b; }, 0), sc = M.cycles[i] / sum;
      L.T = M.cycles[i]; L.ph = raw.map(function (c) { return c * sc; }); L.mw = M.dyn_mw[i] + M.static_mw[i];
    });
    var svgHost = h("div", { "class": "fig" }), ctl = h("div"); host.appendChild(svgHost); host.appendChild(ctl);
    var root = s("svg", { viewBox: "0 0 " + W + " " + H, role: "img", "aria-label": "Two lanes working through the four phases of one polynomial product; cell colour is the phase", "class": "pipesvg" }, svgHost);
    function fmtn(v) { return Math.round(v).toLocaleString("en-GB"); }
    function render(t) {
      var cyc = t * STEP; while (root.lastChild) root.removeChild(root.lastChild);
      lanes.forEach(function (L) {
        var c = Math.min(cyc, L.T), acc = 0, ph = 3, f = 1, i;
        for (i = 0; i < 4; i++) { if (c <= acc + L.ph[i] + 1e-9) { ph = i; f = L.ph[i] ? (c - acc) / L.ph[i] : 1; break; } acc += L.ph[i]; }
        var done = cyc >= L.T, uj = L.mw * c / 100000;
        s("text", { x: 4, y: L.y, "class": "wl b", text: L.name }, root);
        s("text", { x: W - 4, y: L.y, "text-anchor": "end", "class": "wl b" + (done ? "" : ""), text: (done ? "done: " : "") + fmtn(c) + " cycles, " + uj.toFixed(1) + " µJ" }, root);
        var cw = 12, gap = 3, n = Math.floor(f * 128 + 1e-9);
        for (var q = 0; q < 128; q++) {
          var col = q % 32, row = Math.floor(q / 32), cellPh = done ? 3 : (q < n ? ph : (ph > 0 ? ph - 1 : -1));
          var fill = (done || q < n || ph > 0) ? COL[cellPh < 0 ? 0 : cellPh] : "none";
          s("rect", { x: 4 + col * (cw + gap), y: L.y + 12 + row * (cw + gap), width: cw, height: cw, rx: 2, fill: fill, stroke: "var(--line)", "stroke-width": 1 }, root);
        }
        var bx = 4, bw = W - 8, by = L.y + 12 + 4 * (cw + gap) + 8, x = bx;
        L.ph.forEach(function (p, i) { var w = bw * p / lanes[0].T; s("rect", { x: x, y: by, width: Math.max(w - 1, 1), height: 14, fill: COL[i], opacity: i === ph && !done ? 1 : 0.45 }, root); x += w; });
        s("line", { x1: bx + bw * c / lanes[0].T, x2: bx + bw * c / lanes[0].T, y1: by - 4, y2: by + 18, stroke: "var(--fg)", "stroke-width": 2 }, root);
      });
      PH_LEGEND.forEach(function (n, i) { s("rect", { x: 4 + i * 180, y: H - 14, width: 10, height: 10, fill: COL[i] }, root); s("text", { x: 20 + i * 180, y: H - 5, "class": "wl", text: n }, root); });
    }
    var PH_LEGEND = M.phases;
    function caption(i) {
      var cyc = i * STEP, r = lanes[0], e = lanes[1];
      if (i === 0) return "Both lanes start together. The 128 cells stand for the polynomial's coefficients; their colour is the phase being worked on. Each lane's bar is drawn to the same cycle scale.";
      if (cyc >= r.T) return "Reference C finishes at " + fmtn(r.T) + " cycles and " + r.mw * r.T / 100000 + " µJ. The extensions finished at " + fmtn(e.T) + " cycles and " + (e.mw * e.T / 100000).toFixed(1) + " µJ.";
      if (cyc >= e.T) return "The extensions are done (" + fmtn(e.T) + " cycles). Reference C is " + Math.round(100 * cyc / r.T) + "% through.";
      return "Cycle " + fmtn(cyc) + ": the lane on the extensions has done " + Math.round(100 * cyc / e.T) + "% of its work; reference C has done " + Math.round(100 * cyc / r.T) + "%.";
    }
    new Player(ctl, { max: Math.ceil(lanes[0].T / STEP), rate: 8, label: "ML-KEM product race", unit: "step ", render: render, caption: caption });
  }


  /* ---------- leakage assessment (TVLA) on a simulated power model: t-trace and max |t| against traces ---------- */
  function LeakChart(host) {
    var D = B.leakage, R = D.results, THR = 4.5;
    var sel = h("select", { "aria-label": "Result to show" });
    R.forEach(function (r, i) { sel.appendChild(h("option", { value: i, text: r.name + " | " + r.build + " | " + (r.model === "hd" ? "toggle (HD) model" : "weight (HW) model") })); });
    var ctl = h("div", { "class": "ctl" }); ctl.appendChild(h("label", { "for": "leaksel", text: "Result " })); sel.id = "leaksel"; ctl.appendChild(sel);
    var fig = h("div", { "class": "fig" }), cap = h("p", { "class": "cap", "aria-live": "polite" });
    host.appendChild(ctl); host.appendChild(fig); host.appendChild(cap);
    var svgEl;
    function draw() {
      var r = R[+sel.value], W = Math.max(300, fig.clientWidth - 24), H = 360, L = 46, Rm = 14;
      if (!svgEl) { svgEl = s("svg", { role: "img", "aria-label": "Welch t against cycle, and the largest absolute t against the number of traces. Simulated." }); fig.appendChild(svgEl); }
      while (svgEl.firstChild) svgEl.removeChild(svgEl.firstChild);
      svgEl.setAttribute("viewBox", "0 0 " + W + " " + H); svgEl.setAttribute("height", H);
      var tmax = Math.max(10, Math.min(60, Math.ceil(Math.max.apply(null, r.t.map(Math.abs)) / 10) * 10));
      var T0 = 16, T1 = 190, Y = function (v) { return T0 + (T1 - T0) * (1 - (v + tmax) / (2 * tmax)); }, n = r.t.length;
      var X = function (i) { return L + (W - L - Rm) * i / Math.max(1, n - 1); };
      [-THR, THR].forEach(function (v) { s("line", { x1: L, x2: W - Rm, y1: Y(v), y2: Y(v), stroke: "#D55E00", "stroke-dasharray": "5 4" }, svgEl); s("text", { x: L - 6, y: Y(v) + 4, "text-anchor": "end", "class": "svgm", text: v > 0 ? "+4.5" : "-4.5" }, svgEl); });
      s("line", { x1: L, x2: W - Rm, y1: Y(0), y2: Y(0), stroke: "var(--line)" }, svgEl); s("text", { x: L - 6, y: Y(0) + 4, "text-anchor": "end", "class": "svgm", text: "0" }, svgEl);
      s("text", { x: L - 6, y: Y(tmax) + 4, "text-anchor": "end", "class": "svgm", text: tmax }, svgEl); s("text", { x: L - 6, y: Y(-tmax) + 4, "text-anchor": "end", "class": "svgm", text: -tmax }, svgEl);
      var d = ""; r.t.forEach(function (v, i) { d += (i ? "L" : "M") + X(i).toFixed(1) + " " + Y(v).toFixed(1); });
      s("path", { d: d, fill: "none", stroke: "var(--acc)", "stroke-width": 1.2 }, svgEl);
      s("text", { x: L, y: T1 + 16, "class": "svgm", text: "Welch t per cycle of the window (" + (n * r.step) + " cycles), clipped at ±60" }, svgEl);
      var P0 = 238, P1 = 330, mx = Math.max(THR * 2, Math.max.apply(null, r.tn.map(function (q) { return q[1]; }))), nmax = r.tn[r.tn.length - 1][0];
      var Y2 = function (v) { return P1 - (P1 - P0) * Math.min(v, mx) / mx; }, X2 = function (k) { return L + (W - L - Rm) * k / nmax; };
      s("line", { x1: L, x2: W - Rm, y1: Y2(THR), y2: Y2(THR), stroke: "#D55E00", "stroke-dasharray": "5 4" }, svgEl); s("text", { x: L - 6, y: Y2(THR) + 4, "text-anchor": "end", "class": "svgm", text: "4.5" }, svgEl);
      s("text", { x: L - 6, y: P1 + 4, "text-anchor": "end", "class": "svgm", text: "0" }, svgEl); s("text", { x: L - 6, y: P0 + 4, "text-anchor": "end", "class": "svgm", text: Math.round(mx) }, svgEl);
      var d2 = ""; r.tn.forEach(function (q, i) { d2 += (i ? "L" : "M") + X2(q[0]).toFixed(1) + " " + Y2(q[1]).toFixed(1); });
      s("path", { d: d2, fill: "none", stroke: "var(--acc)", "stroke-width": 2 }, svgEl);
      s("text", { x: L, y: P1 + 20, "class": "svgm", text: "largest |t| in the window against traces used (0 to " + nmax + ")" }, svgEl);
      s("text", { x: W - Rm, y: H - 4, "text-anchor": "end", "class": "svgm", text: "simulated, " + (r.model === "hd" ? "Hamming-distance" : "Hamming-weight") + " model; noise is a placeholder" }, svgEl);
      cap.innerHTML = "<b>" + esc(r.name) + "</b>, " + esc(r.build) + " build, " + r.n.toLocaleString("en-GB") + " traces, noise sigma " + r.sigma + " (placeholder). Largest |t| " + r.max_abs_t + ": <b>" + (r.verdict === "FAIL" ? "leaks (above 4.5)" : "no leak seen (below 4.5)") + "</b>. Simulated from a model of the RTL, not measured on the board.";
    }
    sel.addEventListener("change", draw); onResize(fig, draw); draw();
  }

  /* ---------- boot ---------- */
  var hero = $("#hero-pipe");
  if (hero) new PipeView(hero, B.traces, { id: "hero", auto: true, chain: true, rate: 1.2, label: "Pipeline, from a real trace" });
  var v = $("#viewer");
  if (v) onVisible(v, function () { new PipeView(v, B.traces, { id: "view", select: true, grid: true, label: "Pipeline viewer" }); });
  [["csrw", "#bug-csrw"], ["lp", "#bug-lp"]].forEach(function (b) {
    var n = $(b[1]); if (n) onVisible(n, function () { new PipeView(n, B.bugs[b[0]], { id: "bug-" + b[0], select: true, grid: true, label: "Pipeline, before and after the fix" }); });
  });
  var mk = $("#mlkem-race"); if (mk) onVisible(mk, function () { MlkemRace(mk); });
  var ax = $("#bug-axi"); if (ax) onVisible(ax, function () { AxiWave(ax); });
  var cp = $("#cpi-fig"); if (cp) onVisible(cp, function () { new CpiStack(cp); });
  var fm = $("#fmax-fig"); if (fm) onVisible(fm, function () { new FmaxChart(fm); });
  var lk = $("#leak-fig"); if (lk && B.leakage) onVisible(lk, function () { LeakChart(lk); });
  var bp = $("#bp-fig"); if (bp) onVisible(bp, function () { new BpChart(bp); });
  var rc = $("#race-fig"); if (rc) onVisible(rc, function () { new BpRace(rc); });
  var cl = $("#cacheanim"); if (cl) onVisible(cl, function () { CacheAnim(cl); });
  var cv = $("#cov"); if (cv) onVisible(cv, function () { Coverage(cv); });
  var lad = $("#ladder"); if (lad) onVisible(lad, function () { lad.classList.add("go"); }, "0px");
  var ca = $("#cache-fig"); if (ca) onVisible(ca, function () { new CacheChart(ca); });
  var hp = $("#hist-pipe"); if (hp && B && B.traces) onVisible(hp, function () { new PipeView(hp, B.traces, { id: "hist", select: true, label: "Five-stage pipeline, from a real trace" }); });

  /* ---------- drawers (details.dr): deep links, expand/collapse all, print ---------- */
  function openAncestors(el) {
    var opened = false;
    for (var n = el; n; n = n.parentElement) {
      if (n.tagName === "DETAILS" && !n.open) { n.open = true; opened = true; }
    }
    return opened;
  }
  function hashTarget() {
    var id = location.hash.slice(1);
    if (!id) return null;
    try { id = decodeURIComponent(id); } catch (e) { /* keep raw */ }
    return document.getElementById(id);
  }
  function goHash() {
    var t = hashTarget();
    if (!t) return;
    openAncestors(t);
    // the drawer's figures draw when it opens; scroll once the layout has settled
    var go = function () { t.scrollIntoView({ behavior: "instant", block: "start" }); };
    requestAnimationFrame(function () { requestAnimationFrame(go); });
    setTimeout(go, 600); // figures above the target draw as they come into range and shift the layout
  }
  window.addEventListener("hashchange", goHash);
  document.addEventListener("click", function (e) {
    var a = e.target.closest && e.target.closest('a[href^="#"]');
    if (!a || a.getAttribute("href").length < 2) return;
    var t = document.getElementById(decodeURIComponent(a.getAttribute("href").slice(1)));
    if (t) { openAncestors(t); if (location.hash === a.getAttribute("href")) goHash(); }
  });
  Array.prototype.forEach.call(document.querySelectorAll("section"), function (sec) {
    var ds = sec.querySelectorAll("details.dr");
    if (ds.length < 3) return;
    var bar = h("p", { "class": "dr-ctl" });
    [["Expand all", true], ["Collapse all", false]].forEach(function (b) {
      var btn = h("button", { type: "button", "aria-label": b[0] + " drawers in this section", text: b[0] });
      btn.addEventListener("click", function () { Array.prototype.forEach.call(sec.querySelectorAll("details.dr"), function (d) { d.open = b[1]; }); });
      bar.appendChild(btn);
    });
    ds[0].parentNode.insertBefore(bar, ds[0]);
  });
  var printed = [];
  window.addEventListener("beforeprint", function () {
    printed = [];
    Array.prototype.forEach.call(document.querySelectorAll("details"), function (d) { if (!d.open) { printed.push(d); d.open = true; } });
    pendingVisible.forEach(function (r) { if (!r.done) r.run(); });
  });
  window.addEventListener("afterprint", function () { printed.forEach(function (d) { d.open = false; }); printed = []; });
  window.BRVUI = { h: h, s: s, esc: esc, onVisible: onVisible, onResize: onResize, Player: Player, RM: RM };   // for sub-page scripts (history.js)
  goHash();
  window.BRV_READY = true;
})();
