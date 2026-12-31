#!/usr/bin/env python3
"""ff-auto-guardian.py — local companion daemon for the automation workers.

Roadmap #2/#3/#6 plumbing. Every worker slot's stealth extension pushes pacing
events and state here; this daemon is the durable, out-of-browser surface:

  * machine-readable status for the driving AI session:  curl 127.0.0.1:2827/status
  * durable pacing state (freezes survive worker/extension relaunches, e.g. the
    captcha-handoff restart — extensions merge it back on boot), UNION-merged
    across workers so two slots cannot double-spend one domain's budget
  * domain->slot assignment (sticky, least-loaded) for multi-worker runs
  * user config:  ~/.config/browser-automata/pacing.json  (served at /config)
  * desktop notifications (notify-send) for tripwires
  * CAPTCHA handoff orchestration, PER SLOT: challenge -> relaunch that worker
    visible on the real screen; cleared -> relaunch it back onto Xvfb
    (debounced, never auto-solves)

Endpoints (bind 127.0.0.1 only, no secrets anywhere):
  GET  /status   full state (slots, assignments, events, frozen domains, config)
  GET  /config   pacing config for the extensions
  GET  /assign?domain=d   sticky assignment for a domain
  POST /assign   {domain} -> {slot, marionette_port, mcp}  (claims if unassigned)
  GET  /noop     probe target (always 200)
  POST /event    extension events {type, worker?, domain?, reason?, state?} -> {state}
  POST /unfreeze {domain}   admin: clear a freeze (curl-able)
  POST /handoff-back {slot} admin: force that slot back to Xvfb

POSTs are accepted only from moz-extension:// origins (the extensions) or with
no Origin at all (local curl) — pages always send an Origin header, and the
extension additionally cancels page->loopback requests at the webRequest layer.

Run by ff-auto-launch.sh / ff-auto-multi.sh under a transient systemd user unit
(ff-auto-guardian); journald captures stdout. Env: FF_MODE, FF_SLOTS,
NOTIFY_DISPLAY.
"""
import json
import os
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PORT = 2827
HERE = Path(__file__).resolve().parent
MODE = os.environ.get("FF_MODE", "xvfb")
SLOTS = max(1, int(os.environ.get("FF_SLOTS", "1")))
NOTIFY_DISPLAY = os.environ.get("NOTIFY_DISPLAY", ":0")
LOGFILE = Path("/tmp/ff-auto-guardian.log")
CONFIG_FILE = Path.home() / ".config" / "browser-automata" / "pacing.json"
START = time.time()

DEFAULT_PACING = {
    # OBSERVE MODE (user policy 2026-12-31): count/detect/report everything,
    # hand captchas over, but never self-limit. "enforce": true restores
    # self-gating (gaps, budgets, domain freezes).
    "enforce": False,
    "min_gap_ms": 3000, "max_gap_ms": 8000, "global_gap_ms": 1500,
    "budget": 25, "window_hours": 12,
    "cooldown_http_hours": 3, "cooldown_challenge_hours": 12,
    "cooldown_budget_hours": 6,
    "unlimited": [
        "google.com", "youtube.com", "github.com", "gitlab.com", "mozilla.org",
        "example.com", "example.org", "sannysoft.com",
        "localhost", "127.0.0.1", "mozilla.com", "firefox.com",
    ],
}

# CAPTCHA PLAYBOOK — hardcoded knowledge from live trials (2026-12-31), so
# any driving AI knows WHICH handoff a challenge needs without guessing:
#   reveal   = automation may stay attached; project the same session windowed
#   clean    = the challenge detects the driver's debug ports; spawn the
#              harness-free window (ff-auto-solvewindow.sh)
CAPTCHA_PLAYBOOK = {
    "recaptcha-v2-checkbox": "reveal — automation tolerated (proven live)",
    "recaptcha-v3": "reveal if a checkbox appears; usually passes silently",
    "hcaptcha": "reveal — automation tolerated",
    "turnstile-basic": "reveal — 'Just a moment' clearance interstitials pass with the harness attached (proven live); clearance cookie persists in the profile",
    "turnstile-interactive": "clean — interactive Turnstile on port-paranoid sites (4chan class) detects marionette/BiDi loopback ports and loops forever; the human solves (and submits) in the harness-free window",
    "http-403-429-wall": "reveal or clean — clearance-level; the solve persists as a cookie the driven worker inherits",
    "unknown": "try reveal first; if the challenge REPEATS after a human solve, escalate to clean (guardian does this automatically)",
}

LOCK = threading.Lock()
EVENTS = []          # ring of the last 200 events
DOMAINS = {}         # last pacing state per domain, UNION-merged across workers
PACING_MODE = None   # suspend | redirect — how the extensions enforce gaps
ASSIGN = {}          # domain -> slot (sticky per-domain assignment)
HANDOFF = {}         # per-slot handoff state


def log(line):
    stamp = time.strftime("%Y-%m-%d %H:%M:%S")
    full = f"{stamp} guardian: {line}"
    print(full, flush=True)
    try:
        with open(LOGFILE, "a") as f:
            f.write(full + "\n")
    except OSError:
        pass


