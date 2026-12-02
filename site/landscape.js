/* RISC-V landscape page: the landscape map, the ratification timeline, the cores table and the CoreMark/MHz
   chart, all drawn from window.BRV.page (site/data/landscape.json, written into landscape-data.js by
   site/build.py). Shared helpers come from app.js (window.BRVUI). Each figure redraws for the width it has. */
(function () {
  "use strict";
  var B = window.BRV, U = window.BRVUI;
  if (!B || !B.page || !U) return;
  var D = B.page, h = U.h, s = U.s, esc = U.esc;
  var $ = function (q, r) { return (r || document).querySelector(q); };
  var SRCN = {};
  D.sources.forEach(function (x, i) { SRCN[x.id] = i + 1; });
  function cites(ids) {
    if (!ids || !ids.length) return "";
    return ' <span class="cite">[' + ids.map(function (k) { return '<a href="#src-' + k + '">' + SRCN[k] + "</a>"; }).join(", ") + "]</span>";
  }
  function clear(n) { while (n.firstChild) n.removeChild(n.firstChild); }
  function textW(t, px) { return String(t).length * px * 0.56; }
  var SEG = {}, KIND = {}, GROUP = {}, GIDX = {}, CORE = {};
  D.segments.forEach(function (x) { SEG[x.id] = x; });
  D.kinds.forEach(function (x) { KIND[x.id] = x; });
  D.groups.forEach(function (x, i) { GROUP[x.id] = x; GIDX[x.id] = i; });
  D.cores.forEach(function (x) { CORE[x.id] = x; });

  /* ---------- the landscape map: segments across, kinds of player down ---------- */
  function LandMap(host) {
    var sel = null;
    function detail(p) {
      var segs = p.seg.map(function (k) { return SEG[k].name; }).join(", ");
      var more = p.core && CORE[p.core] ? ' <a href="#core-' + p.core + '">Its row in the cores table</a>.' : "";
      return "<b>" + esc(p.name) + "</b> <span class=\"mp-k\">" + esc(KIND[p.kind].one) + "; " + esc(segs) + "</span><br>" + p.note + cites(p.src) + more;
    }
    function chip(p, seg) {
      var b = h("button", { type: "button", "class": "mp-c k-" + p.kind, "aria-pressed": "false", "data-id": p.id, "data-seg": seg }, [h("span", { text: p.name })]);
      b.addEventListener("click", function () { pick(sel === p.id ? null : p.id, b); });
      return b;
    }
    var panel, btns = [], narrow = false;
    function pick(id, from) {
      sel = id;
      // phones: the detail opens under the segment that was tapped, not at the foot of a long list
      if (narrow && from && id) from.closest("li").appendChild(panel);
      btns.forEach(function (b) { var on = b.getAttribute("data-id") === id; b.setAttribute("aria-pressed", on ? "true" : "false"); });
      panel.innerHTML = id ? detail(D.players.filter(function (p) { return p.id === id; })[0]) : "Select a name to read what it is, with its sources. A name can appear in more than one segment.";
    }
    function draw() {
      clear(host); btns = [];
      var W = host.clientWidth || 360;
      var leg = h("div", { "class": "legend mp-legend" });
      D.kinds.forEach(function (k) { leg.appendChild(h("span", { html: '<i class="mp-sw k-' + k.id + '"></i>' + esc(k.name) })); });
      host.appendChild(leg);
      narrow = W < 760;
      if (!narrow) {
        var tw = h("div", { "class": "tw" });
        var t = h("table", { "class": "mp-t" });
        t.appendChild(h("caption", { "class": "sr", text: "The RISC-V landscape: market segments across, kinds of player down. Each name is a button that shows its details below the map." }));
        var hr = h("tr", {}, [h("td", {})]);
        D.segments.forEach(function (g) { hr.appendChild(h("th", { scope: "col", html: esc(g.name) + '<span class="mp-sd">' + esc(g.sub) + "</span>" })); });
        t.appendChild(h("thead", {}, [hr]));
        var tb = h("tbody");
        D.kinds.forEach(function (k) {
          var tr = h("tr", {}, [h("th", { scope: "row", html: '<i class="mp-sw k-' + k.id + '"></i>' + esc(k.name) })]);
          D.segments.forEach(function (g) {
            var td = h("td");
            D.players.filter(function (p) { return p.kind === k.id && p.seg.indexOf(g.id) >= 0; }).forEach(function (p) { var b = chip(p, g.id); btns.push(b); td.appendChild(b); });
            tr.appendChild(td);
          });
          tb.appendChild(tr);
        });
        t.appendChild(tb); tw.appendChild(t); host.appendChild(tw);
      } else {
        // phones: one block per segment, the three kinds of player inside it
        var ol = h("ol", { "class": "mp-v", "aria-label": "The RISC-V landscape by market segment" });
        D.segments.forEach(function (g) {
          var li = h("li", { "class": "mp-seg" }, [h("h3", { html: esc(g.name) + ' <span class="mp-sd">' + esc(g.sub) + "</span>" })]);
          D.kinds.forEach(function (k) {
            var ps = D.players.filter(function (p) { return p.kind === k.id && p.seg.indexOf(g.id) >= 0; });
            if (!ps.length) return;
            var row = h("div", { "class": "mp-row" }, [h("span", { "class": "mp-kl", html: '<i class="mp-sw k-' + k.id + '"></i>' + esc(k.name) })]);
            ps.forEach(function (p) { var b = chip(p, g.id); btns.push(b); row.appendChild(b); });
            li.appendChild(row);
          });
          ol.appendChild(li);
        });
        host.appendChild(ol);
      }
      panel = h("div", { "class": "cap mp-cap", "aria-live": "polite" });
      host.appendChild(panel);
      pick(sel);
    }
    draw();
    U.onResize(host, draw);
  }

  /* ---------- ratification timeline: one lane per kind of specification ---------- */
  function Timeline(host) {
    var evs = D.specs.slice().sort(function (a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : GIDX[a.group] - GIDX[b.group]; });
    var sel = evs.length - 1;
    var MON = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    function when(e) { var p = e.date.split("-"); return p[1] ? MON[+p[1] - 1] + " " + p[0] : p[0]; }
    function yr(e) { var p = e.date.split("-"); return +p[0] + (p[1] ? (+p[1] - 0.5) / 12 : 0.5); }
    function detailHTML(e) {
      var g = GROUP[e.group];
      return '<p class="tl-when"><b>' + esc(when(e)) + '</b> <span class="tl-lane"><i style="background:' + g.col + '"></i>' + esc(g.name) + "</span></p>" +
        "<p><b>" + e.title + "</b> " + e.detail + cites(e.src) + "</p>";
    }
    function draw() {
      clear(host);
      var W = host.clientWidth || 360;
      if (W < 640) drawList(); else drawLanes(W);
    }
    function drawList() {
      var leg = h("div", { "class": "legend tl-legend" });
      D.groups.forEach(function (g) { leg.appendChild(h("span", { html: '<i style="background:' + g.col + '"></i>' + esc(g.name) })); });
      host.appendChild(leg);
      var ol = h("ol", { "class": "tl-v", "aria-label": "Ratifications, oldest first" });
      evs.forEach(function (e) {
        var strip = h("span", { "class": "tl-strip lt-strip", "aria-hidden": "true" });
        D.groups.forEach(function (g) { strip.appendChild(h("span", { "class": "tl-col" + (g.id === e.group ? " on" : ""), style: "--lc:" + g.col })); });
        var id = "ltv-" + e.id;
        var btn = h("button", { type: "button", "class": "tl-btn", "aria-expanded": "false", "aria-controls": id },
          [h("span", { "class": "tl-y", text: e.date.slice(0, 7) }), h("span", { "class": "tl-t", text: e.short })]);
        var det = h("div", { "class": "tl-d", id: id, hidden: "" });
        det.innerHTML = detailHTML(e);
        btn.addEventListener("click", function () {
          var open = btn.getAttribute("aria-expanded") === "true";
          btn.setAttribute("aria-expanded", open ? "false" : "true");
          if (open) det.setAttribute("hidden", ""); else det.removeAttribute("hidden");
        });
        ol.appendChild(h("li", { "class": "tl-row lt-row" }, [strip, h("div", { "class": "tl-body" }, [btn, det])]));
      });
      host.appendChild(ol);
    }
    function drawLanes(W) {
      var L = 132, R = 14, T = 30, RH = 54, H = T + D.groups.length * RH + 30;
      var y0 = D.tl_from, y1 = D.tl_to, brk = D.tl_break, f = 0.22;   // the years before the break get a fifth of the width
      var X = function (y) {
        var span = W - L - R;
        if (y <= brk) return L + span * f * (y - y0) / (brk - y0);
        return L + span * f + span * (1 - f) * (y - brk) / (y1 - brk);
      };
      var svg = s("svg", { viewBox: "0 0 " + W + " " + H, width: W, height: H, role: "group", "aria-label": "Timeline of RISC-V ratifications, " + y0 + " to " + (y1 - 1) + ", one lane per kind of specification. Use the arrow keys to move between events.", "class": "tl-svg" }, host);
      for (var y = y0; y <= y1; y++) {
        if (y < brk && (y - y0) % 2) continue;
        s("line", { x1: X(y), x2: X(y), y1: T - 6, y2: H - 30, stroke: "var(--line)", "stroke-width": 1 }, svg);
        if (y < y1) s("text", { x: X(y + (y >= brk ? 0.5 : 0)), y: H - 12, "text-anchor": y >= brk ? "middle" : "start", "class": "svgm", text: y }, svg);
      }
      s("path", { d: "M" + (X(brk) - 4) + " " + (H - 26) + "l4 -8l4 8", fill: "none", stroke: "var(--mut)", "stroke-width": 1.2 }, svg);
      s("text", { x: L, y: 14, "class": "svgm", text: "Scale stretched from " + brk + " on (the caret), where most ratifications fall" }, svg);
      D.groups.forEach(function (g, i) {
        var yy = T + i * RH + RH / 2;
        s("text", { x: L - 10, y: yy + 4, "text-anchor": "end", "class": "svgt", text: g.name, style: "font-size:12px" }, svg);
        s("line", { x1: L, x2: W - R, y1: yy, y2: yy, stroke: g.col, "stroke-width": 2, opacity: 0.45 }, svg);
      });
      var last = {}, nodes = [];
      evs.forEach(function (e, i) {
        var yy = T + GIDX[e.group] * RH + RH / 2, x = X(yr(e));
        var g = s("g", { "class": "tl-ev", tabindex: i === sel ? "0" : "-1", role: "button", "aria-label": when(e) + ", " + GROUP[e.group].name + ": " + e.short }, svg);
        s("circle", { cx: x, cy: yy, r: 13, fill: "transparent" }, g);
        s("circle", { cx: x, cy: yy, r: 6, fill: GROUP[e.group].col, stroke: "var(--fg)", "stroke-width": 1.2, "class": "tl-dot" }, g);
        var w = textW(e.short, 11), slots = [yy - 11, yy + 21];
        for (var k = 0; k < 2; k++) {
          var key = e.group + k, prev = last[key];
          if (prev === undefined || x - w / 2 > prev + 4) {
            if (x + w / 2 > W - 2 || x - w / 2 < L - 4) break;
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
          evs.forEach(function (f2, j) { if (GIDX[f2.group] === GIDX[e.group] + dl) { var dd = Math.abs(yr(f2) - yr(e)); if (dd < bd) { bd = dd; best = j; } } });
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

  /* ---------- the cores table: filters and sortable columns ---------- */
  function Cores(host) {
    var CLS = {}; D.segments.forEach(function (g) { CLS[g.id] = g.name; });
    var cols = [
      { k: "name", t: "Core" }, { k: "org", t: "From" }, { k: "cls", t: "Class" }, { k: "isa", t: "ISA" },
      { k: "pipe", t: "Pipeline" }, { k: "lic", t: "Licence" }, { k: "cm", t: "CoreMark/MHz", num: true }
    ];
    var sortK = "cls", dir = 1, f = { cls: "", kind: "", lic: "" };
    var order = D.segments.map(function (g) { return g.id; });
    var bar = h("div", { "class": "co-f", role: "group", "aria-label": "Filter the cores" });
    function select(key, label, opts) {
      var id = "co-" + key, sl = h("select", { id: id });
      sl.appendChild(h("option", { value: "", text: "All" }));
      opts.forEach(function (o) { sl.appendChild(h("option", { value: o[0], text: o[1] })); });
      sl.addEventListener("change", function () { f[key] = sl.value; render(); });
      bar.appendChild(h("label", { "for": id, "class": "co-l" }, [h("span", { text: label }), sl]));
    }
    select("cls", "Class", D.segments.map(function (g) { return [g.id, g.name]; }));
    select("kind", "Source", [["open", "Open source"], ["commercial", "Commercial IP"]]);
    var lics = []; D.cores.forEach(function (c) { if (lics.indexOf(c.licf) < 0) lics.push(c.licf); });
    select("lic", "Licence", lics.sort().map(function (l) { return [l, l]; }));
    var sortSel = h("select", { id: "co-sort" });
    cols.forEach(function (c) { sortSel.appendChild(h("option", { value: c.k, text: c.t })); });
    sortSel.value = sortK;
    sortSel.addEventListener("change", function () { sortK = sortSel.value; dir = sortK === "cm" ? -1 : 1; render(); });
    bar.appendChild(h("label", { "for": "co-sort", "class": "co-l" }, [h("span", { text: "Sort by" }), sortSel]));
    var count = h("p", { "class": "co-n", "aria-live": "polite" });
    host.appendChild(bar); host.appendChild(count);
    var tw = h("div", { "class": "tw", tabindex: "0", role: "region", "aria-label": "Cores table, scrolls sideways" });
    var t = h("table", { "class": "co-t" });
    t.appendChild(h("caption", { "class": "sr", text: "RISC-V cores, open and commercial. Column headers sort the table." }));
    var hr = h("tr"), ths = [];
    cols.forEach(function (c) {
      var b = h("button", { type: "button", "class": "co-s", text: c.t });
      b.addEventListener("click", function () { if (sortK === c.k) dir = -dir; else { sortK = c.k; dir = c.num ? -1 : 1; } render(); });
      var th = h("th", { scope: "col", "class": c.num ? "r" : "" }, [b]);
      ths.push([th, c]); hr.appendChild(th);
    });
    hr.appendChild(h("th", { scope: "col", text: "Sources" }));
    t.appendChild(h("thead", {}, [hr]));
    var tb = h("tbody"); t.appendChild(tb); tw.appendChild(t); host.appendChild(tw);
    function key(c, k) {
      if (k === "cls") return order.indexOf(c.cls) * 1000 + (c.kind === "open" ? 0 : 500);
      if (k === "cm") return c.cm == null ? -1 : c.cm;
      return String(c[k]).toLowerCase();
    }
    function render() {
      var rows = D.cores.filter(function (c) { return (!f.cls || c.cls === f.cls) && (!f.kind || c.kind === f.kind) && (!f.lic || c.licf === f.lic); });
      rows.sort(function (a, b) {
        var x = key(a, sortK), y = key(b, sortK);
        if (sortK === "cm") { if (x < 0 && y >= 0) return 1; if (y < 0 && x >= 0) return -1; }
        return (x < y ? -1 : x > y ? 1 : (a.name < b.name ? -1 : 1)) * dir;
      });
      sortSel.value = sortK;
      ths.forEach(function (p) { p[0].setAttribute("aria-sort", p[1].k === sortK ? (dir > 0 ? "ascending" : "descending") : "none"); });
      clear(tb);
      rows.forEach(function (c) {
        var tr = h("tr", { id: "core-" + c.id, "class": c.kind === "open" ? "co-open" : "co-ip" });
        var nm = c.url ? '<a href="' + esc(c.url) + '">' + esc(c.name) + "</a>" : esc(c.name);
        tr.appendChild(h("th", { scope: "row", html: nm + '<span class="co-k">' + (c.kind === "open" ? "open source" : "commercial IP") + "</span>" }));
        tr.appendChild(h("td", { "data-l": "From", text: c.org }));
        tr.appendChild(h("td", { "data-l": "Class", text: CLS[c.cls] }));
        tr.appendChild(h("td", { "data-l": "ISA", "class": "mono", text: c.isa }));
        tr.appendChild(h("td", { "data-l": "Pipeline", text: c.pipe }));
        tr.appendChild(h("td", { "data-l": "Licence", text: c.lic }));
        tr.appendChild(h("td", { "data-l": "CoreMark/MHz", "class": "r", html: c.cm == null ? '<span class="co-na">not published</span>' : esc(c.cm) + (c.cmnote ? '<span class="co-k">' + esc(c.cmnote) + "</span>" : "") }));
        tr.appendChild(h("td", { "data-l": "Sources", html: cites((c.src || []).concat(c.src_cm || []).filter(function (k, i, a) { return a.indexOf(k) === i; })).trim() }));
        tb.appendChild(tr);
      });
      count.textContent = rows.length === D.cores.length ? "Showing all " + rows.length + " cores." : "Showing " + rows.length + " of " + D.cores.length + " cores.";
    }
    render();
    // a link to a row (from the map) clears the filters first, so the row exists
    window.addEventListener("hashchange", function () {
      var id = location.hash.slice(1);
      if (id.indexOf("core-") === 0 && !document.getElementById(id)) {
        f = { cls: "", kind: "", lic: "" }; bar.querySelectorAll("select").forEach(function (x) { x.value = ""; }); render();
        var r = document.getElementById(id); if (r) r.scrollIntoView({ block: "center" });
      }
    });
  }

  /* ---------- published CoreMark/MHz for open cores ---------- */
  function CoreMark(host) {
    var rows = D.cores.filter(function (c) { return c.kind === "open" && c.cm != null; }).sort(function (a, b) { return b.cm - a.cm; });
    function draw() {
      clear(host);
      var W = host.clientWidth || 360, narrow = W < 560, L = narrow ? 0 : 150, R = 64, RH = narrow ? 44 : 30, T = 8;
      var max = Math.ceil(Math.max.apply(null, rows.map(function (c) { return c.cm; })));
      var H = T + rows.length * RH + 26;
      var X = function (v) { return L + (W - L - R) * v / max; };
      var svg = s("svg", { viewBox: "0 0 " + W + " " + H, width: W, height: H, role: "img", "class": "cm-svg",
        "aria-label": "Published CoreMark per MHz for open cores: " + rows.map(function (c) { return c.name + " " + c.cm; }).join("; ") + "." }, host);
      for (var v = 0; v <= max; v++) {
        s("line", { x1: X(v), x2: X(v), y1: T, y2: H - 22, stroke: "var(--line)" }, svg);
        s("text", { x: X(v), y: H - 6, "text-anchor": "middle", "class": "svgm", text: v }, svg);
      }
      rows.forEach(function (c, i) {
        var y = T + i * RH, by = narrow ? y + 18 : y + 6, bh = narrow ? 16 : 18;
        s("text", { x: narrow ? 0 : L - 8, y: narrow ? y + 13 : y + 19, "text-anchor": narrow ? "start" : "end", "class": "svgt", text: c.name + (c.cmnote ? " (" + c.cmnote + ")" : ""), style: "font-size:12px" }, svg);
        s("rect", { x: X(0), y: by, width: Math.max(1, X(c.cm) - X(0)), height: bh, rx: 2, fill: "var(--c-ok)", "fill-opacity": 0.85 }, svg);
        s("text", { x: X(c.cm) + 6, y: by + bh - 4, "class": "svgt mono", text: c.cm, style: "font-size:12px" }, svg);
      });
    }
    draw();
    var note = h("p", { "class": "src", html: "Each value as its project publishes it: " + rows.map(function (c) { return esc(c.name) + cites(c.src_cm); }).join("; ") + ". Compilers, flags, memory systems and configurations differ, so this is a list of published figures, not a ranking. BRV32P is not on it: its CoreMark has not been measured yet." });
    host.parentNode.insertBefore(note, host.nextSibling);
    U.onResize(host, draw);
  }

  var mp = $("#map"); if (mp) LandMap(mp);
  var tl = $("#rat-tl"); if (tl) U.onVisible(tl, function () { Timeline(tl); });
  var co = $("#cores"); if (co) Cores(co);
  var cm = $("#cm"); if (cm) U.onVisible(cm, function () { CoreMark(cm); });
})();
