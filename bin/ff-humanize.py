#!/usr/bin/env python3
"""ff-humanize.py — human-shaped OS-level input into the Xvfb worker (roadmap #5).

xdotool drives the REAL X input path of the fake monitor (XTEST = synthetic at
the X server, indistinguishable-from-keyboard layer for the browser), NOT
synthetic DOM events. Curved mouse paths with overshoot+correction, per-key
typing delays with occasional typo+correction, eased scrolling, reading pauses.

Coordinate mapping (for the AI session driving via the firefox-devtools MCP):
  1. evaluate in the page:   JSON.stringify([window.mozInnerScreenX,
                                window.mozInnerScreenY, window.devicePixelRatio])
  2. screen_x = mozInnerScreenX + element_clientX * dpr   (same for y)
  3. call this tool with those absolute screen coordinates.
(Xvfb runs at dpr=1, so screen = client coords + the viewport origin.)

Commands:
  move X Y                     curved path, overshoot, correction
  click [X Y] [--button N]     move + focus + press with dwell
  dblclick [X Y]               two clicks, human inter-click gap
  drag X1 Y1 X2 Y2             press, curved move, release
  type TEXT                    per-key delays, ~2% typo+correction (shell-quote it)
  key SPEC                     single key/combo: Return, Tab, ctrl+a, shift+Home...
  scroll N                     N wheel notches down (negative = up), eased
  pause [MIN_S MAX_S]          reading pause (default 1.5–7s)
  window                       print the worker window id + geometry (diagnostic)

Options: --display D (default :99)
"""
import argparse
import math
import os
import shutil
import random
import subprocess
import sys
import time

AP = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
AP.add_argument("--display", default=":99")
cmd = AP.add_subparsers(dest="cmd", required=True)
m = cmd.add_parser("move"); m.add_argument("x", type=int); m.add_argument("y", type=int)
m = cmd.add_parser("click"); m.add_argument("x", type=int, nargs="?"); m.add_argument("y", type=int, nargs="?")
m.add_argument("--button", type=int, default=1, choices=[1, 2, 3])
m = cmd.add_parser("dblclick"); m.add_argument("x", type=int, nargs="?"); m.add_argument("y", type=int, nargs="?")
m = cmd.add_parser("drag"); m.add_argument("x1", type=int); m.add_argument("y1", type=int)
m.add_argument("x2", type=int); m.add_argument("y2", type=int)
m = cmd.add_parser("type"); m.add_argument("text")
m = cmd.add_parser("key"); m.add_argument("spec")
m = cmd.add_parser("scroll"); m.add_argument("notches", type=int)
m = cmd.add_parser("pause"); m.add_argument("min_s", type=float, nargs="?", default=1.5)
m.add_argument("max_s", type=float, nargs="?", default=7.0)
cmd.add_parser("window")
A = AP.parse_args()

# this xdotool has no global -display flag — the display must come from the env
ENV = dict(os.environ, DISPLAY=A.display)


def sh(*args, **kw):
    return subprocess.run(args, capture_output=True, text=True, timeout=30, env=ENV, **kw)


def xdotool(*args, stdin=None, timeout=120):
    return subprocess.run(["xdotool", *args], input=stdin, capture_output=True,
                          text=True, timeout=timeout, env=ENV)


def xdotool_script(lines):
    """Feed a whole script to one xdotool process (fast, no per-step spawn)."""
    p = xdotool("-", stdin="\n".join(lines) + "\n")
    return p.stdout.strip()


def find_window():
    """Pick the real browser window: Firefox exposes several X windows (a 10x10
    hidden utility one among them) — take the largest by area, as keyboard focus
    must land on the visible window or typed keys go nowhere."""
    best, best_area = None, 0
    for sel in (["search", "--class", "[Ff]irefox"], ["search", "--name", "[Mm]ozilla [Ff]irefox"]):
        r = xdotool(*sel, timeout=30)
        if r.returncode != 0:
            continue
        for wid in r.stdout.split():
            if not wid.strip().isdigit():
                continue
            g = xdotool("getwindowgeometry", "--shell", wid.strip(), timeout=30).stdout
            dims = dict(line.split("=", 1) for line in g.splitlines() if "=" in line)
            try:
                area = int(dims.get("WIDTH", 0)) * int(dims.get("HEIGHT", 0))
            except ValueError:
                continue
            if area > best_area:
                best, best_area = wid.strip(), area
        if best:
            break
    return best


