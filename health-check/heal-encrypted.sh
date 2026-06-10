#!/usr/bin/env bash
# Auto-heal the github-copilot "encrypted content could not be verified" 400.
#
# OpenClaw ships an encrypted-content strip+retry, but its matcher only fires on
# the OpenAI code `invalid_encrypted_content` -- NOT Copilot's phrasing
# ("could not be verified" / "could not be decrypted or parsed"). So when a
# Copilot token re-warms, the encrypted reasoning blobs in a session become
# unverifiable and every turn 400s terminally (no fallback, since it is a 400).
#
# This detects the error in the recent gateway journal and strips the
# unverifiable encrypted_content blobs from the session transcripts (preserving
# conversation + reasoning text), then restarts the gateway. Idempotent, backs
# up first, rate-limited to avoid loops. Invoked by the health watchdog.
set -uo pipefail
H="$HOME"
SDIR="$H/.openclaw/agents/main/sessions"
DIR="$H/health-check"; LOG="$DIR/health.log"; STAMP="$DIR/.last-encheal"
ts(){ date -u +%Y-%m-%dT%H:%M:%SZ; }
log(){ echo "[$(ts)] encheal: $*" >> "$LOG"; }

# Act only if the error appeared in the last 6 min.
ERR=$(journalctl _SYSTEMD_USER_UNIT=openclaw-gateway.service --since "-6 min" 2>/dev/null \
       | grep -cE 'could not be verified|could not be decrypted or parsed' || true)
[ "${ERR:-0}" -eq 0 ] && exit 0

# Cooldown: at most once per 20 min.
now=$(date +%s); last=$(cat "$STAMP" 2>/dev/null || echo 0)
if [ $((now - last)) -lt 1200 ]; then log "error seen ($ERR) but within cooldown; skip"; exit 0; fi

log "detected encrypted-content 400 ($ERR/6m); stripping ciphertext + restarting"
tar -czf "$H/.openclaw/agents/main/sessions.bak-$(date -u +%Y%m%d-%H%M%S).tar.gz" \
    -C "$H/.openclaw/agents/main" sessions 2>/dev/null || true

python3 - "$SDIR" <<'PY'
import json, glob, os, sys
sdir = sys.argv[1]
def clean(o):
    if isinstance(o, dict):
        o.pop('encrypted_content', None)
        return {k: clean(v) for k, v in o.items()}
    if isinstance(o, list):
        return [clean(v) for v in o]
    if isinstance(o, str) and 'encrypted_content' in o:
        try:
            inner = json.loads(o)
        except Exception:
            return o
        if isinstance(inner, (dict, list)):
            return json.dumps(clean(inner), ensure_ascii=False)
    return o
for f in glob.glob(os.path.join(sdir, '*.jsonl')):
    ch = False; out = []
    try:
        for line in open(f, encoding='utf-8'):
            s = line.rstrip('\n')
            if not s or 'encrypted_content' not in s:
                out.append(line); continue
            try:
                obj = json.loads(s)
            except Exception:
                out.append(line); continue
            out.append(json.dumps(clean(obj), ensure_ascii=False) + '\n'); ch = True
    except Exception:
        continue
    if ch:
        open(f + '.tmp', 'w', encoding='utf-8').writelines(out)
        os.replace(f + '.tmp', f)
PY

echo "$now" > "$STAMP"
systemctl --user restart openclaw-gateway.service 2>>"$LOG" || true
log "stripped + restarted gateway"
[ -x "$DIR/alert.sh" ] && "$DIR/alert.sh" "auto-healed encrypted-reasoning 400 (stripped ciphertext, restarted gateway)" || true
