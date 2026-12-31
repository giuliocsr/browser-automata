// pacing.js — velocity discipline as code (enforced in-tool).
//
// What was convention ("3-8s varied gaps, ~25 pages/domain, stop on first
// soft-block") is now a gate every top-level navigation passes, regardless of
// who drives (MCP, mctl, anything):
//
//   gap     : per-domain varied 3-8s since the last main_frame to that domain,
//             plus a small global floor. Enforced by SUSPENDING the request
//             (async blocking webRequest, Firefox-only) so the driver simply
//             sees a slightly slower page. If suspension is unsupported we
//             fall back to redirecting to gate.html for the wait.
//   budget  : sliding-window count of main_frame loads per domain (default 25
//             per 12h); over budget -> the domain is frozen for hours and
//             navigations land on gate.html (visible, machine-readable state).
//   tripwire: 403/429/503 main_frame responses (http wall) and challenge DOMs
//             detected by tripwire.js (cloudflare "Just a moment",
//             press-and-hold, recaptcha walls...) freeze the domain for hours,
//             notify the user, and are logged to the guardian daemon.
//
// State lives in storage.local and is mirrored to the guardian
// (127.0.0.1:2827) so freezes survive worker relaunches (captcha handoff)
// and the AI session can read them:  curl http://127.0.0.1:2827/status
//
// NEVER auto-solves challenges — a challenge means the velocity budget was
// blown; the freeze IS the correct reaction. (Manual solves happen through
// the handoff flow, which unfreezes on the "cleared" report.)
"use strict";

const GUARDIAN = "http://127.0.0.1:2827";
const WINDOW_MS = () => S.cfg.window_hours * 3600e3;

const DEFAULT_CFG = {
  // OBSERVE MODE (default, user policy 2026-12-31): the tool counts, detects
  // and reports everything, and hands captchas to the human — but never
  // slows or blocks itself. The SITE decides what is bot behavior.
  // Set "enforce": true to restore self-gating (gaps/budget/freezes).
  enforce: false,
  min_gap_ms: 3000, max_gap_ms: 8000, global_gap_ms: 1500,
  budget: 25, window_hours: 12,
  cooldown_http_hours: 3, cooldown_challenge_hours: 12, cooldown_budget_hours: 6,
  // domains where we are an authenticated, trusted first-party user and paging
  // around is normal human behavior (email, accounts, code hosting...).
  // NOTE: example.net is deliberately NOT here — it is the paced probe target
  // the launcher uses to verify the gate itself (mctl.py health).
  unlimited: [
    "google.com", "youtube.com", "github.com", "gitlab.com", "mozilla.org",
    "example.com", "example.org", "sannysoft.com",
    "localhost", "127.0.0.1", "mozilla.com", "firefox.com",
  ],
};

const S = { cfg: Object.assign({}, DEFAULT_CFG), domains: {}, lastAnyNav: 0, mode: "redirect", booted: false };

const MULTILABEL = new Set([
  "co.uk", "org.uk", "gov.uk", "ac.uk", "co.jp", "or.jp", "ne.jp", "go.jp",
  "com.au", "net.au", "org.au", "gov.au", "edu.au", "com.br", "com.mx",
  "co.nz", "co.in", "co.za", "com.tr", "com.cn", "com.tw", "com.hk",
  "com.sg", "co.kr",
]);

function domainKey(host) {
  host = (host || "").toLowerCase().replace(/^www\./, "");
  if (!host) return "";
  if (host === "localhost" || /^\d+\.\d+\.\d+\.\d+$/.test(host) || host.includes(":")) return host;
  const parts = host.split(".");
  if (parts.length <= 2) return host;
  const last2 = parts.slice(-2).join(".");
  if (MULTILABEL.has(last2) && parts.length >= 3) return parts.slice(-3).join(".");
  return last2;
}

function rand(min, max) { return min + Math.floor(Math.random() * (max - min + 1)); }

function stateFor(d) {
  if (!S.domains[d]) S.domains[d] = { navs: [], lastNav: 0, frozenUntil: 0, freezeReason: "", wasChallenge: false, overrides: 0 };
  return S.domains[d];
}

function prune(st, now) {
  const cut = now - WINDOW_MS();
  while (st.navs.length && st.navs[0] < cut) st.navs.shift();
}

function save() {
  browser.storage.local.set({ pacing: { cfg: S.cfg, domains: S.domains, lastAnyNav: S.lastAnyNav, mode: S.mode } });
}

// near-live observability for the AI session (curl :2827/status) without a
// POST per navigation: push at most one nav-state update every 3s
let lastNavPush = 0;
function pushNavState(d) {
  const now = Date.now();
  if (now - lastNavPush < 3000) return;
  lastNavPush = now;
  event("nav", { domain: d });
}

