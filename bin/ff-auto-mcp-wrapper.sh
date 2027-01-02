#!/usr/bin/env bash
# ff-auto-mcp-wrapper.sh — starts the firefox-devtools MCP on THIS session's
# port, not the hardcoded default. Called by .mcp.json instead of npx directly.
# Session detection: the controlling TTY (every subprocess of the same Claude
# Code session shares the same terminal). Fully programmatic.
set -u
SESSION_DIR="/tmp/ff-auto-sessions"
PORT=2828

TTY_KEY=$(tty 2>/dev/null | tr '/' '_')
if [ -n "$TTY_KEY" ] && [ -f "$SESSION_DIR/$TTY_KEY.port" ]; then
  PORT=$(cat "$SESSION_DIR/$TTY_KEY.port" 2>/dev/null || echo 2828)
fi

exec npx -y @mozilla/firefox-devtools-mcp@latest --connect-existing --marionettePort "$PORT"
