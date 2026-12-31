// inspector.js — the AI's eyes INSIDE every frame, including cross-origin
// iframes that evaluate_script (same-origin policy) can never reach, plus
// HttpOnly cookies (invisible to all page JS).
//
// AI surface (call via MCP evaluate_script, from any page):
//   await window.__baInspect()                 // array: one report per iframe
//   await window.__baInspect("#pay-widget", 3) // one iframe's subtree, depth 3
//   await window.__baCookies()                 // ALL cookies incl. HttpOnly
//   await window.__baCookies("accounts.com")   // filtered by domain
//
// Mechanics: child-frame content scripts answer postMessage queries (cross-
// origin safe by design); the top-frame content script injects the two page-
// realm functions via exportFunction; HttpOnly cookies come from the
// background page (cookies permission) over a DOM side channel.
(() => {
  const IS_TOP = window.top === window;

  function snapshot(selector, depth) {
    const root = selector ? document.querySelector(selector) : document.body;
    if (!root) return { error: "no root for " + (selector || "body") };
    const walk = (el, d) => {
      if (!el || d < 0) return null;
      const n = { t: el.tagName };
      if (el.id) n.id = el.id;
      if (el.className && typeof el.className === "string") n.c = el.className.slice(0, 60);
      const onlyText = el.childNodes && el.childNodes.length === 1 && el.childNodes[0].nodeType === 3;
      if (onlyText) n.x = el.textContent.trim().slice(0, 120);
      const ai = el.getAttribute && (el.getAttribute("aria-label") || el.getAttribute("placeholder"));
      if (ai) n.a = String(ai).slice(0, 60);
      if (d > 0 && el.children) {
        const kids = [];
        for (const c of el.children) { const k = walk(c, d - 1); if (k) kids.push(k); }
        if (kids.length) n.k = kids.slice(0, 40);
      }
      return n;
    };
    return {
      url: location.href.slice(0, 200),
      origin: location.origin,
      title: document.title.slice(0, 120),
      ready: document.readyState,
      tree: walk(root, depth == null ? 2 : depth),
      forms: [...document.querySelectorAll("input,select,textarea,button")].slice(0, 60).map(e => ({
        t: e.tagName, id: e.id || null, n: e.name || null, ty: e.type || null,
        v: e.type === "password" ? "(hidden)" : String(e.value || "").slice(0, 40),
        vis: !!(e.offsetWidth || e.offsetHeight),
      })),
      links: [...document.querySelectorAll("a[href]")].slice(0, 40).map(a => ({
        x: (a.textContent || "").trim().slice(0, 50), h: a.href.slice(0, 150),
      })),
    };
  }

  // every frame (top included, so nested iframes of iframes all answer):
  // answer inspection queries addressed to this frame's window
  window.addEventListener("message", (e) => {
    if (!e.data || !e.data.__baIQ || !e.source) return;
    let payload;
    try { payload = snapshot(e.data.s, e.data.d); } catch (err) { payload = { error: String(err) }; }
    try { e.source.postMessage({ __baIR: 1, payload }, "*"); } catch (err) { /* gone */ }
  });

  if (!IS_TOP) return;

  // ---- top frame only: inject the page-realm API the AI calls --------------
  // injected as a real page script (not exportFunction) so its promises are
  // page-realm objects — cross-realm promises throw "Permission denied: then"
  try {
    const inspectSrc = `(async function (sel, depth, timeout) {
      timeout = timeout || 700;
      const replies = [];
      const tag = "__baIR";
      const onMsg = (e) => { if (e.data && e.data[tag]) replies.push(e.data.payload); };
      window.addEventListener("message", onMsg);
      const frames = document.querySelectorAll("iframe");
      frames.forEach((f) => {
        try { f.contentWindow.postMessage({ __baIQ: 1, s: sel || null, d: depth == null ? 2 : depth }, "*"); } catch (err) {}
      });
      const t0 = Date.now();
      while (replies.length < frames.length && Date.now() - t0 < timeout) {
        await new Promise((r) => setTimeout(r, 60));
      }
      window.removeEventListener("message", onMsg);
      return replies;
    })`;

    const cookiesSrc = `(async function (domain) {
      const Q = "ba-cookies-q", R = "ba-cookies-r";
      document.documentElement.removeAttribute(R);
      document.dispatchEvent(new CustomEvent(Q, { detail: domain || "" }));
      const t0 = Date.now();
      while (Date.now() - t0 < 2000) {
        const m = document.documentElement.getAttribute(R);
        if (m !== null) {
          document.documentElement.removeAttribute(R);
          try { return JSON.parse(m); } catch (e) { return { error: "parse: " + e }; }
        }
        await new Promise((r) => setTimeout(r, 50));
      }
      return { error: "cookie bridge timeout" };
    })`;

    const inject = document.createElement("script");
    inject.textContent =
      "window.__baInspect = " + inspectSrc + ";" +
      "window.__baCookies = " + cookiesSrc + ";";
    (document.head || document.documentElement).appendChild(inject);
    inject.remove();
  } catch (e) { /* injection best-effort */ }

  // HttpOnly-cookie bridge: page realm asks via CustomEvent, we ask the
  // background (cookies permission), we answer via a DOM attribute
  document.addEventListener("ba-cookies-q", async (e) => {
    let list = [];
    try {
      const dom = (e.detail && String(e.detail)) || null;
      const msg = await browser.runtime.sendMessage({ baCookies: dom });
      list = msg || [];
    } catch (err) {
      list = [{ error: String(err) }];
    }
    document.documentElement.setAttribute(
      "ba-cookies-r",
      JSON.stringify(list).slice(0, 100000));
  });
})();