NOTIFY_LOCK = {}  # domain -> last notify epoch: ONE popup per captcha episode


def notify(title, body):
    """The ONLY desktop notification in the tool: one per captcha episode,
    sent by the guardian right before the solve window appears (user policy:
    nothing else may ever pop up)."""
    try:
        env = dict(os.environ)
        env["DISPLAY"] = NOTIFY_DISPLAY
        subprocess.run(["notify-send", "-t", "0", "-u", "critical", title, body],
                       env=env, timeout=10,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception as e:  # notifications are best-effort
        log(f"notify-send failed: {e}")


def notify_captcha_once(domain, mode):
    now = time.time()
    if now - NOTIFY_LOCK.get(domain, 0) < 600:
        return  # already notified for this captcha episode
    NOTIFY_LOCK[domain] = now
    if mode == "clean":
        notify("CAPTCHA — solve it in the clean window",
               f"{domain}: no automation is attached to this window. Solve (and press "
               f"submit, if posting); the window closes itself and automation resumes.")
    else:
        notify("CAPTCHA — solve it in the Firefox window",
               f"{domain}: the browser window is on your screen; it hides itself when done.")


def config():
    cfg = {"pacing": dict(DEFAULT_PACING)}
    try:
        user = json.loads(CONFIG_FILE.read_text())
        cfg["pacing"].update(user.get("pacing", {}))
    except (OSError, ValueError):
        pass
    return cfg


def slot_state(slot):
    return HANDOFF.setdefault(slot, {"onscreen": False, "last_to_screen": 0.0,
                                     "last_to_xvfb": 0.0, "count_hour": []})


def remember_state(state):
    """UNION-merge pacing state across workers: nav timestamps merge (so two
    slots hammering one domain still hit ONE budget), freezes take the longest
    remaining, and the freshest lastNav wins."""
    global PACING_MODE
    if (state or {}).get("mode"):
        PACING_MODE = state["mode"]
    domains = (state or {}).get("domains") or {}
    for d, st in domains.items():
        old = DOMAINS.get(d)
        if not old:
            DOMAINS[d] = dict(st)
            DOMAINS[d]["navs"] = sorted(set(st.get("navs") or []))
            continue
        navs = sorted(set(old.get("navs") or []) | set(st.get("navs") or []))
        old_frozen = old.get("frozenUntil") or 0
        new_frozen = st.get("frozenUntil") or 0
        if new_frozen > old_frozen:
            old["frozenUntil"] = new_frozen
            old["freezeReason"] = st.get("freezeReason") or ""
        old["navs"] = navs
        old["lastNav"] = max(old.get("lastNav") or 0, st.get("lastNav") or 0)
        old["wasChallenge"] = bool(old.get("wasChallenge") or st.get("wasChallenge"))


def handoff(direction, slot, url=""):
    """Spawn the worker-relaunch script for ONE slot; heavily debounced."""
    now = time.time()
    st = slot_state(slot)
    st["count_hour"] = [t for t in st["count_hour"] if now - t < 3600]
    if MODE == "windowed":
        log(f"handoff skipped (slot {slot}): workers already visible (windowed mode)")
        return
    if direction == "to-screen":
        if st["onscreen"]:
            return
        if now - st["last_to_screen"] < 300:
            return
        if len(st["count_hour"]) >= 2:
            log(f"handoff skipped (slot {slot}): hourly cap reached "
                "(repeated challenges = stop)")
            return
        st["last_to_screen"] = now
        st["onscreen"] = True
        st["count_hour"].append(now)
    else:  # to-xvfb
        if not st["onscreen"]:
            return
        if now - st["last_to_screen"] < 60:
            return
        st["onscreen"] = False
        st["last_to_xvfb"] = now
    script = HERE / "ff-auto-handoff.sh"
    log(f"handoff: {direction} slot {slot}" + (f" url={url}" if url else ""))
    with LOCK:
        EVENTS.append({"type": "handoff", "worker": slot, "domain": "", "reason": direction, "t": int(time.time() * 1000)})
        del EVENTS[:-200]
    cmd = ["bash", str(script), direction, str(slot)]
    if url:
        cmd.append(url)
    subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)


def slots_alive():
    """Probe each slot's marionette port with a quick TCP connect."""
    out = {}
    for n in range(1, SLOTS + 1):
        port = 2828 + 10 * (n - 1)
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.4):
                out[n] = {"marionette": port, "alive": True}
        except OSError:
            out[n] = {"marionette": port, "alive": False}
    return out


def assign_domain(domain):
    with LOCK:
        slot = ASSIGN.get(domain)
        if slot is None:
            counts = {n: 0 for n in range(1, SLOTS + 1)}
            for s in ASSIGN.values():
                if s in counts:
                    counts[s] += 1
            slot = min(counts, key=lambda n: (counts[n], n))
            ASSIGN[domain] = slot
            log(f"assign: {domain} -> w{slot}")
    return {
        "domain": domain, "slot": slot,
        "marionette_port": 2828 + 10 * (slot - 1),
        "mcp": "firefox-devtools" if slot == 1 else f"firefox-devtools-w{slot}",
    }


