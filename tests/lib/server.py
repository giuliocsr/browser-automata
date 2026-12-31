#!/usr/bin/env python3
"""Showcase test server: serves pages/ plus a few behavioral endpoints.

  /ok           plain page (paced-navigation target)
  /set-marker   sets a JS-readable cookie (sticky-identity test)
  /whoami       JSON: does the request carry the marker cookie?
  /challenge    a realistic "Just a moment..." challenge page (tripwire test)
  anything else static from pages/
"""
import http.server
import json
import socketserver
import sys
from pathlib import Path

PAGES = Path(sys.argv[1]).resolve()
PORT = int(sys.argv[2])


class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=str(PAGES), **k)

    def log_message(self, *a):
        pass

    def _html(self, body, status=200, headers=()):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        # no-store: these pages encode test STATE — a heuristically cached
        # old version once silently broke the whole suite
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        for k, v in headers:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.startswith("/ok"):
            self._html("<html><body><h1 id=r>fine</h1></body></html>")
        elif self.path.startswith("/set-marker"):
            # returning-visitor marker in localStorage (persists across
            # browser restarts in the profile, unlike marionette-context
            # cookies which land in a memory-only jar)
            self._html('<html><body><h1 id=r>marker set</h1><script>'
                       'localStorage.setItem("ba_showcase", "returning");'
                       '</script></body></html>')
        elif self.path.startswith("/whoami"):
            self._html('<html><body><h1 id=r>pending</h1><script>'
                       'document.getElementById("r").textContent = '
                       'JSON.stringify({returning: localStorage.getItem("ba_showcase") === "returning"});'
                       '</script></body></html>')
            return
            self.send_response(200)
            # text/plain, not application/json: Firefox would otherwise render
            # its JSON-viewer chrome and the page text would not be the JSON
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path.startswith("/challenge"):
            # interactive stand-in for a real challenge: clicking the button
            # IS the solve; the clean page that follows lets the tripwire
            # report "cleared" and return the worker to the hidden display
            page = (
                '<!DOCTYPE html><html><head><title>Just a moment...</title></head>'
                '<body style="font-family:sans-serif;text-align:center;padding-top:10%">'
                '<h1>Verify you are human</h1>'
                '<p>Checking your browser before accessing the site.</p>'
                '<button style="font-size:24px;padding:12px 24px;margin-top:20px" '
                "onclick=\"location.href='/ok?solved=1'\">I&#x27;m not a robot</button>"
                '</body></html>')
            self._html(page)
        else:
            super().do_GET()


socketserver.ThreadingTCPServer.allow_reuse_address = True  # survive quick restarts (TIME_WAIT)
with socketserver.ThreadingTCPServer(("0.0.0.0", PORT), H) as srv:
    srv.serve_forever()
