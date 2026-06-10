#!/usr/bin/env bash
# OpenClaw gateway health watchdog: self-heal + DIRECT Telegram alert.
#
# Why a separate watchdog when the unit already has Restart=always:
#   - a crash-loop past StartLimitBurst leaves the unit `failed` (no recovery);
#   - an "up but unresponsive" gateway (hung port / event-loop stall) is silent.
# The alert path uses the Telegram Bot API directly (curl), NOT `openclaw message
# send`, so a DOWN gateway can still page the owner.
#
# Telegram target (chat id), like azure-budget, is NOT hardcoded. Resolved from:
#   $OPENCLAW_HEALTH_TG_TARGET  ->  ~/health-check/target.env  ->  ~/azure-budget/target.env
# Bot token is read from the live OpenClaw config and never printed.
#
# Logs to ~/health-check/health.log.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

DIR="$HOME/health-check"
LOG="$DIR/health.log"
PORT=18789
mkdir -p "$DIR"
ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { echo "[$(ts)] $*" >> "$LOG"; }

# Resolve Telegram target without hardcoding a personal id.
TARGET="${OPENCLAW_HEALTH_TG_TARGET:-}"
[ -z "$TARGET" ] && [ -f "$DIR/target.env" ] && . "$DIR/target.env"
[ -z "${TARGET:-}" ] && [ -f "$HOME/azure-budget/target.env" ] && . "$HOME/azure-budget/target.env"

# Bot token from the live config (never logged/printed).
BOT_TOKEN="$(python3 -c 'import json,os;print((json.load(open(os.path.expanduser("~/.openclaw/openclaw.json"))).get("channels",{}).get("telegram",{}) or {}).get("botToken",""))' 2>/dev/null)"

alert() {
  local msg="$1"
  log "ALERT: $msg"
  if [ -n "${BOT_TOKEN:-}" ] && [ -n "${TARGET:-}" ]; then
    if curl -s -m 15 "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
         --data-urlencode "chat_id=${TARGET}" \
         --data-urlencode "text=OpenClaw watchdog: ${msg}" >/dev/null; then
      log "alert sent to telegram"
    else
      log "alert send FAILED"
    fi
  else
    log "cannot alert: missing bot token or target"
  fi
}

healthy() {
  systemctl --user is-active --quiet openclaw-gateway.service || return 1
  ss -ltn 2>/dev/null | grep -q "127.0.0.1:${PORT}" || return 1
  # TCP connect probe catches a hung/unresponsive listener.
  timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/${PORT}" 2>/dev/null || return 1
  return 0
}

if healthy; then
  # Gateway is up, but a Copilot token re-warm can poison sessions with
  # unverifiable encrypted reasoning (terminal 400 that OpenClaw's retry misses).
  # Heal it here since the gateway itself stays active during that failure.
  [ -x "$DIR/heal-encrypted.sh" ] && "$DIR/heal-encrypted.sh" || true
  log "ok"
  exit 0
fi

log "UNHEALTHY (active/listen/connect probe failed); self-heal restart"
systemctl --user reset-failed openclaw-gateway.service 2>>"$LOG" || true
systemctl --user restart openclaw-gateway.service 2>>"$LOG" || true
sleep 12

if healthy; then
  alert "gateway was unhealthy; auto-restarted and recovered"
  exit 0
fi

alert "gateway DOWN and did NOT recover after auto-restart -- needs attention"
exit 1
