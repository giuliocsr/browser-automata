#!/usr/bin/env python3
"""mctl.py — MCP-independent Marionette CLI for a browser-automata worker.

The ONE shared Marionette client: the launcher, watchdog, handoff script and
self-test all call this instead of shipping their own protocol blocks.

Usage:
  mctl.py [--port N] addon-install <dir>      install (temporary) extension, print id
  mctl.py [--port N] rect <W> <H> [<X> <Y>]   set window size/position
  mctl.py [--port N] exec <file.js|-> [json]  run script (must `return` JSON-able), print JSON
  mctl.py [--port N] status                   deep liveness probe (round-trip)
  mctl.py [--port N] health                   navigate + page-realm webdriver check
                                             + pacing probe (example.net x2, gate check)
  mctl.py [--port N] navigate <url> [wait_s]  navigate, wait, exit

Legacy positional form (kept): mctl.py <url> [script.js] [wait_s]
--port defaults to 2828 (worker slot 1); slots use 2838/2848/2858.

Falls back gracefully: EOF on the worker connection aborts instead of hanging.
"""
import json, re, signal, socket, sys, time

signal.alarm(180)  # never hang the caller (health does several gated navigations)

MAR_PORT = 2828


def _detect_session_port():
    """Find this Claude session's port. Resolution order:
    1. FF_AUTO_SESSION_ID env var (set by the MCP wrapper or caller)
    2. The controlling TTY (works for interactive terminals)
    3. Scan /tmp/ff-auto-sessions for any env_* or pid_* key whose port
       is alive (best-effort for headless Claude Code Bash tool calls)
    4. Default 2828 (slot 1)
    """
    import os
    session_dir = "/tmp/ff-auto-sessions"

    # 1. env var — most reliable for MCP-launched processes
    env_id = os.environ.get("FF_AUTO_SESSION_ID")
    if env_id:
        port_file = os.path.join(session_dir, f"env_{env_id}.port")
        try:
            with open(port_file) as f:
                port = int(f.read().strip())
                if port in (2828, 2838, 2848, 2858):
                    return port
        except (OSError, ValueError):
            pass

    # 2. controlling TTY
    try:
        tty_path = os.ttyname(0)
        key = tty_path.replace("/", "_")
        port_file = os.path.join(session_dir, f"{key}.port")
        try:
            with open(port_file) as f:
                port = int(f.read().strip())
                if port in (2828, 2838, 2848, 2858):
                    return port
        except (OSError, ValueError):
            pass
    except OSError:
        pass  # headless: no TTY

    # 3. scan for alive ports (headless Claude Code)
    import socket as _sock
    for pf in _valid_ports():
        try:
            with _sock.create_connection(("127.0.0.1", pf), timeout=0.3):
                # prefer the most recently written session file for this port
                for name in sorted(os.listdir(session_dir), reverse=True):
                    if not name.endswith(".port"):
                        continue
                    try:
                        with open(os.path.join(session_dir, name)) as f:
                            if int(f.read().strip()) == pf:
                                return pf
                    except (OSError, ValueError):
                        pass
        except OSError:
            pass
    return 2828


def _valid_ports():
    return (2828, 2838, 2848, 2858)


MAR_PORT = _detect_session_port()



class Marionette:
    def __init__(self, port=None):
        self.s = socket.create_connection(("127.0.0.1", port or MAR_PORT), timeout=45)
        self.buf = b""
        self.mid = 0
        self.read_msg()  # greeting

    def read_msg(self):
        while True:
            m = re.match(rb"^(\d+):", self.buf)
            if m:
                need = int(m.group(1)) + len(m.group(1)) + 1
                while len(self.buf) < need:
                    chunk = self.s.recv(65536)
                    if not chunk:
                        raise RuntimeError("EOF: worker connection lost")
                    self.buf += chunk
                payload, rest = self.buf[len(m.group(1)) + 1:need], self.buf[need:]
                self.buf = rest
                return json.loads(payload)
            try:
                return json.loads(self.buf.decode())
            except Exception:
                chunk = self.s.recv(4096)
                if not chunk:
                    raise RuntimeError("EOF: worker connection lost")
                self.buf += chunk

    def cmd(self, name, params):
        self.mid += 1
        data = json.dumps([0, self.mid, name, params])
        self.s.sendall((f"{len(data)}:{data}").encode())
        r = self.read_msg()
        if r[2]:
            raise RuntimeError(f"{name}: {json.dumps(r[2])[:150]}")
        return r[3] if len(r) > 3 else None


PAGE_REALM_WD = "String((window.wrappedJSObject || window).navigator.webdriver)"


def cmd_addon_install(path):
    m = Marionette(MAR_PORT)
    m.cmd("WebDriver:NewSession", {"capabilities": {}})
    r = m.cmd("Addon:Install", {"path": path, "temporary": True})
    try:
        m.cmd("WebDriver:DeleteSession", {})
    except Exception:
        pass
    print(r["value"])


def cmd_rect(w, h, x=0, y=0):
    m = Marionette(MAR_PORT)
    m.cmd("WebDriver:NewSession", {"capabilities": {}})
    m.cmd("WebDriver:SetWindowRect", {"x": int(x), "y": int(y), "width": int(w), "height": int(h)})
    try:
        m.cmd("WebDriver:DeleteSession", {})
    except Exception:
        pass
    print("ok")


def cmd_exec(js):
    m = Marionette(MAR_PORT)
    m.cmd("WebDriver:NewSession", {"capabilities": {}})
    r = m.cmd("WebDriver:ExecuteScript", {"script": "return (" + js + ")", "args": []})
    try:
        m.cmd("WebDriver:DeleteSession", {})
    except Exception:
        pass
    print(json.dumps(r.get("value"), indent=1)[:6000])