function notify(domain, reason) {
  try {
    browser.notifications.create("ff-auto-" + domain, {
      type: "basic",
      title: "ff-auto tripwire: " + domain,
      message: reason + " — domain frozen, back off (see gate page)",
    });
  } catch (e) { /* notifications unavailable — guardian also notify-sends */ }
}

async function guardian(path, body) {
  try {
    const r = await fetch(GUARDIAN + path, {
      method: body ? "POST" : "GET",
      headers: { "Content-Type": "application/json" },
      body: body ? JSON.stringify(body) : undefined,
    });
    return r.ok ? r.json() : null;
  } catch (e) { return null; }
}

async function event(type, extra) {
  const ev = Object.assign({ type, worker: FF_SLOT, t: Date.now(), state: { domains: S.domains, mode: S.mode } }, extra || {});
  const resp = await guardian("/event", ev);
  if (resp && resp.state && resp.state.domains) mergeRemote(resp.state.domains);
}

// adopt remote freezes newer than ours (survives extension reinstalls, e.g.
// the captcha-handoff relaunch — without this the fresh install would
// happily re-hammer a domain we just got blocked on)
function mergeRemote(remote) {
  for (const d of Object.keys(remote)) {
    const r = remote[d];
    let mine = S.domains[d];
    if (!mine) { S.domains[d] = Object.assign({}, r, { navs: Array.from(new Set(r.navs || [])) }); continue; }
    // union navs across workers: N slots on one domain share ONE budget
    mine.navs = Array.from(new Set((mine.navs || []).concat(r.navs || []))).sort((a, b) => a - b);
    if ((r.frozenUntil || 0) > (mine.frozenUntil || 0)) {
      mine.frozenUntil = r.frozenUntil;
      mine.freezeReason = r.freezeReason || "";
    }
    mine.lastNav = Math.max(mine.lastNav || 0, r.lastNav || 0);
    mine.wasChallenge = !!(mine.wasChallenge || r.wasChallenge);
  }
  save();
}

function freeze(d, reason, hours, url) {
  const st = stateFor(d);
  const etype = reason.startsWith("http") ? "http-block" : reason === "budget" ? "budget" : "challenge";
  if (S.cfg.enforce) {
    if (st.frozenUntil > Date.now() && st.freezeReason === reason) return; // already frozen for this
    st.frozenUntil = Date.now() + hours * 3600e3;
    st.freezeReason = reason;
  }
  // listening layer: the event always fires (status, logs, captcha handoff);
  // the popup policy is ONE notification per captcha-window spawn, sent by
  // the handoff scripts — never from here
  event(etype, { domain: d, reason, url });
  save();
}

function unfreeze(d) {
  const st = stateFor(d);
  st.frozenUntil = 0; st.freezeReason = ""; st.wasChallenge = false; st.navs = [];
  save();
  event("cleared", { domain: d });
}

function gateUrl(target, d, st, waitMs) {
  const q = new URLSearchParams({
    target, d, w: String(waitMs || 0),
    fr: String(st.frozenUntil || 0), rs: st.freezeReason || "",
  });
  return browser.extension.getURL("gate.html") + "?" + q.toString();
}

function fromGate(details) {
  return !!(details.originUrl && details.originUrl.startsWith("moz-extension:") &&
            details.originUrl.includes("gate.html"));
}

// --- capability probe: does async blocking (request suspension) work? -------
// We issue a fetch to a dead loopback port through a listener that returns a
// Promise resolving after 400ms. If the fetch takes >=300ms the request was
// suspended (mode "suspend"); if it fails fast, Promises are ignored/cancelled
// and we must never return one from a real navigation (mode "redirect").
let probePromise = null;
async function suspensionSelfCheck() {
  const nonce = Math.random().toString(36).slice(2);
  const t0 = performance.now();
  probePromise = new Promise((res) => setTimeout(() => res({ cancel: false }), 400));
  try { await fetch(GUARDIAN + "/noop?probe=" + nonce, { cache: "no-store" }); } catch (e) { /* refused, fine */ }
  const dt = performance.now() - t0;
  probePromise = null;
  S.mode = dt >= 300 ? "suspend" : "redirect";
}

