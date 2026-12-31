// Anti-fingerprinting: some bot detectors probe http://127.0.0.1:<debug-port> from
// page JS and distinguish "refused" from "a remote-debugger protocol answered"
// (classic CDP/Marionette detection). We cancel webRequests from PAGES to
// loopback addresses so every probe behaves as if nothing is listening.
//
// Exemptions (v2): requests originating from OUR OWN extension (moz-extension://
// origin — pacing.js talks to the guardian daemon on 127.0.0.1:2827) and
// top-level main_frame navigations (the driver may legitimately point the worker
// at a local test server; the probe threat-model is subresource timing, and a
// page that navigates itself away to loopback destroys itself).
// The MCP's own TCP connections are out-of-browser and unaffected.
try {
  browser.webRequest.onBeforeRequest.addListener(
    function (details) {
      if (details.originUrl && details.originUrl.startsWith("moz-extension:")) return {};
      if (details.type === "main_frame") return {};
      return { cancel: true };
    },
    { urls: [
        "http://127.0.0.1/*", "http://localhost/*", "http://[::1]/*",
        "https://127.0.0.1/*", "https://localhost/*", "https://[::1]/*",
        "ws://127.0.0.1/*", "ws://localhost/*",
        "wss://127.0.0.1/*", "wss://localhost/*",
      ] },
    ["blocking"]
  );
} catch (e) {
  // webRequest unavailable (unlikely in FF MV2) — content script patching in
  // stealth.js is the second line of defense.
}

// HttpOnly-cookie provider for inspector.js (__baCookies): the cookies API
// sees cookies page JS never will. Only ever surfaces name/host/flags and a
// truncated value — enough to debug auth state, never a full secret dump.
try {
  browser.runtime.onMessage.addListener((msg) => {
    if (!msg || msg.baCookies === undefined) return undefined;
    const dom = msg.baCookies || null;
    const q = dom ? { domain: dom } : {};
    return browser.cookies.getAll(q).then((all) =>
      all.slice(0, 200).map((c) => ({
        host: c.host || c.domain, name: c.name,
        value: String(c.value || "").slice(0, 80),
        httpOnly: !!c.httpOnly, secure: !!c.secure, session: !!c.session,
        path: c.path || "/",
        expiry: c.expirationDate ? new Date(c.expirationDate * 1000).toISOString() : null,
      })));
  });
} catch (e) { /* cookies API unavailable */ }
