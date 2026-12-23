// Shelfwright's reader script. It runs in its own script world; the book's scripts are disabled.
// It lays the chapter out in pages (CSS columns) or one scroll, tracks the reading position as a
// character offset into the chapter's text, draws highlights, and reports selections and links.
(function () {
  "use strict";
  if (window.sw) { return; }
  const post = (name, body) => {
    try { window.webkit.messageHandlers[name].postMessage(body); } catch (e) {}
  };
  const state = { settings: null, paged: true, page: 0, pages: 1, pageWidth: 0, pending: null, ready: false };

  // Text nodes of the body, in order, with their starting offsets.
  function textNodes() {
    const nodes = [];
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
    let offset = 0, n;
    while ((n = walker.nextNode())) {
      nodes.push({ node: n, start: offset });
      offset += n.nodeValue.length;
    }
    return { nodes, length: offset };
  }

  function offsetOf(node, inNode) {
    const { nodes } = textNodes();
    for (const t of nodes) { if (t.node === node) { return t.start + inNode; } }
    // An element boundary: count the text before it.
    const range = document.createRange();
    range.setStart(document.body, 0);
    try { range.setEnd(node, inNode); } catch (e) { return 0; }
    return range.toString().length;
  }

  function pointAt(offset) {
    const { nodes } = textNodes();
    for (const t of nodes) {
      if (offset <= t.start + t.node.nodeValue.length) {
        return { node: t.node, offset: Math.max(0, Math.min(t.node.nodeValue.length, offset - t.start)) };
      }
    }
    const last = nodes[nodes.length - 1];
    return last ? { node: last.node, offset: last.node.nodeValue.length } : null;
  }

  function rectFor(offset) {
    const p = pointAt(offset);
    if (!p) { return null; }
    const range = document.createRange();
    range.setStart(p.node, p.offset);
    range.setEnd(p.node, Math.min(p.node.nodeValue.length, p.offset + 1));
    const rects = range.getClientRects();
    return rects.length ? rects[0] : (p.node.parentElement ? p.node.parentElement.getBoundingClientRect() : null);
  }

  // After layout. Timers, not animation frames: WebKit pauses frames in windows that are covered.
  function later(fn) { setTimeout(fn, 40); }

  function scroller() { return document.scrollingElement || document.documentElement; }

  function measure() {
    const el = scroller();
    if (state.paged) {
      state.pageWidth = window.innerWidth;
      state.pages = Math.max(1, Math.round(el.scrollWidth / state.pageWidth));
      state.page = Math.max(0, Math.min(state.pages - 1, Math.round(el.scrollLeft / state.pageWidth)));
    } else {
      state.pages = Math.max(1, Math.ceil(el.scrollHeight / window.innerHeight));
      state.page = Math.round(el.scrollTop / window.innerHeight);
    }
  }

  function showPage(page) {
    const el = scroller();
    state.page = Math.max(0, Math.min(state.pages - 1, page));
    if (state.paged) { el.scrollLeft = state.page * state.pageWidth; } else { el.scrollTop = state.page * window.innerHeight; }
    report();
  }

  // The first character visible at the top left of the page.
  function firstVisibleOffset() {
    const margin = state.side || (state.settings ? state.settings.margin : 40);
    const x = state.paged ? margin + 4 : window.innerWidth / 2;
    for (let y = 30; y < window.innerHeight - 20; y += 18) {
      const pos = document.caretPositionFromPoint ? document.caretPositionFromPoint(x, y) : null;
      if (pos && pos.offsetNode && pos.offsetNode.nodeType === Node.TEXT_NODE) { return offsetOf(pos.offsetNode, pos.offset); }
      const range = document.caretRangeFromPoint ? document.caretRangeFromPoint(x, y) : null;
      if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
        return offsetOf(range.startContainer, range.startOffset);
      }
    }
    // Fall back to proportion.
    const total = textNodes().length;
    return Math.round(total * (state.pages > 1 ? state.page / state.pages : 0));
  }

  let reportTimer = null;
  function report() {
    clearTimeout(reportTimer);
    reportTimer = setTimeout(() => {
      measure();
      const total = textNodes().length;
      const offset = firstVisibleOffset();
      post("relocated", { offset, length: total, page: state.page, pages: state.pages });
    }, 60);
  }

  function goToOffset(offset) {
    measure();
    const r = rectFor(offset);
    if (!r) { showPage(0); return; }
    const el = scroller();
    if (state.paged) {
      const absolute = r.left + el.scrollLeft;
      showPage(Math.floor(absolute / state.pageWidth));
    } else {
      el.scrollTop = Math.max(0, r.top + el.scrollTop - 40);
      report();
    }
  }

  function applySettings(s) {
    state.settings = s;
    state.paged = s.layout === "paged";
    let style = document.getElementById("sw-style");
    if (!style) {
      style = document.createElement("style");
      style.id = "sw-style";
      (document.head || document.documentElement).appendChild(style);
    }
    const w = window.innerWidth, h = window.innerHeight;
    const columns = state.paged && w > 1100 ? 2 : 1;
    // Keep a comfortable measure: a single column never gets wider than about 680 px.
    const side = columns === 1 ? Math.max(s.margin, Math.floor((w - 680) / 2)) : s.margin;
    const gap = columns === 1 ? side * 2 : s.margin * 2;
    const columnWidth = Math.floor((w - side * 2 - gap * (columns - 1)) / columns);
    state.side = side;
    const font = s.font ? `font-family: ${s.font} !important;` : "";
    style.textContent = `
      :root { color-scheme: ${s.dark ? "dark" : "light"}; }
      html { background: ${s.background} !important; ${state.paged ? `height: ${h}px !important; overflow: hidden !important;` : "overflow-x: hidden !important;"} }
      body {
        background: transparent !important; color: ${s.text} !important;
        font-size: ${s.fontSize}% !important; line-height: ${s.lineHeight} !important;
        margin: 0 !important; box-sizing: border-box !important;
        ${state.paged
          ? `height: ${h}px !important; padding: ${s.verticalMargin}px ${side}px !important; column-width: ${columnWidth}px !important; column-gap: ${gap}px !important; column-fill: auto !important; max-width: none !important;`
          : `padding: ${s.verticalMargin}px ${Math.max(s.margin, (w - 760) / 2)}px !important; max-width: none !important;`}
      }
      body * { ${font} color: inherit !important; background-color: transparent !important; max-width: 100% !important; }
      p, li, blockquote, dd { line-height: inherit !important; }
      a { color: ${s.link} !important; }
      img, svg, video { max-width: 100% !important; max-height: ${h - s.verticalMargin * 2 - 10}px !important; object-fit: contain; break-inside: avoid; }
      mark.sw-hl { background: ${s.highlight} !important; color: inherit !important; border-radius: 2px; }
      mark.sw-hl.sw-note { box-shadow: inset 0 -2px 0 ${s.link}; }
      mark.sw-find { background: ${s.find} !important; color: inherit !important; border-radius: 2px; }
      ::selection { background: ${s.selection}; }
      ${s.extraCSS || ""}
    `;
    later(() => { measure(); report(); });
  }

  function unwrap(selector) {
    document.querySelectorAll(selector).forEach((m) => {
      const parent = m.parentNode;
      while (m.firstChild) { parent.insertBefore(m.firstChild, m); }
      parent.removeChild(m);
      parent.normalize();
    });
  }

  // Wraps the text between two offsets in <mark> elements.
  function wrap(start, end, cls, id) {
    const { nodes } = textNodes();
    const marks = [];
    for (const t of nodes) {
      const len = t.node.nodeValue.length;
      const s = Math.max(start, t.start), e = Math.min(end, t.start + len);
      if (e <= s) { continue; }
      let node = t.node;
      const localStart = s - t.start, localEnd = e - t.start;
      if (localEnd < node.nodeValue.length) { node.splitText(localEnd); }
      if (localStart > 0) { node = node.splitText(localStart); }
      if (!node.nodeValue.trim().length && node.nodeValue.length < 3) { continue; }
      const mark = document.createElement("mark");
      mark.className = cls;
      if (id !== undefined) { mark.dataset.id = id; }
      node.parentNode.insertBefore(mark, node);
      mark.appendChild(node);
      marks.push(mark);
    }
    return marks;
  }

  function setHighlights(list) {
    unwrap("mark.sw-hl");
    for (const h of list) { wrap(h.start, h.end, "sw-hl" + (h.note ? " sw-note" : ""), h.id); }
  }

  function find(text, near) {
    unwrap("mark.sw-find");
    if (!text) { return false; }
    const { nodes, length } = textNodes();
    const all = nodes.map((t) => t.node.nodeValue).join("").toLowerCase();
    const needle = text.toLowerCase();
    let best = -1, distance = Infinity, i = all.indexOf(needle);
    while (i >= 0) {
      const d = Math.abs(i - near);
      if (d < distance) { best = i; distance = d; }
      i = all.indexOf(needle, i + 1);
    }
    if (best < 0) { return false; }
    wrap(best, best + needle.length, "sw-find");
    goToOffset(best);
    void length;
    return true;
  }

  function selectionInfo() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount) { return null; }
    const r = sel.getRangeAt(0);
    const start = offsetOf(r.startContainer, r.startOffset);
    const end = offsetOf(r.endContainer, r.endOffset);
    if (end <= start) { return null; }
    return { start, end, text: sel.toString() };
  }

  document.addEventListener("selectionchange", () => {
    clearTimeout(state.selTimer);
    state.selTimer = setTimeout(() => post("selection", selectionInfo()), 120);
  });

  document.addEventListener("click", (event) => {
    // Clicks near the left or right edge turn the page (not on links, not while selecting).
    const sel = window.getSelection();
    const onLink = event.target.closest && event.target.closest("a[href]");
    if (state.paged && !onLink && (!sel || sel.isCollapsed)) {
      if (event.clientX < window.innerWidth * 0.14) { post("turn", { direction: -1 }); return; }
      if (event.clientX > window.innerWidth * 0.86) { post("turn", { direction: 1 }); return; }
    }
    const mark = event.target.closest && event.target.closest("mark.sw-hl");
    if (mark && mark.dataset.id) { post("highlight", { id: Number(mark.dataset.id) }); }
    const link = event.target.closest && event.target.closest("a[href]");
    if (link) {
      event.preventDefault();
      post("link", { href: link.href });
    }
  }, true);

  window.addEventListener("resize", () => {
    if (!state.settings) { return; }
    const keep = firstVisibleOffset();
    applySettings(state.settings);
    later(() => goToOffset(keep));
  });

  if (!state.paged) {
    window.addEventListener("scroll", () => report(), { passive: true });
  }

  window.sw = {
    setup(settings, offset, highlights) {
      applySettings(settings);
      if (highlights) { setHighlights(highlights); }
      later(() => {
        if (offset === -1) { measure(); showPage(state.pages - 1); } else { goToOffset(offset || 0); }
        if (!state.paged) { window.addEventListener("scroll", () => report(), { passive: true }); }
        state.ready = true;
      });
    },
    settings(settings) {
      const keep = firstVisibleOffset();
      applySettings(settings);
      later(() => goToOffset(keep));
    },
    next() {
      measure();
      if (state.paged) {
        if (state.page >= state.pages - 1) { return false; }
        showPage(state.page + 1);
        return true;
      }
      const el = scroller();
      if (el.scrollTop + window.innerHeight >= el.scrollHeight - 4) { return false; }
      el.scrollTop += window.innerHeight - 60;
      report();
      return true;
    },
    prev() {
      measure();
      if (state.paged) {
        if (state.page <= 0) { return false; }
        showPage(state.page - 1);
        return true;
      }
      const el = scroller();
      if (el.scrollTop <= 0) { return false; }
      el.scrollTop -= window.innerHeight - 60;
      report();
      return true;
    },
    goToOffset,
    goToFragment(id) {
      const el = document.getElementById(id) || document.querySelector(`[name="${CSS.escape(id)}"]`);
      if (!el) { showPage(0); return; }
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, null);
      const first = walker.nextNode();
      goToOffset(first ? offsetOf(first, 0) : offsetOf(el, 0));
    },
    highlights: setHighlights,
    selection: selectionInfo,
    clearSelection() { const s = window.getSelection(); if (s) { s.removeAllRanges(); } },
    find,
    clearFind() { unwrap("mark.sw-find"); },
    textAt(offset, length) {
      const { nodes } = textNodes();
      return nodes.map((t) => t.node.nodeValue).join("").substr(offset, length || 120);
    },
    location() { measure(); return { offset: firstVisibleOffset(), page: state.page, pages: state.pages, length: textNodes().length }; },
  };
  post("ready", {});
})();
