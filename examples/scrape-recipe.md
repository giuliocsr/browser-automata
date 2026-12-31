# Example: a disciplined logged-in scraping run

A worked example of the intended operating pattern — the pacing gate enforces
the discipline mechanically; this is how to work *with* it. Assumes the
worker is up (`ff-auto-launch.sh`) and the firefox-devtools MCP connected.

## 0. Check the board before starting

```bash
curl -s http://127.0.0.1:2827/status | python3 -m json.tool | less
```
Note frozen domains (skip them today) and current load counts. If your target
domain is already frozen — that's the tool telling you yesterday's run was
enough; come back after the freeze expires.

## 1. Prefer one deep page over ten shallow ones

Before paginating a listing, look for the machine-readable firehose:

```js
// via MCP evaluate_script on the listing page:
JSON.stringify({
  jsonld: [...document.querySelectorAll('script[type="application/ld+json"]')].map(s => s.textContent.slice(0, 200)),
  next: !!window.__NEXT_DATA__,
  productsJson: !!document.querySelector('script[type="application/json"]'),
})
```
JSON-LD blocks, `__NEXT_DATA__`, `products.json` endpoints often carry the
whole result set in ONE navigation — the budget treats that as one page,
and so does the site.

## 2. Let pages be slow — that's the gate working

Navigation to a domain you visited seconds ago will take an extra 3–8s. Do
not retry, do not open parallel tabs to race it: the hold IS the tool
enforcing human-like spacing. Plan waits accordingly (`wait_for` an element,
not a fixed sleep).

## 3. Input on hostile surfaces: humanize

For search boxes and filters where keystroke timing could matter:

```bash
# 1) get the input's screen position (MCP evaluate_script):
//   [window.mozInnerScreenX, window.mozInnerScreenY, r.x, r.y]  (r = getBoundingClientRect())
# 2) click into it with a human hand:
ff-humanize.py click 410 388
ff-humanize.py type "wireless keyboard"
ff-humanize.py key Return
ff-humanize.py scroll 6
ff-humanize.py pause
```

## 4. Read the gate, don't fight it

If a navigation lands on `FF-AUTO GATE`: read the embedded JSON (reason,
frozen-until). Budget → you're done with this domain today. Challenge →
solve it by hand when the worker shows itself on your screen (it will,
automatically, with a notification), then let it hide again; the domain
unfreezes on the cleared report.

## 5. Wind down

```bash
ff-auto-stop.sh          # keeps today's clone: tomorrow you're a returning browser
```

## Multi-worker variant

Two workers, domains split by affinity:

```bash
ff-auto-multi.sh up 2
ff-auto-multi.sh assign walmart.com    # → e.g. slot 1
ff-auto-multi.sh assign costco.com     # → e.g. slot 2
ff-auto-multi.sh mcp --install         # firefox-devtools-w2 MCP entry
```
Drive each slot through its own MCP; keep each domain on its assigned slot
so its cookies stay warm on one twin. The 25/12h budget is shared — two
workers do not buy double volume.