def mouse_pos():
    r = xdotool("getmouselocation", "--shell", timeout=30)
    pos = {}
    for line in r.stdout.splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            pos[k] = int(v)
    return pos.get("X", 0), pos.get("Y", 0)


def display_size():
    r = xdotool("getdisplaygeometry", timeout=30)
    try:
        w, h = r.stdout.split()
        return int(w), int(h)
    except Exception:
        return 1920, 1080


SCR_W, SCR_H = display_size()
WIN = find_window()

if not shutil.which("xdotool"):
    sys.stderr.write(
        "ERROR: xdotool is required for humanized input (Linux/WSL: your distro's "
        "xdotool package).\n"
        "macOS humanize (cliclick) is on the roadmap — until then macOS workers "
        "should be driven via the firefox-devtools MCP's own input tools.\n")
    sys.exit(1)


def focus():
    if WIN:
        # no --sync: without a WM xdotool would wait forever for a focus event
        xdotool_script([f"windowfocus {WIN}"])


def clamp(x, y):
    return (max(0, min(SCR_W - 1, x)), max(0, min(SCR_H - 1, y)))


def bezier(p0, p1, p2, p3, t):
    mt = 1 - t
    x = mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0]
    y = mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]
    return x, y


def human_move(tx, ty):
    """Curved path with overshoot and a short correcting hop."""
    tx, ty = clamp(tx, ty)
    sx, sy = mouse_pos()
    dist = math.hypot(tx - sx, ty - sy)
    if dist < 3:
        return
    duration = min(1100, max(130, 90 + dist * 1.15)) / 1000.0   # Fitts-ish
    # control points: perpendicular bow, proportional to distance
    nx, ny = (tx - sx) / dist, (ty - sy) / dist
    px, py = -ny, nx
    bow = dist * random.uniform(0.10, 0.30) * random.choice([-1, 1])
    c1 = (sx + (tx - sx) * 0.3 + px * bow * random.uniform(0.4, 1.0),
          sy + (ty - sy) * 0.3 + py * bow * random.uniform(0.4, 1.0))
    c2 = (sx + (tx - sx) * 0.7 + px * bow * random.uniform(0.4, 1.0),
          sy + (ty - sy) * 0.7 + py * bow * random.uniform(0.4, 1.0))
    lines = []
    n = max(6, int(duration / random.uniform(0.012, 0.022)))
    for i in range(1, n + 1):
        # ease-in-out so velocity ramps up then down
        t = i / n
        t_e = t * t * (3 - 2 * t)
        x, y = bezier((sx, sy), c1, c2, (tx, ty), t_e)
        lines.append(f"mousemove {int(round(x))} {int(round(y))}")
        lines.append(f"sleep {random.uniform(0.010, 0.020):.3f}")
    # overshoot past the target, tiny dwell, correcting hop back
    over = random.uniform(4, 26) if dist > 60 else random.uniform(2, 8)
    ox, oy = clamp(tx + nx * over + px * random.uniform(-4, 4),
                   ty + ny * over + py * random.uniform(-4, 4))
    lines.append(f"mousemove {ox} {oy}")
    lines.append(f"sleep {random.uniform(0.03, 0.09):.3f}")
    lines.append(f"mousemove {tx} {ty}")
    xdotool_script(lines)
    time.sleep(random.uniform(0.02, 0.06))


def click(tx=None, ty=None, button=1):
    focus()
    if tx is not None and ty is not None:
        human_move(tx, ty)
        time.sleep(random.uniform(0.03, 0.10))     # arrival dwell before press
    b = button
    xdotool_script([f"mousedown {b}", f"sleep {random.uniform(0.06, 0.14):.3f}", f"mouseup {b}"])
    time.sleep(random.uniform(0.05, 0.15))


# --- typing -------------------------------------------------------------------
SHIFT_MAP = {'!': '1', '@': '2', '#': '3', '$': '4', '%': '5', '^': '6', '&': '7',
             '*': '8', '(': '9', ')': '0', '~': '`', '_': '-', '+': '=', '{': '[',
             '}': ']', '|': '\\', ':': ';', '"': '\'', '<': ',', '>': '.', '?': '/'}