def cmd_status():
    # deep liveness: a real protocol round-trip, not just a TCP connect.
    # An error REPLY naming the command still means marionette is alive (the
    # firefox-devtools MCP holds the single session); only EOF/timeout/no
    # answer at all means dead.
    try:
        m = Marionette(MAR_PORT)
        m.cmd("WebDriver:Status", {})
    except RuntimeError as e:
        if "WebDriver:Status" in str(e):
            print("alive (protocol answered with error — session held by MCP)")
            return
        raise
    print("alive")


def _nav_and_eval(m, url, js, wait):
    m.cmd("WebDriver:Navigate", {"url": url})
    time.sleep(wait)
    if js is None:
        return None
    r = m.cmd("WebDriver:ExecuteScript", {"script": "return (" + js + ")", "args": []})
    return r.get("value")


def cmd_health():
    """Combined launch-time probe: stealth in the PAGE realm + pacing gate.

    Deterministic by construction, not by timing thresholds:
      - example.net is NOT on the pacing whitelist, so a second quick navigation
        to it is either suspended (page arrives >= gap seconds late, href normal)
        or redirected to the moz-extension gate page (href starts moz-extension:)
      - the guardian reports the extension's own enforcement mode
        (suspend/redirect) and whether the example.net navs were counted.
    """
    import urllib.request
    m = Marionette(MAR_PORT)
    m.cmd("WebDriver:NewSession", {"capabilities": {}})
    try:
        _nav_and_eval(m, "https://example.net/", None, 0.3)
        t1 = time.monotonic()
        href2 = _nav_and_eval(m, "https://example.net/", "location.href", 0.3)
        t2 = time.monotonic()
        # a third nav, deliberately >3s after the second: it clears the
        # extension's nav-state push throttle so the guardian count is fresh
        time.sleep(3.5)
        _nav_and_eval(m, "https://example.net/", None, 0.2)
        wd = _nav_and_eval(m, "https://example.com/", PAGE_REALM_WD, 0.5)
    finally:
        try:
            m.cmd("WebDriver:DeleteSession", {})
        except Exception:
            pass
    second_nav_s = t2 - t1 - 0.3
    stealth_ok = wd == "false"
    gmode, navs = "?", None
    try:
        st = json.loads(urllib.request.urlopen("http://127.0.0.1:2827/status", timeout=5).read())
        gmode = st.get("pacing_mode") or "?"
        navs = len(((st.get("domains") or {}).get("example.net") or {}).get("navs") or [])
    except Exception:
        pass
    enforce = False
    try:
        st0 = json.loads(urllib.request.urlopen("http://127.0.0.1:2827/status", timeout=5).read())
        enforce = bool((st0.get("config") or {}).get("pacing", {}).get("enforce", False))
    except Exception:
        pass
    if enforce:
        gated = bool(href2 and str(href2).startswith("moz-extension:"))
        pacing = ("ACTIVE (redirect-gate)" if gated else
                  f"ACTIVE (suspension, 2nd nav {second_nav_s:.1f}s)" if (gmode == "suspend" and navs and navs >= 2) else
                  "NOT ENFORCED (investigate extension/pacing.js)")
    else:
        pacing = (f"LISTENING (navs counted: {navs}; no self-gating — by design, sites decide)"
                  if navs else "DEAF (extension not reporting — investigate)")
    print(f"stealth: webdriver(page-realm)={wd}")
    print(f"stealth: {'PASS (navigator.webdriver=false in page realm)' if stealth_ok else 'FAIL'}")
    print(f"pacing: enforce={enforce} mode={gmode} example.net navs={navs} -> {pacing}")
    sys.exit(0 if stealth_ok else 1)


def main():
    global MAR_PORT
    a = sys.argv[1:]
    if not a:
        sys.exit(__doc__)
    if a[0] == "--port" and len(a) >= 2:
        MAR_PORT = int(a[1])
        a = a[2:]
    if not a:
        sys.exit(__doc__)
    if a[0] == "addon-install" and len(a) == 2:
        cmd_addon_install(a[1])
    elif a[0] == "rect" and len(a) in (3, 5):
        cmd_rect(a[1], a[2], *(a[3:4] or [0]), *(a[4:5] or [0]))
    elif a[0] == "exec" and len(a) >= 2:
        js = sys.stdin.read() if a[1] == "-" else open(a[1]).read()
        cmd_exec(js)
    elif a[0] == "status" and len(a) == 1:
        cmd_status()
    elif a[0] == "health" and len(a) == 1:
        cmd_health()
    elif a[0] == "navigate" and len(a) >= 2:
        m = Marionette(MAR_PORT)
        m.cmd("WebDriver:NewSession", {"capabilities": {}})
        _nav_and_eval(m, a[1], None, float(a[2]) if len(a) > 2 else 2)
        try:
            m.cmd("WebDriver:DeleteSession", {})
        except Exception:
            pass
    elif a[0].startswith(("http://", "https://")):
        # legacy positional form: <url> [script.js] [wait]
        m = Marionette(MAR_PORT)
        m.cmd("WebDriver:NewSession", {"capabilities": {}})
        v = _nav_and_eval(m, a[0],
                          open(a[1]).read() if len(a) > 1 else None,
                          float(a[2]) if len(a) > 2 else 2)
        if v is not None:
            print(json.dumps(v, indent=1)[:6000])
        try:
            m.cmd("WebDriver:DeleteSession", {})
        except Exception:
            pass
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
