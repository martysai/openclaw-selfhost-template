#!/usr/bin/env bash
# Reusable Telegram pager (direct Bot API, independent of the gateway).
# Usage: alert.sh "message text"
# Target/token resolved the same way as run_health.sh; token is never printed.
set -uo pipefail
MSG="${1:-OpenClaw alert}"
DIR="$HOME/health-check"
LOG="$DIR/health.log"
mkdir -p "$DIR"
ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

TARGET="${OPENCLAW_HEALTH_TG_TARGET:-}"
[ -z "$TARGET" ] && [ -f "$DIR/target.env" ] && . "$DIR/target.env"
[ -z "${TARGET:-}" ] && [ -f "$HOME/azure-budget/target.env" ] && . "$HOME/azure-budget/target.env"

BOT_TOKEN="$(python3 -c 'import json,os;print((json.load(open(os.path.expanduser("~/.openclaw/openclaw.json"))).get("channels",{}).get("telegram",{}) or {}).get("botToken",""))' 2>/dev/null)"

if [ -n "${BOT_TOKEN:-}" ] && [ -n "${TARGET:-}" ]; then
  curl -s -m 15 "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TARGET}" \
    --data-urlencode "text=OpenClaw: ${MSG}" >/dev/null \
    && echo "[$(ts)] alert sent: ${MSG}" >> "$LOG" \
    || echo "[$(ts)] alert send FAILED: ${MSG}" >> "$LOG"
else
  echo "[$(ts)] cannot alert (missing token/target): ${MSG}" >> "$LOG"
fi
