#!/usr/bin/env bash
# Discord -> email digest orchestrator.
#   1. fetch new messages since last run (adaptive: re-discovers guilds/channels)
#   2. summarize with the configured model via the gateway agent
#   3. render + email the digest as a formatted HTML newsletter (gog gmail send)
# Skips the email when there is nothing new. Logs to ~/discord-digest/digest.log.
#
# Flags:
#   --no-email   build the digest, render an HTML preview, print it (no send)
#   --in <file>  use an existing digest input file (skip the fetch step)
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

DIR="$HOME/discord-digest"
LOG="$DIR/digest.log"
IN="$DIR/digest_input.txt"
OUT="$DIR/digest_output.txt"
PROMPT_FILE="$DIR/digest_prompt.txt"
MAILER="$HOME/.openclaw/workspace/bin/claw-email.py"
ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { echo "[$(ts)] $*" >> "$LOG"; }

NO_EMAIL=0
SKIP_FETCH=0
while [ $# -gt 0 ]; do
  case "$1" in
    --no-email) NO_EMAIL=1; shift ;;
    --in) IN="$2"; SKIP_FETCH=1; shift 2 ;;
    *) shift ;;
  esac
done

log "digest run start (no_email=$NO_EMAIL skip_fetch=$SKIP_FETCH)"

if [ "$SKIP_FETCH" -eq 0 ]; then
  python3 "$DIR/discord_digest_fetch.py" --out "$IN" >> "$LOG" 2>&1
  code=$?
  if [ "$code" -eq 10 ]; then
    log "nothing new; skipping digest/email"
    exit 0
  fi
  if [ "$code" -ne 0 ]; then
    log "fetch error code=$code"
    exit 1
  fi
fi

if [ ! -s "$IN" ]; then
  log "no digest input; exiting"
  exit 0
fi

PROMPT="$(cat "$PROMPT_FILE")"
INPUT="$(cat "$IN")"
SESSION="discord-digest-$(date +%s)"   # fresh session each run => no context bloat

openclaw agent --agent main --session-key "$SESSION" \
  --message "$PROMPT

=== RAW DISCORD MESSAGES (new since last digest) ===
$INPUT" > "$OUT" 2>>"$LOG"

if [ ! -s "$OUT" ]; then
  log "empty digest output from agent"
  exit 1
fi

DATE="$(date +%Y-%m-%d)"
SUBJECT="Discord digest - $DATE"
TITLE="Discord digest $DATE"

if [ "$NO_EMAIL" -eq 1 ]; then
  echo "----- SUBJECT: $SUBJECT -----"
  cat "$OUT"
  python3 "$MAILER" --subject "$SUBJECT" --byline "OpenClaw Digest" --title "$TITLE" \
    --md-file "$OUT" --dry-run \
    --out-html "$DIR/digest_preview.html" --out-txt "$DIR/digest_preview.txt"
  log "digest built (no-email mode, preview at $DIR/digest_preview.html)"
  exit 0
fi

if python3 "$MAILER" --subject "$SUBJECT" --byline "OpenClaw Digest" --title "$TITLE" \
     --md-file "$OUT" >> "$LOG" 2>&1; then
  log "digest emailed (html via gog)"
else
  log "email send failed"
  exit 1
fi