def handle_event(ev):
    etype = ev.get("type", "?")
    domain = ev.get("domain") or ""
    reason = ev.get("reason") or ""
    worker = ev.get("worker") or 1
    state = ev.get("state")
    with LOCK:
        if state:
            remember_state(state)
        EVENTS.append({k: ev.get(k) for k in ("type", "worker", "domain", "reason", "t")})
        del EVENTS[:-200]
    log(f"event {etype} worker=w{worker} domain={domain} reason={reason}")
    if etype in ("challenge", "http-block", "budget"):
        log(f"tripwire {etype} w{worker} {domain} {reason} — frozen (no popup by policy)")
    if etype == "challenge" and domain:
        url = ev.get("url") or ""
        st = slot_state(int(worker))
        now = time.time()
        st.setdefault("challenges", []).append((now, domain))
        st["challenges"] = [(t, d) for t, d in st["challenges"] if now - t < 900]
        # Debounce: detections seconds apart (page reloads, the same challenge
        # re-seen after the reveal) are ONE episode, not a failed solve.
        first = min(t for t, d in st["challenges"] if d == domain)
        repeats = sum(1 for t, d in st["challenges"] if d == domain)
        if repeats >= 2 and now - first > 60:  # a solve was ATTEMPTED and failed
            # The challenge REPEATED after a human handoff — the signature of
            # a port-detecting challenge (4chan/Turnstile class). Escalate to
            # the clean solve window: same profile, no debug ports, no driver.
            log(f"solve-window escalation for {domain} ({repeats} challenges)")
            notify_captcha_once(domain, "clean")
            script = HERE / "ff-auto-solvewindow.sh"
            subprocess.Popen(["bash", str(script), url or f"https://{domain}", str(int(worker))],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True)
            return
        notify_captcha_once(domain, "reveal")
        handoff("to-screen", int(worker), url)
    elif etype == "cleared":
        slot = ASSIGN.get(domain) or int(worker)
        st = slot_state(slot)
        if st.get("onscreen"):
            log(f"challenge cleared {domain} — returning w{slot} to hidden display")
            # A fast human solve can beat the 60s on-screen minimum; dropping
            # the cleared event there would strand the worker visible forever,
            # so schedule the return for the earliest allowed moment instead.
            wait = max(8.0, 61.0 - (time.time() - st["last_to_screen"]))
            threading.Timer(wait, lambda: handoff("to-xvfb", slot)).start()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _origin_ok(self):
        origin = self.headers.get("Origin", "")
        return (not origin) or origin.startswith("moz-extension://")

    def do_GET(self):
        path, _, query = self.path.partition("?")
        if path == "/status":
            with LOCK:
                self._json({
                    "pid": os.getpid(), "mode": MODE, "slots": SLOTS,
                    "uptime_s": int(time.time() - START),
                    "pacing_mode": PACING_MODE,
                    "captcha_playbook": CAPTCHA_PLAYBOOK,
                    "slots_alive": slots_alive(),
                    "assignments": dict(ASSIGN),
                    "domains": DOMAINS, "events": EVENTS[-100:],
                    "handoff": {n: {"onscreen": s["onscreen"]} for n, s in HANDOFF.items()},
                    "config": config(),
                })
        elif path == "/config":
            self._json(config())
        elif path == "/assign":
            domain = dict(p.split("=", 1) for p in query.split("&") if "=" in p).get("domain", "")
            if not domain:
                self._json({"error": "domain required"}, 400)
            else:
                self._json(assign_domain(domain))
        elif path == "/noop":
            self._json({"ok": True})
        else:
            self._json({"error": "not found"}, 404)

    def do_POST(self):
        if not self._origin_ok():
            self._json({"error": "forbidden origin"}, 403)
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
            payload = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            self._json({"error": "bad json"}, 400)
            return
        path = self.path.split("?")[0]
        if path == "/event":
            handle_event(payload)
            with LOCK:
                self._json({"state": {"domains": DOMAINS}})
        elif path == "/assign":
            domain = payload.get("domain", "")
            if not domain:
                self._json({"error": "domain required"}, 400)
            else:
                self._json(assign_domain(domain))
        elif path == "/unfreeze":
            domain = payload.get("domain", "")
            with LOCK:
                st = DOMAINS.get(domain)
                if st:
                    st["frozenUntil"] = 0
                    st["freezeReason"] = ""
            log(f"admin unfreeze: {domain}")
            self._json({"ok": True, "domain": domain})
        elif path == "/handoff-back":
            slot = int(payload.get("slot", 1))
            handoff("to-xvfb", slot)
            self._json({"ok": True, "slot": slot})
        else:
            self._json({"error": "not found"}, 404)

    def log_message(self, fmt, *args):
        pass  # keep journald clean; real events go through log()


def main():
    log(f"starting (mode={MODE}, slots={SLOTS}, pid={os.getpid()})")
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    srv.serve_forever()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
