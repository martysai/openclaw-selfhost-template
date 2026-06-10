#!/usr/bin/env bash
# Azure budget monitor -> Telegram via OpenClaw.
#   1. pull month-to-date cost via the VM Managed Identity (azure_cost_summary.py)
#   2. send the summary to the owner's Telegram through OpenClaw
#
# Default behaviour sends every run (weekly digest of spend). Pass --alert-only
# to stay silent unless projected spend >= the threshold percent of budget.
#
# The Telegram target is NOT hardcoded. Provide it via, in order of precedence:
#   --target <chatId>  flag
#   $OPENCLAW_BUDGET_TG_TARGET  env var
#   ~/azure-budget/target.env   (a gitignored file containing: TARGET=<chatId>)
#
# Logs to ~/azure-budget/budget.log.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

DIR="$HOME/azure-budget"
LOG="$DIR/budget.log"
OUT="$DIR/summary.txt"
BUDGET="${OPENCLAW_BUDGET_USD:-150}"
THRESHOLD=0

# Resolve Telegram target without hardcoding a personal id.
TARGET="${OPENCLAW_BUDGET_TG_TARGET:-}"
if [ -z "$TARGET" ] && [ -f "$DIR/target.env" ]; then
  # shellcheck disable=SC1091
  . "$DIR/target.env"
fi

ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { echo "[$(ts)] $*" >> "$LOG"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --alert-only) THRESHOLD="${2:-90}"; shift 2 ;;
    --target) TARGET="$2"; shift 2 ;;
    --budget) BUDGET="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [ -z "${TARGET:-}" ]; then
  log "no Telegram target configured (set OPENCLAW_BUDGET_TG_TARGET or ~/azure-budget/target.env)"
  echo "no Telegram target configured" >&2
  exit 1
fi

log "budget run start (budget=$BUDGET threshold=$THRESHOLD)"
rm -f "$OUT"

python3 "$DIR/azure_cost_summary.py" --budget "$BUDGET" --threshold "$THRESHOLD" --out "$OUT" >> "$LOG" 2>&1

if [ ! -s "$OUT" ]; then
  log "no summary emitted (below threshold or fetch error); nothing sent"
  exit 0
fi

BODY="$(cat "$OUT")"
if openclaw message send --channel telegram --target "$TARGET" --message "$BODY" --silent >> "$LOG" 2>&1; then
  log "summary sent to telegram"
else
  log "telegram send failed"
  exit 1
fi
