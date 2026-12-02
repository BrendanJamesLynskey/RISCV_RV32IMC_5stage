/* RISC history page: the timeline, the lineage diagram and the instruction-format figure, all drawn from
   window.BRV.page (site/data/history.json, written into history-data.js by site/build.py). The pipeline player
   and the shared helpers come from app.js (window.BRVUI). Each figure redraws for the width it has. */
(function () {
  "use strict";
  var B = window.BRV, U = window.BRVUI;
  if (!B || !B.page || !U) return;
  var D = B.page, h = U.h, s = U.s, esc = U.esc;
  var $ = function (q, r) { return (r || document).querySelector(q); };
  var LANE = {}, LIDX = {};
  D.lanes.forEach(function (l, i) { LANE[l.id] = l; LIDX[l.id] = i; });
  var SRCN = {}, SRC = {};
  D.sources.forEach(function (x, i) { SRCN[x.id] = i + 1; SRC[x.id] = x; });
  function cites(ids) {
    if (!ids || !ids.length) return "";
    return ' <span class="cite">[' + ids.map(function (k) { return '<a href="#src-' + k + '">' + SRCN[k] + "</a>"; }).join(", ") + "]</span>";
  }
  function plain(t) { return String(t).replace(/<[^>]+>/g, ""); }
  function clear(n) { while (n.firstChild) n.removeChild(n.firstChild); }
  function textW(t, px) { return String(t).length * px * 0.56; }   // close enough for placing labels; no layout read

  /* ---------- timeline ---------- */
  function Timeline(host) {
    var evs = D.events.slice().sort(function (a, b) { return a.year - b.year || LIDX[a.lane] - LIDX[b.lane]; });
    var sel = 0;
    function when(e) { return e.when || String(e.year); }
    function detailHTML(e) {
      var l = LANE[e.lane];
      var more = e.link ? ' <a href="' + e.link + '">The main page</a>.' : "";
      return '<p class="tl-when"><b>' + esc(when(e)) + '</b> <span class="tl-lane"><i style="background:' + l.col + '"></i>' + esc(l.name) + "</span></p>" +
        "<p><b>" + e.title + "</b> " + e.detail + more + cites(e.src) + "</p>";
    }
    function draw() {
      clear(host);
      var W = host.clientWidth || 360;
      if (W < 640) drawList(W); else drawLanes(W);
    }
    /* phones: one row per event, a lane strip like a branch graph, the detail opens under the row */
    function drawList() {
      var leg = h("div", { "class": "legend tl-legend" });
      D.lanes.forEach(function (l) { leg.appendChild(h("span", { html: '<i style="background:' + l.col + '"></i>' + esc(l.name) })); });
      host.appendChild(leg);
      var ol = h("ol", { "class": "tl-v", "aria-label": "Timeline, oldest first" });
      evs.forEach(function (e, i) {
        var strip = h("span", { "class": "tl-strip", "aria-hidden": "true" });
        D.lanes.forEach(function (l) {
          var c = h("span", { "class": "tl-col" + (l.id === e.lane ? " on" : ""), style: "--lc:" + l.col });
          strip.appendChild(c);
        });
        var id = "tlv-" + e.id;
        var btn = h("button", { type: "button", "class": "tl-btn", "aria-expanded": "false", "aria-controls": id },
          [h("span", { "class": "tl-y", text: when(e) }), h("span", { "class": "tl-t", text: plain(e.title).replace(/\.$/, "") })]);
        var det = h("div", { "class": "tl-d", id: id, hidden: "" });
        det.innerHTML = detailHTML(e);
        btn.addEventListener("click", function () {
          var open = btn.getAttribute("aria-expanded") === "true";
          btn.setAttribute("aria-expanded", open ? "false" : "true");
          if (open) det.setAttribute("hidden", ""); else det.removeAttribute("hidden");
        });
        var li = h("li", { "class": "tl-row" }, [strip, h("div", { "class": "tl-body" }, [btn, det])]);
        ol.appendChild(li);
      });
      host.appendChild(ol);
    }
    /* wider screens: lanes across, years along; the years where most events fall get more room */
    function drawLanes(W) {
      var L = 150, R = 14, T = 30, RH = 46, H = T + D.lanes.length * RH + 30;
      var segs = [[1962, 1978, 0.12], [1978, 1997, 0.58], [1997, 2009, 0.07], [2009, 2027, 0.23]];
      var X = function (y) {
        var x = L, span = W - L - R;
        for (var i = 0; i < segs.length; i++) {
          var a = segs[i][0], b = segs[i][1], f = segs[i][2];
          if (y <= b) return x + span * f * (y - a) / (b - a);
          x += span * f;
        }
        return W - R;
      };
      var svg = s("svg", { viewBox: "0 0 " + W + " " + H, width: W, height: H, role: "group", "aria-label": "Timeline of RISC designs, 1964 to 2026, one lane per family. Use the arrow keys to move between events.", "class": "tl-svg" });
      host.appendChild(svg);
      // axis: decade ticks, and the breaks where the scale changes
      [1965, 1970, 1975, 1980, 1985, 1990, 1995, 2000, 2010, 2015, 2020, 2025].forEach(function (y) {
        s("line", { x1: X(y), x2: X(y), y1: T - 6, y2: H - 30, stroke: "var(--line)", "stroke-width": 1 }, svg);
        s("text", { x: X(y), y: H - 12, "text-anchor": "middle", "class": "svgm", text: y }, svg);
      });
      [1978, 1997, 2009].forEach(function (y) {
        s("path", { d: "M" + (X(y) - 4) + " " + (H - 26) + "l4 -8l4 8", fill: "none", stroke: "var(--mut)", "stroke-width": 1.2 }, svg);
      });
      s("text", { x: L, y: 14, "class": "svgm", text: "Scale stretched between 1978 and 1997, where most events fall (marked by the carets)" }, svg);
      D.lanes.forEach(function (l, i) {
        var y = T + i * RH + RH / 2;
        s("text", { x: L - 10, y: y + 4, "text-anchor": "end", "class": "svgt", text: l.name, style: "font-size:12px" }, svg);
        s("line", { x1: L, x2: W - R, y1: y, y2: y, stroke: l.col, "stroke-width": 2, opacity: 0.45 }, svg);
      });
      // labels: two slots per lane (above, below); a label that fits neither is left to the hover and the panel
      var last = {};
      var nodes = [];
      evs.forEach(function (e, i) {
        var li = LIDX[e.lane], y = T + li * RH + RH / 2, x = X(e.year);
        var g = s("g", { "class": "tl-ev", tabindex: i === sel ? "0" : "-1", role: "button", "aria-label": when(e) + ", " + LANE[e.lane].name + ": " + plain(e.title) }, svg);
        s("circle", { cx: x, cy: y, r: 13, fill: "transparent" }, g);   // a larger target than the dot
        s("circle", { cx: x, cy: y, r: 6, fill: LANE[e.lane].col, stroke: "var(--fg)", "stroke-width": 1.2, "class": "tl-dot" }, g);
        var w = textW(e.short, 11), slots = [y - 11, y + 20];
        for (var k = 0; k < 2; k++) {
          var key = e.lane + k, prev = last[key];
          if (prev === undefined || x - w / 2 > prev + 4) {
            if (x + w / 2 > W - 2) break;
            s("text", { x: x, y: slots[k], "text-anchor": "middle", "class": "svgm tl-lab", text: e.short }, g);
            last[key] = x + w / 2;
            break;
          }
        }
        g.addEventListener("click", function () { select(i, true); });
        g.addEventListener("mouseenter", function () { show(i); });
        g.addEventListener("mouseleave", function () { show(sel); });
        g.addEventListener("focus", function () { select(i, false); });
        nodes.push(g);
      });
      svg.addEventListener("keydown", function (ev) {
        var n = sel, e = evs[sel];
        if (ev.key === "ArrowRight") n = Math.min(evs.length - 1, sel + 1);
        else if (ev.key === "ArrowLeft") n = Math.max(0, sel - 1);
        else if (ev.key === "Home") n = 0;
        else if (ev.key === "End") n = evs.length - 1;
        else if (ev.key === "ArrowUp" || ev.key === "ArrowDown") {
          var dl = ev.key === "ArrowUp" ? -1 : 1, best = -1, bd = 1e9;
          evs.forEach(function (f, j) { if (LIDX[f.lane] === LIDX[e.lane] + dl) { var dd = Math.abs(f.year - e.year); if (dd < bd) { bd = dd; best = j; } } });
          if (best >= 0) n = best;
        } else return;
        ev.preventDefault();
        select(n, true);
      });
      var panel = h("div", { "class": "tl-panel", "aria-live": "polite" });
      host.appendChild(panel);
      function show(i) {
        panel.innerHTML = detailHTML(evs[i]);
        nodes.forEach(function (g, j) { g.classList.toggle("on", j === i); });
      }
      function select(i, focus) {
        sel = i;
        nodes.forEach(function (g, j) { g.setAttribute("tabindex", j === i ? "0" : "-1"); });
        show(i);
        if (focus && document.activeElement !== nodes[i]) nodes[i].focus();
      }
      show(sel);
    }
    draw();
    U.onResize(host, draw);
  }

  /* ---------- lineage ---------- */
  function Lineage(host) {
    var N = {}, out = {}, inn = {};
    D.nodes.forEach(function (n) { N[n.id] = n; out[n.id] = []; inn[n.id] = []; });
    D.edges.forEach(function (e) { out[e.from].push(e); inn[e.to].push(e); });
    var sel = null, focusIdx = 0;
    function reach(id, dir) {   // every ancestor (dir "in") or descendant (dir "out")
      var seen = {}, q = [id];
      while (q.length) { var c = q.shift(); (dir === "out" ? out[c] : inn[c]).forEach(function (e) { var n = dir === "out" ? e.to : e.from; if (!seen[n]) { seen[n] = 1; q.push(n); } }); }
      return seen;
    }
    function draw() {
      clear(host);
      var W = host.clientWidth || 360, narrow = W < 700, pos = {}, nw, nh = 42, H, cwW = 0, rhW = 0;
      var order = D.nodes.slice().sort(function (a, b) { return a.era - b.era || LIDX[a.lane] - LIDX[b.lane]; });
      if (!narrow) {
        // columns are eras; rows are lanes, with a second row where a lane has two designs in one era
        var rowsPer = {}, slot = {};
        D.nodes.forEach(function (n) { var k = n.lane + "/" + n.era; slot[n.id] = (rowsPer[k] = (rowsPer[k] || 0) + 1) - 1; });
        var laneRows = {}, y0 = {}, acc = 0;
        D.lanes.forEach(function (l) { var m = 1; for (var k in rowsPer) if (k.split("/")[0] === l.id) m = Math.max(m, rowsPer[k]); laneRows[l.id] = m; y0[l.id] = acc; acc += m; });
        var ne = D.eras.length, cw = (W - 8) / ne, rh = 60, top = 30;
        cwW = cw; rhW = rh;
        nw = Math.min(130, cw - 18);
        D.nodes.forEach(function (n) { pos[n.id] = [4 + cw * n.era + (cw - nw) / 2, top + (y0[n.lane] + slot[n.id]) * rh]; });
        H = top + acc * rh + 4;
        var svg = s("svg", { viewBox: "0 0 " + W + " " + H, width: W, height: H, role: "group", "aria-label": "Lineage of RISC designs: arrows show documented influence. Arrow keys move between designs; Enter or Space selects.", "class": "ln-svg" }, host);
        D.eras.forEach(function (e, i) {
          s("text", { x: 4 + cw * i + cw / 2, y: 16, "text-anchor": "middle", "class": "svgm", text: e }, svg);
          if (i) s("line", { x1: 4 + cw * i, x2: 4 + cw * i, y1: 24, y2: H, stroke: "var(--line)", "stroke-dasharray": "2 4" }, svg);
        });
      } else {
        // phones: eras go down the page, up to three designs side by side
        var per = 3, gap = 8, rhN = 64, y = 4;
        nw = (W - 32 - gap * (per - 1)) / per;   // 16 px gutters each side carry the links that skip an era
        var svgRows = [];
        D.eras.forEach(function (e, i) {
          var ns = order.filter(function (n) { return n.era === i; });
          if (!ns.length) return;
          svgRows.push([e, y]);
          y += 22;
          ns.forEach(function (n, j) {
            var r = Math.floor(j / per), c = j % per, cnt = Math.min(per, ns.length - r * per);
            var x0 = (W - (cnt * nw + (cnt - 1) * gap)) / 2;
            pos[n.id] = [x0 + c * (nw + gap), y + r * rhN];
          });
          y += Math.ceil(ns.length / per) * rhN + 10;
        });
        H = y;
        svg = s("svg", { viewBox: "0 0 " + W + " " + H, width: W, height: H, role: "group", "aria-label": "Lineage of RISC designs, oldest at the top: arrows show documented influence. Arrow keys move between designs; Enter or Space selects.", "class": "ln-svg" }, host);
        svgRows.forEach(function (r) { s("text", { x: 18, y: r[1] + 13, "class": "svgm", text: r[0] }, svg); });
      }
      var defs = s("defs", {}, svg);
      ["n", "on", "off"].forEach(function (k) {
        var m = s("marker", { id: "ln-ar-" + k, viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 7, markerHeight: 7, orient: "auto-start-reverse" }, defs);
        s("path", { d: "M0 0L10 5L0 10z", fill: k === "on" ? "var(--fg)" : "var(--mut)", opacity: k === "off" ? 0.3 : 1 }, m);
      });
      var eg = s("g", {}, svg), ng = s("g", {}, svg), epaths = [], gs = [], gut = [0, 0];
      D.edges.forEach(function (e) {
        var a = pos[e.from], b = pos[e.to], d;
        var span = N[e.to].era - N[e.from].era;
        if (!narrow && span > 1) {
          // a long link runs in the gap between rows, then turns in the gap before the target's column, so it never crosses a box
          var sx1 = a[0] + nw, sy1 = a[1] + nh / 2, tx = b[0], ty = b[1] + nh / 2, down = ty > sy1 + 1, up = ty < sy1 - 1;
          var yc = down ? a[1] + nh + (rhW - nh) / 2 : up ? a[1] - (rhW - nh) / 2 : sy1, gx = tx - (cwW - nw) / 2 - 2;
          d = "M" + sx1 + " " + sy1 + "C" + (sx1 + 10) + " " + sy1 + " " + (sx1 + 6) + " " + yc + " " + (sx1 + 16) + " " + yc + "L" + (gx - 8) + " " + yc +
              "C" + gx + " " + yc + " " + gx + " " + yc + " " + gx + " " + (yc + (ty > yc ? 8 : -8)) + "L" + gx + " " + (ty + (ty > yc ? -8 : 8)) + "C" + gx + " " + ty + " " + gx + " " + ty + " " + (tx - 2) + " " + ty;
        }
        else if (!narrow && b[0] > a[0] + 1) { var x1 = a[0] + nw, y1 = a[1] + nh / 2, x2 = b[0], y2 = b[1] + nh / 2, mx = (x1 + x2) / 2; d = "M" + x1 + " " + y1 + "C" + mx + " " + y1 + " " + mx + " " + y2 + " " + (x2 - 2) + " " + y2; }
        else if (narrow && span > 1) {
          var edge = function (id, dir) { var p = pos[id]; return !D.nodes.some(function (m) { var q = pos[m.id]; return m.id !== id && q[1] === p[1] && (dir < 0 ? q[0] < p[0] : q[0] > p[0]); }); };
          var left = (edge(e.from, -1) && edge(e.to, -1)) || !(edge(e.from, 1) && edge(e.to, 1)), lane = gut[left ? 0 : 1]++, gxN = left ? 4 + 4 * lane : W - 4 - 4 * lane, sxN = left ? a[0] : a[0] + nw, txN = b[0] + (left ? 0 : nw), syN = a[1] + nh / 2, tyN = b[1] + nh / 2, k = left ? 1 : -1;
          d = "M" + sxN + " " + syN + "L" + (gxN + 6 * k) + " " + syN + "Q" + gxN + " " + syN + " " + gxN + " " + (syN + 6) + "L" + gxN + " " + (tyN - 6) + "Q" + gxN + " " + tyN + " " + (gxN + 6 * k) + " " + tyN + "L" + (txN - 2 * k) + " " + tyN;
        }
        else if (b[1] > a[1] + nh) { var X1 = a[0] + nw / 2, Y1 = a[1] + nh, X2 = b[0] + nw / 2, Y2 = b[1], my = (Y1 + Y2) / 2; d = "M" + X1 + " " + Y1 + "C" + X1 + " " + my + " " + X2 + " " + my + " " + X2 + " " + (Y2 - 2); }
        else { d = "M" + (a[0] + nw) + " " + (a[1] + nh / 2) + "L" + (b[0] - 2) + " " + (b[1] + nh / 2); }
        epaths.push(s("path", { d: d, fill: "none", stroke: "var(--mut)", "stroke-width": 1.6, "marker-end": "url(#ln-ar-n)", "class": "ln-e" }, eg));
      });
      order.forEach(function (n, i) {
        var p = pos[n.id], l = LANE[n.lane];
        var nm = n.label + ", " + n.sub + ". " + (inn[n.id].length ? "Drew on " + inn[n.id].map(function (e) { return N[e.from].label; }).join(" and ") + ". " : "") + (out[n.id].length ? "Influenced " + out[n.id].map(function (e) { return N[e.to].label; }).join(" and ") + "." : "");
        var g = s("g", { "class": "ln-n", tabindex: i === focusIdx ? "0" : "-1", role: "button", "aria-pressed": sel === n.id ? "true" : "false", "aria-label": nm }, ng);
        s("rect", { x: p[0], y: p[1], width: nw, height: nh, rx: 7, fill: "var(--bg)", stroke: "var(--chip-line)", "stroke-width": 1.2, "class": "ln-box" }, g);
        s("rect", { x: p[0], y: p[1], width: 5, height: nh, rx: 2, fill: l.col }, g);
        var fs = nw < 100 ? 12 : 13;
        s("text", { x: p[0] + 10, y: p[1] + 17, "class": "svgt", text: n.label, style: "font-weight:600;font-size:" + fs + "px" }, g);
        s("text", { x: p[0] + 10, y: p[1] + 33, "class": "svgm", text: n.sub }, g);
        g.addEventListener("click", function () { pick(n.id, i); });
        g.addEventListener("keydown", function (ev) {
          var k = ev.key, j = i;
          if (k === "Enter" || k === " ") { ev.preventDefault(); pick(sel === n.id ? null : n.id, i); return; }
          if (k === "ArrowRight" || k === "ArrowDown") j = Math.min(order.length - 1, i + 1);
          else if (k === "ArrowLeft" || k === "ArrowUp") j = Math.max(0, i - 1);
          else if (k === "Home") j = 0; else if (k === "End") j = order.length - 1;
          else if (k === "Escape") { pick(null, i); return; }
          else return;
          ev.preventDefault(); focusIdx = j;
          gs.forEach(function (x, q) { x.setAttribute("tabindex", q === j ? "0" : "-1"); });
          gs[j].focus();
        });
        gs.push(g);
      });
      var cap = h("div", { "class": "cap ln-cap", "aria-live": "polite" });
      host.appendChild(cap);
      function paint() {
        var up = sel ? reach(sel, "in") : null, dn = sel ? reach(sel, "out") : null;
        var on = function (id) { return !sel || id === sel || up[id] || dn[id]; };
        order.forEach(function (n, i) { gs[i].classList.toggle("dim", !on(n.id)); gs[i].classList.toggle("sel", n.id === sel); gs[i].setAttribute("aria-pressed", n.id === sel ? "true" : "false"); });
        D.edges.forEach(function (e, i) {
          var lit = sel && on(e.from) && on(e.to) && (e.from === sel || e.to === sel || up[e.to] || dn[e.from]);
          epaths[i].setAttribute("stroke", lit ? "var(--fg)" : "var(--mut)");
          epaths[i].setAttribute("stroke-width", lit ? 2.4 : 1.6);
          epaths[i].setAttribute("opacity", sel && !lit ? 0.25 : 1);
          epaths[i].setAttribute("marker-end", "url(#ln-ar-" + (lit ? "on" : sel ? "off" : "n") + ")");
        });
        if (!sel) { cap.innerHTML = "Select a design to see what it drew on and what drew on it, with the source for each link."; return; }
        var n = N[sel], t = "<b>" + esc(n.label) + "</b> (" + esc(n.sub) + ")" + cites(n.src) + ". ";
        if (!inn[sel].length && !out[sel].length) t += "No documented link to the other designs here: a separate line.";
        t += inn[sel].map(function (e) { return "<br><b>From " + esc(N[e.from].label) + ":</b> " + e.why + cites(e.src); }).join("");
        t += out[sel].map(function (e) { return "<br><b>To " + esc(N[e.to].label) + ":</b> " + e.why + cites(e.src); }).join("");
        if (n.id === "brv") t += ' <a href="index.html">The main page</a>.';
        cap.innerHTML = t;
      }
      function pick(id, i) { sel = id; focusIdx = i; gs.forEach(function (x, q) { x.setAttribute("tabindex", q === i ? "0" : "-1"); }); paint(); }
      paint();
    }
    draw();
    U.onResize(host, draw);
  }

  /* ---------- instruction formats, one scale for every row ---------- */
  function Formats(host) {
    var KIND = function (name) {
      if (/^(rs|rd|rt)/.test(name)) return "var(--c-b)";
      if (/opcode|^op$|custom|funct|^f3$|shamt/.test(name)) return name.indexOf("custom") === 0 ? "var(--c-warn)" : "var(--c-a)";
      if (/imm|^i5$|disp/.test(name)) return "var(--c-ok)";
      if (/ModR|SIB/.test(name)) return "var(--c-d)";
      return "var(--c-a)";
    };
    var GROUP = { fixed: "Fixed 32-bit RISC formats", rvc: "RVC: 16-bit RISC-V compressed formats", x86: "x86: 1 to 15 bytes, variable length" };
    function draw() {
      clear(host);
      var W = host.clientWidth || 360, narrow = W < 700, wrapBits = narrow ? 32 : 80, pb = (W - 4) / wrapBits, bh = narrow ? 30 : 36, y = 8;
      var parts = [], lastG = null;
      D.formats.forEach(function (f) {
        if (f.group !== lastG) { parts.push({ head: GROUP[f.group] }); lastG = f.group; }
        parts.push(f);
      });
      var rows = [];
      parts.forEach(function (p) {
        if (p.head) { rows.push({ head: p.head, y: y + 14 }); y += 24; return; }
        var fields = p.fields ? p.fields.map(function (q) { return { bits: q[0], name: q[1], val: q[2] }; }) : p.bytes.reduce(function (acc, q) {   // consecutive bytes of one field (disp32, imm32) become one box
          var l = acc[acc.length - 1];
          if (l && l.name === q[0]) { l.bits += 8; l.val += " " + q[1]; } else acc.push({ bits: 8, name: q[0], val: q[1] });
          return acc;
        }, []);
        var lines = [[]], used = 0;
        fields.forEach(function (q, i) { if (used + q.bits > wrapBits) { lines.push([]); used = 0; } lines[lines.length - 1].push({ f: q, x: used, i: i }); used += q.bits; });
        var lab = p.name + " (" + fields.reduce(function (a, q) { return a + q.bits; }, 0) + " bits): ";
        var egWrap = 6 + textW(lab, 12) + p.eg.length * 11 * 0.62 > W;   // the example goes on its own line when it would not fit
        rows.push({ f: p, y: y, lines: lines, egWrap: egWrap, lab: lab });
        y += 18 + (egWrap ? 15 : 0) + lines.length * (bh + 20) + 6;
      });
      var H = y + 4;
      var svg = s("svg", { viewBox: "0 0 " + W + " " + H, width: W, height: H, role: "img", "aria-label": "Instruction formats drawn to one scale: RV32I R and I types, MIPS R type and a BRV32P custom-0 instruction are 32 bits; RVC instructions are 16 bits; three x86 instructions are 1, 4 and 10 bytes." + (narrow ? " Rows wrap every 32 bits." : ""), "class": "fm-svg" }, host);
      rows.forEach(function (r) {
        if (r.head) { s("text", { x: 2, y: r.y, "class": "svgt", text: r.head, style: "font-weight:700" }, svg); return; }
        var f = r.f, dy = r.egWrap ? 15 : 0;
        s("text", { x: 2, y: r.y + 12, "class": "svgt", text: r.lab, style: "font-size:12px" }, svg);
        s("text", { x: r.egWrap ? 2 : 2 + textW(r.lab, 12) + 4, y: r.y + 12 + dy, "class": "svgm mono", text: f.eg }, svg);
        r.lines.forEach(function (line, li) {
          var yy = r.y + 18 + dy + li * (bh + 20);
          line.forEach(function (c) {
            var x = 2 + c.x * pb, w = c.f.bits * pb, hl = f.hl === c.i;
            var g = s("g", {}, svg);
            s("title", { text: c.f.name + (c.f.val ? " = " + c.f.val : "") + " (" + c.f.bits + " bits)" }, g);
            s("rect", { x: x, y: yy, width: w, height: bh, fill: KIND(c.f.name), "fill-opacity": 0.28, stroke: hl ? "var(--c-warn)" : "var(--fg)", "stroke-width": hl ? 2.5 : 1 }, g);
            var f1 = narrow ? 11 : 12, f2 = narrow ? 10 : 11;
            if (textW(c.f.name, f1) < w - 3) s("text", { x: x + w / 2, y: yy + (narrow ? 13 : 15), "text-anchor": "middle", "class": "svgt", text: c.f.name, style: "font-size:" + f1 + "px" }, g);
            if (c.f.val && textW(c.f.val, f2) < w - 2) s("text", { x: x + w / 2, y: yy + (narrow ? 25 : 30), "text-anchor": "middle", "class": "svgm mono", text: c.f.val, style: "font-size:" + f2 + "px" }, g);
          });
          if (li < r.lines.length - 1) s("text", { x: W - 2, y: yy + bh + 13, "text-anchor": "end", "class": "svgm", text: "continues below" }, svg);
        });
      });
      var notes = D.formats.filter(function (f) { return f.doc; }).map(function (f) { return '<a href="' + B.repo + "/blob/main/" + f.doc + '"><code>' + esc(f.doc) + "</code></a>"; }).join(", ");
      host.appendChild(h("div", { "class": "legend", html: '<span><i style="background:var(--c-b)"></i>register</span><span><i style="background:var(--c-a)"></i>opcode, function</span><span><i style="background:var(--c-ok)"></i>immediate, displacement</span><span><i style="background:var(--c-d)"></i>x86 ModR/M, SIB</span><span><i style="background:var(--c-warn)"></i>BRV32P custom-0 opcode</span>' }));
      host.appendChild(h("p", { "class": "src", html: "One scale for every row" + (narrow ? ", wrapping every 32 bits" : "") + ". Field values are the bits of the example; the x86 bytes are in hexadecimal, in memory order. Sources: RISC-V and BRV32P" + cites(["rvspec"]) + ", MIPS" + cites(["hp6"]) + ", x86" + cites(["intel"]) + "; BRV32P's encodings: " + notes + "." }));
    }
    draw();
    U.onResize(host, draw);
  }

  var tl = $("#tl"); if (tl) Timeline(tl);
  var ln = $("#lineage"); if (ln) U.onVisible(ln, function () { Lineage(ln); });
  var fm = $("#formats"); if (fm) U.onVisible(fm, function () { Formats(fm); });
})();
