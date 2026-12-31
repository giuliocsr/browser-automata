// tripwire.js — challenge-page detector (runs at document_idle, top frame only).
// One report per load: challenge=true/false. pacing.js turns a challenge report
// into a long domain freeze (+notification+log); a clean report on a domain
// frozen BY a challenge means the challenge cleared (manual solve or auto-pass)
// and unfreezes it.
//
// Marker heuristics are deliberately conservative: strong Cloudflare elements
// always count; text markers count on the TITLE always, or on the body only
// when the body is SHORT (challenge pages are tiny — a 3000-word article that
// happens to contain "are you a robot" must not trip the wire).
(() => {
  try {
    if (window.top !== window) return;
    if (!/^https?:$/.test(location.protocol)) return;

    const strongEl =
      document.querySelector('#challenge-form, #challenge-running, [id^="cf-chl"]') ||
      Array.from(document.querySelectorAll('iframe[src]')).find((f) =>
        /challenges\.cloudflare\.com\/cdn-cgi\/challenge-platform/.test(f.src));

    const MARKERS = [
      /just a moment/i, /checking your browser/i, /verify you are human/i,
      /are you a robot/i, /press (&|and) hold/i, /pardon our interruption/i,
      /unusual traffic/i, /ddos protection/i, /request blocked/i,
      /attention required/i, /needs to review the security/i,
      /access denied[^\n]{0,40}(error|reference)\s*1[0-9]/i,
      /blocked[^\n]{0,30}(robot|automated)/i,
    ];
    const title = (document.title || "").toLowerCase();
    const bodyText = document.body ? document.body.innerText || "" : "";
    const shortBody = bodyText.length > 0 && bodyText.length < 2500;
    const textHit =
      MARKERS.some((rx) => rx.test(title)) ||
      (shortBody && MARKERS.some((rx) => rx.test(bodyText)));

    if (strongEl || textHit) {
      browser.runtime.sendMessage({ fftrip: "challenge", url: location.href });
    } else {
      browser.runtime.sendMessage({ fftrip: "clean", url: location.href });
    }
  } catch (e) { /* never break the page */ }
})();