SPECIAL = {' ': 'space', '\n': 'Return', '\t': 'Tab'}
NEIGHBORS = {
    'q': 'wa', 'w': 'qe', 'e': 'wr', 'r': 'et', 't': 'ry', 'y': 'tu', 'u': 'yi',
    'i': 'uo', 'o': 'ip', 'p': 'o', 'a': 'sq', 's': 'ad', 'd': 'sf', 'f': 'dg',
    'g': 'fh', 'h': 'gj', 'j': 'hk', 'k': 'jl', 'l': 'k', 'z': 'ax', 'x': 'zs',
    'c': 'xv', 'v': 'cb', 'b': 'vn', 'n': 'bm', 'm': 'n',
}


def keysym_for(ch):
    if ch in SPECIAL:
        return [SPECIAL[ch]]
    if ch.isalnum():
        return [ch] if ch.isdigit() or ch.islower() else ["shift+" + ch.lower()]
    if ch in SHIFT_MAP:
        return ["shift+" + SHIFT_MAP[ch]]
    if ch == "'":
        return ["apostrophe"]
    if ch in "-=[];,./\\`":
        return [ch]
    o = ord(ch)
    if o < 128:
        return [f"shift+{ch}"] if ch.isupper() else [ch]
    return [f"U{o:04X}"]      # unicode keysym (é -> U00E9)


def type_human(text):
    focus()
    lines = []
    n = len(text)
    for i, ch in enumerate(text):
        # occasional typo on letters in longer texts: neighbor key, then fix
        lc = ch.lower()
        if n > 3 and lc in NEIGHBORS and random.random() < 0.018:
            wrong = random.choice(NEIGHBORS[lc])
            lines.append(f"key {wrong}")
            lines.append(f"sleep {random.uniform(0.15, 0.35):.3f}")
            lines.append("key BackSpace")
            lines.append(f"sleep {random.uniform(0.08, 0.20):.3f}")
        for ks in keysym_for(ch):
            lines.append(f"key {ks}")
        # per-key delay: gaussian, plus longer pauses after word/sentence ends
        d = max(0.040, min(0.260, random.gauss(0.095, 0.035)))
        if ch in ".!?":
            d += random.uniform(0.10, 0.30)
        elif ch == " " and random.random() < 0.08:
            d += random.uniform(0.05, 0.25)
        lines.append(f"sleep {d:.3f}")
    xdotool_script(lines)


def scroll_human(notches):
    lines = []
    button = 5 if notches > 0 else 4
    n = abs(notches)
    for i in range(n):
        # accelerate then decelerate; occasional micro "reading" pause
        frac = i / max(1, n - 1) if n > 1 else 1
        mid = 1.0 - abs(frac - 0.5) * 2      # 0 at ends, 1 in the middle
        d = 0.30 - mid * 0.20 + random.uniform(-0.03, 0.06)
        d = max(0.06, d)
        lines.append(f"click {button}")
        lines.append(f"sleep {d:.3f}")
        if random.random() < 0.10:
            lines.append(f"sleep {random.uniform(0.35, 0.9):.3f}")
    xdotool_script(lines)


def main():
    if not WIN and A.cmd not in ("window", "pause"):
        print(f"ERROR: no firefox window found on display {A.display} — worker up? try 'window' subcommand",
              file=sys.stderr)
        sys.exit(1)
    if A.cmd == "move":
        human_move(A.x, A.y)
    elif A.cmd in ("click", "dblclick"):
        if A.cmd == "click":
            click(A.x, A.y, A.button)
        else:
            click(A.x, A.y, 1)
            time.sleep(random.uniform(0.06, 0.13))
            click(None, None, 1)
    elif A.cmd == "drag":
        focus()
        human_move(A.x1, A.y1)
        xdotool_script(["mousedown 1"])
        time.sleep(random.uniform(0.08, 0.2))
        human_move(A.x2, A.y2)
        time.sleep(random.uniform(0.03, 0.10))
        xdotool_script(["mouseup 1"])
    elif A.cmd == "type":
        type_human(A.text)
    elif A.cmd == "key":
        focus()
        xdotool_script([f"key {A.spec}", f"sleep {random.uniform(0.05, 0.15):.3f}"])
    elif A.cmd == "scroll":
        scroll_human(A.notches)
    elif A.cmd == "pause":
        t = random.uniform(A.min_s, A.max_s)
        time.sleep(t)
    elif A.cmd == "window":
        if WIN:
            geo = xdotool("getwindowgeometry", "--shell", WIN, timeout=30).stdout.strip()
            print(f"window {WIN}\n{geo}\nscreen {SCR_W}x{SCR_H}")
        else:
            print("no firefox window found")
            sys.exit(1)


if __name__ == "__main__":
    main()