// --- the gate ----------------------------------------------------------------
function onBefore(details) {
  // capability probe FIRST: the probe fetch is an xhr, not a main_frame, so
  // this must run before the type filter or the check always reads "fast"
  if (probePromise && details.url.includes("/noop?probe=")) return probePromise;
  if (details.type !== "main_frame") return {};

  let u;
  try { u = new URL(details.url); } catch (e) { return {}; }
  if (!/^https?:$/.test(u.protocol)) return {};
  if (details.originUrl && details.originUrl.startsWith("moz-extension:")) return {};

  const now = Date.now();
  const d = domainKey(u.hostname);
  if (!d || S.cfg.unlimited.includes(d)) { S.lastAnyNav = now; save(); return {}; }

  const st = stateFor(d);
  prune(st, now);

  // observe mode: telemetry only — every navigation is counted and reported,
  // nothing is ever delayed or blocked (user policy: sites decide)
  if (!S.cfg.enforce) {
    st.navs.push(now);
    st.lastNav = now; S.lastAnyNav = now;
    save(); pushNavState(d);
    return {};
  }

  if (st.frozenUntil > now) {
    // The frozen domain's OWN pages may still reload/navigate (the challenge
    // page refreshes itself; the post-solve redirect comes from it) — gating
    // those would replace the challenge with our gate and make a manual solve
    // impossible. Only driver-originated navigations land on the gate.
    let originHost = "";
    try { originHost = domainKey(new URL(details.originUrl).hostname); } catch (e) {}
    if (originHost !== d) {
      return { redirectUrl: gateUrl(details.url, d, st, 0) };
    }
    return {};
  }
  // our own gate auto-continue already served its wait — don't recount/re-gate
  if (fromGate(details)) { S.lastAnyNav = now; save(); return {}; }
  if (st.navs.length >= S.cfg.budget) {
    freeze(d, "budget", S.cfg.cooldown_budget_hours);
    return { redirectUrl: gateUrl(details.url, d, st, 0) };
  }

  st.navs.push(now);
  const need = rand(S.cfg.min_gap_ms, S.cfg.max_gap_ms);
  let wait = Math.max(0, need - (now - st.lastNav), S.cfg.global_gap_ms - (now - S.lastAnyNav));
  st.lastNav = now; S.lastAnyNav = now;
  save();
  pushNavState(d);

  if (wait <= 50) return {};
  if (S.mode === "suspend") {
    // hard cap 12s so a bug can never wedge navigation forever
    const w = Math.min(wait, 12000);
    return new Promise((res) => setTimeout(() => res({ cancel: false }), w));
  }
  return { redirectUrl: gateUrl(details.url, d, st, wait) };
}

function onHeaders(details) {
  if (details.type !== "main_frame" || details.statusCode < 400 || details.statusCode >= 600) return {};
  let u;
  try { u = new URL(details.url); } catch (e) { return {}; }
  if (!/^https?:$/.test(u.protocol)) return {};
  const d = domainKey(u.hostname);
  if (!d || S.cfg.unlimited.includes(d)) return {};
  if ([403, 429, 503].includes(details.statusCode)) {
    freeze(d, "http " + details.statusCode + " wall", S.cfg.cooldown_http_hours, details.url);
  }
  return {};
}

browser.webRequest.onBeforeRequest.addListener(onBefore, { urls: ["<all_urls>"] }, ["blocking"]);
browser.webRequest.onHeadersReceived.addListener(onHeaders, { urls: ["<all_urls>"] }, ["blocking"]);

// --- messages: tripwire content script + gate page ---------------------------
browser.runtime.onMessage.addListener((msg) => {
  if (!msg || !msg.fftrip) return undefined;
  const d = domainKey(new URL(msg.url).hostname);
  if (!d || S.cfg.unlimited.includes(d)) return undefined;
  const st = stateFor(d);
  if (msg.fftrip === "challenge") {
    st.wasChallenge = true;
    freeze(d, "challenge page", S.cfg.cooldown_challenge_hours, msg.url);
  } else if (st.wasChallenge) {
    // a human solved it (handoff flow) or it cleared on its own — works in
    // observe mode too: wasChallenge is set by detection, not by freezing
    unfreeze(d);
  }
  return undefined;
});

function gateMsg(msg) {
  if (!msg || !msg.ffgate) return undefined;
  if (msg.ffgate === "unfreeze") unfreeze(msg.domain);
  return undefined;
}
browser.runtime.onMessage.addListener(gateMsg);

// --- boot --------------------------------------------------------------------
(async function boot() {
  const stored = await browser.storage.local.get("pacing");
  if (stored && stored.pacing) {
    Object.assign(S.cfg, stored.pacing.cfg || {});
    S.domains = stored.pacing.domains || {};
    S.lastAnyNav = stored.pacing.lastAnyNav || 0;
  }
  await suspensionSelfCheck();
  S.booted = true;
  event("boot", { mode: S.mode });
  save();
  // refresh config + adopt remote state periodically
  setInterval(async () => {
    const cfg = await guardian("/config");
    if (cfg && cfg.pacing) Object.assign(S.cfg, cfg.pacing);
    const resp = await guardian("/event", { type: "sync", t: Date.now(), state: { domains: S.domains, mode: S.mode } });
    if (resp && resp.state && resp.state.domains) mergeRemote(resp.state.domains);
  }, 10 * 60e3);
})();
